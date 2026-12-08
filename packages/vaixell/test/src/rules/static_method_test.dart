import 'package:test/test.dart';
import 'package:vaixell/src/rules/generated_json.dart';
import 'package:vaixell/src/rules/static_method.dart';
import 'package:vaixell/testing.dart';
import 'package:vaixell/vaixell.dart';

const _tester = RuleTester();

void main() {
  group(StaticMethodRule, () {
    const rule = StaticMethodRule();

    List<String?> symbols(String source) =>
        _tester.checkSource(rule, source).map((f) => f.symbol).toList();

    test('has the expected id', () {
      expect(rule.id, equals('static-method'));
    });

    test('flags public and private static methods in classes', () {
      final findings = _tester.checkSource(
        rule,
        'class Foo {\n  static void bar() {}\n  static int _baz() => 1;\n}\n',
      );
      expect(findings.map((f) => f.symbol), equals(['Foo.bar', 'Foo._baz']));
      expect(findings.first.offset, equals(26));
      expect(
        findings.first.message,
        equals(
          'Static method `Foo.bar` is not allowed. '
          'Use an instance member instead.',
        ),
      );
    });

    test('flags static getters and setters', () {
      final findings = _tester.checkSource(
        rule,
        'class Foo {\n'
        '  static int get x => 1;\n'
        '  static set x(int v) {}\n'
        '}\n',
      );
      expect(findings.map((f) => f.symbol), equals(['Foo.x', 'Foo.x=']));
      expect(findings.map((f) => f.message), [
        startsWith('Static getter `Foo.x`'),
        startsWith('Static setter `Foo.x`'),
      ]);
    });

    test('flags static methods in every kind of container', () {
      expect(symbols('mixin M { static void a() {} }\n'), equals(['M.a']));
      expect(symbols('enum E { x; static void a() {} }\n'), equals(['E.a']));
      expect(
        symbols('extension X on int { static void a() {} }\n'),
        equals(['X.a']),
      );
      expect(
        symbols('extension on int { static void a() {} }\n'),
        equals(['<unnamed>.a']),
      );
      expect(
        symbols('extension type Id(int v) { static void a() {} }\n'),
        equals(['Id.a']),
      );
    });

    test('ignores static fields, constructors and instance members', () {
      const source = '''
class Foo {
  Foo();
  factory Foo.create() => Foo();
  static const a = 1;
  static final b = 2;
  void c() {}
  int get d => 1;
}
''';
      expect(_tester.checkSource(rule, source), isEmpty);
    });

    group('allow', () {
      const dialog = '''
class ConfirmDialog {
  static Future<bool?> show(Object context) async => null;
}

class Dates {
  static bool isWeekend(DateTime date) => date.weekday > 5;
}
''';

      Rule fromFixture(String name) => _tester.createRule(
        Recommended.rules.whereType<RuleFactory>().singleWhere(
          (factory) => factory.id == 'static-method',
        ),
        fixture: 'test/fixtures/static_method/$name.yaml',
      );

      test('allows of, maybeOf and route by default', () {
        const source = '''
class Theme {
  static Theme of(Object context) => Theme();
  static Theme? maybeOf(Object context) => null;
  static Object route() => Object();
  static Object get page => Object();
  static void show() {}
}
''';
        expect(rule.allow, equals({'of', 'maybeOf', 'route'}));
        expect(symbols(source), equals(['Theme.page', 'Theme.show']));
      });

      test('allows the names it lists, on any type', () {
        const allowing = StaticMethodRule(allow: {'show'});
        expect(
          _tester.checkSource(allowing, dialog).map((f) => f.symbol),
          equals(['Dates.isWeekend']),
        );
        expect(
          symbols(dialog),
          equals(['ConfirmDialog.show', 'Dates.isWeekend']),
        );
      });

      test('allows getters and setters by name', () {
        const allowing = StaticMethodRule(allow: {'x'});
        const source =
            'class Foo {\n'
            '  static int get x => 1;\n'
            '  static set x(int v) {}\n'
            '  static int get y => 1;\n'
            '}\n';
        expect(
          _tester.checkSource(allowing, source).map((f) => f.symbol),
          equals(['Foo.y']),
        );
      });

      test('reads the names from config', () {
        final allowing = fromFixture('allow');
        expect(allowing, isA<StaticMethodRule>());
        expect(
          (allowing as StaticMethodRule).allow,
          equals({'show', 'of', 'maybeOf'}),
        );
        expect(
          _tester.checkSource(allowing, dialog).map((f) => f.symbol),
          equals(['Dates.isWeekend']),
        );
      });

      test('replaces the default names', () {
        final allowing = fromFixture('allow');
        expect(
          _tester
              .checkSource(allowing, 'class A {\n  static void route() {}\n}\n')
              .map((f) => f.symbol),
          equals(['A.route']),
        );
      });

      test('allows nothing with an empty list', () {
        final allowing = fromFixture('allow_none');
        expect(
          _tester
              .checkSource(allowing, 'class A {\n  static void of() {}\n}\n')
              .map((f) => f.symbol),
          equals(['A.of']),
        );
      });

      test('keeps the default names without options', () {
        final allowing = _tester.createRule(
          const RuleFactory(
            StaticMethodRule.ruleId,
            StaticMethodRule.fromOptions,
          ),
          fixture: 'test/fixtures/testing/empty.yaml',
        );
        expect(
          (allowing as StaticMethodRule).allow,
          equals(StaticMethodRule.defaultAllow),
        );
      });

      final invalid = <String, String>{
        'allow_string':
            'test/fixtures/static_method/allow_string.yaml:1:8: '
            '`allow` must be a list.',
        'allow_number':
            'test/fixtures/static_method/allow_number.yaml:3:5: '
            '`allow[1]` must be a string.',
        'unknown_key':
            'test/fixtures/static_method/unknown_key.yaml:1:1: '
            'Unknown key `allows` under `static-method`. '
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
                equals(message),
              ),
            ),
          );
        });
      }
    });

    group('fromJson', () {
      test('leaves a static fromJson method to generated-json', () {
        const source = r'''
@JsonSerializable()
class MatchPreset(final String name) {
  static MatchPreset fromJson(Map<String, dynamic> json) =>
      _$MatchPresetFromJson(json);

  static MatchPreset parse(String source) => MatchPreset(source);
}
''';
        expect(symbols(source), equals(['MatchPreset.parse']));
        expect(
          _tester
              .checkSource(const GeneratedJsonRule(), source)
              .map((f) => f.symbol),
          equals(['MatchPreset.fromJson']),
        );
      });

      test('still flags a static getter or setter called fromJson', () {
        const source =
            'class Foo {\n'
            '  static int get fromJson => 1;\n'
            '  static set fromJson(int v) {}\n'
            '}\n';
        expect(symbols(source), equals(['Foo.fromJson', 'Foo.fromJson=']));
      });

      test('the factory generated-json asks for is valid next to a primary '
          'constructor', () {
        const source = r'''
@JsonSerializable()
class MatchPreset(final String name) {
  factory MatchPreset.fromJson(Map<String, dynamic> json) =>
      _$MatchPresetFromJson(json);
}
''';
        expect(symbols(source), isEmpty);
        expect(_tester.checkSource(const GeneratedJsonRule(), source), isEmpty);
      });
    });

    group('vm:entry-point', () {
      test('skips static methods the VM calls', () {
        const source = '''
import 'dart:core' as core;

class Notifications {
  @pragma('vm:entry-point')
  static Future<void> onBackground(Object message) async {}

  @core.pragma('vm:entry-point', 'call')
  static void onWork() {}

  static void show() {}
}
''';
        expect(symbols(source), equals(['Notifications.show']));
      });

      test('still flags other pragmas and annotations', () {
        const source = '''
class A {
  @pragma('vm:prefer-inline')
  static void a() {}

  @pragma
  static void b() {}

  @pragma(name: 'vm:entry-point')
  static void c() {}

  @Deprecated('vm:entry-point')
  static void d() {}
}
''';
        expect(symbols(source), equals(['A.a', 'A.b', 'A.c', 'A.d']));
      });
    });

    test('ignores top-level functions and type aliases', () {
      const source = '''
void main() {}
mixin M {}
class A = Object with M;
typedef F = void Function();
''';
      expect(_tester.checkSource(rule, source), isEmpty);
    });
  });
}
