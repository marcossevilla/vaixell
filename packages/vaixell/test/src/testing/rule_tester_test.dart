import 'package:test/test.dart';
import 'package:vaixell/testing.dart';
import 'package:vaixell/vaixell.dart';

/// Reports every class, and every import with its resolved path.
final class const _Rule()
    extends Rule
    with ChecksDeclarations, ChecksImports, SkipsDirectories {
  @override
  String get id => 'test';

  @override
  Set<String> get skippedDirectories => const {'models'};

  @override
  Finding? checkDeclaration(Declaration declaration) => switch (declaration) {
    ClassDeclaration(:final name) => Finding.at(declaration, message: name),
    _ => null,
  };

  @override
  Finding? checkImport(DartFile file, Import import) =>
      Finding.at(import, message: '${file.packagePath} ${import.path}');
}

/// Reports two findings at the same offset, in reverse source order.
final class const _UnorderedRule() extends Rule {
  @override
  String get id => 'unordered';

  @override
  List<Finding> check(DartFile file) => const [
    Finding(offset: 9, message: 'b'),
    Finding(offset: 0, message: 'a'),
    Finding(offset: 9, message: 'c'),
  ];
}

/// Reports the classes named one of [names].
final class const _NamedRule(final List<String> names)
    extends Rule
    with ChecksDeclarations {
  @override
  String get id => 'named';

  @override
  Finding? checkDeclaration(Declaration declaration) => switch (declaration) {
    ClassDeclaration(:final name) when names.contains(name) => Finding.at(
      declaration,
      message: '`$name` is not allowed.',
    ),
    _ => null,
  };
}

/// Reports [findings], and records the packages it reads.
final class _PackageRule(final List<PackageFinding> findings)
    extends PackageRule {
  final List<DartPackage> checked = [];

  @override
  String get id => 'package';

  @override
  List<PackageFinding> check(DartPackage package) {
    checked.add(package);
    return findings;
  }
}

PackageFinding _at(String path, int line, int column, [String message = '']) =>
    PackageFinding(path: path, line: line, column: column, message: message);

final _factory = RuleFactory('named', (options) {
  options.allowOnly({'names'});
  return _NamedRule([
    for (final name in options['names'].asList()) name.asString(),
  ]);
});

/// Reports nothing, and keeps the [names] it was built with.
final class const _NamedPackageRule(final List<String> names)
    extends PackageRule {
  @override
  String get id => 'named';

  @override
  List<PackageFinding> check(DartPackage package) => const [];
}

final _packageFactory = PackageRuleFactory('named', (options) {
  options.allowOnly({'names'});
  return _NamedPackageRule([
    for (final name in options['names'].asList()) name.asString(),
  ]);
});

void main() {
  const tester = RuleTester();

  group(RuleTester, () {
    group('checkSource', () {
      test('returns the findings', () {
        final findings = tester.checkSource(const _Rule(), 'class A {}\n');
        expect(findings.map((f) => f.symbol), ['A']);
      });

      test('sorts the findings by offset, keeping ties in order', () {
        final findings = tester.checkSource(const _UnorderedRule(), '');
        expect(findings.map((f) => f.message), ['a', 'b', 'c']);
      });

      test('places the file in the package', () {
        final findings = tester.checkSource(
          const _Rule(),
          "import 'package:app/b.dart';\n",
          path: 'packages/app/lib/src/a.dart',
          package: const TestPackage(path: 'packages/app', name: 'app'),
        );
        expect(
          findings.single.message,
          'lib/src/a.dart packages/app/lib/b.dart',
        );
      });

      test('respects shouldCheck', () {
        final findings = tester.checkSource(
          const _Rule(),
          'class A {}\n',
          path: 'lib/models/a.dart',
        );
        expect(findings, isEmpty);
      });

      test('checks a file in any directory of the package', () {
        for (final (path, package) in [
          ('test/a_test.dart', const TestPackage(path: '')),
          ('routes/index.dart', const TestPackage(path: 'packages/api')),
          ('main.dart', const TestPackage(path: '')),
        ]) {
          final fullPath = [
            if (package.path.isNotEmpty) package.path,
            path,
          ].join('/');
          final findings = tester.checkSource(
            const _Rule(),
            'class A {}\n',
            path: fullPath,
            package: package,
          );
          expect(findings, hasLength(1), reason: fullPath);
        }
      });

      test('throws for a path that is not a normalized one in the package', () {
        for (final (path, package) in [
          ('../a.dart', const TestPackage(path: '')),
          ('lib/../lib/a.dart', const TestPackage(path: '')),
          ('lib/a.dart', const TestPackage(path: 'packages/app')),
          ('packages/app2/lib/a.dart', const TestPackage(path: 'packages/app')),
        ]) {
          expect(
            () => tester.checkSource(
              const _Rule(),
              '',
              path: path,
              package: package,
            ),
            throwsArgumentError,
            reason: path,
          );
        }
      });

      test('throws naming each syntax error with its line and column', () {
        expect(
          () => tester.checkSource(const _Rule(), 'class A {}\nclass {\n'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              allOf(
                startsWith('`lib/a.dart` has syntax errors:\n  2:7: '),
                contains('\n  3:1: '),
              ),
            ),
          ),
        );
      });
    });

    group('checkPackage', () {
      test('sorts the findings by path, line and column, keeping ties', () {
        final findings = tester.checkPackage(
          _PackageRule([
            _at('pubspec.yaml', 1, 1),
            _at('lib/a.dart', 2, 1),
            _at('lib/a.dart', 1, 5, 'b'),
            _at('lib/a.dart', 1, 2),
            _at('lib/a.dart', 1, 5, 'c'),
          ]),
          files: const {'lib/a.dart': '', 'pubspec.yaml': ''},
        );
        expect(
          findings.map((f) => '${f.path}:${f.line}:${f.column}${f.message}'),
          equals([
            'lib/a.dart:1:2',
            'lib/a.dart:1:5b',
            'lib/a.dart:1:5c',
            'lib/a.dart:2:1',
            'pubspec.yaml:1:1',
          ]),
        );
      });

      test('returns nothing when the rule reports nothing', () {
        final findings = tester.checkPackage(
          _PackageRule([]),
          files: const {'lib/a.dart': ''},
        );
        expect(findings, isEmpty);
      });

      test('passes the package path and name to the rule', () {
        final rule = _PackageRule([_at('packages/app/lib/a.dart', 1, 1)]);
        final findings = tester.checkPackage(
          rule,
          files: const {'lib/a.dart': ''},
          package: const TestPackage(path: 'packages/app', name: 'app'),
        );
        expect(findings, hasLength(1));
        final package = rule.checked.single;
        expect((package.path, package.name), equals(('packages/app', 'app')));
      });

      test('throws for a finding outside the package', () {
        expect(
          () => tester.checkPackage(
            _PackageRule([_at('lib/a.dart', 1, 1)]),
            files: const {'lib/a.dart': ''},
            package: const TestPackage(path: 'packages/app'),
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              '`package` reported `lib/a.dart`, which is outside the '
                  'package at `packages/app`.',
            ),
          ),
        );
      });

      test('throws for a finding at a path that is not normalized', () {
        expect(
          () => tester.checkPackage(
            _PackageRule([_at('lib/./a.dart', 1, 1)]),
            files: const {'lib/a.dart': ''},
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              '`package` reported `lib/./a.dart`, which is not normalized. '
                  'Report `lib/a.dart` instead.',
            ),
          ),
        );
      });

      test('throws for a finding in a file that is not given', () {
        expect(
          () => tester.checkPackage(
            _PackageRule([_at('lib/b.dart', 1, 1)]),
            files: const {'lib/a.dart': ''},
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              '`package` reported `lib/b.dart`, which does not exist.',
            ),
          ),
        );
      });
    });

    group('createPackageRule', () {
      test('builds the package rule from the fixture', () {
        final rule = tester.createPackageRule(
          _packageFactory,
          fixture: 'test/fixtures/testing/names.yaml',
        );
        expect((rule as _NamedPackageRule).names, equals(['A', 'B']));
      });

      test('passes no options for an empty fixture', () {
        expect(
          () => tester.createPackageRule(
            _packageFactory,
            fixture: 'test/fixtures/testing/empty.yaml',
          ),
          throwsA(
            isA<ConfigException>().having(
              (e) => '$e',
              'toString()',
              'test/fixtures/testing/empty.yaml:1:1: `named` needs `names`.',
            ),
          ),
        );
      });
    });

    group('createRule', () {
      test('builds the rule from the fixture', () {
        final rule = tester.createRule(
          _factory,
          fixture: 'test/fixtures/testing/names.yaml',
        );
        expect((rule as _NamedRule).names, ['A', 'B']);
      });

      test('leaves files and exclude out of the options, as config does', () {
        final rule = tester.createRule(
          _factory,
          fixture: 'test/fixtures/testing/scoped.yaml',
        );
        expect((rule as _NamedRule).names, ['A', 'B']);
      });

      test('round-trips with checkSource', () {
        final rule = tester.createRule(
          _factory,
          fixture: 'test/fixtures/testing/names.yaml',
        );
        final findings = tester.checkSource(
          rule,
          'class A {}\nclass B {}\nclass C {}\n',
        );
        expect(findings.map((f) => f.symbol), ['A', 'B']);
      });

      test('passes no options for an empty fixture', () {
        expect(
          () => tester.createRule(
            _factory,
            fixture: 'test/fixtures/testing/empty.yaml',
          ),
          throwsA(
            isA<ConfigException>().having(
              (e) => '$e',
              'toString()',
              'test/fixtures/testing/empty.yaml:1:1: `named` needs `names`.',
            ),
          ),
        );
      });

      test('reports option errors in the fixture', () {
        expect(
          () => tester.createRule(
            _factory,
            fixture: 'test/fixtures/testing/unknown_key.yaml',
          ),
          throwsA(
            isA<ConfigException>().having(
              (e) => '$e',
              'toString()',
              startsWith(
                'test/fixtures/testing/unknown_key.yaml:2:1: Unknown key `nmes`',
              ),
            ),
          ),
        );
      });

      test('reports invalid YAML in the fixture', () {
        expect(
          () => tester.createRule(
            _factory,
            fixture: 'test/fixtures/testing/invalid.yaml',
          ),
          throwsA(
            isA<ConfigException>().having(
              (e) => e.path,
              'path',
              'test/fixtures/testing/invalid.yaml',
            ),
          ),
        );
      });
    });
  });
}
