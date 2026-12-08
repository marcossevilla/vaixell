import 'package:test/test.dart';
import 'package:vaixell/src/config/config_loader.dart';
import 'package:vaixell/vaixell.dart';

import '../../helpers/memory_source_tree.dart';
import '../../helpers/severities.dart';

/// The recommended severities, as a getter so each case gets its own map.
Map<String, Severity> get _recommended =>
    severitiesOf(Config.recommended(RuleSet(Recommended.rules)));

/// Returns [_recommended] with [overrides] applied, where `null` turns a rule
/// off.
Map<String, Severity> _recommendedWith(Map<String, Severity?> overrides) => {
  for (final MapEntry(:key, :value) in {..._recommended, ...overrides}.entries)
    key: ?value,
};

ConfigResolver _resolver(Map<String, String> files) => ConfigResolver(
  ConfigLoader(MemorySourceTree(files), RuleSet(Recommended.rules)),
);

/// The config in [yaml], or the recommended one without a `vaixell:` key,
/// as [ConfigResolver] picks it for the root.
Future<Config> _load(String? yaml) async {
  final rules = RuleSet(Recommended.rules);
  final config = await ConfigLoader(
    MemorySourceTree({'analysis_options.yaml': ?yaml}),
    rules,
  ).loadIfPresent();
  return config ?? Config.recommended(rules);
}

final class const _NamedRule(
  final List<String> names, {
  @override final String id = 'named',
}) extends Rule;

final class const _OptInRule() extends Rule {
  @override
  String get id => 'opt-in';

  @override
  bool get recommended => false;
}

final class const _PackageRule(final List<String> names) extends PackageRule {
  @override
  String get id => 'package';

  @override
  List<PackageFinding> check(DartPackage package) => const [];
}

void main() {
  group(ConfigLoader, () {
    group('valid config', () {
      final cases = <String, (String?, Map<String, Severity>)>{
        'no file': (null, _recommended),
        'an empty file': ('', _recommended),
        'a non-map file': ('- a\n', _recommended),
        'no vaixell key': ('linter:\n  rules: {}\n', _recommended),
        'an empty vaixell key': ('vaixell:\n', _recommended),
        'an empty vaixell map': ('vaixell: {}\n', _recommended),
        'include as a string': (
          'vaixell:\n  include: recommended\n',
          _recommended,
        ),
        'include as a list': (
          'vaixell:\n  include: [recommended, recommended]\n',
          _recommended,
        ),
        'an empty include list keeps parse-error': (
          'vaixell:\n  include: []\n',
          {'parse-error': Severity.error},
        ),
        'a rule turned off': (
          'vaixell:\n  rules:\n    top-level-function: off\n',
          _recommendedWith({'top-level-function': null}),
        ),
        'a rule set to warning': (
          'vaixell:\n  rules:\n    top-level-function: warning\n',
          _recommendedWith({'top-level-function': Severity.warning}),
        ),
        'a rule set to info': (
          'vaixell:\n  rules:\n    top-level-function: info\n',
          _recommendedWith({'top-level-function': Severity.info}),
        ),
        'parse-error set to warning': (
          'vaixell:\n  rules:\n    parse-error: warning\n',
          _recommendedWith({'parse-error': Severity.warning}),
        ),
        'parse-error set to info': (
          'vaixell:\n  rules:\n    parse-error: info\n',
          _recommendedWith({'parse-error': Severity.info}),
        ),
        'a rule turned back on after an empty include': (
          'vaixell:\n  include: []\n  rules:\n    top-level-function: error\n',
          {'parse-error': Severity.error, 'top-level-function': Severity.error},
        ),
        'empty rules and exclude': (
          'vaixell:\n  rules:\n  exclude:\n',
          _recommended,
        ),
        'a long-form severity': (
          'vaixell:\n  rules:\n    top-level-function:\n'
              '      severity: warning\n',
          _recommendedWith({'top-level-function': Severity.warning}),
        ),
        'a long form without severity enables at the default': (
          'vaixell:\n  include: []\n  rules:\n    top-level-function: {}\n',
          {'parse-error': Severity.error, 'top-level-function': Severity.error},
        ),
        'a long-form off': (
          'vaixell:\n  rules:\n    top-level-function: {severity: off}\n',
          _recommendedWith({'top-level-function': null}),
        ),
        'a long-form info': (
          'vaixell:\n  rules:\n    top-level-function: {severity: info}\n',
          _recommendedWith({'top-level-function': Severity.info}),
        ),
        'parse-error in the long form': (
          'vaixell:\n  rules:\n    parse-error: {severity: warning}\n',
          _recommendedWith({'parse-error': Severity.warning}),
        ),
        'parse-error set to info in the long form': (
          'vaixell:\n  rules:\n    parse-error: {severity: info}\n',
          _recommendedWith({'parse-error': Severity.info}),
        ),
        'the analyzer include is ignored': (
          'include: package:very_good_analysis/analysis_options.yaml\n'
              'vaixell:\n  rules:\n    top-level-function: off\n',
          _recommendedWith({'top-level-function': null}),
        ),
      };
      for (final MapEntry(key: name, value: (yaml, severities))
          in cases.entries) {
        test(name, () async {
          expect(severitiesOf(await _load(yaml)), equals(severities));
        });
      }

      group('generated', () {
        test('uses the default suffixes without the key', () async {
          final config = await _load('vaixell:\n');
          expect(config.generated, isNull);
          expect(config.isGenerated('lib/a.g.dart'), isTrue);
          expect(config.isGenerated('lib/a.dart'), isFalse);
        });

        test('replaces the default suffixes with its globs', () async {
          final config = await _load(
            'vaixell:\n'
            '  generated:\n'
            '    - "**/*.g.dart"\n'
            '    - lib/src/database/migrations.dart\n',
          );
          expect(config.isGenerated('lib/src/a.g.dart'), isTrue);
          expect(
            config.isGenerated('lib/src/database/migrations.dart'),
            isTrue,
          );
          expect(config.isGenerated('lib/a.freezed.dart'), isFalse);
          expect(config.isGenerated('lib/a.dart'), isFalse);
          expect(config.generated!.clear, throwsUnsupportedError);
        });

        test('counts no file as generated with an empty key', () async {
          for (final yaml in [
            'vaixell:\n  generated:\n',
            'vaixell:\n  generated: []\n',
          ]) {
            final config = await _load(yaml);
            expect(config.generated, isEmpty, reason: yaml);
            expect(config.isGenerated('lib/a.g.dart'), isFalse, reason: yaml);
          }
        });

        test('is relative to the config file', () async {
          final config = (await ConfigLoader(
            MemorySourceTree({
              'pkg/analysis_options.yaml':
                  'vaixell:\n  generated: [lib/gen/**]\n',
            }),
            RuleSet(Recommended.rules),
          ).loadIfPresent(path: 'pkg/analysis_options.yaml'))!;
          expect(config.isGenerated('pkg/lib/gen/a.dart'), isTrue);
          expect(config.isGenerated('lib/gen/a.dart'), isFalse);
          expect(config.isGenerated('pkg2/lib/gen/a.dart'), isFalse);
        });
      });

      group('directories', () {
        test('are lib without the key', () async {
          for (final yaml in ['vaixell:\n', 'vaixell:\n  directories:\n']) {
            final config = await _load(yaml);
            expect(config.directories, equals(['lib']), reason: yaml);
          }
        });

        test('are the ones the key lists', () async {
          final config = await _load(
            'vaixell:\n  directories: [lib, bin, routes, tool/src]\n',
          );
          expect(config.directories, ['lib', 'bin', 'routes', 'tool/src']);
          expect(config.inDirectories('routes/index.dart'), isTrue);
          expect(config.inDirectories('tool/src/a.dart'), isTrue);
          expect(config.inDirectories('tool/a.dart'), isFalse);
          expect(config.inDirectories('test/a_test.dart'), isFalse);
          expect(config.directories.clear, throwsUnsupportedError);
        });

        test('can be empty', () async {
          final config = await _load('vaixell:\n  directories: []\n');
          expect(config.directories, isEmpty);
          expect(config.inDirectories('lib/a.dart'), isFalse);
        });
      });

      group('files and exclude of a rule', () {
        RuleScope scopeOf(Config config, String id) =>
            config.rules.singleWhere((r) => r.rule.id == id).scope;

        test('are every file in the directories without the keys', () async {
          final config = await _load(
            'vaixell:\n  rules:\n    raw-json: warning\n'
            '    static-method: {severity: error}\n',
          );
          for (final ConfiguredRule(:scope) in config.rules) {
            expect(scope.files, isNull);
            expect(scope.exclude, isEmpty);
          }
        });

        test('limit a rule that takes no options', () async {
          final config = await _load(
            'vaixell:\n'
            '  rules:\n'
            '    raw-json:\n'
            '      exclude: [lib/src/http/**, lib/src/auth/token.dart]\n'
            '    top-level-function:\n'
            '      severity: warning\n'
            '      files: [lib/history/**]\n'
            '      exclude: ["lib/main_*.dart"]\n',
          );
          final rawJson = scopeOf(config, 'raw-json');
          expect(rawJson.files, isNull);
          expect(
            rawJson.covers('lib/src/http/client.dart', inDirectories: true),
            isFalse,
          );
          expect(
            rawJson.covers('lib/src/auth/token.dart', inDirectories: true),
            isFalse,
          );
          expect(rawJson.covers('lib/a.dart', inDirectories: true), isTrue);
          expect(rawJson.covers('test/a.dart', inDirectories: false), isFalse);

          final function = scopeOf(config, 'top-level-function');
          expect(severitiesOf(config)['top-level-function'], Severity.warning);
          expect(
            function.covers('lib/history/a.dart', inDirectories: true),
            isTrue,
          );
          expect(function.covers('lib/a.dart', inDirectories: true), isFalse);
          expect(severitiesOf(config)['raw-json'], Severity.error);
        });

        test('keep the default severity without one', () async {
          final config = await _load(
            'vaixell:\n  rules:\n    await-receiver:\n      files: [test/**]\n',
          );
          expect(severitiesOf(config)['await-receiver'], Severity.warning);
          expect(
            scopeOf(
              config,
              'await-receiver',
            ).covers('test/a_test.dart', inDirectories: false),
            isTrue,
          );
        });

        test('are empty with an empty key', () async {
          final config = await _load(
            'vaixell:\n  rules:\n    raw-json:\n'
            '      files:\n      exclude:\n',
          );
          final scope = scopeOf(config, 'raw-json');
          expect(scope.files, isEmpty);
          expect(scope.exclude, isEmpty);
          expect(scope.covers('lib/a.dart', inDirectories: true), isFalse);
        });
      });

      test('reads exclude globs', () async {
        final config = await _load(
          'vaixell:\n  exclude:\n    - lib/legacy/**\n    - "**/*.mapper.dart"\n',
        );
        expect(config.excludes('lib/legacy/a/b.dart'), isTrue);
        expect(config.excludes('lib/src/user.mapper.dart'), isTrue);
        expect(config.excludes('lib/src/a.dart'), isFalse);
      });

      group('analyzer exclude', () {
        test('skips the files it lists, with vaixell exclude', () async {
          final config = await _load(
            'analyzer:\n'
            '  exclude:\n'
            '    - lib/src/generated/*\n'
            '    - "**/*.pb.dart"\n'
            'vaixell:\n'
            '  exclude: [lib/legacy/**]\n',
          );
          expect(config.excludes('lib/src/generated/l10n.dart'), isTrue);
          expect(config.excludes('lib/src/user.pb.dart'), isTrue);
          expect(config.excludes('lib/legacy/a.dart'), isTrue);
          expect(config.excludes('lib/src/a.dart'), isFalse);
        });

        test('applies with an empty vaixell key', () async {
          final config = await _load(
            'analyzer:\n  exclude: [lib/gen/**]\nvaixell:\n',
          );
          expect(config.excludes('lib/gen/a.dart'), isTrue);
        });

        test('is relative to the config file', () async {
          final config = (await ConfigLoader(
            MemorySourceTree({
              'pkg/analysis_options.yaml':
                  'analyzer:\n  exclude: [lib/gen/**]\nvaixell:\n',
            }),
            RuleSet(Recommended.rules),
          ).loadIfPresent(path: 'pkg/analysis_options.yaml'))!;
          expect(config.excludes('pkg/lib/gen/a.dart'), isTrue);
          expect(config.excludes('lib/gen/a.dart'), isFalse);
        });

        final ignored = <String, String>{
          'no analyzer key': 'vaixell:\n',
          'an empty analyzer key': 'analyzer:\nvaixell:\n',
          'a non-map analyzer key': 'analyzer: 1\nvaixell:\n',
          'no exclude key': 'analyzer:\n  errors: {}\nvaixell:\n',
          'a non-list exclude': 'analyzer:\n  exclude: lib/a.dart\nvaixell:\n',
          'a non-string item': 'analyzer:\n  exclude: [1]\nvaixell:\n',
          'an invalid glob': 'analyzer:\n  exclude: ["lib/[a"]\nvaixell:\n',
        };
        for (final MapEntry(key: name, value: yaml) in ignored.entries) {
          test('excludes nothing with $name', () async {
            expect((await _load(yaml)).exclude, isEmpty);
          });
        }
      });

      group('loadIfPresent', () {
        test('returns null without a vaixell key', () async {
          for (final files in [
            <String, String>{},
            {'analysis_options.yaml': ''},
            {'analysis_options.yaml': 'linter: {}\n'},
          ]) {
            expect(
              await ConfigLoader(
                MemorySourceTree(files),
                RuleSet(Recommended.rules),
              ).loadIfPresent(),
              isNull,
              reason: '$files',
            );
          }
        });

        test('counts an empty vaixell key as present', () async {
          final tree = MemorySourceTree({
            'pkg/analysis_options.yaml': 'vaixell:\n',
          });
          final config = await ConfigLoader(
            tree,
            RuleSet(Recommended.rules),
          ).loadIfPresent(path: 'pkg/analysis_options.yaml');
          expect(severitiesOf(config!), equals(_recommended));
          expect(config.root, equals('pkg'));
        });
      });

      test('exclude globs are relative to the config file', () async {
        final tree = MemorySourceTree({
          'pkg/analysis_options.yaml': 'vaixell:\n  exclude: [lib/legacy/**]\n',
        });
        final config = (await ConfigLoader(
          tree,
          RuleSet(Recommended.rules),
        ).loadIfPresent(path: 'pkg/analysis_options.yaml'))!;
        expect(config.root, equals('pkg'));
        expect(config.excludes('pkg/lib/legacy/a.dart'), isTrue);
        expect(config.excludes('pkg/lib/a.dart'), isFalse);
        expect(config.excludes('lib/legacy/a.dart'), isFalse);
        expect(config.excludes('pkg2/lib/legacy/a.dart'), isFalse);
      });

      test('reads only analysis_options.yaml', () async {
        final tree = MemorySourceTree({
          'analysis_options.yaml':
              'include: package:foo/analysis_options.yaml\n',
        });
        await ConfigLoader(tree, RuleSet(Recommended.rules)).loadIfPresent();
        expect(tree.reads, equals(['analysis_options.yaml']));
      });

      test('reads from a custom path', () async {
        final tree = MemorySourceTree({
          'pkg/analysis_options.yaml': 'vaixell:\n  include: []\n',
        });
        final config = (await ConfigLoader(
          tree,
          RuleSet(Recommended.rules),
        ).loadIfPresent(path: 'pkg/analysis_options.yaml'))!;
        expect(severitiesOf(config).keys, equals(['parse-error']));
      });
    });

    group('invalid config', () {
      final cases = <String, (String, String)>{
        'invalid YAML': (
          'vaixell:\n  rules: [\n',
          'analysis_options.yaml:3:1: ',
        ),
        'a non-map vaixell key': (
          'vaixell: 1\n',
          'analysis_options.yaml:1:10: `vaixell` must be a map.',
        ),
        'an unknown key': (
          'vaixell:\n  rule: {}\n',
          'analysis_options.yaml:2:3: Unknown key `rule` under `vaixell`. '
              'Expected one of: include, rules, exclude, generated, '
              'directories.',
        ),
        'an unknown preset': (
          'vaixell:\n  include: strict\n',
          'analysis_options.yaml:2:12: Unknown preset `strict`. '
              'Available presets: recommended.',
        ),
        'an unknown preset in a list': (
          'vaixell:\n  include:\n    - recommended\n    - strict\n',
          'analysis_options.yaml:4:7: Unknown preset `strict`.',
        ),
        'a non-string include': (
          'vaixell:\n  include: {a: b}\n',
          'analysis_options.yaml:2:12: `include` must be a preset name or a '
              'list of preset names.',
        ),
        'non-map rules': (
          'vaixell:\n  rules: [a]\n',
          'analysis_options.yaml:2:10: `rules` must be a map of rule ids to '
              'severities.',
        ),
        'an unknown rule': (
          'vaixell:\n  rules:\n    no-globals: error\n',
          'analysis_options.yaml:3:5: Unknown rule `no-globals`. '
              'Available rules: parse-error, top-level-function, '
              'top-level-variable, extension-declaration, static-method, '
              'throwaway-instance, raw-json, generated-json, await-receiver, '
              'forbidden-import.',
        ),
        'an unknown severity': (
          'vaixell:\n  rules:\n    top-level-function: hint\n',
          'analysis_options.yaml:3:25: Invalid severity `hint` for '
              '`top-level-function`. Expected one of: off, info, warning, '
              'error.',
        ),
        'a boolean severity': (
          'vaixell:\n  rules:\n    top-level-function: false\n',
          'analysis_options.yaml:3:25: Invalid severity `false`',
        ),
        'parse-error turned off': (
          'vaixell:\n  rules:\n    parse-error: off\n',
          "analysis_options.yaml:3:18: `parse-error` can't be turned off.",
        ),
        'options for a rule without options': (
          'vaixell:\n  rules:\n    top-level-function:\n      severity: error\n'
              '      names: [a]\n',
          'analysis_options.yaml:5:7: `top-level-function` takes no options.',
        ),
        'options for parse-error': (
          'vaixell:\n  rules:\n    parse-error: {x: 1}\n',
          'analysis_options.yaml:3:19: `parse-error` takes no options.',
        ),
        'an invalid long-form severity': (
          'vaixell:\n  rules:\n    top-level-function: {severity: hint}\n',
          'analysis_options.yaml:3:36: Invalid severity `hint` for '
              '`top-level-function`.',
        ),
        'parse-error turned off in the long form': (
          'vaixell:\n  rules:\n    parse-error: {severity: off}\n',
          "analysis_options.yaml:3:29: `parse-error` can't be turned off.",
        ),
        'non-list exclude': (
          'vaixell:\n  exclude: lib/a.dart\n',
          'analysis_options.yaml:2:12: `exclude` must be a list of globs.',
        ),
        'a non-string exclude item': (
          'vaixell:\n  exclude: [1]\n',
          'analysis_options.yaml:2:13: `exclude` must be a list of globs.',
        ),
        'non-list generated': (
          'vaixell:\n  generated: "*.g.dart"\n',
          'analysis_options.yaml:2:14: `generated` must be a list of globs.',
        ),
        'a non-string generated item': (
          'vaixell:\n  generated:\n    - 1\n',
          'analysis_options.yaml:3:7: `generated` must be a list of globs.',
        ),
        'an invalid generated glob': (
          'vaixell:\n  generated: ["lib/[a"]\n',
          'analysis_options.yaml:2:15: Invalid glob `lib/[a`: ',
        ),
        'non-list directories': (
          'vaixell:\n  directories: lib\n',
          'analysis_options.yaml:2:16: `directories` must be a list of '
              'directories.',
        ),
        'a non-string directory': (
          'vaixell:\n  directories: [lib, 1]\n',
          'analysis_options.yaml:2:22: `directories` must be a list of '
              'directories.',
        ),
        for (final directory in ['..', '../lib', '.', '/lib', 'lib/', '""'])
          'the directory $directory': (
            'vaixell:\n  directories: [$directory]\n',
            'analysis_options.yaml:2:17: Invalid directory '
                '`${directory == '""' ? '' : directory}`: write it relative '
                'to the package, as in `lib` or `lib/src`.',
          ),
        'non-list files of a rule': (
          'vaixell:\n  rules:\n    raw-json:\n      files: lib/**\n',
          'analysis_options.yaml:4:14: `files` must be a list of globs.',
        ),
        'a non-string exclude of a rule': (
          'vaixell:\n  rules:\n    raw-json:\n      exclude: [1]\n',
          'analysis_options.yaml:4:17: `exclude` must be a list of globs.',
        ),
        'an invalid glob in the files of a rule': (
          'vaixell:\n  rules:\n    raw-json:\n      files: ["lib/[a"]\n',
          'analysis_options.yaml:4:15: Invalid glob `lib/[a`: ',
        ),
        'files for parse-error': (
          'vaixell:\n  rules:\n    parse-error: {files: [lib/**]}\n',
          'analysis_options.yaml:3:19: `parse-error` takes no options.',
        ),
        'an invalid glob': (
          'vaixell:\n  exclude: ["lib/[a"]\n',
          'analysis_options.yaml:2:13: Invalid glob `lib/[a`: ',
        ),
      };
      for (final MapEntry(key: name, value: (yaml, message)) in cases.entries) {
        test(name, () async {
          await expectLater(
            _load(yaml),
            throwsA(
              isA<ConfigException>().having(
                (e) => e.toString(),
                'toString()',
                startsWith(message),
              ),
            ),
          );
        });
      }
    });

    group('injected rules', () {
      Future<Config> load(String yaml, List<RuleEntry> rules) async =>
          (await ConfigLoader(
            MemorySourceTree({'analysis_options.yaml': yaml}),
            RuleSet(rules),
          ).loadIfPresent())!;

      test('an entry that is not recommended is off by default', () async {
        final config = await load('vaixell: {}\n', [
          ...Recommended.rules,
          const _OptInRule(),
        ]);
        expect(severitiesOf(config), isNot(contains('opt-in')));
        expect(severitiesOf(config), contains('top-level-function'));
      });

      test('an entry that is not recommended can be enabled by id', () async {
        final config = await load('vaixell:\n  rules:\n    opt-in: error\n', [
          ...Recommended.rules,
          const _OptInRule(),
        ]);
        expect(severitiesOf(config)['opt-in'], Severity.error);
        expect(config.rules.last.rule, isA<_OptInRule>());
      });

      test('a removed entry is an unknown rule', () async {
        await expectLater(
          load('vaixell:\n  rules:\n    raw-json: error\n', [
            for (final rule in Recommended.rules)
              if (rule.id != 'raw-json') rule,
          ]),
          throwsA(
            isA<ConfigException>().having(
              (e) => e.message,
              'message',
              startsWith('Unknown rule `raw-json`.'),
            ),
          ),
        );
      });

      test('a factory never gets files and exclude', () async {
        late Map<String, OptionValue> given;
        final factory = RuleFactory('named', (options) {
          options.allowOnly({'names'});
          given = options.asMap();
          return const _NamedRule([]);
        });
        final config = await load(
          'vaixell:\n'
          '  rules:\n'
          '    named:\n'
          '      severity: info\n'
          '      files: [test/**]\n'
          '      exclude: [test/helpers/**]\n'
          '      names: [a]\n',
          [factory],
        );
        expect(given.keys, ['names']);
        final ConfiguredRule(:scope, :severity) = config.rules.single;
        expect(severity, Severity.info);
        expect(scope.covers('test/a.dart', inDirectories: false), isTrue);
        expect(
          scope.covers('test/helpers/a.dart', inDirectories: false),
          isFalse,
        );
      });

      test('a package rule is limited with files and exclude', () async {
        final config = await load(
          'vaixell:\n  rules:\n    package:\n      exclude: [pubspec.yaml]\n',
          [const _PackageRule([])],
        );
        final scope = config.packageRules.single.scope;
        expect(scope.covers('pubspec.yaml', inDirectories: true), isFalse);
        expect(scope.covers('README.md', inDirectories: true), isTrue);
      });

      test('a factory builds its rule from the long form, once', () async {
        final given = <Map<String, OptionValue>>[];
        final factory = RuleFactory('named', (options) {
          given.add(options.asMap());
          return _NamedRule([
            for (final name in options['names'].asList()) name.asString(),
          ]);
        });
        final config = await load(
          'vaixell:\n  rules:\n    named:\n      severity: warning\n'
          '      names: [A, B]\n',
          [...Recommended.rules, factory],
        );
        expect(given.single.keys, ['names']);
        final ConfiguredRule(:rule, :severity) = config.rules.last;
        expect((rule as _NamedRule).names, ['A', 'B']);
        expect(severity, Severity.warning);
      });

      test('a package rule is enabled by id', () async {
        final config = await load(
          'vaixell:\n  rules:\n    package: warning\n',
          [const _PackageRule([])],
        );
        final ConfiguredPackageRule(:rule, :severity) =
            config.packageRules.single;
        expect(rule, isA<_PackageRule>());
        expect(severity, equals(Severity.warning));
      });

      test(
        'a package rule factory builds its rule from the long form',
        () async {
          final factory = PackageRuleFactory(
            'package',
            (options) => _PackageRule([
              for (final name in options['names'].asList()) name.asString(),
            ]),
          );
          final config = await load(
            'vaixell:\n  rules:\n    package:\n      names: [A]\n',
            [factory],
          );
          final rule = config.packageRules.single.rule as _PackageRule;
          expect(rule.names, equals(['A']));
        },
      );

      test(
        'a package rule factory takes a severity in the long form',
        () async {
          final factory = PackageRuleFactory(
            'package',
            (options) => _PackageRule([
              for (final name in options['names'].asList()) name.asString(),
            ]),
          );
          final config = await load(
            'vaixell:\n  rules:\n    package:\n      severity: info\n'
            '      names: [A]\n',
            [factory],
          );
          final ConfiguredPackageRule(:rule, :severity) =
              config.packageRules.single;
          expect((rule as _PackageRule).names, equals(['A']));
          expect(severity, equals(Severity.info));
        },
      );

      test('a package rule is turned off by id', () async {
        final config = await load('vaixell:\n  rules:\n    package: off\n', [
          const _PackageRule([]),
        ]);
        expect(config.packageRules, isEmpty);
      });

      test('a package rule without a factory takes no options', () async {
        await expectLater(
          load('vaixell:\n  rules:\n    package:\n      names: [A]\n', [
            const _PackageRule([]),
          ]),
          throwsA(
            isA<ConfigException>().having(
              (e) => e.message,
              'message',
              '`package` takes no options.',
            ),
          ),
        );
      });

      test('a factory enabled without options gets none', () async {
        final given = <OptionValue>[];
        final factory = RuleFactory('named', (options) {
          given.add(options);
          return const _NamedRule([]);
        }, recommended: false);
        for (final yaml in [
          'vaixell:\n  rules:\n    named: error\n',
          'vaixell:\n  rules:\n    named: {severity: error}\n',
        ]) {
          await load(yaml, [factory]);
        }
        expect(given.map((o) => o.asMap()), [isEmpty, isEmpty]);
      });

      test('a recommended factory is built without options', () async {
        var calls = 0;
        final factory = RuleFactory('named', (options) {
          calls++;
          expect(options.asMap(), isEmpty);
          return const _NamedRule([]);
        });
        final config = await load('vaixell: {}\n', [factory]);
        expect(config.rules.single.rule, isA<_NamedRule>());
        expect(calls, 1);
      });

      test('a factory that is off is not built', () async {
        final factory = RuleFactory(
          'named',
          (_) => fail('built'),
          recommended: false,
        );
        expect((await load('vaixell: {}\n', [factory])).rules, isEmpty);
      });

      test('reports option errors at their position', () async {
        final factory = RuleFactory('named', (options) {
          options.allowOnly({'names'});
          return const _NamedRule([]);
        });
        await expectLater(
          load('vaixell:\n  rules:\n    named:\n      nmes: [A]\n', [factory]),
          throwsA(
            isA<ConfigException>().having(
              (e) => '$e',
              'toString()',
              'analysis_options.yaml:4:7: Unknown key `nmes` under `named`. '
                  'Expected one of: names.',
            ),
          ),
        );
      });

      test('reports missing options at the rule', () async {
        final factory = RuleFactory(
          'named',
          (options) => _NamedRule([options['names'].asString()]),
          recommended: false,
        );
        for (final (yaml, position) in [
          ('vaixell:\n  rules:\n    named: error\n', '3:5'),
          ('vaixell:\n  rules:\n    named: {severity: error}\n', '3:12'),
        ]) {
          await expectLater(
            load(yaml, [factory]),
            throwsA(
              isA<ConfigException>().having(
                (e) => '$e',
                'toString()',
                'analysis_options.yaml:$position: `named` needs `names`.',
              ),
            ),
          );
        }
      });

      test('reports missing options of the preset at the section', () async {
        final factory = RuleFactory(
          'named',
          (options) => _NamedRule([options['names'].asString()]),
        );
        await expectLater(
          load('vaixell:\n  include: recommended\n', [factory]),
          throwsA(
            isA<ConfigException>().having(
              (e) => '$e',
              'toString()',
              'analysis_options.yaml:2:3: `named` needs `names`.',
            ),
          ),
        );
      });

      test('throws a StateError when a factory builds another rule', () async {
        final factory = RuleFactory(
          'named',
          (_) => const _NamedRule([], id: 'other'),
        );
        await expectLater(
          load('vaixell: {}\n', [factory]),
          throwsA(isA<StateError>()),
        );
      });

      test('the rules follow the order of the entries', () async {
        final reversed = Recommended.rules.reversed.toList();
        final config = await load('vaixell: {}\n', reversed);
        expect(
          config.rules.map((r) => r.rule.id),
          reversed.where((r) => r.recommended).map((r) => r.id),
        );
      });
    });
  });

  group(ConfigResolver, () {
    test('builds factory rules once per config file', () async {
      var calls = 0;
      final factory = RuleFactory('named', (_) {
        calls++;
        return const _NamedRule([]);
      });
      final configs = await ConfigResolver(
        ConfigLoader(
          MemorySourceTree({'analysis_options.yaml': 'vaixell: {}\n'}),
          RuleSet([factory]),
        ),
      ).forPackages(['', 'packages/a', 'packages/b']);
      expect(configs, hasLength(3));
      expect(calls, 1);
    });

    const off = 'vaixell:\n  rules:\n    top-level-function: off\n';
    const warning = 'vaixell:\n  rules:\n    top-level-function: warning\n';

    Future<Severity?> severityFor(
      Map<String, String> files,
      String package,
    ) async => severitiesOf(
      (await _resolver(files).forPackages([package])).values.single,
    )['top-level-function'];

    test('uses recommended without any config', () async {
      expect(await severityFor({}, 'packages/a'), equals(Severity.error));
    });

    test('uses the root config for members without one', () async {
      expect(
        await severityFor({'analysis_options.yaml': warning}, 'packages/a'),
        equals(Severity.warning),
      );
    });

    test("a member's config wins for that member only", () async {
      final files = {
        'analysis_options.yaml': warning,
        'packages/a/analysis_options.yaml': off,
      };
      expect(await severityFor(files, 'packages/a'), isNull);
      expect(await severityFor(files, 'packages/b'), equals(Severity.warning));
      expect(await severityFor(files, ''), equals(Severity.warning));
    });

    test('skips files without a vaixell key and never merges', () async {
      final files = {
        'analysis_options.yaml': 'vaixell:\n  exclude: [lib/gen/**]\n',
        'packages/analysis_options.yaml': warning,
        'packages/a/analysis_options.yaml': 'linter: {}\n',
      };
      final config = (await _resolver(files)
          .forPackages(['packages/a']))['packages/a']!;
      expect(config.root, equals('packages'));
      expect(config.exclude, isEmpty);
      expect(
        severitiesOf(config)['top-level-function'],
        equals(Severity.warning),
      );
    });

    group("a package's analyzer exclude", () {
      const generated = 'analyzer:\n  exclude: [lib/l10n/gen/*]\n';

      Future<Config> configFor(
        Map<String, String> files,
        String package,
      ) async => (await _resolver(files).forPackages([package]))[package]!;

      test('applies without a vaixell key, under the root config', () async {
        final files = {
          'analysis_options.yaml': warning,
          'packages/a/analysis_options.yaml': generated,
        };
        final config = await configFor(files, 'packages/a');
        expect(
          severitiesOf(config)['top-level-function'],
          equals(Severity.warning),
        );
        expect(
          config.excludes('packages/a/lib/l10n/gen/app_localizations.dart'),
          isTrue,
        );
        expect(config.excludes('packages/a/lib/l10n/l10n.dart'), isFalse);
        expect(
          config.excludes('packages/b/lib/l10n/gen/app_localizations.dart'),
          isFalse,
        );
      });

      test('adds to the excludes of the config that applies', () async {
        final files = {
          'analysis_options.yaml':
              'analyzer:\n  exclude: ["**/*.pb.dart"]\n'
              'vaixell:\n  exclude: ["**/legacy/**"]\n',
          'packages/a/analysis_options.yaml': generated,
        };
        final config = await configFor(files, 'packages/a');
        expect(config.excludes('packages/a/lib/l10n/gen/a.dart'), isTrue);
        expect(config.excludes('packages/a/lib/legacy/a.dart'), isTrue);
        expect(config.excludes('packages/a/lib/a.pb.dart'), isTrue);
      });

      test('applies to that package only', () async {
        final files = {
          'analysis_options.yaml': warning,
          'packages/a/analysis_options.yaml': generated,
        };
        final configs = await _resolver(files)
            .forPackages(['packages/a', 'packages/b', '']);
        expect(configs['packages/b']!.packageExclude, isEmpty);
        expect(configs['']!.packageExclude, isEmpty);
        expect(configs['']!.excludes('lib/l10n/gen/a.dart'), isFalse);
      });

      test('applies with the recommended config', () async {
        final files = {'packages/a/analysis_options.yaml': generated};
        final config = await configFor(files, 'packages/a');
        expect(severitiesOf(config), equals(_recommended));
        expect(config.excludes('packages/a/lib/l10n/gen/a.dart'), isTrue);
      });

      test('applies to the root package without a vaixell key', () async {
        final config = await configFor({
          'analysis_options.yaml': generated,
        }, '');
        expect(config.excludes('lib/l10n/gen/a.dart'), isTrue);
        expect(config.excludes('lib/l10n/a.dart'), isFalse);
      });

      test('skips the globs of files between it and the config', () async {
        final files = {
          'analysis_options.yaml': warning,
          'packages/analysis_options.yaml':
              'analyzer:\n  exclude: ["**/models/**"]\n',
          'packages/a/analysis_options.yaml': generated,
        };
        final config = await configFor(files, 'packages/a');
        expect(config.excludes('packages/a/lib/models/a.dart'), isFalse);
        expect(config.excludes('packages/a/lib/l10n/gen/a.dart'), isTrue);
      });

      test('is not added twice with a vaixell key', () async {
        final files = {
          'analysis_options.yaml': warning,
          'packages/a/analysis_options.yaml': '${generated}vaixell:\n',
        };
        final config = await configFor(files, 'packages/a');
        expect(config.packageExclude, isEmpty);
        expect(config.excludes('packages/a/lib/l10n/gen/a.dart'), isTrue);
      });

      test('reads each file once', () async {
        final tree = MemorySourceTree({
          'analysis_options.yaml': warning,
          'packages/a/analysis_options.yaml': generated,
        });
        await ConfigResolver(
          ConfigLoader(tree, RuleSet(Recommended.rules)),
        ).forPackages(['packages/a', 'packages/a/example', 'packages/b', '']);
        expect(
          tree.reads,
          unorderedEquals([
            'analysis_options.yaml',
            'packages/a/analysis_options.yaml',
          ]),
        );
      });
    });

    test('reads each file once', () async {
      final tree = MemorySourceTree({'analysis_options.yaml': warning});
      final resolver = ConfigResolver(
        ConfigLoader(tree, RuleSet(Recommended.rules)),
      );
      final configs = await resolver.forPackages([
        'packages/a',
        'packages/b',
        '',
      ]);
      expect(configs, hasLength(3));
      expect(tree.reads, equals(['analysis_options.yaml']));
    });

    test('reads the files again on the next call', () async {
      final tree = MemorySourceTree({'analysis_options.yaml': warning});
      final resolver = ConfigResolver(
        ConfigLoader(tree, RuleSet(Recommended.rules)),
      );
      await resolver.forPackages(['packages/a']);
      tree.files['analysis_options.yaml'] = off;
      final config = (await resolver.forPackages([
        'packages/a',
      ]))['packages/a']!;
      expect(severitiesOf(config), isNot(contains('top-level-function')));
      expect(tree.reads, hasLength(2));
    });

    test("reports errors from a member's file", () async {
      final resolver = _resolver({
        'packages/a/analysis_options.yaml': 'vaixell:\n  nope: 1\n',
      });
      await expectLater(
        resolver.forPackages(['packages/a']),
        throwsA(
          isA<ConfigException>().having(
            (e) => e.toString(),
            'toString()',
            startsWith('packages/a/analysis_options.yaml:2:3: Unknown key'),
          ),
        ),
      );
    });
  });
}
