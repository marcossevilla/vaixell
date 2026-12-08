import 'package:glob/glob.dart';
import 'package:test/test.dart';
import 'package:vaixell/src/engine/engine.dart';
import 'package:vaixell/src/engine/package.dart';
import 'package:vaixell/src/rules/built_in_rule.dart';
import 'package:vaixell/src/rules/top_level_function.dart';
import 'package:vaixell/vaixell.dart';

import '../../helpers/memory_source_tree.dart';

Future<List<Violation>> _run(Map<String, String> files, {Config? config}) =>
    const Engine().run(
      tree: MemorySourceTree(files),
      packages: [
        Package(
          path: '',
          config: config ?? Config.recommended(RuleSet(Recommended.rules)),
        ),
      ],
    );

/// Reports every file at its start, unless [skips] is set.
final class const _FileRule({final bool skips = false}) extends Rule {
  @override
  String get id => 'file';

  @override
  bool shouldCheck(DartFile file) => !skips;

  @override
  List<Finding> check(DartFile file) => [
    Finding(offset: 0, message: 'File ${file.packagePath}.'),
  ];
}

/// Reports [times] findings at the start of every file, 20 by default.
final class const _RepeatRule(@override final String id, {final int times = 20})
    extends Rule {
  @override
  List<Finding> check(DartFile file) => [
    for (var i = 0; i < times; i++) Finding(offset: 0, message: '$id $i'),
  ];
}

/// Reports [findings] in every package, and records the packages it reads.
final class _PackageFindingsRule(
  final List<PackageFinding> findings, {
  @override final String id = 'package',
}) extends PackageRule {
  final List<DartPackage> checked = [];

  @override
  List<PackageFinding> check(DartPackage package) {
    checked.add(package);
    return findings;
  }
}

/// A [MemorySourceTree] that records the paths passed to [exists].
final class _ExistsTree(super.files) extends MemorySourceTree {
  /// The paths passed to [exists], in order.
  final List<String> asked = [];

  @override
  Future<bool> exists(String path) {
    asked.add(path);
    return super.exists(path);
  }
}

/// Fails if it ever checks a file.
final class const _ThrowingRule() extends Rule {
  @override
  String get id => 'throws';

  @override
  List<Finding> check(DartFile file) => throw StateError('checked');
}

/// Reports the resolved path of every import.
final class const _ImportRule() extends Rule with ChecksImports {
  @override
  String get id => 'import';

  @override
  Finding? checkImport(DartFile file, Import import) =>
      Finding.at(import, message: '${import.path}');
}

void main() {
  group(Engine, () {
    test('reports a top-level function and a broken file', () async {
      final violations = await _run({
        'lib/a.dart': 'void foo() {}\n',
        'lib/b.dart': 'class B {\n',
      });
      expect(violations.map((v) => v.id), [
        'top-level-function:lib/a.dart:foo',
        'parse-error:lib/b.dart',
      ]);
      final foo = violations.first;
      expect(foo.rule, equals('top-level-function'));
      expect(foo.severity, equals(Severity.error));
      expect(foo.path, equals('lib/a.dart'));
      expect((foo.line, foo.column), equals((1, 6)));
    });

    test('ids stay the same when code moves', () async {
      final before = await _run({'lib/a.dart': 'void foo() {}\n'});
      final after = await _run({
        'lib/a.dart':
            'class A {}\n\n\n// comment\n\nvoid bar() {}\nvoid foo() {}\n',
      });
      expect(before.single.id, equals('top-level-function:lib/a.dart:foo'));
      expect(after.map((v) => v.id), contains(before.single.id));
      expect(after.last.line, equals(7));
    });

    test('numbers duplicate ids in source order', () async {
      final violations = await _run({
        'lib/a.dart': 'void foo() {}\nvoid foo() {}\n',
      });
      expect(violations.map((v) => v.id), [
        'top-level-function:lib/a.dart:foo',
        'top-level-function:lib/a.dart:foo#2',
      ]);
    });

    test('builds container ids for the v1 rules', () async {
      final violations = await _run({
        'lib/a.dart': '''
const limit = 1;
class Foo { static void bar() {} }
extension on Foo { static void a() {} }
extension on Foo {}
''',
      });
      expect(violations.map((v) => v.id), [
        'top-level-variable:lib/a.dart:limit',
        'static-method:lib/a.dart:Foo.bar',
        'extension-declaration:lib/a.dart:<unnamed>',
        'static-method:lib/a.dart:<unnamed>.a',
        'extension-declaration:lib/a.dart:<unnamed>#2',
      ]);
    });

    test('reports await-receiver as a warning', () async {
      final violations = await _run({
        'lib/a.dart': '''
class Foo {
  Future<void> bar() async {
    (await f).x;
    (await g).y;
  }
}
''',
      });
      expect(violations.map((v) => v.id), [
        'await-receiver:lib/a.dart:Foo.bar@f',
        'await-receiver:lib/a.dart:Foo.bar@g',
      ]);
      expect(violations.map((v) => v.severity), everyElement(Severity.warning));
      expect((violations.first.line, violations.first.column), equals((3, 6)));
    });

    test('scans only non-generated Dart files under lib/', () async {
      final violations = await _run({
        'bin/main.dart': 'void foo() {}\n',
        'test/a_test.dart': 'void foo() {}\n',
        'lib/a.g.dart': 'void foo() {}\n',
        'lib/a.freezed.dart': 'void foo() {}\n',
        'lib/README.md': 'void foo() {}\n',
        'lib/src/c.dart': 'void foo() {}\n',
      });
      expect(violations.map((v) => v.path), ['lib/src/c.dart']);
    });

    for (final suffix in [
      '.g.dart',
      '.freezed.dart',
      '.gr.dart',
      '.gen.dart',
      '.mocks.dart',
      '.pb.dart',
      '.pbenum.dart',
      '.pbgrpc.dart',
      '.pbjson.dart',
      '.pbserver.dart',
    ]) {
      test('skips generated `$suffix` files', () async {
        expect(await _run({'lib/a$suffix': 'void foo() {}\n'}), isEmpty);
      });
    }

    group('generated files', () {
      const headers = {
        'FlutterFire': '// File generated by FlutterFire CLI.',
        'build_runner': '// GENERATED CODE - DO NOT MODIFY BY HAND',
      };
      for (final MapEntry(key: name, value: header) in headers.entries) {
        test('skips a file with the header of $name', () async {
          final violations = await _run({
            'lib/firebase_options.dart':
                '$header\n// ignore_for_file: type=lint\nvoid foo() {}\n',
            'lib/a.dart': 'void foo() {}\n',
          });
          expect(violations.map((v) => v.path), ['lib/a.dart']);
        });
      }

      test('reads the header after other leading comments', () async {
        expect(
          await _run({
            'lib/a.dart':
                '// dart format width=80\n'
                '// coverage:ignore-file\n\n'
                '/* GENERATED CODE */\n'
                "import 'b.dart';\nvoid foo() {}\n",
          }),
          isEmpty,
        );
      });

      test('reads the header of a file with nothing else', () async {
        expect(await _run({'lib/a.dart': '// GENERATED CODE\n'}), isEmpty);
      });

      test('does not count the same text later in the file', () async {
        final violations = await _run({
          'lib/a.dart':
              "import 'b.dart';\n"
              '// GENERATED CODE - DO NOT MODIFY BY HAND\n'
              'void foo() {}\n',
          'lib/b.dart':
              'void bar() {}\n// File generated by FlutterFire CLI.\n',
          'lib/c.dart': "const c = 'GENERATED CODE';\n",
        });
        expect(violations.map((v) => v.path), [
          'lib/a.dart',
          'lib/b.dart',
          'lib/c.dart',
        ]);
      });

      test('matches the phrases case-sensitively', () async {
        final violations = await _run({
          'lib/a.dart': '// Generated code\nvoid foo() {}\n',
          'lib/b.dart': '// This file is generated by hand\nvoid foo() {}\n',
        });
        expect(violations.map((v) => v.path), ['lib/a.dart', 'lib/b.dart']);
      });

      test(
        'does not report a syntax error in a file with the header',
        () async {
          expect(
            await _run({'lib/a.dart': '// GENERATED CODE\nclass {\n'}),
            isEmpty,
          );
        },
      );

      test('skips the files that the generated globs match instead of the '
          'suffixes', () async {
        final violations = await _run(
          {
            'lib/a.g.dart': 'void foo() {}\n',
            'lib/src/database/migrations.dart': 'void foo() {}\n',
            'lib/src/a.gen.dart': 'void foo() {}\n',
            'lib/a.dart': 'void foo() {}\n',
          },
          config: Config(
            rules: const [
              ConfiguredRule(TopLevelFunctionRule(), Severity.error),
            ],
            generated: [
              Glob('**.g.dart'),
              Glob('lib/src/database/migrations.dart'),
            ],
          ),
        );
        expect(violations.map((v) => v.path), [
          'lib/a.dart',
          'lib/src/a.gen.dart',
        ]);
      });

      test(
        'still skips a file with the header under generated globs',
        () async {
          expect(
            await _run(
              {'lib/a.dart': '// GENERATED CODE\nvoid foo() {}\n'},
              config: const Config(
                rules: [ConfiguredRule(TopLevelFunctionRule(), Severity.error)],
                generated: [],
              ),
            ),
            isEmpty,
          );
        },
      );
    });

    group('directories', () {
      const files = {
        'lib/a.dart': 'void a() {}\n',
        'bin/main.dart': 'void main() {}\nvoid run() {}\n',
        'routes/index.dart': 'void onRequest() {}\n',
        'routes/users/[id].dart': 'void onRequest() {}\n',
        'test/a_test.dart': 'void helper() {}\n',
        'main.dart': 'void root() {}\n',
      };

      Config directories(List<String> directories) => Config(
        rules: const [ConfiguredRule(TopLevelFunctionRule(), Severity.error)],
        directories: directories,
      );

      test('checks only lib without the key', () async {
        final violations = await _run(files);
        expect(violations.map((v) => v.path), ['lib/a.dart']);
      });

      test('checks the directories the config lists', () async {
        final violations = await _run(
          files,
          config: directories(['lib', 'bin', 'routes']),
        );
        expect(violations.map((v) => v.id), [
          'top-level-function:bin/main.dart:run',
          'top-level-function:lib/a.dart:a',
          'top-level-function:routes/index.dart:onRequest',
          'top-level-function:routes/users/[id].dart:onRequest',
        ]);
      });

      test('skips a directory that does not exist', () async {
        final violations = await _run(
          files,
          config: directories(['lib', 'tool', 'routes/admin']),
        );
        expect(violations.map((v) => v.path), ['lib/a.dart']);
      });

      test('checks nothing with no directories', () async {
        expect(await _run(files, config: directories([])), isEmpty);
      });

      test('applies exclude and the generated suffixes in every one', () async {
        final violations = await _run(
          {
            ...files,
            'routes/a.g.dart': 'void g() {}\n',
            'routes/legacy/a.dart': 'void legacy() {}\n',
            'routes/broken.dart': 'class {\n',
          },
          config: Config(
            rules: const [
              ConfiguredRule(TopLevelFunctionRule(), Severity.error),
            ],
            directories: const ['routes'],
            exclude: [Glob('routes/legacy/**')],
          ),
        );
        expect(violations.map((v) => v.id), [
          'parse-error:routes/broken.dart',
          'top-level-function:routes/index.dart:onRequest',
          'top-level-function:routes/users/[id].dart:onRequest',
        ]);
      });

      test('are relative to each package', () async {
        final violations = await const Engine().run(
          tree: MemorySourceTree({
            'packages/api/routes/index.dart': 'void onRequest() {}\n',
            'routes/index.dart': 'void onRequest() {}\n',
          }),
          packages: [
            Package(path: 'packages/api', config: directories(['routes'])),
          ],
        );
        expect(violations.map((v) => v.path), [
          'packages/api/routes/index.dart',
        ]);
      });
    });

    group('rule scopes', () {
      const files = {
        'lib/a.dart': '',
        'lib/history/b.dart': '',
        'lib/main_dev.dart': '',
        'test/a_test.dart': '',
        'test/helpers/h.dart': '',
        'tool/t.dart': '',
        'main.dart': '',
        '.dart_tool/x.dart': '',
        'build/y.dart': '',
      };

      Future<List<String>> run(
        List<ConfiguredRule> rules, {
        Map<String, String> files = files,
        List<String> directories = const ['lib'],
      }) async => [
        for (final violation in await _run(
          files,
          config: Config(rules: rules, directories: directories),
        ))
          '${violation.rule} ${violation.path}',
      ];

      ConfiguredRule scoped(
        String id, {
        List<String>? files,
        List<String> exclude = const [],
      }) => ConfiguredRule(
        _RepeatRule(id, times: 1),
        Severity.error,
        scope: RuleScope(
          files: files?.map(Glob.new).toList(),
          exclude: exclude.map(Glob.new).toList(),
        ),
      );

      test('limit a rule to its files, minus its excludes', () async {
        expect(
          await run([
            scoped(
              'history',
              files: ['lib/history/**', 'lib/main_*.dart'],
              exclude: ['lib/main_*.dart'],
            ),
            scoped('all'),
          ]),
          [
            'all lib/a.dart',
            'history lib/history/b.dart',
            'all lib/history/b.dart',
            'all lib/main_dev.dart',
          ],
        );
      });

      test('exclude files from one rule only', () async {
        expect(
          await run([
            scoped('some', exclude: ['lib/history/**']),
            scoped('all'),
          ]),
          [
            'some lib/a.dart',
            'all lib/a.dart',
            'all lib/history/b.dart',
            'some lib/main_dev.dart',
            'all lib/main_dev.dart',
          ],
        );
      });

      test('widen what one rule reads beyond the directories', () async {
        expect(
          await run([
            scoped('tests', files: ['test/**'], exclude: ['test/helpers/**']),
            scoped('all'),
          ]),
          [
            'all lib/a.dart',
            'all lib/history/b.dart',
            'all lib/main_dev.dart',
            'tests test/a_test.dart',
          ],
        );
      });

      test('do not read the files no rule covers', () async {
        final tree = MemorySourceTree(files);
        await const Engine().run(
          tree: tree,
          packages: [
            Package(
              path: '',
              config: Config(
                rules: [
                  scoped(
                    'tests',
                    files: ['test/**'],
                    exclude: ['test/helpers/**'],
                  ),
                ],
                directories: const [],
              ),
            ),
          ],
        );
        expect(tree.reads, ['test/a_test.dart']);
      });

      test('reach every directory with a glob that starts with a '
          'wildcard, but hidden ones and build', () async {
        expect(
          await run([
            scoped('wild', files: ['**/*.dart']),
            scoped('any', files: ['**']),
            scoped('deep', files: ['t*/**']),
          ], directories: const []),
          [
            'wild lib/a.dart',
            'any lib/a.dart',
            'wild lib/history/b.dart',
            'any lib/history/b.dart',
            'wild lib/main_dev.dart',
            'any lib/main_dev.dart',
            'wild test/a_test.dart',
            'any test/a_test.dart',
            'deep test/a_test.dart',
            'wild test/helpers/h.dart',
            'any test/helpers/h.dart',
            'deep test/helpers/h.dart',
            'wild tool/t.dart',
            'any tool/t.dart',
            'deep tool/t.dart',
          ],
        );
      });

      test('do not reach the files directly in the package', () async {
        expect(
          await run([
            scoped('root', files: ['main.dart', '*.dart']),
          ]),
          isEmpty,
        );
      });

      test('report a syntax error in a file only they reach', () async {
        expect(
          await run(
            [
              scoped('tests', files: ['test/**']),
            ],
            files: {
              'test/a_test.dart': 'class {\n',
              'tool/t.dart': 'class {\n',
            },
          ),
          ['parse-error test/a_test.dart'],
        );
      });

      test('skip generated and excluded files they reach', () async {
        final violations = await _run(
          {
            'test/a.mocks.dart': '',
            'test/legacy/a.dart': '',
            'test/b.dart': '// GENERATED CODE\n',
            'test/c.dart': '',
          },
          config: Config(
            rules: [
              scoped('tests', files: ['test/**']),
            ],
            exclude: [Glob('test/legacy/**')],
          ),
        );
        expect(violations.map((v) => v.path), ['test/c.dart']);
      });

      test('do not reach into nested packages', () async {
        final config = Config(
          rules: [
            scoped('tests', files: ['**/test/**', 'test/**']),
          ],
        );
        final violations = await const Engine().run(
          tree: MemorySourceTree({
            'test/a_test.dart': '',
            'packages/a/test/b_test.dart': '',
            'vendor/c/test/c_test.dart': '',
          }),
          packages: [
            Package(path: '', config: config),
            Package(path: 'packages/a', config: config),
          ],
        );
        expect(violations.map((v) => v.path), [
          'packages/a/test/b_test.dart',
          'test/a_test.dart',
          'vendor/c/test/c_test.dart',
        ]);
      });

      test('are relative to each package', () async {
        final violations = await const Engine().run(
          tree: MemorySourceTree({
            'packages/a/test/a_test.dart': '',
            'packages/a/lib/a.dart': '',
            'test/root_test.dart': '',
          }),
          packages: [
            Package(
              path: 'packages/a',
              config: Config(
                rules: [
                  scoped('tests', files: ['test/**']),
                  scoped('lib', exclude: ['lib/a.dart']),
                ],
              ),
            ),
          ],
        );
        expect(violations.map((v) => v.id), [
          'tests:packages/a/test/a_test.dart',
        ]);
      });
    });

    test('returns an unmodifiable list', () async {
      final violations = await _run({'lib/a.dart': 'void foo() {}\n'});
      expect(violations.clear, throwsUnsupportedError);
    });

    test('allows a top-level main in lib/', () async {
      expect(await _run({'lib/main.dart': 'void main() {}\n'}), isEmpty);
    });

    test('runs only parse-error on files with syntax errors', () async {
      final violations = await _run({'lib/a.dart': 'void foo() {}\nclass {\n'});
      expect(violations.map((v) => v.rule), ['parse-error']);
    });

    group('parse-error', () {
      test('reports one violation at the first error', () async {
        final violations = await _run({'lib/a.dart': 'class A {\n'});
        final violation = violations.single;
        expect(violation.id, 'parse-error:lib/a.dart');
        expect(violation.severity, Severity.error);
        expect(violation.message, startsWith('Syntax error: '));
        expect(violation.message, isNot(contains('more)')));
        expect(violation.docs, const RuleDocs('parse-error').url);
      });

      test('mentions how many more errors there are', () async {
        final violations = await _run({
          'lib/a.dart': 'class A { void f( }\nclass {\n',
        });
        expect(violations.single.message, matches(r'\(and \d+ more\)$'));
      });

      test('uses the severity from the config', () async {
        final violations = await _run(
          {'lib/a.dart': 'class {\n'},
          config: const Config(rules: [], parseErrorSeverity: Severity.warning),
        );
        expect(violations.single.severity, Severity.warning);
      });

      test('is an error by default', () async {
        final violations = await _run({
          'lib/a.dart': 'class {\n',
        }, config: const Config(rules: []));
        expect(violations.single.severity, Severity.error);
      });
    });

    test('sorts by path, line and column', () async {
      final violations = await _run({
        'lib/b.dart': 'void b() {}\n',
        'lib/a.dart': 'void a2() {}\nvoid a1() {} void a3() {}\n',
      });
      expect(violations.map((v) => v.id.split(':').last), [
        'a2',
        'a1',
        'a3',
        'b',
      ]);
    });

    test('keeps the rule order for findings at the same position', () async {
      final violations = await _run(
        {'lib/a.dart': 'void a() {}\n'},
        config: const Config(
          rules: [
            ConfiguredRule(_RepeatRule('first'), Severity.error),
            ConfiguredRule(_RepeatRule('second'), Severity.error),
          ],
        ),
      );
      expect(violations.map((v) => v.message), [
        for (final rule in ['first', 'second'])
          for (var i = 0; i < 20; i++) '$rule $i',
      ]);
    });

    test('runs only the rules enabled in the config', () async {
      final violations = await _run({
        'lib/a.dart': 'void foo() {}\n',
        'lib/b.dart': 'class {\n',
      }, config: const Config(rules: []));
      expect(violations.map((v) => v.rule), ['parse-error']);
    });

    for (final severity in Severity.values) {
      test('uses the ${severity.name} severity from the config', () async {
        final violations = await _run(
          {'lib/a.dart': 'void foo() {}\n'},
          config: Config(
            rules: [ConfiguredRule(const TopLevelFunctionRule(), severity)],
          ),
        );
        expect(violations.single.severity, equals(severity));
      });
    }

    test('skips files excluded by the config', () async {
      final violations = await _run(
        {
          'lib/a.dart': 'void foo() {}\n',
          'lib/legacy/b.dart': 'void foo() {}\n',
        },
        config: Config(
          rules: Config.recommended(RuleSet(Recommended.rules)).rules,
          exclude: [Glob('lib/legacy/**')],
        ),
      );
      expect(violations.map((v) => v.path), ['lib/a.dart']);
    });

    test('checks each package with its own config', () async {
      final violations = await const Engine().run(
        tree: MemorySourceTree({
          'lib/root.dart': 'void root() {}\n',
          'packages/a/lib/a.dart': 'void a() {}\nfinal x = 1;\n',
          'packages/a/lib/legacy/old.dart': 'void old() {}\n',
          'packages/b/lib/b.dart': 'void b() {}\n',
          'packages/b/test/b_test.dart': 'void t() {}\n',
        }),
        packages: [
          Package(
            path: '',
            config: Config.recommended(RuleSet(Recommended.rules)),
          ),
          Package(
            path: 'packages/a',
            config: Config(
              rules: const [
                ConfiguredRule(TopLevelFunctionRule(), Severity.warning),
              ],
              exclude: [Glob('lib/legacy/**')],
              root: 'packages/a',
            ),
          ),
          Package(
            path: 'packages/b',
            config: Config.recommended(RuleSet(Recommended.rules)),
          ),
        ],
      );
      expect(
        violations.map((v) => '${v.id} ${v.severity.name}'),
        equals([
          'top-level-function:lib/root.dart:root error',
          'top-level-function:packages/a/lib/a.dart:a warning',
          'top-level-function:packages/b/lib/b.dart:b error',
        ]),
      );
    });

    test('runs injected rules with their configured severity', () async {
      final violations = await const Engine().run(
        tree: MemorySourceTree({'packages/a/lib/a.dart': 'class A {}\n'}),
        packages: [
          const Package(
            path: 'packages/a',
            config: Config(
              rules: [ConfiguredRule(_FileRule(), Severity.warning)],
            ),
          ),
        ],
      );
      expect(violations.single.id, 'file:packages/a/lib/a.dart');
      expect(violations.single.severity, Severity.warning);
      expect(violations.single.message, 'File lib/a.dart.');
      expect(violations.single.docs, isNull);
    });

    test('links violations of built-in rules to their docs', () async {
      final violations = await _run({'lib/a.dart': 'void foo() {}\n'});
      expect(violations.single.docs, const RuleDocs('top-level-function').url);
    });

    test('does not check files a rule skips', () async {
      final violations = await _run(
        {'lib/a.dart': 'class A {}\n'},
        config: const Config(
          rules: [ConfiguredRule(_FileRule(skips: true), Severity.error)],
        ),
      );
      expect(violations, isEmpty);
    });

    test("resolves imports of the package's own name", () async {
      final violations = await const Engine().run(
        tree: MemorySourceTree({
          'packages/app/lib/a.dart':
              "import 'package:app/src/b.dart';\n"
              "import 'package:other/c.dart';\n",
        }),
        packages: [
          const Package(
            path: 'packages/app',
            name: 'app',
            config: Config(
              rules: [ConfiguredRule(_ImportRule(), Severity.error)],
            ),
          ),
        ],
      );
      expect(violations.map((v) => v.message), [
        'packages/app/lib/src/b.dart',
        'null',
      ]);
    });

    group('ignore comments', () {
      test('turn off the rule on the next line', () async {
        final violations = await _run({
          'lib/a.dart': '''
class A {
  // ignore: static-method
  static void a() {}
  static void b() {}
}
''',
        });
        expect(violations.map((v) => v.id), ['static-method:lib/a.dart:A.b']);
      });

      test('turn off the rule at the end of the line', () async {
        final violations = await _run({
          'lib/a.dart': '''
class A {
  static void a() {} // ignore: static-method
  static void b() {}
}
''',
        });
        expect(violations.map((v) => v.id), ['static-method:lib/a.dart:A.b']);
      });

      test('turn off only the rules they name', () async {
        final violations = await _run({
          'lib/a.dart': '''
// ignore: avoid_print, static-method
void foo() {}
''',
        });
        expect(violations.map((v) => v.id), [
          'top-level-function:lib/a.dart:foo',
        ]);
      });

      test('accept underscores in place of hyphens', () async {
        final violations = await _run({
          'lib/a.dart': '''
// ignore_for_file: static_method, avoid_print
class C {
  static void a() {}
}

void foo() {} // ignore: top_level_function
void bar() {}
''',
        });
        expect(violations.map((v) => v.id), [
          'top-level-function:lib/a.dart:bar',
        ]);
      });

      test('leave the ids of the others when code is added', () async {
        const source = 'void foo() {}\nvoid foo() {}\n';
        final before = await _run({'lib/a.dart': source});
        final after = await _run({
          'lib/a.dart': 'void foo() {} // ignore: top-level-function\n$source',
        });
        expect(before.map((v) => v.id), [
          'top-level-function:lib/a.dart:foo',
          'top-level-function:lib/a.dart:foo#2',
        ]);
        expect(after.map((v) => v.id), before.map((v) => v.id));
      });

      test('turn off every finding of the rule on the line', () async {
        final violations = await _run({
          'lib/a.dart':
              'void foo() {} void bar() {} // ignore: top-level-function\n',
        });
        expect(violations, isEmpty);
      });

      test('skip text after the ids', () async {
        final violations = await _run({
          'lib/a.dart': '''
class A {
  // ignore: static-method // a framework requires it
  static void a() {}
}
''',
        });
        expect(violations, isEmpty);
      });

      test('do not apply above an annotation or a doc comment', () async {
        final violations = await _run({
          'lib/a.dart': '''
class A {
  // ignore: static-method
  @Deprecated('old')
  static void a() {}

  // ignore: static-method
  /// Does b.
  static void b() {}
}
''',
        });
        expect(violations.map((v) => v.id), [
          'static-method:lib/a.dart:A.a',
          'static-method:lib/a.dart:A.b',
        ]);
      });

      test('do not run a rule turned off in the whole file', () async {
        final violations = await _run(
          {'lib/a.dart': '// ignore_for_file: throws\nvoid f() {}\n'},
          config: const Config(
            rules: [ConfiguredRule(_ThrowingRule(), Severity.error)],
          ),
        );
        expect(violations, isEmpty);
      });

      test('number ids as if ignored findings were not there', () async {
        final violations = await _run({
          'lib/a.dart': '''
void foo() {} // ignore: top-level-function
void foo() {}
''',
        });
        expect(violations.map((v) => v.id), [
          'top-level-function:lib/a.dart:foo',
        ]);
      });

      test('turn off a rule in the whole file with ignore_for_file', () async {
        final violations = await _run({
          'lib/a.dart': '''
class A {
  static void a() {}
}
void foo() {}
// ignore_for_file: static-method
class B {
  static void b() {}
}
''',
          'lib/b.dart': 'class C {\n  static void c() {}\n}\n',
        });
        expect(violations.map((v) => v.id), [
          'top-level-function:lib/a.dart:foo',
          'static-method:lib/b.dart:C.c',
        ]);
      });

      test('cannot turn off parse-error in the whole file', () async {
        final violations = await _run({
          'lib/a.dart': '''
// ignore_for_file: parse-error
class {
''',
        });
        expect(violations.map((v) => v.rule), ['parse-error']);
      });

      test('cannot turn off parse-error with underscores', () async {
        final violations = await _run({
          'lib/a.dart': '''
// ignore_for_file: parse_error
// ignore: parse_error
class {
''',
        });
        expect(violations.map((v) => v.rule), ['parse-error']);
      });

      test('cannot turn off parse-error', () async {
        final violations = await _run({
          'lib/a.dart': '''
// ignore: parse-error
class {
''',
        });
        expect(violations.map((v) => v.rule), ['parse-error']);
      });
    });

    group('package rules', () {
      Future<List<Violation>> runPackage(
        Map<String, String> files,
        List<PackageFinding> findings, {
        List<ConfiguredRule> rules = const [],
        List<Glob>? generated,
      }) => _run(
        files,
        config: Config(
          rules: rules,
          generated: generated,
          packageRules: [
            ConfiguredPackageRule(
              _PackageFindingsRule(findings),
              Severity.warning,
            ),
          ],
        ),
      );

      Config reporting(List<PackageFinding> findings) => Config(
        rules: const [],
        packageRules: [
          ConfiguredPackageRule(_PackageFindingsRule(findings), Severity.error),
        ],
      );

      PackageFinding at(String path, int line, {String? symbol}) =>
          PackageFinding(
            path: path,
            line: line,
            column: 1,
            message: '$path:$line',
            symbol: symbol,
          );

      test('report violations with ids, numbered in the file', () async {
        final violations = await runPackage(
          {'lib/a.dart': 'class A {}\n', 'pubspec.yaml': 'name: a\n'},
          [
            const PackageFinding.file('pubspec.yaml', message: 'm'),
            at('lib/a.dart', 1, symbol: 'A'),
            at('lib/a.dart', 1, symbol: 'A'),
            at('lib/a.dart', 1),
          ],
        );
        expect(
          violations.map((v) => v.id),
          equals([
            'package:lib/a.dart:A',
            'package:lib/a.dart:A#2',
            'package:lib/a.dart',
            'package:pubspec.yaml',
          ]),
        );
        final first = violations.first;
        expect(first.rule, equals('package'));
        expect(first.severity, equals(Severity.warning));
        expect((first.line, first.column), equals((1, 1)));
        expect(first.message, equals('lib/a.dart:1'));
        expect(first.docs, isNull);
      });

      test('sort with the violations of rules, which come first', () async {
        final violations = await runPackage(
          {'lib/a.dart': 'class A {}\n\n', 'lib/b.dart': 'class B {}\n'},
          [at('lib/b.dart', 1), at('lib/a.dart', 2), at('lib/a.dart', 1)],
          rules: const [ConfiguredRule(_FileRule(), Severity.error)],
        );
        expect(
          violations.map((v) => '${v.rule} ${v.path}:${v.line}'),
          equals([
            'file lib/a.dart:1',
            'package lib/a.dart:1',
            'package lib/a.dart:2',
            'file lib/b.dart:1',
            'package lib/b.dart:1',
          ]),
        );
      });

      test('keep their order at the same position', () async {
        final violations = await _run(
          {'lib/a.dart': ''},
          config: Config(
            rules: const [],
            packageRules: [
              for (final id in ['first', 'second'])
                ConfiguredPackageRule(
                  _PackageFindingsRule([
                    for (var i = 0; i < 20; i++)
                      PackageFinding(
                        path: 'lib/a.dart',
                        line: 1,
                        column: 1,
                        message: '$id $i',
                      ),
                  ], id: id),
                  Severity.error,
                ),
            ],
          ),
        );
        expect(
          violations.map((v) => v.message),
          equals([
            for (final id in ['first', 'second'])
              for (var i = 0; i < 20; i++) '$id $i',
          ]),
        );
      });

      test('report in files that are not checked', () async {
        final violations = await runPackage(
          {'test/a_test.dart': 'void main() {}\n', 'README.md': '# a\n'},
          [at('test/a_test.dart', 1), at('README.md', 1)],
        );
        expect(
          violations.map((v) => v.path),
          equals(['README.md', 'test/a_test.dart']),
        );
      });

      test('run once for each package, which they see', () async {
        final rule = _PackageFindingsRule(const []);
        final config = Config(
          rules: const [],
          packageRules: [ConfiguredPackageRule(rule, Severity.error)],
        );
        await const Engine().run(
          tree: MemorySourceTree({'packages/a/lib/a.dart': ''}),
          packages: [
            Package(path: '', config: config),
            Package(path: 'packages/a', name: 'a', config: config),
          ],
        );
        expect(
          rule.checked.map((p) => (p.path, p.name)),
          equals([('', null), ('packages/a', 'a')]),
        );
      });

      test('report in a package that is not the root', () async {
        final violations = await const Engine().run(
          tree: MemorySourceTree({'packages/a/lib/a.dart': 'class A {}\n'}),
          packages: [
            Package(
              path: 'packages/a',
              name: 'a',
              config: reporting([at('packages/a/lib/a.dart', 1, symbol: 'A')]),
            ),
          ],
        );
        expect(
          violations.map((v) => (v.id, v.path)),
          equals([
            ('package:packages/a/lib/a.dart:A', 'packages/a/lib/a.dart'),
          ]),
        );
      });

      test('are turned off by an ignore comment on their line', () async {
        final violations = await runPackage(
          {'lib/a.dart': '// ignore: package\nclass A {}\nclass B {}\n'},
          [at('lib/a.dart', 2, symbol: 'A'), at('lib/a.dart', 3, symbol: 'A')],
        );
        expect(violations.map((v) => v.id), equals(['package:lib/a.dart:A']));
        expect(violations.single.line, equals(3));
      });

      test('are turned off by an ignore_for_file comment', () async {
        final violations = await runPackage(
          {'test/a_test.dart': '// ignore_for_file: package\n'},
          [at('test/a_test.dart', 1)],
        );
        expect(violations, isEmpty);
      });

      test('are kept by a comment in a file that is not Dart', () async {
        final violations = await runPackage(
          {'README.md': '// ignore: package\n\n'},
          [at('README.md', 2)],
        );
        expect(violations.map((v) => v.id), equals(['package:README.md']));
      });

      test('only read the Dart files they report', () async {
        final tree = MemorySourceTree({
          'lib/a.dart': '',
          'test/a_test.dart': '',
          'test/b_test.dart': '',
          'README.md': '',
        });
        await const Engine().run(
          tree: tree,
          packages: [
            Package(
              path: '',
              config: reporting([
                at('lib/a.dart', 1),
                at('test/a_test.dart', 1),
                at('README.md', 1),
              ]),
            ),
          ],
        );
        expect(tree.reads, equals(['lib/a.dart', 'test/a_test.dart']));
      });

      test('read a file that is not checked once', () async {
        final tree = MemorySourceTree({'test/a_test.dart': '\n'});
        final violations = await const Engine().run(
          tree: tree,
          packages: [
            Package(
              path: '',
              config: reporting([
                at('test/a_test.dart', 1),
                at('test/a_test.dart', 2),
              ]),
            ),
          ],
        );
        expect(violations, hasLength(2));
        expect(tree.reads, equals(['test/a_test.dart']));
      });

      test('ask once whether a file that is not checked exists', () async {
        final tree = _ExistsTree({'lib/a.dart': '', 'README.md': '\n'});
        final violations = await const Engine().run(
          tree: tree,
          packages: [
            Package(
              path: '',
              config: reporting([
                at('lib/a.dart', 1),
                at('README.md', 1),
                at('README.md', 2),
                at('lib/b.dart', 1),
                at('lib/b.dart', 2),
              ]),
            ),
          ],
        );
        expect(violations, hasLength(3));
        expect(tree.asked, equals(['README.md', 'lib/b.dart']));
      });

      test('are dropped in excluded files', () async {
        final violations = await _run(
          {'lib/a.dart': '', 'lib/legacy/b.dart': ''},
          config: Config(
            rules: const [],
            packageRules: [
              ConfiguredPackageRule(
                _PackageFindingsRule([
                  at('lib/a.dart', 1),
                  at('lib/legacy/b.dart', 1),
                ]),
                Severity.error,
              ),
            ],
            exclude: [Glob('lib/legacy/**')],
          ),
        );
        expect(violations.map((v) => v.path), equals(['lib/a.dart']));
      });

      test('are dropped in generated files', () async {
        final violations = await runPackage(
          {'lib/a.dart': '', 'lib/a.g.dart': '', 'test/b.mocks.dart': ''},
          [
            at('lib/a.dart', 1),
            at('lib/a.g.dart', 1),
            at('test/b.mocks.dart', 1),
          ],
        );
        expect(violations.map((v) => v.path), equals(['lib/a.dart']));
      });

      test('are dropped in files with a generated header', () async {
        const header = '// GENERATED CODE - DO NOT MODIFY BY HAND\n';
        final violations = await runPackage(
          {
            'lib/a.dart': '',
            'lib/b.dart': header,
            'test/c_test.dart': header,
            'README.md': header,
          },
          [
            at('lib/a.dart', 1),
            at('lib/b.dart', 1),
            at('test/c_test.dart', 1),
            at('test/c_test.dart', 2),
            at('README.md', 1),
          ],
        );
        expect(
          violations.map((v) => v.path),
          equals(['README.md', 'lib/a.dart']),
        );
      });

      test('are dropped in files the generated globs match', () async {
        final violations = await runPackage(
          {'lib/a.dart': '', 'test/b.mocks.dart': '', 'test/c.dart': ''},
          [
            at('lib/a.dart', 1),
            at('test/b.mocks.dart', 1),
            at('test/c.dart', 1),
          ],
          generated: [Glob('test/c.dart')],
        );
        expect(
          violations.map((v) => v.path),
          equals(['lib/a.dart', 'test/b.mocks.dart']),
        );
      });

      test('are kept only in the files of their scope', () async {
        final findings = [
          at('lib/a.dart', 1),
          at('pubspec.yaml', 1),
          at('test/a_test.dart', 1),
        ];
        const files = {
          'lib/a.dart': '',
          'pubspec.yaml': '',
          'test/a_test.dart': '',
        };
        Future<List<String>> paths(RuleScope scope) async => [
          for (final violation in await _run(
            files,
            config: Config(
              rules: const [],
              packageRules: [
                ConfiguredPackageRule(
                  _PackageFindingsRule(findings),
                  Severity.warning,
                  scope: scope,
                ),
              ],
            ),
          ))
            violation.path,
        ];

        expect(await paths(const RuleScope()), [
          'lib/a.dart',
          'pubspec.yaml',
          'test/a_test.dart',
        ]);
        expect(await paths(RuleScope(exclude: [Glob('pubspec.yaml')])), [
          'lib/a.dart',
          'test/a_test.dart',
        ]);
        expect(await paths(RuleScope(files: [Glob('test/**')])), [
          'test/a_test.dart',
        ]);
      });

      test('are dropped in files the tree lacks', () async {
        final violations = await runPackage(
          {'lib/a.dart': ''},
          [at('lib/b.dart', 1), at('pubspec.yaml', 1), at('lib/a.dart', 1)],
        );
        expect(violations.map((v) => v.path), equals(['lib/a.dart']));
      });

      test('are dropped in checked files with syntax errors', () async {
        final violations = await runPackage(
          {'lib/a.dart': 'class {\n', 'test/a_test.dart': 'class {\n'},
          [at('lib/a.dart', 1), at('test/a_test.dart', 1)],
        );
        expect(
          violations.map((v) => '${v.rule} ${v.path}'),
          equals(['parse-error lib/a.dart', 'package test/a_test.dart']),
        );
      });

      test('throw a StateError for a path outside the package', () async {
        final rule = _PackageFindingsRule([at('lib/b.dart', 1)]);
        await expectLater(
          const Engine().run(
            tree: MemorySourceTree({'lib/b.dart': '', 'packages/a/a': ''}),
            packages: [
              Package(
                path: 'packages/a',
                config: Config(
                  rules: const [],
                  packageRules: [ConfiguredPackageRule(rule, Severity.error)],
                ),
              ),
            ],
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              '`package` reported `lib/b.dart`, which is outside the '
                  'package at `packages/a`.',
            ),
          ),
        );
      });

      test('throw a StateError for a path in a nested package', () async {
        await expectLater(
          const Engine().run(
            tree: MemorySourceTree({'packages/a/lib/a.dart': ''}),
            packages: [
              Package(
                path: '',
                config: reporting([at('packages/a/lib/a.dart', 1)]),
              ),
              const Package(
                path: 'packages/a',
                config: Config(rules: []),
              ),
            ],
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              '`package` reported `packages/a/lib/a.dart`, which is in the '
                  'nested package at `packages/a`.',
            ),
          ),
        );
      });

      test('throw a StateError for a path that is not normalized', () async {
        await expectLater(
          runPackage({'lib/a.dart': ''}, [at('lib/./a.dart', 1)]),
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
    });
  });
}
