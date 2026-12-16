import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;
import 'package:vaixell/vaixell.dart';

import '../../helpers/fake_plugins.dart';

/// Reports each top-level function.
final class const _FunctionRule() extends Rule with ChecksDeclarations {
  @override
  String get id => 'function';

  @override
  Finding? checkDeclaration(Declaration declaration) =>
      declaration is TopLevelFunction
      ? Finding.at(declaration, message: 'A function.')
      : null;
}

const _config = '''
vaixell:
  plugins:
    my_rules:
      path: plugins/my_rules
  rules:
    function: warning
''';

void main() {
  group('$Check with plugins', () {
    late FakePluginRunner runner;

    setUp(() {
      runner = servingRules({
        'my_rules': [const _FunctionRule()],
      });
    });

    Future<Report> check({PluginRunner? plugins}) => Check(
      root: d.sandbox,
      rules: Recommended.rules,
      plugins: plugins ?? runner,
    )();

    test('reports what the plugin rules find, as configured', () async {
      await d.file('analysis_options.yaml', _config).create();
      await d.dir('lib', [
        d.file('a.dart', 'void foo() {}\n// ignore: function\nvoid bar() {}\n'),
      ]).create();
      final violations = (await check()).violations;
      expect(
        [for (final v in violations) (v.id, v.severity)],
        [
          ('top-level-function:lib/a.dart:foo', Severity.error),
          ('function:lib/a.dart:foo', Severity.warning),
          ('top-level-function:lib/a.dart:bar', Severity.error),
        ],
      );
      expect(runner.started, ['my_rules']);
      expect(runner.closed, ['my_rules']);
    });

    test('starts nothing when the root config declares no plugin', () async {
      await d.dir('lib', [d.file('a.dart', 'void main() {}\n')]).create();
      expect((await check()).violations, isEmpty);
      expect(runner.started, isEmpty);
    });

    test('closes the plugins when the run fails', () async {
      await d
          .file('analysis_options.yaml', '$_config    missing: error\n')
          .create();
      await expectLater(check(), throwsA(isA<ConfigException>()));
      expect(runner.closed, ['my_rules']);
    });

    test('knows no plugin rule without a runner', () async {
      await d.file('analysis_options.yaml', _config).create();
      await expectLater(
        Check(root: d.sandbox, rules: Recommended.rules, plugins: null)(),
        throwsA(
          isA<ConfigException>().having(
            (e) => e.message,
            'message',
            startsWith('Unknown rule `function`'),
          ),
        ),
      );
    });

    test('writes plugin violations to a baseline', () async {
      await d.file('analysis_options.yaml', _config).create();
      await d.dir('lib', [d.file('a.dart', 'void foo() {}\n')]).create();
      final baseline = await WriteBaseline(
        root: d.sandbox,
        rules: Recommended.rules,
        plugins: runner,
      )('baseline.json');
      expect(baseline.ids, contains('function:lib/a.dart:foo'));
    });
  });
}
