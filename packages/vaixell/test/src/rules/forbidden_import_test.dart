import 'package:test/test.dart';
import 'package:vaixell/src/rules/forbidden_import.dart';
import 'package:vaixell/testing.dart';
import 'package:vaixell/vaixell.dart';

const _tester = RuleTester();

void main() {
  group(ForbiddenImportRule, () {
    final factory = Recommended.rules.whereType<RuleFactory>().singleWhere(
      (factory) => factory.id == 'forbidden-import',
    );

    Rule fromFixture(String name) => _tester.createRule(
      factory,
      fixture: 'test/fixtures/forbidden_import/$name.yaml',
    );

    List<String?> symbols(
      Rule rule,
      String source, {
      String path = 'lib/domain/user.dart',
      TestPackage package = const TestPackage(path: '', name: 'app'),
    }) => [
      for (final finding in _tester.checkSource(
        rule,
        source,
        path: path,
        package: package,
      ))
        finding.symbol,
    ];

    test('has the expected id and is off in recommended', () {
      final rule = ForbiddenImportRule(const []);
      expect(rule.id, equals('forbidden-import'));
      expect(rule.recommended, isFalse);
      expect(factory.recommended, isFalse);
      expect(factory.defaultSeverity, Severity.error);
      expect(rule.boundaries.clear, throwsUnsupportedError);
    });

    test('flags an import that starts with a forbidden URI', () {
      final rule = fromFixture('layers');
      const source = '''
import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:dio/dio.dart';
''';
      final findings = _tester.checkSource(
        rule,
        source,
        path: 'lib/domain/user.dart',
      );
      expect(findings.map((f) => f.symbol), [
        'dart:io',
        'package:flutter/material.dart',
        'package:dio/dio.dart',
      ]);
      expect(findings[1].offset, source.indexOf("import 'package:flutter/"));
      expect(
        findings[1].message,
        'Importing `package:flutter/material.dart` is not allowed in '
        '`lib/domain/**`: it matches `package:flutter/`. Move the code that '
        'needs it to a layer that can import it.',
      );
    });

    test('applies a boundary only to its files', () {
      final rule = fromFixture('layers');
      const source = "import 'package:flutter/material.dart';\n";
      expect(symbols(rule, source), ['package:flutter/material.dart']);
      expect(symbols(rule, source, path: 'lib/app/view/app.dart'), isEmpty);
    });

    test('skips the files a boundary excludes', () {
      final rule = fromFixture('layers');
      const source = "import 'package:remote_storage/remote_storage.dart';\n";
      expect(symbols(rule, source, path: 'lib/cart/view/cart_page.dart'), [
        'package:remote_storage/remote_storage.dart',
      ]);
      expect(symbols(rule, source, path: 'lib/main_production.dart'), isEmpty);
      expect(symbols(rule, source, path: 'lib/bootstrap.dart'), isEmpty);
    });

    test('applies a boundary without files to every file', () {
      final rule = fromFixture('layers');
      const source = "import 'package:mockito/mockito.dart';\n";
      final findings = _tester.checkSource(
        rule,
        source,
        path: 'test/a_test.dart',
      );
      expect(
        findings.single.message,
        startsWith(
          'Importing `package:mockito/mockito.dart` is not allowed here: '
          'it matches `package:mockito/`.',
        ),
      );
    });

    test('flags files of the package by glob, however they are imported', () {
      final rule = fromFixture('layers');
      const source = '''
import '../data/api.dart';
import 'package:app/data/models/user.dart';
import 'package:app/domain/user.dart';
import 'package:other/data/api.dart';
import '../../../outside/lib/data/a.dart';
''';
      expect(symbols(rule, source, path: 'lib/cart/cart.dart'), [
        '../data/api.dart',
        'package:app/data/models/user.dart',
      ]);
    });

    test('matches files of a package that is not at the root', () {
      final rule = ForbiddenImportRule([
        ImportBoundary(files: ['lib/ui/**'], forbid: ['lib/data/**']),
      ]);
      const package = TestPackage(path: 'packages/app', name: 'app');
      expect(
        symbols(
          rule,
          "import '../data/api.dart';\nimport '../../../../lib/data/a.dart';\n",
          path: 'packages/app/lib/ui/page.dart',
          package: package,
        ),
        ['../data/api.dart'],
      );
    });

    test('flags an import whose if branch is forbidden', () {
      final rule = ForbiddenImportRule([
        ImportBoundary(forbid: ['dart:io', 'dart:html']),
      ]);
      const source = '''
import 'stub.dart' if (dart.library.io) 'dart:io';
import 'stub.dart' if (dart.library.js_interop) 'web.dart';
''';
      final findings = _tester.checkSource(rule, source);
      expect(findings.single.symbol, 'stub.dart');
      expect(findings.single.message, contains('it matches `dart:io`'));
    });

    test('reports an import once, for the first boundary that forbids it', () {
      final rule = ForbiddenImportRule([
        ImportBoundary(files: ['lib/**'], forbid: ['package:a/']),
        ImportBoundary(forbid: ['package:a/src/', 'package:b/']),
      ]);
      final findings = _tester.checkSource(
        rule,
        "import 'package:a/src/a.dart';\nimport 'package:b/b.dart';\n",
      );
      expect(findings.map((f) => f.message), [
        contains('in `lib/**`: it matches `package:a/`'),
        contains('here: it matches `package:b/`'),
      ]);
    });

    test('does not check exports and parts', () {
      final rule = ForbiddenImportRule([
        ImportBoundary(forbid: ['package:a/', 'lib/**']),
      ]);
      expect(
        symbols(rule, "export 'package:a/a.dart';\npart 'b.dart';\n"),
        isEmpty,
      );
    });

    test('reports nothing without boundaries', () {
      expect(
        symbols(ForbiddenImportRule(const []), "import 'dart:io';\n"),
        isEmpty,
      );
    });

    group(ImportBoundary, () {
      test('keeps what it was given, unmodifiable', () {
        final boundary = ImportBoundary(
          files: ['lib/a/**', 'lib/b/**'],
          forbid: ['dart:io'],
        );
        expect(boundary.files, ['lib/a/**', 'lib/b/**']);
        expect(boundary.forbid, ['dart:io']);
        expect(boundary.where, 'in `lib/a/**`, `lib/b/**`');
        expect(boundary.files.clear, throwsUnsupportedError);
        expect(boundary.forbid.clear, throwsUnsupportedError);
      });

      test('throws a FormatException for an invalid glob', () {
        expect(
          () => ImportBoundary(files: ['lib/[a'], forbid: ['dart:io']),
          throwsFormatException,
        );
        expect(() => ImportBoundary(forbid: ['lib/[a']), throwsFormatException);
      });
    });

    group('options', () {
      const fixtures = 'test/fixtures/forbidden_import';
      final invalid = <String, String>{
        'no_forbid':
            '$fixtures/no_forbid.yaml:2:5: `imports[0]` needs `forbid`.',
        'empty_forbid':
            '$fixtures/empty_forbid.yaml:3:13: `forbid` must list at least '
            'one import.',
        'forbid_string':
            '$fixtures/forbid_string.yaml:3:13: `imports[0].forbid` must be a '
            'list.',
        'forbid_number':
            '$fixtures/forbid_number.yaml:2:14: `imports[0].forbid[0]` must '
            'be a string.',
        'invalid_files':
            '$fixtures/invalid_files.yaml:2:12: Invalid glob `lib/[a`: ',
        'invalid_exclude':
            '$fixtures/invalid_exclude.yaml:2:15: Invalid glob `lib/[a`: ',
        'invalid_forbid':
            '$fixtures/invalid_forbid.yaml:2:14: Invalid glob `lib/[a`: ',
        'files_map':
            '$fixtures/files_map.yaml:2:12: `imports[0].files` must be a '
            'string.',
        'unknown_entry_key':
            '$fixtures/unknown_entry_key.yaml:3:5: Unknown key `except` under '
            '`imports[0]`. Expected one of: files, exclude, forbid.',
        'unknown_key':
            '$fixtures/unknown_key.yaml:1:1: Unknown key `import` under '
            '`forbidden-import`. Expected one of: imports.',
        'imports_string':
            '$fixtures/imports_string.yaml:1:10: `imports` must be a list.',
        '../testing/empty':
            'test/fixtures/forbidden_import/../testing/empty.yaml:1:1: '
            '`forbidden-import` needs `imports`.',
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
