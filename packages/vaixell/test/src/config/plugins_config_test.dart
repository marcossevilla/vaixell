import 'package:test/test.dart';
import 'package:vaixell/src/config/plugins_config.dart';
import 'package:vaixell/vaixell.dart';

import '../../helpers/memory_source_tree.dart';

Future<List<PluginSource>> _load(String? yaml) =>
    PluginsConfig(MemorySourceTree({'analysis_options.yaml': ?yaml})).load();

void main() {
  group(PluginsConfig, () {
    test('reads plugins at a constraint or a path', () async {
      final plugins = await _load(
        'vaixell:\n'
        '  plugins:\n'
        '    my_rules: ^0.1.0\n'
        '    app_rules:\n'
        '      path: packages/./app_rules/\n',
      );
      expect(
        [for (final p in plugins) (p.name, p.constraint, p.path, p.line)],
        [
          ('my_rules', '^0.1.0', null, 3),
          ('app_rules', null, 'packages/app_rules', 4),
        ],
      );
      expect(
        '${plugins.first.error('Bad.')}',
        'analysis_options.yaml:3:5: Bad.',
      );
    });

    test('reads none without the file, the key or a value', () async {
      expect(await _load(null), isEmpty);
      expect(await _load('linter: {}\n'), isEmpty);
      expect(await _load('vaixell:\n  rules: {}\n'), isEmpty);
      expect(await _load('vaixell:\n  plugins:\n'), isEmpty);
    });

    final invalid = {
      'plugins that are not a map': (
        'vaixell:\n  plugins: [a]\n',
        'analysis_options.yaml:2:12: `plugins` must be a map of package names '
            'to version constraints or paths.',
      ),
      'a name that is not a package name': (
        'vaixell:\n  plugins:\n    My-Rules: ^1.0.0\n',
        'analysis_options.yaml:3:5: `My-Rules` is not a package name.',
      ),
      'any': (
        'vaixell:\n  plugins:\n    my_rules: any\n',
        'analysis_options.yaml:3:15: `my_rules` needs a version constraint '
            'other than `any`, such as `^0.1.0`, or a `path`.',
      ),
      'an empty constraint': (
        'vaixell:\n  plugins:\n    my_rules: ""\n',
        'analysis_options.yaml:3:15: `my_rules` needs a version constraint '
            'other than `any`, such as `^0.1.0`, or a `path`.',
      ),
      'a map without a path': (
        'vaixell:\n  plugins:\n    my_rules: {git: a}\n',
        'analysis_options.yaml:3:15: `my_rules` needs a version constraint '
            'other than `any`, such as `^0.1.0`, or a `path`.',
      ),
    };
    for (final MapEntry(key: name, value: (yaml, message)) in invalid.entries) {
      test('rejects $name', () async {
        await expectLater(
          _load(yaml),
          throwsA(
            isA<ConfigException>().having((e) => '$e', 'toString()', message),
          ),
        );
      });
    }
  });
}
