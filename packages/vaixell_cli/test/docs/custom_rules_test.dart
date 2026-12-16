import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

import 'custom_rules/vaixell.dart' as entry_point;

/// The Dart code blocks of the Markdown in [content], without their fences.
List<String> _dartBlocks(String content) => [
  for (final match in RegExp(
    r'^```dart\n(.*?)^```$',
    multiLine: true,
    dotAll: true,
  ).allMatches(content))
    match[1]!,
];

void main() {
  group('docs/custom-rules.md', () {
    // `package:vaixell_cli/` resolves to packages/vaixell_cli/lib/, so the
    // repository is three levels up, whatever directory the tests run from.
    final package = Isolate.resolvePackageUriSync(
      Uri.parse('package:vaixell_cli/'),
    )!.resolve('../');
    final page = File.fromUri(package.resolve('../../docs/custom-rules.md'));
    final examples = Directory.fromUri(
      package.resolve('test/docs/custom_rules/'),
    );

    test('shows each example file as it is, so its snippets compile', () {
      final blocks = _dartBlocks(page.readAsStringSync());
      final files = examples
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList();
      expect(files, hasLength(4));
      for (final file in files) {
        expect(
          blocks,
          contains(file.readAsStringSync()),
          reason: '${file.path} is not in the page as it is.',
        );
      }
    });

    test('shows the fixture of the rule with options', () {
      final fixture = File.fromUri(
        package.resolve('test/fixtures/vague_name.yaml'),
      ).readAsStringSync();
      expect(page.readAsStringSync(), contains(fixture));
    });

    test('has an entry point that compiles', () {
      expect(entry_point.main, isA<Future<void> Function(List<String>)>());
    });
  });
}
