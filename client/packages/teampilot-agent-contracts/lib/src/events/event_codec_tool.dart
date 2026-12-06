part of 'event_codec.dart';

Map<String, Object?> _tool(ToolCallSnapshot tool) => {
  'id': tool.id,
  'name': tool.name,
  'title': tool.title,
  'status': tool.status.name,
  'inputText': tool.inputText,
  'outputText': tool.outputText,
  if (tool.kind != null) 'kind': tool.kind!.name,
  if (tool.locations.isNotEmpty)
    'locations': [
      for (final location in tool.locations)
        {
          'path': location.path,
          if (location.line != null) 'line': location.line,
        },
    ],
  if (tool.diffs.isNotEmpty)
    'diffs': [
      for (final diff in tool.diffs)
        {
          'path': diff.path,
          'newText': diff.newText,
          'oldText': diff.oldText,
        },
    ],
};

ToolCallSnapshot _decodeTool(Object? raw) {
  final json = _object(raw, 'ToolCallSnapshot');
  _expectKeys(json, {
    'id',
    'name',
    'title',
    'status',
    'inputText',
    'outputText',
  }, {'diffs', 'kind', 'locations'});
  return ToolCallSnapshot(
    id: _text(json, 'id'),
    name: _text(json, 'name'),
    title: _optionalText(json, 'title'),
    status: _enum(ToolCallStatus.values, json['status'], 'tool.status'),
    inputText: _optionalText(json, 'inputText'),
    outputText: _optionalText(json, 'outputText'),
    kind: ToolCallKind.parse(json['kind']),
    locations: json['locations'] == null
        ? const []
        : List.unmodifiable(_list(json['locations'], _decodeToolLocation)),
    diffs: json['diffs'] == null
        ? const []
        : List.unmodifiable(_list(json['diffs'], _decodeToolDiff)),
  );
}

ToolLocationSnapshot _decodeToolLocation(Object? raw) {
  final json = _object(raw, 'ToolLocationSnapshot');
  _expectKeys(json, {'path'}, {'line'});
  final line = _optionalNonNegativeInt(json, 'line');
  return ToolLocationSnapshot(
    path: _text(json, 'path'),
    line: line == null || line < 1 ? null : line,
  );
}

ToolDiffSnapshot _decodeToolDiff(Object? raw) {
  final json = _object(raw, 'ToolDiffSnapshot');
  _expectKeys(json, {'path', 'newText'}, {'oldText'});
  return ToolDiffSnapshot(
    path: _diffText(json, 'path'),
    newText: _diffText(json, 'newText'),
    oldText: _optionalText(json, 'oldText'),
  );
}

/// Reads a required string that may legitimately be empty (a diff can delete
/// all file content, so [newText] has no non-empty guarantee).
String _diffText(Map<String, Object?> json, String key) {
  final value = _optionalText(json, key);
  if (value == null) throw FormatException('Expected string: $key');
  return value;
}
