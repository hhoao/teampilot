import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

enum SkillPackageErrorCode {
  downloadFailed,
  tooLarge,
  invalidArchive,
  hashMismatch,
  missingSkillMd,
  resolveFailed,
  authRequired,
  registryUnavailable,
}

class SkillPackageException implements Exception {
  SkillPackageException(this.code, [this.message = '']);

  final SkillPackageErrorCode code;
  final String message;

  @override
  String toString() =>
      'SkillPackageException(${code.name})'
      '${message.isEmpty ? '' : ': $message'}';
}

class SkillPackageArchive {
  SkillPackageArchive({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  static const int maxDownloadBytes = 20 * 1024 * 1024;
  static const int maxExtractedBytes = 100 * 1024 * 1024;
  static const int maxEntries = 2000;
  static const int maxFileBytes = 20 * 1024 * 1024;
  static const int maxRedirects = 5;

  Future<Map<String, Uint8List>> fetch({
    required String url,
    String? sha256,
    String? expectedSlug,
    String? expectedVersion,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw SkillPackageException(
        SkillPackageErrorCode.downloadFailed,
        'HTTPS URL required',
      );
    }
    final Uint8List bytes;
    try {
      bytes = await _download(uri).timeout(const Duration(seconds: 60));
    } on SkillPackageException {
      rethrow;
    } catch (e) {
      throw SkillPackageException(SkillPackageErrorCode.downloadFailed, '$e');
    }
    final expectedHash = sha256?.trim();
    if (expectedHash != null && expectedHash.isNotEmpty) {
      final actual = crypto.sha256.convert(bytes).toString();
      if (actual.toLowerCase() != expectedHash.toLowerCase()) {
        throw SkillPackageException(SkillPackageErrorCode.hashMismatch);
      }
    }
    return extract(
      bytes,
      expectedSlug: expectedSlug,
      expectedVersion: expectedVersion,
    );
  }

  /// Downloads [uri] with the 20 MB cap enforced *while streaming*.
  ///
  /// A malicious endpoint cannot force an unbounded allocation: we reject early
  /// on a `Content-Length` over the cap and abort as soon as the accumulated
  /// bytes exceed it, cancelling the response stream instead of buffering it.
  Future<Uint8List> _download(Uri uri) async {
    final streamed = await _getHttps(uri);
    if (streamed.statusCode != 200) {
      // Drain the error body so the shared client can reuse the connection
      // instead of leaking it; the caller's timeout bounds the drain.
      try {
        await streamed.stream.drain<void>();
      } catch (_) {}
      throw SkillPackageException(
        SkillPackageErrorCode.downloadFailed,
        'HTTP ${streamed.statusCode}',
      );
    }
    final contentLength = streamed.contentLength;
    if (contentLength != null && contentLength > maxDownloadBytes) {
      throw SkillPackageException(SkillPackageErrorCode.tooLarge);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in streamed.stream) {
      builder.add(chunk);
      if (builder.length > maxDownloadBytes) {
        throw SkillPackageException(SkillPackageErrorCode.tooLarge);
      }
    }
    return builder.takeBytes();
  }

  /// GETs [uri] following redirects manually so every hop stays HTTPS.
  ///
  /// The default [http.Client] follows redirects internally and could be
  /// downgraded from HTTPS to HTTP; we disable automatic redirects and
  /// re-validate the scheme of each `Location` before following it.
  Future<http.StreamedResponse> _getHttps(Uri uri) async {
    var current = uri;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (current.scheme != 'https' || current.host.isEmpty) {
        throw SkillPackageException(
          SkillPackageErrorCode.downloadFailed,
          'non-HTTPS URL: ${current.scheme}',
        );
      }
      final request = http.Request('GET', current)..followRedirects = false;
      final streamed = await _client.send(request);
      if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
        final location = streamed.headers['location']?.trim();
        // Drain the (typically empty) redirect body so the connection can be
        // reused; the whole download is bounded by the caller's timeout.
        await streamed.stream.drain<void>();
        if (location == null || location.isEmpty) {
          throw SkillPackageException(
            SkillPackageErrorCode.downloadFailed,
            'redirect without Location',
          );
        }
        final next = current.resolve(location);
        if (next.scheme != 'https' || next.host.isEmpty) {
          throw SkillPackageException(
            SkillPackageErrorCode.downloadFailed,
            'non-HTTPS redirect: ${next.scheme}',
          );
        }
        current = next;
        continue;
      }
      return streamed;
    }
    throw SkillPackageException(
      SkillPackageErrorCode.downloadFailed,
      'too many redirects',
    );
  }

  Map<String, Uint8List> extract(
    Uint8List bytes, {
    String? expectedSlug,
    String? expectedVersion,
  }) {
    final Archive decoded;
    try {
      decoded = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw SkillPackageException(SkillPackageErrorCode.invalidArchive, '$e');
    }
    final files = <String, Uint8List>{};
    var declaredTotal = 0;
    var actualTotal = 0;
    for (final entry in decoded) {
      if (entry.isDirectory) continue;
      if (entry.isSymbolicLink) {
        throw SkillPackageException(
          SkillPackageErrorCode.invalidArchive,
          'symlink ${entry.name}',
        );
      }
      final name = entry.name.replaceAll('\\', '/');
      final segments = name.split('/');
      if (segments.contains('__MACOSX')) continue;
      if (!_isSafeRelative(name)) {
        throw SkillPackageException(
          SkillPackageErrorCode.invalidArchive,
          'unsafe path $name',
        );
      }
      // Enforce the per-entry and total limits from the *declared* uncompressed
      // size BEFORE decompressing, so a small zip cannot expand into a huge
      // allocation (zip bomb).
      final declared = entry.size;
      // A negative declared size means "unknown": the decompressor would then
      // have no cap (`_outputLimit` is null), so reject rather than read it.
      if (declared < 0) {
        throw SkillPackageException(SkillPackageErrorCode.invalidArchive, name);
      }
      if (declared > maxFileBytes) {
        throw SkillPackageException(SkillPackageErrorCode.tooLarge, name);
      }
      declaredTotal += declared;
      if (declaredTotal > maxExtractedBytes || files.length >= maxEntries) {
        throw SkillPackageException(SkillPackageErrorCode.tooLarge);
      }
      final Uint8List? content;
      try {
        content = entry.readBytes();
      } catch (e) {
        throw SkillPackageException(
          SkillPackageErrorCode.invalidArchive,
          'corrupt entry $name: $e',
        );
      }
      if (content == null) continue;
      // The declared size is a promise; a mismatch means the archive lied
      // (under- or over-declared), so keep the post-read check as a real
      // guarantee rather than relying on the decompressor's cap alone.
      if (content.length != declared) {
        throw SkillPackageException(
          SkillPackageErrorCode.invalidArchive,
          'size mismatch for $name',
        );
      }
      if (content.length > maxFileBytes) {
        throw SkillPackageException(SkillPackageErrorCode.tooLarge, name);
      }
      actualTotal += content.length;
      if (actualTotal > maxExtractedBytes) {
        throw SkillPackageException(SkillPackageErrorCode.tooLarge);
      }
      final normalized = segments
          .where((s) => s.isNotEmpty && s != '.')
          .join('/');
      if (normalized.isEmpty) continue;
      files[normalized] = content;
    }
    return _unwrapSkillRoot(
      files,
      expectedSlug: expectedSlug,
      expectedVersion: expectedVersion,
    );
  }

  static bool _isSafeRelative(String name) {
    if (name.isEmpty || name.startsWith('/')) return false;
    if (name.length >= 2 && name[1] == ':') return false;
    return !name.split('/').contains('..');
  }

  Map<String, Uint8List> _unwrapSkillRoot(
    Map<String, Uint8List> files, {
    String? expectedSlug,
    String? expectedVersion,
  }) {
    String? bestRoot;
    var bestDepth = 1 << 30;
    var ambiguous = false;
    for (final name in files.keys) {
      final segments = name.split('/');
      if (segments.last != 'SKILL.md') continue;
      final depth = segments.length - 1;
      final root = depth == 0 ? '' : segments.take(depth).join('/');
      if (depth < bestDepth) {
        bestDepth = depth;
        bestRoot = root;
        ambiguous = false;
      } else if (depth == bestDepth && root != bestRoot) {
        ambiguous = true;
      }
    }
    if (bestRoot == null) {
      throw SkillPackageException(SkillPackageErrorCode.missingSkillMd);
    }
    if (ambiguous) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        'multiple skill roots',
      );
    }
    final prefix = bestRoot.isEmpty ? '' : '$bestRoot/';
    final out = <String, Uint8List>{};
    for (final entry in files.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final rel = entry.key.substring(prefix.length);
      if (rel == '_meta.json') {
        _validateMeta(
          entry.value,
          expectedSlug: expectedSlug,
          expectedVersion: expectedVersion,
        );
        continue;
      }
      out[rel] = entry.value;
    }
    if (!out.containsKey('SKILL.md')) {
      throw SkillPackageException(SkillPackageErrorCode.missingSkillMd);
    }
    return out;
  }

  static void _validateMeta(
    Uint8List bytes, {
    String? expectedSlug,
    String? expectedVersion,
  }) {
    final Map<String, Object?> meta;
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map) throw const FormatException('not an object');
      meta = raw.cast<String, Object?>();
    } catch (e) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        '_meta.json: $e',
      );
    }
    final slug = expectedSlug?.trim();
    if (slug != null && slug.isNotEmpty && meta['slug'] != slug) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        '_meta.json slug mismatch',
      );
    }
    final version = expectedVersion?.trim();
    if (version != null && version.isNotEmpty && meta['version'] != version) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        '_meta.json version mismatch',
      );
    }
  }
}
