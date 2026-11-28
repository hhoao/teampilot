import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';
import 'package:toml/toml.dart';

import 'config_operation.dart';
import 'resource_diagnostic.dart';

const applyPlanProtocolVersion = 1;

enum PlanPathStyle { posix, windows }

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

  final String path;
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
    required this.pathStyle,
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
           pathStyle: pathStyle,
           operations: operations,
           blobs: blobs,
           preconditions: preconditions,
           protocolVersion: protocolVersion,
         ),
       );

  final String workRoot;
  final PlanPathStyle pathStyle;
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
      pathStyle: pathStyle,
      operations: operations,
      blobs: blobs,
      preconditions: preconditions,
      protocolVersion: protocolVersion,
    ),
    'digest': digest,
  };

  static Map<String, Object?> _payload({
    required String workRoot,
    required PlanPathStyle pathStyle,
    required Iterable<ConfigOperation> operations,
    required Iterable<PlanBlob> blobs,
    required Iterable<ConfigPrecondition> preconditions,
    required int protocolVersion,
  }) => {
    'protocolVersion': protocolVersion,
    'workRoot': workRoot,
    'pathStyle': pathStyle.name,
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
    pathStyle,
    operations,
    blobs,
    preconditions,
    protocolVersion,
    digest,
  ];
}

enum ApplyStatus { completed, needsRecovery }

final class AppliedOperation extends Equatable {
  const AppliedOperation({
    required this.operationId,
    this.path,
    this.contentSha256,
  });

  final String operationId;
  final String? path;
  final String? contentSha256;

  @override
  List<Object?> get props => [operationId, path, contentSha256];
}

final class ApplyResult extends Equatable {
  ApplyResult({
    required this.status,
    Iterable<AppliedOperation> applied = const [],
    Iterable<String> skipped = const [],
    Map<String, String> environment = const {},
    Iterable<AgentDiagnostic> diagnostics = const [],
  }) : applied = List.unmodifiable(applied),
       skipped = List.unmodifiable(skipped),
       environment = Map<String, String>.unmodifiable(environment),
       diagnostics = List.unmodifiable(diagnostics);

  final ApplyStatus status;
  final List<AppliedOperation> applied;
  final List<String> skipped;
  final Map<String, String> environment;
  final List<AgentDiagnostic> diagnostics;

  @override
  List<Object?> get props => [
    status,
    applied,
    skipped,
    environment,
    diagnostics,
  ];

  Map<String, Object?> toJson() => {
    'status': status.name,
    'applied': [
      for (final operation in applied)
        {
          'id': operation.operationId,
          'path': operation.path,
          'sha256': operation.contentSha256,
        },
    ],
    'skipped': skipped,
    'environment': environment,
    'diagnostics': [
      for (final diagnostic in diagnostics)
        {
          'code': diagnostic.code,
          'message': diagnostic.message,
          'severity': diagnostic.severity.name,
        },
    ],
  };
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

  static ApplyPlan decode(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, Object?>) {
      throw const FormatException('ApplyPlan must be an object');
    }
    final plan = ApplyPlan(
      protocolVersion: json['protocolVersion'] as int,
      workRoot: json['workRoot'] as String,
      pathStyle: PlanPathStyle.values.byName(json['pathStyle'] as String),
      operations: [
        for (final raw in json['operations'] as List<Object?>)
          ConfigOperationCodec.fromJson(raw as Map<String, Object?>),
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
          ConfigPreconditionCodec.fromJson(raw as Map<String, Object?>),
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
        PathExists(:final path) => {'kind': 'exists', 'path': path},
        PathAbsent(:final path) => {'kind': 'absent', 'path': path},
        PathIsFile(:final path, :final sha256) => {
          'kind': 'file',
          'path': path,
          if (sha256 != null) 'sha256': sha256,
        },
        PathIsDirectory(:final path) => {'kind': 'directory', 'path': path},
      };

  static ConfigPrecondition fromJson(Map<String, Object?> json) {
    final path = json['path']! as String;
    return switch (json['kind']) {
      'exists' => PathExists(path: path),
      'absent' => PathAbsent(path: path),
      'file' => PathIsFile(path: path, sha256: json['sha256'] as String?),
      'directory' => PathIsDirectory(path: path),
      final kind => throw FormatException('Unknown precondition: $kind'),
    };
  }
}

abstract final class ConfigOperationCodec {
  static Map<String, Object?> toJson(ConfigOperation operation) =>
      switch (operation) {
        WriteJson(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeJson',
          'id': id,
          'path': path,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        MergeJson(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'mergeJson',
          'id': id,
          'path': path,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        WriteToml(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeToml',
          'id': id,
          'path': path,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        MergeToml(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'mergeToml',
          'id': id,
          'path': path,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        WriteText(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeText',
          'id': id,
          'path': path,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        WriteBytes(:final id, :final path, :final blobDigest, :final mode) => {
          'op': 'writeBytes',
          'id': id,
          'path': path,
          'blob': blobDigest,
          if (mode != null) 'mode': mode,
        },
        LinkDirectory(:final id, :final path, :final target) => {
          'op': 'linkDirectory',
          'id': id,
          'path': path,
          'target': target,
        },
        MaterializeDirectory(:final id, :final path, :final source) => {
          'op': 'materializeDirectory',
          'id': id,
          'path': path,
          'source': source,
        },
        RemovePath(:final id, :final path, :final recursive) => {
          'op': 'removePath',
          'id': id,
          'path': path,
          'recursive': recursive,
        },
        WriteScript(:final id, :final path, :final blobDigest) => {
          'op': 'writeScript',
          'id': id,
          'path': path,
          'blob': blobDigest,
        },
        AddEnvironment(:final id, :final name, :final value) => {
          'op': 'addEnvironment',
          'id': id,
          'name': name,
          'value': value,
        },
        RunArtifactStep(
          :final id,
          :final stepId,
          :final idempotencyKey,
          :final arguments,
          :final environment,
        ) =>
          {
            'op': 'runArtifactStep',
            'id': id,
            'stepId': stepId,
            'idempotencyKey': idempotencyKey,
            'arguments': arguments,
            'environment': environment,
          },
      };

  static ConfigOperation fromJson(Map<String, Object?> json) {
    final id = json['id']! as String;
    final blob = json['blob'] as String?;
    final mode = json['mode'] as int?;
    return switch (json['op']) {
      'writeJson' => WriteJson(
        id: id,
        path: json['path']! as String,
        blobDigest: blob!,
        mode: mode,
      ),
      'mergeJson' => MergeJson(
        id: id,
        path: json['path']! as String,
        blobDigest: blob!,
        mode: mode,
      ),
      'writeToml' => WriteToml(
        id: id,
        path: json['path']! as String,
        blobDigest: blob!,
        mode: mode,
      ),
      'mergeToml' => MergeToml(
        id: id,
        path: json['path']! as String,
        blobDigest: blob!,
        mode: mode,
      ),
      'writeText' => WriteText(
        id: id,
        path: json['path']! as String,
        blobDigest: blob!,
        mode: mode,
      ),
      'writeBytes' => WriteBytes(
        id: id,
        path: json['path']! as String,
        blobDigest: blob!,
        mode: mode,
      ),
      'linkDirectory' => LinkDirectory(
        id: id,
        path: json['path']! as String,
        target: json['target']! as String,
      ),
      'materializeDirectory' => MaterializeDirectory(
        id: id,
        path: json['path']! as String,
        source: json['source']! as String,
      ),
      'removePath' => RemovePath(
        id: id,
        path: json['path']! as String,
        recursive: json['recursive'] as bool? ?? true,
      ),
      'writeScript' => WriteScript(
        id: id,
        path: json['path']! as String,
        blobDigest: blob!,
      ),
      'addEnvironment' => AddEnvironment(
        id: id,
        name: json['name']! as String,
        value: json['value']! as String,
      ),
      'runArtifactStep' => RunArtifactStep(
        id: id,
        stepId: json['stepId']! as String,
        idempotencyKey: json['idempotencyKey']! as String,
        arguments: Map<String, String>.from(json['arguments'] as Map),
        environment: Map<String, String>.from(json['environment'] as Map),
      ),
      final op => throw FormatException('Unknown config operation: $op'),
    };
  }
}
