import 'dart:io';

import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;
import 'package:vaixell/vaixell.dart';

import '../../helpers/git_repo.dart';
import '../../helpers/memory_source_tree.dart';

/// Reports the start of `pubspec.yaml` and of `lib/a.dart`.
final class const _PackageRule() extends PackageRule {
  @override
  String get id => 'package';

  @override
  List<PackageFinding> check(DartPackage package) => const [
    PackageFinding.file('pubspec.yaml', message: 'pubspec'),
    PackageFinding.file('lib/a.dart', message: 'a'),
  ];
}

void main() {
  group(Check, () {
    Future<Report> check({
      List<String> paths = const [],
      String? gitDiff,
      String? baseline,
      String? root,
    }) => Check(rules: Recommended.rules, root: root ?? d.sandbox)(
      paths: paths,
      gitDiff: gitDiff,
      baseline: baseline,
    );

    List<String> ids(List<Violation> violations) => [
      for (final v in violations) v.id,
    ];

    Future<void> writeLib(Map<String, String> files) => d.dir('lib', [
      for (final MapEntry(:key, :value) in files.entries) d.file(key, value),
    ]).create();

    group('full', () {
      test('reports every violation', () async {
        await writeLib({'a.dart': 'void foo() {}\n'});
        final report = await check();
        expect(report.mode, equals(ReportMode.full));
        expect(ids(report.violations), ['top-level-function:lib/a.dart:foo']);
        expect(report.diff, isNull);
      });

      test('reports nothing for a clean package', () async {
        await writeLib({'main.dart': 'void main() {}\n'});
        expect((await check()).violations, isEmpty);
      });

      test('applies the config severities', () async {
        await writeLib({'a.dart': 'void foo() {}\n'});
        await d
            .file(
              'analysis_options.yaml',
              'vaixell:\n  rules:\n    top-level-function: warning\n',
            )
            .create();
        final [violation] = (await check()).violations;
        expect(violation.severity, equals(Severity.warning));
      });

      test('skips the files that analyzer: exclude: lists', () async {
        await d.dir('lib/src', [
          d.dir('generated', [d.file('l10n.dart', 'void lookup() {}\n')]),
          d.file('legacy.dart', 'void legacy() {}\n'),
          d.file('a.dart', 'void foo() {}\n'),
        ]).create();
        await d
            .file(
              'analysis_options.yaml',
              'analyzer:\n'
                  '  exclude:\n'
                  '    - lib/src/generated/*\n'
                  '    - "**/*.pb.dart"\n'
                  'vaixell:\n'
                  '  include: recommended\n'
                  '  exclude: [lib/src/legacy.dart]\n',
            )
            .create();
        expect(ids((await check()).violations), [
          'top-level-function:lib/src/a.dart:foo',
        ]);
      });

      test('checks the directories and rule files of the config', () async {
        await writeLib({'a.dart': 'void foo() {}\n'});
        await d.dir('routes', [
          d.file('index.dart', 'void onRequest() {}\n'),
          d.file('_middleware.dart', 'void middleware() {}\n'),
        ]).create();
        await d.dir('test', [
          d.file('a_test.dart', 'class A {\n  static void helper() {}\n}\n'),
        ]).create();
        await d
            .file(
              'analysis_options.yaml',
              'vaixell:\n'
                  '  directories: [lib, routes]\n'
                  '  rules:\n'
                  '    top-level-function:\n'
                  '      exclude: [routes/_middleware.dart]\n'
                  '    static-method:\n'
                  '      files: [test/**]\n',
            )
            .create();
        expect(ids((await check()).violations), [
          'top-level-function:lib/a.dart:foo',
          'top-level-function:routes/index.dart:onRequest',
          'static-method:test/a_test.dart:A.helper',
        ]);
      });

      test('throws a $ConfigException on an invalid config', () async {
        await d
            .file('analysis_options.yaml', 'vaixell:\n  rulez: {}\n')
            .create();
        await expectLater(check(), throwsA(isA<ConfigException>()));
      });

      test('reads the files from the given tree', () async {
        final tree = MemorySourceTree({'lib/c.dart': 'void c() {}\n'});
        final report = await Check(
          rules: Recommended.rules,
          root: d.sandbox,
          tree: tree,
        )();
        expect(ids(report.violations), ['top-level-function:lib/c.dart:c']);
      });
    });

    group('discovery', () {
      setUp(() async {
        await d.file('pubspec.yaml', '''
name: w
workspace:
  - packages/a
  - packages/b
''').create();
        await d
            .file(
              'analysis_options.yaml',
              'vaixell:\n  rules:\n    top-level-variable: off\n',
            )
            .create();
        await writeLib({'root.dart': 'void root() {}\n'});
        await d.dir('packages/a', [
          d.file('pubspec.yaml', 'name: a\n'),
          d.file(
            'analysis_options.yaml',
            'vaixell:\n  rules:\n    top-level-function: off\n',
          ),
          d.dir('lib', [d.file('a.dart', 'void a() {}\nfinal x = 1;\n')]),
        ]).create();
        await d.dir('packages/b', [
          d.file('pubspec.yaml', 'name: b\n'),
          d.file('analysis_options.yaml', 'include: package:lints/core.yaml\n'),
          d.dir('lib', [d.file('b.dart', 'void b() {}\nfinal y = 1;\n')]),
        ]).create();
      });

      test('checks every workspace member with its nearest config', () async {
        final report = await check();
        expect(
          ids(report.violations),
          equals([
            'top-level-function:lib/root.dart:root',
            'top-level-variable:packages/a/lib/a.dart:x',
            'top-level-function:packages/b/lib/b.dart:b',
          ]),
        );
      });

      test('explicit paths override discovery', () async {
        final paths = ['packages/b', 'packages/b/', './packages/b'];
        final report = await check(paths: paths);
        expect(
          ids(report.violations),
          equals(['top-level-function:packages/b/lib/b.dart:b']),
        );
      });

      test('. checks only the root package', () async {
        final report = await check(paths: ['.']);
        expect(
          ids(report.violations),
          equals(['top-level-function:lib/root.dart:root']),
        );
      });

      test('compares workspace members with git-diff', () async {
        await gitInit(d.sandbox);
        await gitCommitAll(d.sandbox);
        await d.dir('packages/b/lib', [
          d.file('b.dart', 'final y = 1;\nvoid added() {}\n'),
        ]).create();
        await d.dir('packages/c', [
          d.file('pubspec.yaml', 'name: c\n'),
          d.dir('lib', [d.file('c.dart', 'void c() {}\n')]),
        ]).create();
        await d.file('pubspec.yaml', '''
name: w
workspace:
  - packages/a
  - packages/b
  - packages/c
''').create();

        final report = await check(gitDiff: 'main');
        expect(
          ids(report.reported),
          equals([
            'top-level-function:packages/b/lib/b.dart:added',
            'top-level-function:packages/c/lib/c.dart:c',
          ]),
        );
        expect(
          report.diff!.fixed,
          equals(['top-level-function:packages/b/lib/b.dart:b']),
        );
      });

      test('throws a $ConfigException on an invalid workspace', () async {
        await d.file('pubspec.yaml', 'workspace:\n  - packages/c\n').create();
        await expectLater(check(), throwsA(isA<ConfigException>()));
      });

      test('throws a $ConfigException with the member config path', () async {
        await d
            .file('packages/b/analysis_options.yaml', 'vaixell:\n  bad: 1\n')
            .create();
        await expectLater(
          check(),
          throwsA(
            isA<ConfigException>().having(
              (e) => '$e',
              'message',
              startsWith(
                'packages/b/analysis_options.yaml:2:3: Unknown key `bad`',
              ),
            ),
          ),
        );
      });
    });

    group('baseline', () {
      setUp(() => writeLib({'a.dart': 'void foo() {}\nvoid bar() {}\n'}));

      test('a fresh baseline suppresses everything', () async {
        await WriteBaseline(rules: Recommended.rules, root: d.sandbox)(
          'baseline.json',
        );
        final report = await check(baseline: 'baseline.json');
        expect(report.mode, equals(ReportMode.baseline));
        expect(report.violations, hasLength(2));
        expect(report.reported, isEmpty);
        expect(report.diff!.fixed, isEmpty);
      });

      test('reports new violations and stale entries', () async {
        await WriteBaseline(rules: Recommended.rules, root: d.sandbox)(
          'baseline.json',
        );
        await writeLib({'a.dart': 'void foo() {}\nvoid baz() {}\n'});
        final report = await check(baseline: 'baseline.json');
        expect(ids(report.reported), ['top-level-function:lib/a.dart:baz']);
        expect(report.diff!.fixed, ['top-level-function:lib/a.dart:bar']);
      });

      test('works for files outside lib', () async {
        await d
            .file(
              'analysis_options.yaml',
              'vaixell:\n  directories: [routes]\n',
            )
            .create();
        await d.dir('routes', [
          d.file('index.dart', 'void onRequest() {}\n'),
        ]).create();
        await WriteBaseline(rules: Recommended.rules, root: d.sandbox)(
          'baseline.json',
        );
        await d.dir('routes', [
          d.file('index.dart', 'void onRequest() {}\nvoid added() {}\n'),
        ]).create();
        final report = await check(baseline: 'baseline.json');
        expect(ids(report.reported), [
          'top-level-function:routes/index.dart:added',
        ]);
      });

      test('suppresses package rule violations', () async {
        const rules = [...Recommended.rules, _PackageRule()];
        await d.file('pubspec.yaml', 'name: a\n').create();
        final baseline = await WriteBaseline(rules: rules, root: d.sandbox)(
          'baseline.json',
        );
        expect(
          baseline.ids,
          containsAll(['package:pubspec.yaml', 'package:lib/a.dart']),
        );
        final report = await Check(rules: rules, root: d.sandbox)(
          baseline: 'baseline.json',
        );
        expect(ids(report.violations), contains('package:pubspec.yaml'));
        expect(report.reported, isEmpty);
      });

      test('throws a $BaselineException for a missing baseline', () async {
        await expectLater(
          check(baseline: 'missing.json'),
          throwsA(
            isA<BaselineException>().having(
              (e) => e.message,
              'message',
              endsWith('missing.json` not found.'),
            ),
          ),
        );
      });

      test('throws a $BaselineException for a malformed baseline', () async {
        await d.file('baseline.json', '{"violations": []}').create();
        await expectLater(
          check(baseline: 'baseline.json'),
          throwsA(isA<BaselineException>()),
        );
      });
    });

    group('git-diff', () {
      setUp(() async {
        await gitInit(d.sandbox);
        await writeLib({'a.dart': 'void old() {}\nvoid kept() {}\n'});
        await gitCommitAll(d.sandbox);
        await git(d.sandbox, ['checkout', '-q', '-b', 'feature']);
      });

      test('reports added and fixed violations', () async {
        await File(d.path('lib/a.dart'))
            .writeAsString('// Moved down.\nvoid kept() {}\nvoid added() {}\n');
        await gitCommitAll(d.sandbox);

        final report = await check(gitDiff: 'main');
        expect(report.mode, equals(ReportMode.diff));
        expect(ids(report.reported), ['top-level-function:lib/a.dart:added']);
        expect(report.diff!.fixed, ['top-level-function:lib/a.dart:old']);
      });

      test('works for files outside lib', () async {
        await d
            .file(
              'analysis_options.yaml',
              'vaixell:\n  directories: [routes]\n',
            )
            .create();
        await d.dir('routes', [
          d.file('index.dart', 'void onRequest() {}\n'),
        ]).create();
        await gitCommitAll(d.sandbox);
        await File(d.path('routes/index.dart'))
            .writeAsString('void added() {}\n');

        final report = await check(gitDiff: 'HEAD');
        expect(ids(report.reported), [
          'top-level-function:routes/index.dart:added',
        ]);
        expect(report.diff!.fixed, [
          'top-level-function:routes/index.dart:onRequest',
        ]);
      });

      test('compares against the merge-base, not the tip of the ref', () async {
        await git(d.sandbox, ['checkout', '-q', 'main']);
        await writeLib({'b.dart': 'void onMain() {}\n'});
        await gitCommitAll(d.sandbox);
        await git(d.sandbox, ['checkout', '-q', 'feature']);

        final report = await check(gitDiff: 'main');
        expect(report.reported, isEmpty);
        expect(report.diff!.fixed, isEmpty);
      });

      test('counts uncommitted and untracked changes as head', () async {
        await writeLib({'b.dart': 'void untracked() {}\n'});
        final report = await check(gitDiff: 'main');
        expect(
          ids(report.reported),
          equals(['top-level-function:lib/b.dart:untracked']),
        );
      });

      test('uses the head config for both sides', () async {
        await d
            .file(
              'analysis_options.yaml',
              'vaixell:\n  rules:\n    top-level-function: off\n',
            )
            .create();
        final report = await check(gitDiff: 'main');
        expect(report.violations, isEmpty);
        expect(report.diff!.fixed, isEmpty);
      });

      test('works for a package in a subdirectory', () async {
        await d.dir('pkg', [
          d.dir('lib', [d.file('a.dart', 'void old() {}\n')]),
        ]).create();
        await gitCommitAll(d.sandbox);
        await d.dir('pkg/lib', [
          d.file('a.dart', 'void added() {}\n'),
        ]).create();

        final report = await check(gitDiff: 'HEAD', root: d.path('pkg'));
        expect(ids(report.reported), ['top-level-function:lib/a.dart:added']);
        expect(report.diff!.fixed, ['top-level-function:lib/a.dart:old']);
      });

      test('compares package rule violations', () async {
        await d.file('pubspec.yaml', 'name: a\n').create();
        await writeLib({'a.dart': '// ignore_for_file: package\n'});
        await gitCommitAll(d.sandbox);
        await writeLib({'a.dart': '\n'});

        final report = await Check(
          rules: const [_PackageRule()],
          root: d.sandbox,
        )(gitDiff: 'HEAD');
        expect(
          ids(report.violations),
          equals(['package:lib/a.dart', 'package:pubspec.yaml']),
        );
        expect(ids(report.reported), equals(['package:lib/a.dart']));
        expect(report.diff!.fixed, isEmpty);
      });

      test('reports a package rule violation as fixed', () async {
        await d.file('pubspec.yaml', 'name: a\n').create();
        await gitCommitAll(d.sandbox);
        await writeLib({'a.dart': '// ignore_for_file: package\n'});

        final report = await Check(
          rules: const [_PackageRule()],
          root: d.sandbox,
        )(gitDiff: 'HEAD');
        expect(report.reported, isEmpty);
        expect(report.diff!.fixed, equals(['package:lib/a.dart']));
      });

      test('reports a package rule violation in a file added since', () async {
        await d.file('pubspec.yaml', 'name: a\n').create();

        final report = await Check(
          rules: const [_PackageRule()],
          root: d.sandbox,
        )(gitDiff: 'HEAD');
        expect(ids(report.reported), equals(['package:pubspec.yaml']));
        expect(report.diff!.fixed, isEmpty);
      });

      test('suppresses the baseline ids', () async {
        await writeLib({
          'a.dart': 'void kept() {}\n',
          'b.dart': 'void known() {}\nvoid added() {}\n',
        });
        await d
            .file(
              'baseline.json',
              '{"schemaVersion": 1, "violations": '
                  '["top-level-function:lib/b.dart:known"]}',
            )
            .create();

        final report = await check(gitDiff: 'main', baseline: 'baseline.json');
        expect(report.mode, equals(ReportMode.diff));
        expect(ids(report.reported), ['top-level-function:lib/b.dart:added']);
        expect(report.diff!.fixed, ['top-level-function:lib/a.dart:old']);
      });

      test('throws a $GitException for a ref that can not be found', () async {
        await expectLater(
          check(gitDiff: 'origin/main'),
          throwsA(
            isA<GitException>().having(
              (e) => e.message,
              'message',
              startsWith('Could not find the git ref `origin/main`.'),
            ),
          ),
        );
      });

      test('throws a $GitException outside a git repository', () async {
        // The sandbox is a repository, so use a directory outside it.
        final plain = await Directory.systemTemp.createTemp('vaixell_');
        addTearDown(() => plain.delete(recursive: true));
        await expectLater(
          check(gitDiff: 'main', root: plain.path),
          throwsA(isA<GitException>()),
        );
      });
    });

    test('throws an ArgumentError for a path outside the root', () async {
      await expectLater(check(paths: ['..']), throwsArgumentError);
    });
  });
}
