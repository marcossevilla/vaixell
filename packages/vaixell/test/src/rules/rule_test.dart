import 'package:test/test.dart';
import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/violation/violation.dart';

DartFile _parse(String source, {String path = 'lib/a.dart'}) =>
    DartFile.parse(path: path, content: source);

/// Reports every expression, by whether it's a name read from a target.
final class const _ReferenceRule() extends Rule with ChecksExpressions {
  @override
  String get id => 'reference';

  @override
  Finding? checkExpression(Expression expression) => Finding.at(
    expression,
    message: switch (expression) {
      Reference(target: null) => 'name',
      Reference() => 'target.name',
      _ => 'other',
    },
  );
}

final class const _PlainRule() extends Rule {
  @override
  String get id => 'plain';
}

/// Reports every element it's asked about, and counts the hooks it runs.
base mixin _Reports on Rule {
  final List<String> hooks = [];

  Finding report(Reportable element, String hook) {
    hooks.add(hook);
    return Finding.at(element, message: hook);
  }
}

final class _EverythingRule extends Rule
    with
        _Reports,
        ChecksDeclarations,
        ChecksMembers,
        ChecksImports,
        ChecksExpressions,
        ChecksTypeAnnotations {
  @override
  String get id => 'everything';

  @override
  Finding? checkDeclaration(Declaration declaration) =>
      report(declaration, 'declaration');

  @override
  Finding? checkMember(TypeDeclaration type, Member member) =>
      report(member, 'member of ${type.name}');

  @override
  Finding? checkImport(DartFile file, Import import) =>
      report(import, 'import in ${file.path}');

  @override
  Finding? checkExpression(Expression expression) =>
      report(expression, 'expression');

  @override
  Finding? checkTypeAnnotation(TypeAnnotation type) => report(type, 'type');
}

/// The same hooks as [_EverythingRule], mixed in the other way around.
final class _ReversedRule extends Rule
    with
        _Reports,
        ChecksTypeAnnotations,
        ChecksExpressions,
        ChecksImports,
        ChecksMembers,
        ChecksDeclarations {
  @override
  String get id => 'reversed';

  @override
  Finding? checkDeclaration(Declaration declaration) =>
      report(declaration, 'declaration');

  @override
  Finding? checkMember(TypeDeclaration type, Member member) =>
      report(member, 'member of ${type.name}');

  @override
  Finding? checkImport(DartFile file, Import import) =>
      report(import, 'import in ${file.path}');

  @override
  Finding? checkExpression(Expression expression) =>
      report(expression, 'expression');

  @override
  Finding? checkTypeAnnotation(TypeAnnotation type) => report(type, 'type');
}

/// Reports every directive, by its kind and URI.
final class _DirectivesRule extends Rule with _Reports, ChecksDirectives {
  @override
  String get id => 'directives';

  @override
  Finding? checkDirective(DartFile file, Directive directive) =>
      report(directive, switch (directive) {
        Import(:final uri) => 'import $uri',
        Export(:final uri) => 'export $uri',
        Part(:final uri) => 'part $uri',
      });
}

final class _ModelsRule extends Rule
    with _Reports, ChecksDeclarations, SkipsDirectories {
  @override
  String get id => 'models';

  @override
  Set<String> get skippedDirectories => const {'models'};

  @override
  Finding? checkDeclaration(Declaration declaration) =>
      report(declaration, 'declaration');
}

final class _NothingRule extends Rule with _Reports, ChecksDeclarations {
  @override
  String get id => 'nothing';

  @override
  bool shouldCheck(DartFile file) => false;

  @override
  Finding? checkDeclaration(Declaration declaration) =>
      report(declaration, 'declaration');
}

final class _SometimesRule extends Rule with ChecksDeclarations {
  @override
  String get id => 'sometimes';

  @override
  Finding? checkDeclaration(Declaration declaration) => switch (declaration) {
    TopLevelFunction() => Finding.at(declaration, message: 'f'),
    _ => null,
  };
}

/// Reports every class named one of [names].
final class const _NamedRule(
  final List<String> names, {
  @override final String id = 'named',
}) extends Rule with ChecksDeclarations {
  @override
  Finding? checkDeclaration(Declaration declaration) => switch (declaration) {
    ClassDeclaration(:final name) when names.contains(name) => Finding.at(
      declaration,
      message: name,
    ),
    _ => null,
  };
}

/// Reports nothing in any package.
final class const _PlainPackageRule({@override final String id = 'package'})
    extends PackageRule {
  @override
  List<PackageFinding> check(DartPackage package) => const [];
}

void main() {
  group(Finding, () {
    test('are equal when offset, message and symbol are', () {
      Finding finding({int offset = 1, String message = 'm', String? s}) =>
          Finding(offset: offset, message: message, symbol: s);
      expect(finding(), equals(finding()));
      expect(finding().hashCode, equals(finding().hashCode));
      expect(finding(), isNot(equals(finding(offset: 2))));
      expect(finding(), isNot(equals(finding(message: 'n'))));
      expect(finding(), isNot(equals(finding(s: 'A'))));
    });

    test('print their offset, symbol and message', () {
      expect(
        const Finding(offset: 3, message: 'm', symbol: 'A.b').toString(),
        equals('Finding(3 A.b: m)'),
      );
      expect(
        const Finding(offset: 3, message: 'm').toString(),
        equals('Finding(3: m)'),
      );
    });

    group('at', () {
      const source = "import 'dart:async';\n";
      final import = DartFile.parse(
        path: 'lib/a.dart',
        content: source,
      ).imports.single;
      // An expression outside any declaration has no symbol.
      final error = DartFile.parse(
        path: 'lib/a.dart',
        content: '@A(1)\nlibrary;\n',
      ).expressions.last;

      test("takes the element's offset and symbol", () {
        final finding = Finding.at(import, message: 'm');
        expect(finding.offset, import.offset);
        expect(finding.message, 'm');
        expect(finding.symbol, 'dart:async');
      });

      test('appends the qualifier to the symbol', () {
        final finding = Finding.at(import, message: 'm', qualifier: 'q');
        expect(finding.symbol, 'dart:async@q');
      });

      test('keeps a null symbol without a qualifier', () {
        expect(Finding.at(error, message: 'm').symbol, isNull);
      });

      test('uses only the qualifier when the element has no symbol', () {
        final finding = Finding.at(error, message: 'm', qualifier: 'q');
        expect(finding.offset, error.offset);
        expect(finding.symbol, '@q');
      });
    });
  });

  group(Rule, () {
    test('has defaults', () {
      const rule = _PlainRule();
      final file = _parse('void f() {}');
      expect(rule.defaultSeverity, Severity.error);
      expect(rule.recommended, isTrue);
      expect(rule.shouldCheck(file), isTrue);
      expect(rule.check(file), isEmpty);
    });
  });

  group('Checks mixins', () {
    const source = """
import 'b.dart';
class C { int m(String s) => s.length; }
void f() {}
""";

    test('visit every element and sort the findings by offset', () {
      final rule = _EverythingRule();
      final findings = rule.check(_parse(source));
      expect(findings.map((f) => f.message), [
        'import in lib/a.dart',
        'declaration',
        'type',
        'member of C',
        'type',
        'expression',
        'expression',
        'type',
        'declaration',
      ]);
      final offsets = findings.map((f) => f.offset).toList();
      expect(offsets, orderedEquals([...offsets]..sort()));
    });

    test('keep the visiting order for findings at the same offset', () {
      final source = 'f() => [${List.filled(40, 'a.b').join(', ')}];';
      expect(
        const _ReferenceRule().check(_parse(source)).map((f) => f.message),
        [
          'other',
          for (var i = 0; i < 40; i++) ...['target.name', 'name'],
        ],
      );
    });

    test('combine in any order', () {
      List<(int, String?, String)> findingsOf(Rule rule) => [
        for (final f in rule.check(_parse(source)))
          (f.offset, f.symbol, f.message),
      ];
      expect(findingsOf(_ReversedRule()), findingsOf(_EverythingRule()));
    });

    test('leave out elements without a finding', () {
      final findings = _SometimesRule().check(
        _parse('class C {}\nvoid f() {}'),
      );
      expect(findings.map((f) => f.symbol), ['f']);
    });

    test('run no hook when shouldCheck is false', () {
      final rule = _NothingRule();
      expect(rule.check(_parse('void f() {}')), isEmpty);
      expect(rule.hooks, isEmpty);
    });
  });

  group(ChecksDirectives, () {
    test('visits imports, exports and parts in source order', () {
      final rule = _DirectivesRule();
      final findings = rule.check(
        _parse(
          "export 'e.dart';\n"
          "import 'a.dart';\n"
          "part 'p.dart';\n"
          "import 'b.dart';\n",
        ),
      );
      final expected = [
        'export e.dart',
        'import a.dart',
        'part p.dart',
        'import b.dart',
      ];
      expect(rule.hooks, expected);
      expect(findings.map((f) => f.message), expected);
      expect(findings.map((f) => f.symbol), [
        'e.dart',
        'a.dart',
        'p.dart',
        'b.dart',
      ]);
    });
  });

  group(SkipsDirectories, () {
    test('skips files under any of the directories', () {
      final rule = _ModelsRule();
      final skipped = _parse('class A {}', path: 'lib/src/models/a.dart');
      expect(rule.shouldCheck(skipped), isFalse);
      expect(rule.check(skipped), isEmpty);
      expect(rule.hooks, isEmpty);
    });

    test('checks other files', () {
      final rule = _ModelsRule();
      final file = _parse('class A {}', path: 'lib/src/model/a.dart');
      expect(rule.shouldCheck(file), isTrue);
      expect(rule.check(file).map((f) => f.symbol), ['A']);
    });
  });

  group(RuleFactory, () {
    Rule create(OptionValue options) => _NamedRule([
      for (final name in options['names'].asList()) name.asString(),
    ]);

    test('has defaults', () {
      final factory = RuleFactory('named', create);
      expect(factory.id, 'named');
      expect(factory.defaultSeverity, Severity.error);
      expect(factory.recommended, isTrue);
    });

    test('keeps the given severity and recommended', () {
      final factory = RuleFactory(
        'named',
        create,
        defaultSeverity: Severity.warning,
        recommended: false,
      );
      expect(factory.defaultSeverity, Severity.warning);
      expect(factory.recommended, isFalse);
    });
  });

  group('RuleEntry.build', () {
    final options = YamlOptionValue.empty(name: 'named', path: 'a.yaml');

    test('builds a plain rule as itself', () {
      const rule = _PlainRule();
      expect(rule.build(options), same(rule));
    });

    test("builds a factory's rule from the options", () {
      const rule = _NamedRule(['A']);
      final factory = RuleFactory('named', (given) {
        expect(given, same(options));
        return rule;
      });
      expect(factory.build(options), same(rule));
    });

    test('throws when the built rule has another id', () {
      final factory = RuleFactory(
        'named',
        (_) => const _NamedRule([], id: 'x'),
      );
      expect(
        () => factory.build(options),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'The factory for `named` built a rule with id `x`.',
          ),
        ),
      );
    });
  });

  group(PackageFinding, () {
    PackageFinding finding({
      String path = 'lib/a.dart',
      int line = 1,
      int column = 2,
      String message = 'm',
      String? s,
    }) => PackageFinding(
      path: path,
      line: line,
      column: column,
      message: message,
      symbol: s,
    );

    test('are equal when every field is', () {
      expect(finding(), equals(finding()));
      expect(finding().hashCode, equals(finding().hashCode));
      expect(finding(), isNot(equals(finding(path: 'lib/b.dart'))));
      expect(finding(), isNot(equals(finding(line: 2))));
      expect(finding(), isNot(equals(finding(column: 3))));
      expect(finding(), isNot(equals(finding(message: 'n'))));
      expect(finding(), isNot(equals(finding(s: 'A'))));
    });

    test('print their position, symbol and message', () {
      expect(
        finding(s: 'A.b').toString(),
        equals('PackageFinding(lib/a.dart:1:2 A.b: m)'),
      );
      expect(finding().toString(), equals('PackageFinding(lib/a.dart:1:2: m)'));
    });

    test('have a 1-based line and column', () {
      expect(() => finding(line: 0), throwsA(isA<AssertionError>()));
      expect(() => finding(column: 0), throwsA(isA<AssertionError>()));
    });

    group('at', () {
      late DartFile file;
      late Import import;

      setUp(() {
        file = DartFile.parse(
          path: 'lib/a.dart',
          content: "// a\n  import 'dart:async';\n",
        );
        import = file.imports.single;
      });

      test("takes the file's path and the element's position and symbol", () {
        expect(
          PackageFinding.at(file, import, message: 'm'),
          equals(finding(line: 2, column: 3, s: 'dart:async')),
        );
      });

      test('appends the qualifier to the symbol', () {
        expect(
          PackageFinding.at(file, import, message: 'm', qualifier: 'q').symbol,
          equals('dart:async@q'),
        );
      });

      test('uses only the qualifier when the element has no symbol', () {
        final file = DartFile.parse(
          path: 'lib/a.dart',
          content: '@A(1)\nlibrary;\n',
        );
        final finding = PackageFinding.at(
          file,
          file.expressions.last,
          message: 'm',
          qualifier: 'q',
        );
        expect(finding.symbol, equals('@q'));
      });
    });

    test('file is at the start of the file, with no symbol', () {
      expect(
        // Not a constant, so the constructor runs when the test does.
        PackageFinding.file('pubspec.yaml', message: ['m'].single),
        equals(finding(path: 'pubspec.yaml', column: 1)),
      );
    });
  });

  group(PackageRule, () {
    test('has defaults', () {
      // Not a constant, so the constructor runs when the test does.
      final rule = _PlainPackageRule(id: ['package'].single);
      expect(rule.defaultSeverity, equals(Severity.error));
      expect(rule.recommended, isTrue);
    });
  });

  group(PackageRuleFactory, () {
    PackageRule create(OptionValue options) => const _PlainPackageRule();

    test('has defaults', () {
      final factory = PackageRuleFactory('package', create);
      expect(factory.id, equals('package'));
      expect(factory.defaultSeverity, equals(Severity.error));
      expect(factory.recommended, isTrue);
    });

    test('keeps the given severity and recommended', () {
      final factory = PackageRuleFactory(
        'package',
        create,
        defaultSeverity: Severity.warning,
        recommended: false,
      );
      expect(factory.defaultSeverity, equals(Severity.warning));
      expect(factory.recommended, isFalse);
    });
  });

  group('build of package entries', () {
    final options = YamlOptionValue.empty(name: 'package', path: 'a.yaml');

    test('builds a plain package rule as itself', () {
      const rule = _PlainPackageRule();
      expect(rule.build(options), same(rule));
    });

    test("builds a factory's package rule from the options", () {
      const rule = _PlainPackageRule();
      final factory = PackageRuleFactory('package', (given) {
        expect(given, same(options));
        return rule;
      });
      expect(factory.build(options), same(rule));
    });

    test('throws when the built package rule has another id', () {
      final factory = PackageRuleFactory(
        'package',
        (_) => const _PlainPackageRule(id: 'x'),
      );
      expect(
        () => factory.build(options),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'The factory for `package` built a package rule with id `x`.',
          ),
        ),
      );
    });
  });
}
