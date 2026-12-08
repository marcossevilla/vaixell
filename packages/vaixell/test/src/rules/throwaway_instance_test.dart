import 'package:test/test.dart';
import 'package:vaixell/src/rules/throwaway_instance.dart';
import 'package:vaixell/testing.dart';
import 'package:vaixell/vaixell.dart';

const _tester = RuleTester();

void main() {
  group(ThrowawayInstanceRule, () {
    final rule = ThrowawayInstanceRule();

    List<String?> symbols(String source) => [
      for (final finding in _tester.checkSource(rule, source)) finding.symbol,
    ];

    test('has the expected id and severity', () {
      expect(rule.id, equals('throwaway-instance'));
      expect(rule.defaultSeverity, Severity.warning);
    });

    test('flags a const instance used for one call', () {
      const source = 'void f(List<int> a) => const Ids().check(a);\n';
      final findings = _tester.checkSource(rule, source);
      expect(findings.single.symbol, equals('f@check'));
      expect(findings.single.offset, equals(source.indexOf('const')));
      expect(
        findings.single.message,
        equals(
          'An instance is created only to use `check` on it. Move `check` '
          'to the type whose data it works on, or take the instance as a '
          'dependency.',
        ),
      );
    });

    test('flags new, named and implicit constructors', () {
      expect(
        symbols('''
void f() {
  new A().a();
  const B.named().b();
  C().c();
  _D().d();
}
'''),
        ['f@a', 'f@b', 'f@c', 'f@d'],
      );
    });

    test('flags getters, null-aware access and parentheses', () {
      expect(
        symbols('''
void f() {
  const A().a;
  const B()?.b();
  (const C()).c;
}
'''),
        ['f@a', 'f@b', 'f@c'],
      );
    });

    test('allows constructors with arguments', () {
      const source = '''
void f(String path) {
  File(path).readAsStringSync();
  const Duration(seconds: 1).inMilliseconds;
}
''';
      expect(symbols(source), isEmpty);
    });

    test('allows cascades', () {
      const source = 'void f() => StringBuffer()..write(1)..toString();\n';
      expect(symbols(source), isEmpty);
    });

    test('allows static methods and factories, which look the same', () {
      const source = 'void f() => DateTime.now().year;\n';
      expect(symbols(source), isEmpty);
    });

    test('allows function calls and kept instances', () {
      const source = r'''
void f() {
  build().run();
  _$build().run();
  $().run();
  final parser = const Parser();
  parser.parse();
  run();
}
''';
      expect(symbols(source), isEmpty);
    });

    group('allow', () {
      const source = '''
void f(Object context, List<int> rules) {
  const ProfileRoute().go(context);
  HistoryRoute().push(context);
  const Uuid().v4();
  const RuleIds().check(rules);
}
''';

      Rule fromFixture(String name) => _tester.createRule(
        Recommended.rules.whereType<RuleFactory>().singleWhere(
          (factory) => factory.id == 'throwaway-instance',
        ),
        fixture: 'test/fixtures/throwaway_instance/$name.yaml',
      );

      List<String?> symbolsOf(Rule rule, String source) => [
        for (final finding in _tester.checkSource(rule, source)) finding.symbol,
      ];

      test('allows types called *Route by default', () {
        expect(symbols(source), ['f@v4', 'f@check']);
        expect(symbols('void f() => const Router().go();\n'), ['f@go']);
      });

      test('allows the types its globs match, whatever is used on them', () {
        final allowing = ThrowawayInstanceRule(allow: ['Uuid', 'Rule*']);
        expect(symbolsOf(allowing, source), ['f@go', 'f@push']);
      });

      test('matches the type of a named constructor', () {
        const named = '''
import 'routes.dart' as routes;

void f(Object context) {
  const ProfileRoute.initial().go(context);
  new routes.ProfileRoute().go(context);
  new routes.ProfileRoute.initial().go(context);
  const Config.route().load();
}
''';
        expect(symbols(named), ['f@load']);
      });

      test('matches whole names, case-sensitively', () {
        final allowing = ThrowawayInstanceRule(allow: ['Uuid']);
        expect(
          symbolsOf(
            allowing,
            'void f() {\n  const Uuids().a();\n  const UUID().b();\n}\n',
          ),
          ['f@a', 'f@b'],
        );
      });

      test('reads the globs from config', () {
        expect(symbolsOf(fromFixture('allow'), source), ['f@check']);
      });

      test('replaces the default globs', () {
        final allowing = ThrowawayInstanceRule(allow: ['Uuid']);
        expect(symbolsOf(allowing, source), ['f@go', 'f@push', 'f@check']);
      });

      test('allows nothing with an empty list', () {
        expect(symbolsOf(fromFixture('allow_none'), source), [
          'f@go',
          'f@push',
          'f@v4',
          'f@check',
        ]);
      });

      test('keeps the default globs without options', () {
        final allowing = _tester.createRule(
          const RuleFactory(
            ThrowawayInstanceRule.ruleId,
            ThrowawayInstanceRule.fromOptions,
          ),
          fixture: 'test/fixtures/testing/empty.yaml',
        );
        expect(symbolsOf(allowing, source), ['f@v4', 'f@check']);
      });

      test('throws a FormatException for an invalid glob', () {
        expect(
          () => ThrowawayInstanceRule(allow: ['[Uuid']),
          throwsFormatException,
        );
      });

      final invalid = <String, String>{
        'allow_string':
            'test/fixtures/throwaway_instance/allow_string.yaml:1:8: '
            '`allow` must be a list.',
        'allow_number':
            'test/fixtures/throwaway_instance/allow_number.yaml:3:5: '
            '`allow[1]` must be a string.',
        'allow_invalid_glob':
            'test/fixtures/throwaway_instance/allow_invalid_glob.yaml:2:5: '
            'Invalid glob `[Uuid`: ',
        'unknown_key':
            'test/fixtures/throwaway_instance/unknown_key.yaml:1:1: '
            'Unknown key `allow-methods` under `throwaway-instance`. '
            'Expected one of: allow.',
      };
      for (final MapEntry(key: name, value: message) in invalid.entries) {
        test('reports $name at its position', () {
          expect(
            () => fromFixture(name),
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
  });
}
