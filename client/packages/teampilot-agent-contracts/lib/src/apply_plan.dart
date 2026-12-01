import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';
import 'package:toml/toml.dart';

import 'config_operation.dart';
import 'path_convention.dart';
import 'path_value.dart';

export 'apply_result.dart';
export 'config_operation.dart' show ConfigOperationCodec;

/// Version 4 differs from 3 only in how a symlink body is spelled: the JSON
/// shape is unchanged, but a body that was emitted as written (`C:/x`) is now
/// emitted in its plane's canonical form (`C:\x`). A stored plan's digest can
/// therefore differ without its operations having changed, so a version bump
/// is how this repo says "rebuild stored plans". An old plan is rejected as
/// `unsupported_version` instead of being silently re-spelled.
const applyPlanProtocolVersion = 4;

final class PlanBlob extends Equatable {
  PlanBlob({required this.digest, required List<int> bytes})
    : _bytes = Uint8List.fromList(bytes);

  factory PlanBlob.fromBytes(List<int> bytes) =>
      PlanBlob(digest: sha256.convert(bytes).toString(), bytes: bytes);

  final String digest;
  final Uint8List _bytes;

  List<int> get bytes => UnmodifiableListView(_bytes);

  bool get contentAddressed => sha256.convert(_bytes).toString() == digest;

  @override
  List<Object?> get props => [digest, bytes];
}

sealed class ConfigPrecondition extends Equatable {
  const ConfigPrecondition({required this.path});

  /// Relative to the plan's `workRoot`, like every operation path.
  final RelativePath path;
}

final class PathExists extends ConfigPrecondition {
  const PathExists({required super.path});

  @override
  List<Object?> get props => [path];
}

final class PathAbsent extends ConfigPrecondition {
  const PathAbsent({required super.path});

  @override
  List<Object?> get props => [path];
}

final class PathIsFile extends ConfigPrecondition {
  const PathIsFile({required super.path, this.sha256});

  final String? sha256;

  @override
  List<Object?> get props => [path, sha256];
}

final class PathIsDirectory extends ConfigPrecondition {
  const PathIsDirectory({required super.path});

  @override
  List<Object?> get props => [path];
}

abstract interface class ConfigPlan {
  List<ConfigOperation> get operations;
  List<PlanBlob> get blobs;
}

final class ApplyPlan extends Equatable implements ConfigPlan {
  ApplyPlan({
    required this.workRoot,
    required List<ConfigOperation> operations,
    Iterable<PlanBlob> blobs = const [],
    Iterable<ConfigPrecondition> preconditions = const [],
    this.protocolVersion = applyPlanProtocolVersion,
  }) : operations = List.unmodifiable(operations),
       blobs = List.unmodifiable(blobs),
       preconditions = List.unmodifiable(preconditions),
       digest = PlanCanonicalCodec.digest(
         _payload(
           workRoot: workRoot,
           operations: operations,
           blobs: blobs,
           preconditions: preconditions,
           protocolVersion: protocolVersion,
         ),
       );

  /// Absolute root the plan applies to; absolute by construction.
  ///
  /// The value carries the addressing of the plane it was produced for, so a
  /// root spelled for one plane cannot be decoded for another. The interpreter
  /// still derives addressing from the filesystem it writes through: a plan
  /// produced for one plane must not be applied through another.
  final RootedPath workRoot;
  @override
  final List<ConfigOperation> operations;
  @override
  final List<PlanBlob> blobs;
  final List<ConfigPrecondition> preconditions;
  final int protocolVersion;
  final String digest;

  Map<String, Object?> toJson() => {
    ..._payload(
      workRoot: workRoot,
      operations: operations,
      blobs: blobs,
      preconditions: preconditions,
      protocolVersion: protocolVersion,
    ),
    'digest': digest,
  };

  static Map<String, Object?> _payload({
    required RootedPath workRoot,
    required Iterable<ConfigOperation> operations,
    required Iterable<PlanBlob> blobs,
    required Iterable<ConfigPrecondition> preconditions,
    required int protocolVersion,
  }) => {
    'protocolVersion': protocolVersion,
    'workRoot': workRoot.canonical,
    'operations': [
      for (final operation in operations)
        ConfigOperationCodec.toJson(operation),
    ],
    'blobs': [
      for (final blob in blobs)
        {'digest': blob.digest, 'bytes': base64Encode(blob.bytes)},
    ],
    'preconditions': [
      for (final precondition in preconditions)
        ConfigPreconditionCodec.toJson(precondition),
    ],
  };

  @override
  List<Object?> get props => [
    workRoot,
    operations,
    blobs,
    preconditions,
    protocolVersion,
    digest,
  ];
}

final class ApplyJournalEntry extends Equatable {
  const ApplyJournalEntry({
    required this.planDigest,
    required this.operationId,
    required this.completed,
    this.path,
    this.resultSha256,
  });

  final String planDigest;
  final String operationId;
  final bool completed;
  final String? path;
  final String? resultSha256;

  Map<String, Object?> toJson() => {
    'planDigest': planDigest,
    'operationId': operationId,
    'completed': completed,
    'path': path,
    'sha256': resultSha256,
  };

  @override
  List<Object?> get props => [
    planDigest,
    operationId,
    completed,
    path,
    resultSha256,
  ];
}

class PlanApplyException implements Exception {
  const PlanApplyException(
    this.message, {
    this.code = 'apply_failed',
    this.needsRecovery = false,
  });

  final String message;
  final String code;
  final bool needsRecovery;

  @override
  String toString() => '$code: $message';
}

abstract interface class StandardConfigFormatCodec {
  Uint8List encodeJson(Map<String, Object?> value);
  Map<String, Object?> decodeJson(List<int> bytes);
  Map<String, Object?> mergeJson(
    Map<String, Object?> base,
    Map<String, Object?> patch,
  );
  Uint8List encodeToml(Map<String, Object?> value);
  Map<String, Object?> decodeToml(List<int> bytes);
  Map<String, Object?> mergeToml(
    Map<String, Object?> base,
    Map<String, Object?> patch,
  );
}

final class DartConfigFormatCodec implements StandardConfigFormatCodec {
  const DartConfigFormatCodec();

  @override
  Uint8List encodeJson(Map<String, Object?> value) => Uint8List.fromList(
    utf8.encode(jsonEncode(PlanCanonicalCodec.canonicalize(value))),
  );

  @override
  Map<String, Object?> decodeJson(List<int> bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('JSON config must be an object');
    }
    return decoded;
  }

  @override
  Map<String, Object?> mergeJson(
    Map<String, Object?> base,
    Map<String, Object?> patch,
  ) => _mergeMaps(base, patch);

  @override
  Uint8List encodeToml(Map<String, Object?> value) =>
      Uint8List.fromList(utf8.encode(TomlDocument.fromMap(value).toString()));

  @override
  Map<String, Object?> decodeToml(List<int> bytes) =>
      TomlDocument.parse(utf8.decode(bytes)).toMap();

  @override
  Map<String, Object?> mergeToml(
    Map<String, Object?> base,
    Map<String, Object?> patch,
  ) => _mergeMaps(base, patch);
}

Map<String, Object?> _mergeMaps(
  Map<String, Object?> base,
  Map<String, Object?> patch,
) {
  final result = PlanCanonicalCodec.canonicalize(base) as Map<String, Object?>;
  for (final entry in patch.entries) {
    final current = result[entry.key];
    result[entry.key] =
        current is Map<String, Object?> && entry.value is Map<String, Object?>
        ? _mergeMaps(current, entry.value as Map<String, Object?>)
        : entry.value;
  }
  return result;
}

abstract final class PlanCanonicalCodec {
  static Object? canonicalize(Object? value) {
    if (value is Map) {
      final keys = value.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: canonicalize(value[key])};
    }
    if (value is Iterable) return value.map(canonicalize).toList();
    return value;
  }

  static String digest(Object? value) =>
      sha256.convert(utf8.encode(jsonEncode(canonicalize(value)))).toString();

  static String encode(ApplyPlan plan) => jsonEncode(plan.toJson());

  /// Decodes [source], interpreting every stored path on [addressing].
  ///
  /// Addressing is a parameter, not an inference: JSON says how paths were
  /// spelled, never which plane owns them.
  static ApplyPlan decode(String source, {required PathAddressing addressing}) {
    final json = jsonDecode(source);
    if (json is! Map<String, Object?>) {
      throw const FormatException('ApplyPlan must be an object');
    }
    final plan = ApplyPlan(
      protocolVersion: json['protocolVersion'] as int,
      workRoot: RootedPath.inPlane(
        json['workRoot'] as String,
        addressing: addressing,
      ),
      operations: [
        for (final raw in json['operations'] as List<Object?>)
          ConfigOperationCodec.fromJson(
            raw as Map<String, Object?>,
            addressing: addressing,
          ),
      ],
      blobs: [
        for (final raw in json['blobs'] as List<Object?>)
          PlanBlob(
            digest: (raw as Map<String, Object?>)['digest'] as String,
            bytes: Uint8List.fromList(base64Decode(raw['bytes'] as String)),
          ),
      ],
      preconditions: [
        for (final raw in json['preconditions'] as List<Object?>)
          ConfigPreconditionCodec.fromJson(
            raw as Map<String, Object?>,
            addressing: addressing,
          ),
      ],
    );
    if (plan.blobs.any((blob) => !blob.contentAddressed)) {
      throw const PlanApplyException(
        'Blob content does not match its digest',
        code: 'invalid_blob',
      );
    }
    if (plan.digest != json['digest']) {
      throw const PlanApplyException(
        'ApplyPlan digest mismatch',
        code: 'digest_mismatch',
      );
    }
    return plan;
  }
}

abstract final class ConfigPreconditionCodec {
  static Map<String, Object?> toJson(ConfigPrecondition precondition) =>
      switch (precondition) {
        PathExists(:final path) => {'kind': 'exists', 'path': path.canonical},
        PathAbsent(:final path) => {'kind': 'absent', 'path': path.canonical},
        PathIsFile(:final path, :final sha256) => {
          'kind': 'file',
          'path': path.canonical,
          if (sha256 != null) 'sha256': sha256,
        },
        PathIsDirectory(:final path) => {
          'kind': 'directory',
          'path': path.canonical,
        },
      };

  static ConfigPrecondition fromJson(
    Map<String, Object?> json, {
    required PathAddressing addressing,
  }) {
    final path = RelativePath.parse(
      json['path']! as String,
      addressing: addressing,
    );
    return switch (json['kind']) {
      'exists' => PathExists(path: path),
      'absent' => PathAbsent(path: path),
      'file' => PathIsFile(path: path, sha256: json['sha256'] as String?),
      'directory' => PathIsDirectory(path: path),
      final kind => throw FormatException('Unknown precondition: $kind'),
    };
  }
}
