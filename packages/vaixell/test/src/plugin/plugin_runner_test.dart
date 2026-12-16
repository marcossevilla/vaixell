@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;
import 'package:vaixell/vaixell.dart';

/// A `dart` that answers one request with its arguments and directory.
const _fakeDart = r'''
#!/bin/sh
read request
echo "resolving..."
echo "{\"args\": \"$*\", \"cwd\": \"$(pwd)\"}"
''';

/// A plugin, in Dart, that answers each request with [answer].
String _plugin(String answer) =>
    '''
import 'dart:io';

Future<void> main() async {
  await for (final _ in stdin) {
    $answer
  }
}
''';

void main() {
  group(ProcessPluginRunner, () {
    Future<Map<String, Object?>> send(
      PluginSource source, {
      String dart = 'dart',
    }) async {
      final connection = await ProcessPluginRunner(dart: dart)
          .start(source, root: d.sandbox);
      try {
        return await connection.send({'protocol': 1, 'method': 'describe'});
      } finally {
        await connection.close();
      }
    }

    Future<String> fakeDart() async {
      await d.file('dart.sh', _fakeDart).create();
      final path = p.join(d.sandbox, 'dart.sh');
      await Process.run('chmod', ['+x', path]);
      return path;
    }

    test('runs a path plugin in its directory', () async {
      await d.dir('plugins/a/bin').create();
      expect(
        await send(
          const PluginSource(name: 'a', path: 'plugins/a', line: 1, column: 1),
          dart: await fakeDart(),
        ),
        {
          'args': 'run bin/vaixell_plugin.dart',
          'cwd': p.join(d.sandbox, 'plugins', 'a'),
        },
      );
    });

    test('runs a plugin at a constraint in the root', () async {
      expect(
        await send(
          const PluginSource(
            name: 'a',
            constraint: '^1.0.0',
            line: 1,
            column: 1,
          ),
          dart: await fakeDart(),
        ),
        {'args': 'run a:vaixell_plugin@^1.0.0', 'cwd': d.sandbox},
      );
    });

    test('talks to a plugin written in Dart', () async {
      await d.dir('a/bin', [
        d.file(
          'vaixell_plugin.dart',
          _plugin('stdout.writeln(\'{"protocol": 1}\');'),
        ),
      ]).create();
      expect(
        await send(
          const PluginSource(name: 'a', path: 'a', line: 1, column: 1),
        ),
        {'protocol': 1},
      );
    });

    const source = PluginSource(name: 'a', path: 'a', line: 1, column: 1);

    test('fails when the plugin does not start', () async {
      await expectLater(
        send(source, dart: p.join(d.sandbox, 'no-dart')),
        throwsA(
          isA<PluginException>()
              .having((e) => e.unavailable, 'unavailable', isTrue)
              .having((e) => '$e', 'toString()', startsWith('Plugin `a`: ')),
        ),
      );
    });

    test('fails when the plugin ends before it answers', () async {
      await d.dir('a/bin', [
        d.file(
          'vaixell_plugin.dart',
          _plugin("stderr.writeln('Broken.'); exit(3);"),
        ),
      ]).create();
      await expectLater(
        send(source),
        throwsA(
          isA<PluginException>()
              .having((e) => e.unavailable, 'unavailable', isFalse)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  startsWith('It exited with code 3 before it answered.\n'),
                  endsWith('Broken.\n'),
                ),
              ),
        ),
      );
    });

    test('fails when the plugin ends silently', () async {
      await d.dir('a/bin', [
        d.file('vaixell_plugin.dart', _plugin('exit(0);')),
      ]).create();
      await expectLater(
        send(source),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            startsWith('It exited with code 0 before it answered.'),
          ),
        ),
      );
    });

    for (final answer in ['{bad']) {
      test('fails when the plugin answers `$answer`', () async {
        await d.dir('a/bin', [
          d.file('vaixell_plugin.dart', _plugin("stdout.writeln('$answer');")),
        ]).create();
        await expectLater(
          send(source),
          throwsA(
            isA<PluginException>().having(
              (e) => e.message,
              'message',
              'It answered with `$answer`.',
            ),
          ),
        );
      });
    }
  });
}
