import 'package:test/test.dart';
import 'package:vaixell/src/model/model.dart';

DartFile _parse(
  String content, {
  String path = 'lib/a.dart',
  String packageRoot = '',
  String? packageName,
}) => DartFile.parse(
  path: path,
  content: content,
  packageRoot: packageRoot,
  packageName: packageName,
);

void main() {
  group(DartFile, () {
    test('gives the 1-based line and column of an offset', () {
      const source = 'class A {}\nclass B {}\n';
      final file = _parse(source);
      final offset = source.indexOf('B');
      expect((file.lineAt(offset), file.columnAt(offset)), (2, 7));
      expect((file.lineAt(0), file.columnAt(0)), (1, 1));
    });

    group('paths', () {
      test('keeps the repo-relative path', () {
        expect(_parse('', path: 'lib/src/a.dart').path, 'lib/src/a.dart');
      });

      test('is relative to the package root', () {
        final file = _parse(
          '',
          path: 'packages/app/lib/src/a.dart',
          packageRoot: 'packages/app',
        );
        expect(file.packagePath, 'lib/src/a.dart');
      });

      test('is the path itself for the root package', () {
        expect(_parse('', path: 'lib/b.dart').packagePath, 'lib/b.dart');
      });

      test('lists the directories of the path', () {
        final file = _parse('', path: 'packages/app/lib/models/a.dart');
        expect(file.directories, ['packages', 'app', 'lib', 'models']);
        expect(file.directories, same(file.directories));
        expect(file.directories.clear, throwsUnsupportedError);
      });

      test('has no directories for a file at the root', () {
        expect(_parse('', path: 'a.dart').directories, isEmpty);
      });
    });

    group('errors', () {
      test('are empty when the file parses', () {
        expect(_parse('class A {}\n').errors, isEmpty);
      });

      test('are in source order, with messages', () {
        const source = 'class A { void f( }\nclass {\n';
        final errors = _parse(source).errors;
        expect(errors, hasLength(greaterThan(1)));
        expect(errors.map((e) => e.message), everyElement(isNotEmpty));
        final offsets = errors.map((e) => e.offset).toList();
        expect(offsets, orderedEquals([...offsets]..sort()));
      });
    });

    group('imports', () {
      const source =
          'library;\n'
          "import 'dart:async';\n"
          "import 'package:flutter/material.dart' as m;\n"
          "export 'b.dart';\n"
          "import '../b.dart';\n"
          "part 'c.dart';\n";

      test('are the import directives, in source order', () {
        final imports = _parse(source).imports;
        expect(imports.map((i) => i.uri), [
          'dart:async',
          'package:flutter/material.dart',
          '../b.dart',
        ]);
        expect(imports.map((i) => i.kind), [
          UriKind.dart,
          UriKind.package,
          UriKind.relative,
        ]);
      });

      test('are at the import keyword, with their URI as symbol', () {
        final import = _parse(source).imports[1];
        expect(import.offset, source.indexOf("import 'package:"));
        expect(import.symbol, 'package:flutter/material.dart');
      });

      test('keep the same objects on every read', () {
        final file = _parse(source);
        expect(file.imports.first, same(file.imports.first));
      });

      test('have an empty URI when it is not a plain string', () {
        final file = _parse(
          r"import '$a';"
          '\n',
        );
        expect(file.imports.single.uri, isEmpty);
        expect(file.imports.single.path, isNull);
      });

      group('path', () {
        String? pathOf(
          String uri, {
          String path = 'packages/app/lib/src/a.dart',
          String? packageName = 'app',
        }) => _parse(
          "import '$uri';\n",
          path: path,
          packageRoot: 'packages/app',
          packageName: packageName,
        ).imports.single.path;

        test('resolves relative imports from the file', () {
          expect(pathOf('b.dart'), 'packages/app/lib/src/b.dart');
          expect(pathOf('../b/c.dart'), 'packages/app/lib/b/c.dart');
          expect(pathOf('./b.dart'), 'packages/app/lib/src/b.dart');
        });

        test('resolves imports of the own package', () {
          expect(
            pathOf('package:app/src/b.dart'),
            'packages/app/lib/src/b.dart',
          );
        });

        test('resolves own-package imports in the root package', () {
          final file = _parse(
            "import 'package:app/b.dart';\n",
            packageName: 'app',
          );
          expect(file.imports.single.path, 'lib/b.dart');
        });

        test('is null for other packages and dart: imports', () {
          expect(pathOf('package:other/b.dart'), isNull);
          expect(pathOf('package:application/b.dart'), isNull);
          expect(pathOf('dart:async'), isNull);
        });

        test('is null for package imports when the name is unknown', () {
          expect(pathOf('package:app/b.dart', packageName: null), isNull);
        });
      });
    });

    group('import details', () {
      const source =
          "import 'a.dart';\n"
          "import 'b.dart' as b show B, C hide D show E;\n"
          "import 'c.dart' deferred as c;\n"
          "import 'd.dart'\n"
          "    if (dart.library.io) 'd_io.dart'\n"
          "    if (dart.library.js_interop) 'd_web.dart' hide F;\n";

      test('are empty for a plain import', () {
        final import = _parse(source).imports.first;
        expect(import.prefix, isNull);
        expect(import.isDeferred, isFalse);
        expect(import.shownNames, isEmpty);
        expect(import.hiddenNames, isEmpty);
        expect(import.conditionalUris, isEmpty);
      });

      test('have the prefix and the names of every combinator', () {
        final import = _parse(source).imports[1];
        expect(import.prefix, 'b');
        expect(import.isDeferred, isFalse);
        expect(import.shownNames, ['B', 'C', 'E']);
        expect(import.hiddenNames, ['D']);
        expect(import.shownNames, same(import.shownNames));
        expect(import.shownNames.clear, throwsUnsupportedError);
      });

      test('know deferred imports', () {
        final import = _parse(source).imports[2];
        expect(import.prefix, 'c');
        expect(import.isDeferred, isTrue);
      });

      test('have the URIs of their if branches', () {
        final import = _parse(source).imports[3];
        expect(import.uri, 'd.dart');
        expect(import.conditionalUris, ['d_io.dart', 'd_web.dart']);
        expect(import.hiddenNames, ['F']);
        expect(import.path, 'lib/d.dart');
        expect(import.conditionalUris.clear, throwsUnsupportedError);
      });

      test('have an empty conditional URI when it is not a plain string', () {
        final import = _parse(
          r"import 'a.dart' if (dart.library.io) '$a';"
          '\n',
        ).imports.single;
        expect(import.conditionalUris, ['']);
      });
    });

    group('exports', () {
      const source =
          "import 'dart:async';\n"
          "export 'package:app/b.dart' show B hide C;\n"
          "part 'c.dart';\n"
          "export '../d.dart' if (dart.library.io) 'd_io.dart';\n"
          "export 'dart:io';\n";

      DartFile parse() => _parse(
        source,
        path: 'packages/app/lib/src/a.dart',
        packageRoot: 'packages/app',
        packageName: 'app',
      );

      test('are the export directives, in source order', () {
        final exports = parse().exports;
        expect(exports.map((e) => e.uri), [
          'package:app/b.dart',
          '../d.dart',
          'dart:io',
        ]);
        expect(exports.map((e) => e.kind), [
          UriKind.package,
          UriKind.relative,
          UriKind.dart,
        ]);
        expect(exports.map((e) => e.path), [
          'packages/app/lib/b.dart',
          'packages/app/lib/d.dart',
          null,
        ]);
        expect(exports.clear, throwsUnsupportedError);
      });

      test('are at the export keyword, with their URI as symbol', () {
        final export = parse().exports.first;
        expect(export.offset, source.indexOf('export'));
        expect(export.symbol, 'package:app/b.dart');
      });

      test('have their names and if branches', () {
        final [first, second, _] = parse().exports;
        expect(first.shownNames, ['B']);
        expect(first.hiddenNames, ['C']);
        expect(first.conditionalUris, isEmpty);
        expect(second.shownNames, isEmpty);
        expect(second.conditionalUris, ['d_io.dart']);
      });

      test('keep the same objects on every read', () {
        final file = parse();
        expect(file.exports.first, same(file.exports.first));
      });
    });

    group('parts', () {
      const source =
          'library;\n'
          "import 'dart:async';\n"
          "part 'a.g.dart';\n"
          "part '../b.dart';\n";

      test('are the part directives, in source order', () {
        final parts = _parse(source, path: 'lib/src/a.dart').parts;
        expect(parts.map((p) => p.uri), ['a.g.dart', '../b.dart']);
        expect(parts.map((p) => p.kind), everyElement(UriKind.relative));
        expect(parts.map((p) => p.path), ['lib/src/a.g.dart', 'lib/b.dart']);
        expect(parts.clear, throwsUnsupportedError);
      });

      test('are at the part keyword, with their URI as symbol', () {
        final part = _parse(source).parts.first;
        expect(part.offset, source.indexOf('part'));
        expect(part.symbol, 'a.g.dart');
      });

      test('keep the same objects on every read', () {
        final file = _parse(source);
        expect(file.parts.first, same(file.parts.first));
      });

      test('are directives', () {
        final file = _parse(source);
        expect(file.parts.first, isA<Directive>());
        expect(file.imports.first, isA<Directive>());
      });
    });

    group('partOf', () {
      test('is null for a library', () {
        expect(_parse("import 'a.dart';\n").partOf, isNull);
      });

      test('is the URI of the library', () {
        expect(_parse("part of 'a.dart';\n").partOf, 'a.dart');
      });

      test('is the name of the library', () {
        expect(_parse('part of my.library;\n').partOf, 'my.library');
      });

      test('is empty when the URI is not a plain string', () {
        expect(
          _parse(
            r"part of '$a';"
            '\n',
          ).partOf,
          isEmpty,
        );
      });

      test('is empty when nothing follows part of', () {
        expect(_parse('part of ;\n').partOf, isEmpty);
      });
    });
  });
}
