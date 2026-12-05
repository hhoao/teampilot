import 'package:flutter_test/flutter_test.dart';
import 'package:tp_markdown/tp_markdown.dart';

void main() {
  setUp(clearMessageContentCache);

  test('counts only real compiles', () {
    final before = messageContentCompiles;
    compileMarkdown('# a');
    expect(messageContentCompiles, before + 1);

    compileMarkdown('# a');
    expect(
      messageContentCompiles,
      before + 1,
      reason: 'a cache hit must not count as a compile',
    );
  });

  test('clearMessageContentCache resets the compile counter', () {
    compileMarkdown('# b');
    clearMessageContentCache();
    expect(messageContentCompiles, 0);
  });
}
