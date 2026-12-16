import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;
import 'package:vaixell/plugin.dart';
import 'package:vaixell/vaixell.dart';

/// Reports each top-level function, twice when its name starts with `twice`.
final class const _FunctionRule() extends Rule with ChecksDeclarations {
  @override
  String get id => 'function';

  @override
  Finding? checkDeclaration(Declaration declaration) =>
      declaration is TopLevelFunction
      ? Finding.at(declaration, message: 'A function.')
      : null;

  @override
  List<Finding> check(DartFile file) => [
    ...super.check(file),
    for (final declaration in file.declarations)
      if (declaration case TopLevelFunction(:final name)
          when name.startsWith('twice'))
        Finding.at(declaration, message: 'A function.'),
  ];
}

/// Reports the start of each file whose name is in its `names` option.
final _namedFile = RuleFactory('named-file', (options) {
  options.allowOnly({'names'});
  final names = {for (final name in options['names'].asList()) name.asString()};
  return _NamedFileRule(names);
}, defaultSeverity: Severity.warning);

final class const _NamedFileRule(final Set<String> names) extends Rule {
  @override
  String get id => 'named-file';

  @override
  List<Finding> check(DartFile file) => [
    if (names.contains(file.packagePath))
      const Finding(offset: 0, message: 'A named file.'),
  ];
}

/// Reports `pubspec.yaml` of its package.
final class const _PubspecRule() extends PackageRule {
  @override
  String get id => 'pubspec';

  @override
  List<PackageFinding> check(DartPackage package) => [
    PackageFinding.file(
      package.path.isEmpty ? 'pubspec.yaml' : '${package.path}/pubspec.yaml',
      message: 'A pubspec.',
    ),
  ];
}

/// Reports nothing, built from its options.
final _quiet = PackageRuleFactory(
  'quiet',
  (options) => const _QuietRule(),
  defaultSeverity: Severity.info,
);

final class const _QuietRule() extends PackageRule {
  @override
  String get id => 'quiet';

  @override
  List<PackageFinding> check(DartPackage package) => const [];
}

final class _MockStdin extends Mock implements Stdin;

final class _MockStdout extends Mock implements Stdout;

void main() {
  group(Plugin, () {
    final plugin = Plugin([
      const _FunctionRule(),
      _namedFile,
      const _PubspecRule(),
      _quiet,
    ]);

    Map<String, Object?> check(Map<String, Object?> rules) => {
      'protocol': 1,
      'method': 'check',
      'root': d.sandbox,
      'packages': [
        {'path': 'packages/a', 'name': 'a', 'rules': rules},
      ],
    };

    setUp(() async {
      await d.dir('packages/a', [
        d.file('pubspec.yaml', 'name: a\n'),
        d.dir('lib', [
          d.file('a.dart', 'void foo() {}\nvoid twice() {}\n'),
          d.file('broken.dart', 'void (\n'),
        ]),
      ]).create();
    });

    test('describes its rules', () async {
      expect(await plugin.respond({'protocol': 1, 'method': 'describe'}), {
        'protocol': 1,
        'rules': [
          {'id': 'function', 'defaultSeverity': 'error'},
          {'id': 'named-file', 'defaultSeverity': 'warning'},
          {'id': 'pubspec', 'defaultSeverity': 'error'},
          {'id': 'quiet', 'defaultSeverity': 'info'},
        ],
      });
    });

    test('checks the rules a package enables, without syntax errors', () async {
      final response = await plugin.respond(
        check({
          'function': null,
          'named-file': {
            'names': ['lib/a.dart'],
          },
          'pubspec': null,
          'quiet': null,
        }),
      );
      expect(response, {
        'protocol': 1,
        'findings': [
          {
            'rule': 'named-file',
            'path': 'packages/a/lib/a.dart',
            'line': 1,
            'column': 1,
            'message': 'A named file.',
          },
          {
            'rule': 'function',
            'path': 'packages/a/lib/a.dart',
            'line': 1,
            'column': 6,
            'message': 'A function.',
            'symbol': 'foo',
          },
          {
            'rule': 'function',
            'path': 'packages/a/lib/a.dart',
            'line': 2,
            'column': 6,
            'message': 'A function.',
            'symbol': 'twice',
          },
          {
            'rule': 'function',
            'path': 'packages/a/lib/a.dart',
            'line': 2,
            'column': 6,
            'message': 'A function.',
            'symbol': 'twice',
          },
          {
            'rule': 'pubspec',
            'path': 'packages/a/pubspec.yaml',
            'line': 1,
            'column': 1,
            'message': 'A pubspec.',
          },
        ],
        'optionErrors': <Object?>[],
      });
    });

    test('answers option errors with their key, and no findings', () async {
      final response = await plugin.respond(
        check({
          'function': null,
          'named-file': {
            'names': ['lib/a.dart', 3],
          },
        }),
      );
      expect(response, {
        'protocol': 1,
        'findings': <Object?>[],
        'optionErrors': [
          {
            'package': 'packages/a',
            'rule': 'named-file',
            'key': ['names', 1],
            'message': '`names[1]` must be a string.',
          },
        ],
      });
    });

    test('answers an option error of a factory without a key', () async {
      final plugin = Plugin([
        RuleFactory(
          'strict',
          (options) => throw options.error('Never valid.').toConfigError(),
        ),
      ]);
      final response = await plugin.respond(check({'strict': null}));
      expect(response['optionErrors'], [
        {
          'package': 'packages/a',
          'rule': 'strict',
          'key': <Object?>[],
          'message': 'Never valid.',
        },
      ]);
    });

    final errors = {
      'a request that is not an object': (
        <Object?>[],
        'A request is a JSON object.',
      ),
      'another protocol': (
        {'protocol': 2, 'method': 'describe'},
        'The plugin speaks protocol 1 and the request is in 2. Update the one '
            'that is older.',
      ),
      'an unknown method': (
        {'protocol': 1, 'method': 'fix'},
        'Unknown method `fix`.',
      ),
      'a check without a root': (
        {'protocol': 1, 'method': 'check', 'packages': <Object?>[]},
        '`root` must be a String.',
      ),
      'a package that is not an object': (
        {
          'protocol': 1,
          'method': 'check',
          'root': '/',
          'packages': [1],
        },
        'A package is a JSON object.',
      ),
      'an unknown rule': (
        {
          'protocol': 1,
          'method': 'check',
          'root': '/',
          'packages': [
            {
              'path': 'a',
              'rules': {'other': null},
            },
          ],
        },
        'Unknown rule `other`.',
      ),
    };
    for (final MapEntry(key: name, value: (request, message))
        in errors.entries) {
      test('answers $name with an error', () async {
        expect(await plugin.respond(request), {
          'protocol': 1,
          'error': message,
        });
      });
    }

    test('serves one response per line until its input closes', () async {
      final input = StreamController<List<int>>();
      final output = StreamController<List<int>>();
      final lines = output.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList();
      final served = plugin.serve(
        input: input.stream,
        output: IOSink(output.sink),
      );
      input
        ..add(utf8.encode('{"protocol": 1, "method": "describe"}\n\n'))
        ..add(utf8.encode('not json\n'));
      await input.close();
      await served;
      await output.close();
      final [describe, error] = await lines;
      expect(jsonDecode(describe), containsPair('rules', hasLength(4)));
      expect(
        jsonDecode(error),
        containsPair('error', startsWith('The request is not JSON:')),
      );
    });

    test('serves on the standard streams by default', () async {
      final input = _MockStdin();
      final output = _MockStdout();
      when(() => input.transform<String>(utf8.decoder)).thenAnswer(
        (_) => Stream.value('{"protocol": 1, "method": "describe"}\n'),
      );
      when(output.flush).thenAnswer((_) async {});
      await IOOverrides.runZoned(
        plugin.serve,
        stdin: () => input,
        stdout: () => output,
      );
      final [line] = verify(() => output.writeln(captureAny())).captured
          .cast<String>();
      expect(jsonDecode(line), containsPair('rules', hasLength(4)));
    });
  });
}

extension on ConfigException {
  ConfigException toConfigError() =>
      ConfigException(message, path: path, line: line, column: column);
}
