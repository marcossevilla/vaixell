import 'package:glob/glob.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:vaixell/vaixell.dart';

import '../../helpers/severities.dart';

final class const _OptInRule() extends Rule {
  @override
  String get id => 'opt-in';

  @override
  Severity get defaultSeverity => Severity.warning;

  @override
  bool get recommended => false;
}

final class const _NamedRule({@override final String id = 'named'})
    extends Rule;

final class const _ParseErrorRule() extends Rule {
  @override
  String get id => 'parse-error';
}

/// Reports nothing in any package.
final class const _PackageRule({
  @override final String id = 'package',
  @override final bool recommended = true,
}) extends PackageRule {
  @override
  Severity get defaultSeverity => Severity.info;

  @override
  List<PackageFinding> check(DartPackage package) => const [];
}

class _MockOptionValue extends Mock implements OptionValue;

void main() {
  group(Config, () {
    group('configure', () {
      final options = _MockOptionValue();
      final rules = RuleSet([...Recommended.rules, const _OptInRule()]);

      test('enables the recommended rules by default', () {
        final config = Config.configure(rules, options: (_) => options);
        expect(
          config.rules.map((r) => r.rule.id),
          Recommended.rules.where((r) => r.recommended).map((r) => r.id),
        );
        expect(config.parseErrorSeverity, Severity.error);
      });

      test('builds unmodifiable rules and excludes', () {
        final config = Config.configure(rules, options: (_) => options);
        expect(config.rules.clear, throwsUnsupportedError);
        expect(config.exclude.clear, throwsUnsupportedError);
      });

      test('applies the given severities, where null is off', () {
        final config = Config.configure(
          rules,
          options: (_) => options,
          severities: {
            'parse-error': Severity.warning,
            'top-level-function': null,
            'raw-json': Severity.warning,
            'opt-in': Severity.error,
          },
        );
        final severities = severitiesOf(config);
        expect(severities['parse-error'], Severity.warning);
        expect(severities, isNot(contains('top-level-function')));
        expect(severities['raw-json'], Severity.warning);
        expect(severities['opt-in'], Severity.error);
      });

      test('only enables the set rules when not recommended', () {
        final config = Config.configure(
          rules,
          options: (_) => options,
          severities: const {'raw-json': Severity.error},
          recommended: false,
        );
        expect(config.rules.map((r) => r.rule.id), ['raw-json']);
      });

      test('builds each enabled rule once with the options for its id', () {
        final built = <String>[];
        final factory = RuleFactory('named', (given) {
          expect(given, same(options));
          return const _NamedRule();
        });
        Config.configure(
          RuleSet([factory, const _OptInRule()]),
          options: (id) {
            built.add(id);
            return options;
          },
        );
        expect(built, ['named']);
      });

      test('builds package rules apart from rules', () {
        const packageRule = _PackageRule();
        final config = Config.configure(
          RuleSet([const _NamedRule(), packageRule]),
          options: (_) => options,
        );
        expect(config.rules.map((r) => r.rule.id), equals(['named']));
        final ConfiguredPackageRule(:rule, :severity) =
            config.packageRules.single;
        expect(rule, same(packageRule));
        expect(severity, equals(Severity.info));
      });

      test('builds unmodifiable package rules', () {
        final config = Config.configure(
          RuleSet([const _PackageRule()]),
          options: (_) => options,
        );
        expect(config.packageRules.clear, throwsUnsupportedError);
      });

      Map<String, Severity> packageSeverities(Config config) => {
        for (final ConfiguredPackageRule(:rule, :severity)
            in config.packageRules)
          rule.id: severity,
      };

      test('enables the recommended package rules by default', () {
        final config = Config.configure(
          RuleSet([
            const _PackageRule(id: 'a'),
            const _PackageRule(id: 'b', recommended: false),
          ]),
          options: (_) => options,
        );
        expect(packageSeverities(config), equals({'a': Severity.info}));
      });

      test('applies the given severities to package rules, where null is '
          'off', () {
        final config = Config.configure(
          RuleSet([
            const _PackageRule(id: 'a'),
            const _PackageRule(id: 'b', recommended: false),
          ]),
          options: (_) => options,
          severities: const {'a': null, 'b': Severity.warning},
        );
        expect(packageSeverities(config), equals({'b': Severity.warning}));
      });

      test('builds each package rule factory once with its options', () {
        final built = <String>[];
        const packageRule = _PackageRule(id: 'named');
        final factory = PackageRuleFactory('named', (given) {
          expect(given, same(options));
          return packageRule;
        });
        final config = Config.configure(
          RuleSet([factory, const _PackageRule(recommended: false)]),
          options: (id) {
            built.add(id);
            return options;
          },
        );
        expect(built, equals(['named']));
        expect(config.packageRules.single.rule, same(packageRule));
      });

      test('keeps the given exclude and root', () {
        final exclude = [Glob('lib/legacy/**')];
        final config = Config.configure(
          rules,
          options: (_) => options,
          exclude: exclude,
          root: 'pkg',
        );
        expect(config.exclude, equals(exclude));
        expect(config.root, 'pkg');
      });
    });

    group('forPackage', () {
      test('also excludes the globs of the package', () {
        final config = Config(
          rules: const [],
          exclude: [Glob('lib/legacy/**')],
        ).forPackage('packages/a', [Glob('lib/gen/*')]);
        expect(config.root, isEmpty);
        expect(config.packageRoot, 'packages/a');
        expect(config.excludes('packages/a/lib/gen/a.dart'), isTrue);
        expect(config.excludes('lib/legacy/a.dart'), isTrue);
        expect(config.excludes('packages/b/lib/gen/a.dart'), isFalse);
        expect(config.excludes('lib/gen/a.dart'), isFalse);
        expect(config.excludes('packages/a/lib/a.dart'), isFalse);
      });

      test('keeps the rules, severities and excludes', () {
        final exclude = [Glob('lib/legacy/**')];
        final config = Config(
          rules: const [],
          parseErrorSeverity: Severity.warning,
          exclude: exclude,
          root: 'packages',
        );
        final forPackage = config.forPackage('packages/a', [Glob('lib/gen/*')]);
        expect(forPackage.rules, same(config.rules));
        expect(forPackage.packageRules, same(config.packageRules));
        expect(forPackage.parseErrorSeverity, Severity.warning);
        expect(forPackage.exclude, equals(exclude));
        expect(forPackage.root, 'packages');
        expect(
          () => forPackage.packageExclude.add(Glob('a')),
          throwsUnsupportedError,
        );
      });

      test('matches the globs of the root package against whole paths', () {
        final config = const Config(rules: [])
            .forPackage('', [Glob('lib/gen/*')]);
        expect(config.excludes('lib/gen/a.dart'), isTrue);
        expect(config.excludes('packages/a/lib/gen/a.dart'), isFalse);
      });
    });

    group('directories', () {
      test('are lib by default', () {
        const config = Config(rules: []);
        expect(config.directories, ['lib']);
        expect(config.inDirectories('lib/a.dart'), isTrue);
        expect(config.inDirectories('lib/src/a.dart'), isTrue);
        expect(config.inDirectories('library/a.dart'), isFalse);
        expect(config.inDirectories('test/a.dart'), isFalse);
        expect(config.inDirectories('lib'), isFalse);
      });

      test('forPackage keeps them', () {
        const config = Config(rules: [], directories: ['lib', 'bin']);
        expect(config.forPackage('pkg', [Glob('a')]).directories, [
          'lib',
          'bin',
        ]);
      });

      test('configure keeps them, unmodifiable', () {
        final config = Config.configure(
          RuleSet(const []),
          options: (_) => _MockOptionValue(),
          directories: ['lib', 'routes'],
        );
        expect(config.directories, ['lib', 'routes']);
        expect(config.directories.clear, throwsUnsupportedError);
      });
    });

    group('configure with scopes', () {
      test('gives each rule its scope, and the rest every file', () {
        final scope = RuleScope(files: [Glob('test/**')]);
        final config = Config.configure(
          RuleSet([
            const _NamedRule(),
            const _OptInRule(),
            const _PackageRule(),
            RuleFactory('made', (_) => const _NamedRule(id: 'made')),
            PackageRuleFactory(
              'made-package',
              (_) => const _PackageRule(id: 'made-package'),
            ),
          ]),
          options: (_) => _MockOptionValue(),
          severities: const {'opt-in': Severity.error},
          scopes: {
            'named': scope,
            'package': scope,
            'made': scope,
            'made-package': scope,
          },
        );
        expect(
          {for (final r in config.rules) r.rule.id: r.scope.files},
          {'named': scope.files, 'opt-in': null, 'made': scope.files},
        );
        expect(
          {for (final r in config.packageRules) r.rule.id: r.scope},
          {'package': scope, 'made-package': scope},
        );
      });
    });

    group(RuleScope, () {
      test('covers the files in the directories without globs', () {
        const scope = RuleScope();
        expect(scope.covers('lib/a.dart', inDirectories: true), isTrue);
        expect(scope.covers('test/a.dart', inDirectories: false), isFalse);
      });

      test('covers the files its globs match, wherever they are', () {
        final scope = RuleScope(
          files: [Glob('lib/history/**'), Glob('test/**')],
        );
        expect(scope.covers('lib/history/a.dart', inDirectories: true), isTrue);
        expect(scope.covers('test/a_test.dart', inDirectories: false), isTrue);
        expect(scope.covers('lib/a.dart', inDirectories: true), isFalse);
      });

      test('skips the files it excludes, after files', () {
        final scope = RuleScope(
          files: [Glob('lib/**')],
          exclude: [Glob('lib/main_*.dart')],
        );
        expect(scope.covers('lib/main_dev.dart', inDirectories: true), isFalse);
        expect(scope.covers('lib/a.dart', inDirectories: true), isTrue);
        final excluding = RuleScope(exclude: [Glob('lib/main_*.dart')]);
        expect(
          excluding.covers('lib/main_dev.dart', inDirectories: true),
          isFalse,
        );
        expect(excluding.covers('lib/a.dart', inDirectories: true), isTrue);
      });
    });

    group('isGenerated', () {
      test('goes by the default suffixes without globs', () {
        const config = Config(rules: []);
        for (final suffix in Config.generatedSuffixes) {
          expect(config.isGenerated('lib/a$suffix'), isTrue, reason: suffix);
        }
        expect(config.isGenerated('lib/a.dart'), isFalse);
        expect(config.isGenerated('lib/g.dart'), isFalse);
      });

      test('goes by the globs, relative to the root, when given', () {
        final config = Config(
          rules: const [],
          root: 'pkg',
          generated: [Glob('lib/gen/**')],
        );
        expect(config.isGenerated('pkg/lib/gen/a.dart'), isTrue);
        expect(config.isGenerated('pkg/lib/a.g.dart'), isFalse);
        expect(config.isGenerated('lib/gen/a.dart'), isFalse);
      });

      test('configure keeps the globs, unmodifiable', () {
        final config = Config.configure(
          RuleSet(const []),
          options: (_) => _MockOptionValue(),
          generated: [Glob('lib/gen/**')],
        );
        expect(config.isGenerated('lib/gen/a.dart'), isTrue);
        expect(config.generated!.clear, throwsUnsupportedError);
      });
    });

    test('has no package rules unless given', () {
      expect(const Config(rules: []).packageRules, isEmpty);
    });

    test('recommended enables every rule at its default severity', () {
      final config = Config.recommended(RuleSet(Recommended.rules));
      final recommended = Recommended.rules.where((r) => r.recommended);
      expect(config.rules.map((r) => r.rule.id), recommended.map((r) => r.id));
      expect(severitiesOf(config), {
        'parse-error': Severity.error,
        for (final rule in recommended) rule.id: rule.defaultSeverity,
      });
      expect(config.exclude, isEmpty);
      expect(config.excludes('lib/a.dart'), isFalse);
    });

    test('recommended leaves out entries that are not recommended', () {
      final config = Config.recommended(
        RuleSet([...Recommended.rules, const _OptInRule()]),
      );
      expect(config.rules.map((r) => r.rule.id), isNot(contains('opt-in')));
    });

    test('recommended builds factories without options', () {
      final factory = RuleFactory(
        'named',
        (options) => throw options['names'].error('Needs names.'),
      );
      expect(
        () => Config.recommended(RuleSet([factory])),
        throwsA(
          isA<ConfigException>().having(
            (e) => '$e',
            'toString()',
            'analysis_options.yaml:1:1: Needs names.',
          ),
        ),
      );
    });
  });

  group(RuleSet, () {
    test('keeps the rules in order', () {
      final reversed = Recommended.rules.reversed.toList();
      expect(RuleSet(reversed).entries, reversed);
    });

    test('lists parse-error, then each rule, as the ids config can name', () {
      expect(RuleSet(Recommended.rules).configIds, [
        'parse-error',
        for (final rule in Recommended.rules) rule.id,
      ]);
    });

    test('finds a rule by id', () {
      final rules = RuleSet(Recommended.rules);
      expect(
        rules['raw-json'],
        same(Recommended.rules.firstWhere((r) => r.id == 'raw-json')),
      );
      expect(rules['missing'], isNull);
    });

    test("can't be changed", () {
      final rules = RuleSet(Recommended.rules);
      expect(
        () => rules.entries.add(const _OptInRule()),
        throwsUnsupportedError,
      );
    });

    test('throws an ArgumentError for a repeated id', () {
      expect(
        () => RuleSet([...Recommended.rules, Recommended.rules.first]),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            'Two rules have the id `top-level-function`.',
          ),
        ),
      );
    });

    test('throws an ArgumentError for a rule named parse-error', () {
      expect(
        () => RuleSet([...Recommended.rules, const _ParseErrorRule()]),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            '`parse-error` is reported by the engine, not by a rule.',
          ),
        ),
      );
    });
  });
}
