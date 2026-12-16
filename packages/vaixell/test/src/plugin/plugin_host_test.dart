import 'package:test/test.dart';
import 'package:vaixell/plugin.dart';
import 'package:vaixell/src/engine/package.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/plugin/plugin_host.dart';
import 'package:vaixell/vaixell.dart';
import 'package:yaml/yaml.dart';

import '../../helpers/fake_plugins.dart';

const _path = 'analysis_options.yaml';

PluginSource _source(String name) =>
    PluginSource(name: name, path: name, line: 3, column: 5);

/// A plugin that describes [rules] and answers a check with [check].
Answer _answering(
  List<Object?> rules, {
  Map<String, Object?> check = const {},
}) =>
    (request) async => {
      'protocol': 1,
      ...switch (request['method']) {
        'describe' => {'rules': rules},
        _ => check,
      },
    };

const _describedA = [
  {'id': 'a-rule', 'defaultSeverity': 'warning'},
];

/// The package at [path] whose config enables [rules].
Package _package(String path, List<PackageRule> rules) => Package(
  path: path,
  name: path.split('/').last,
  config: Config(
    rules: const [],
    packageRules: [
      for (final rule in rules) ConfiguredPackageRule(rule, Severity.error),
    ],
  ),
);

/// The rule `a-rule` of the plugin `a`, with the options in [yaml].
PluginPackageRule _rule({String yaml = '{}'}) => PluginPackageRule(
  'a-rule',
  'a',
  YamlOptionValue.of(
    loadYamlNode(yaml, sourceUrl: Uri.file(_path)),
    name: 'a-rule',
    path: _path,
  ),
);

void main() {
  group(PluginHost, () {
    Future<PluginHost> start(
      Map<String, Answer> plugins, {
      Set<String> taken = const {},
      FakePluginRunner? runner,
    }) => PluginHost.start(
      [for (final name in plugins.keys) _source(name)],
      root: '/repo',
      runner: runner ?? FakePluginRunner(plugins),
      taken: taken,
    );

    group('start', () {
      test('turns the rules each plugin describes into entries', () async {
        final host = await start({
          'a': _answering(_describedA),
          'b': _answering([
            {'id': 'b-rule', 'defaultSeverity': 'info'},
          ]),
        });
        expect(
          [
            for (final rule in host.rules)
              (rule.id, rule.defaultSeverity, rule.recommended),
          ],
          [
            ('a-rule', Severity.warning, false),
            ('b-rule', Severity.info, false),
          ],
        );
        final built = host.rules.first.build(
          YamlOptionValue.empty(name: 'a-rule', path: _path),
        );
        expect(built, isA<PluginPackageRule>());
        expect(
          (built as PluginPackageRule).check(DartPackage(path: 'x')),
          isEmpty,
        );
      });

      test('rejects an id of vaixell or of another plugin', () async {
        await expectLater(
          start({'a': _answering(_describedA)}, taken: {'a-rule'}),
          throwsA(
            isA<ConfigException>().having(
              (e) => '$e',
              'toString()',
              '$_path:3:5: The rule `a-rule` of the plugin `a` has the id of '
                  'a rule of vaixell.',
            ),
          ),
        );
        final runner = FakePluginRunner({
          'a': _answering(_describedA),
          'b': _answering(_describedA),
        });
        await expectLater(
          start(runner.answers, runner: runner),
          throwsA(
            isA<ConfigException>().having(
              (e) => e.message,
              'message',
              'The rule `a-rule` of the plugin `b` has the id of a rule of '
                  '`a`.',
            ),
          ),
        );
        expect(runner.closed, ['a', 'b']);
      });

      final invalid = {
        'another protocol': (
          (Map<String, Object?> _) async => {'protocol': 2},
          'It speaks protocol 2 and vaixell speaks 1. Update the one that is '
              'older.',
        ),
        'an error': (
          (Map<String, Object?> _) async => {'protocol': 1, 'error': 'Bad.'},
          'Bad.',
        ),
        'rules that are not a list of objects': (
          _answering([1]),
          '`rules` must be a list of objects.',
        ),
        'a rule without a severity': (
          _answering([
            {'id': 'a-rule'},
          ]),
          'A rule needs an `id` and a `defaultSeverity` of `error`, '
              '`warning` or `info`: {id: a-rule}.',
        ),
      };
      for (final MapEntry(key: name, value: (answer, message))
          in invalid.entries) {
        test('fails on $name', () async {
          await expectLater(
            start({'a': answer}),
            throwsA(
              isA<PluginException>()
                  .having((e) => e.plugin, 'plugin', 'a')
                  .having((e) => e.message, 'message', message),
            ),
          );
        });
      }

      test('describes no rules when the answer has none', () async {
        final host = await start({
          'a': (_) async => {'protocol': 1},
        });
        expect(host.rules, isEmpty);
      });
    });

    group('check', () {
      Future<void> check(
        Map<String, Object?> answer,
        List<Package> packages, {
        FakePluginRunner? runner,
      }) async {
        final host = await start({
          'a': _answering(_describedA, check: answer),
        }, runner: runner);
        try {
          await host.check(packages);
        } finally {
          await host.close();
        }
      }

      test('asks only about the packages that enable its rules', () async {
        final runner = FakePluginRunner({
          'a': _answering(_describedA, check: {'findings': <Object?>[]}),
        });
        final rule = _rule(yaml: 'severity: info\nlimit: 3\n');
        await check(const {}, [
          _package('packages/a', [rule]),
          _package('packages/b', const []),
        ], runner: runner);
        expect(runner.requests.last, {
          'protocol': 1,
          'method': 'check',
          'root': '/repo',
          'packages': [
            {
              'path': 'packages/a',
              'name': 'a',
              'rules': {
                'a-rule': {'severity': 'info', 'limit': 3},
              },
            },
          ],
        });
        expect(runner.closed, ['a']);
      });

      test('sends no request when no package enables its rules', () async {
        final runner = FakePluginRunner({'a': _answering(_describedA)});
        await check(const {}, [
          _package('packages/a', [
            PluginPackageRule('b-rule', 'b', JsonOptionValue(null, name: 'b')),
          ]),
        ], runner: runner);
        expect(runner.requests, hasLength(1));
      });

      test('keeps each finding in the rule of its package', () async {
        final outer = _rule();
        final inner = _rule();
        await check(
          {
            'findings': [
              {
                'rule': 'a-rule',
                'path': 'lib/a.dart',
                'line': 2,
                'column': 3,
                'message': 'Root.',
                'symbol': 'A',
              },
              {
                'rule': 'a-rule',
                'path': 'packages/b/lib/b.dart',
                'line': 1,
                'column': 1,
                'message': 'Nested.',
              },
            ],
          },
          [
            _package('', [outer]),
            _package('packages/b', [inner]),
          ],
        );
        expect(outer.check(DartPackage(path: '')), [
          const PackageFinding(
            path: 'lib/a.dart',
            line: 2,
            column: 3,
            message: 'Root.',
            symbol: 'A',
          ),
        ]);
        expect(inner.check(DartPackage(path: 'packages/b')), [
          const PackageFinding.file(
            'packages/b/lib/b.dart',
            message: 'Nested.',
          ),
        ]);
      });

      test('reports an option error at its position in config', () async {
        Future<void> rejected(List<Object?> key, String at) => expectLater(
          check(
            {
              'optionErrors': [
                {
                  'package': 'packages/a',
                  'rule': 'a-rule',
                  'key': key,
                  'message': 'Bad.',
                },
              ],
            },
            [
              _package('packages/a', [_rule(yaml: 'names:\n  - x\n  - y\n')]),
            ],
          ),
          throwsA(isA<ConfigException>().having((e) => '$e', 'toString()', at)),
        );
        await rejected(['names', 1], '$_path:3:5: Bad.');
        await rejected(['names', 5], '$_path:2:3: Bad.');
        await rejected(['other', 'deeper'], '$_path:1:1: Bad.');
        await rejected([true], '$_path:1:1: Bad.');
      });

      final invalid = {
        'an option error it cannot place': (
          {
            'optionErrors': [
              {'package': 'packages/x', 'rule': 'a-rule'},
            ],
          },
          startsWith('It sent the option error'),
        ),
        'a finding without a line': (
          {
            'findings': [
              {'rule': 'a-rule', 'path': 'packages/a/a.dart', 'message': 'x'},
            ],
          },
          startsWith('It sent the finding'),
        ),
        'a finding with a symbol that is not a string': (
          {
            'findings': [
              {
                'rule': 'a-rule',
                'path': 'packages/a/a.dart',
                'line': 1,
                'column': 1,
                'message': 'x',
                'symbol': 1,
              },
            ],
          },
          startsWith('It sent the finding'),
        ),
        'a path that is not normalized': (
          {
            'findings': [
              {
                'rule': 'a-rule',
                'path': 'packages/a/./a.dart',
                'line': 1,
                'column': 1,
                'message': 'x',
              },
            ],
          },
          'It reported `packages/a/./a.dart`, which is not normalized.',
        ),
        'a path outside the packages': (
          {
            'findings': [
              {
                'rule': 'a-rule',
                'path': 'packages/b/b.dart',
                'line': 1,
                'column': 1,
                'message': 'x',
              },
            ],
          },
          'It reported `a-rule` at `packages/b/b.dart`, which is not in a '
              'package that enables it.',
        ),
        'a rule the package does not enable': (
          {
            'findings': [
              {
                'rule': 'b-rule',
                'path': 'packages/a/a.dart',
                'line': 1,
                'column': 1,
                'message': 'x',
              },
            ],
          },
          startsWith('It reported `b-rule`'),
        ),
      };
      for (final MapEntry(key: name, value: (answer, message))
          in invalid.entries) {
        test('fails on $name', () async {
          await expectLater(
            check(answer, [
              _package('packages/a', [_rule()]),
            ]),
            throwsA(
              isA<PluginException>().having(
                (e) => e.message,
                'message',
                message,
              ),
            ),
          );
        });
      }
    });

    test('sends no options for options it cannot read', () async {
      final runner = FakePluginRunner({
        'a': _answering(_describedA, check: {'findings': <Object?>[]}),
      });
      final host = await start(runner.answers, runner: runner);
      await host.check([
        _package('packages/a', [
          PluginPackageRule('a-rule', 'a', JsonOptionValue(null, name: 'a')),
        ]),
      ]);
      final [package] = runner.requests.last['packages']! as List<Object?>;
      expect(package, containsPair('rules', {'a-rule': null}));
    });
  });
}
