import 'package:path/path.dart' as p;
import 'package:vaixell/src/config/config_loader.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/source/source_tree.dart';
import 'package:yaml/yaml.dart';

/// A plugin that the root config declares under `vaixell: plugins:`: a pub
/// package, at a version [constraint] or in a directory at [path].
final class const PluginSource({
  /// The name of the package.
  required final String name,

  /// The 1-based line of its entry in the root config.
  required final int line,

  /// The 1-based column of its entry in the root config.
  required final int column,

  /// The version constraint, such as `^0.1.0`, or `null` for a path plugin.
  final String? constraint,

  /// The directory of a path plugin, relative to the repository root, or
  /// `null` for one at a version constraint.
  final String? path,
}) {
  /// Creates the plugin [name] from a [constraint] or a [path].
  this
    : assert(
        (constraint == null) != (path == null),
        'A plugin has a constraint or a path.',
      );

  /// A [ConfigException] with [message] at the plugin's entry.
  ConfigException error(String message) => ConfigException(
    message,
    path: ConfigLoader.defaultPath,
    line: line,
    column: column,
  );
}

/// Reads the plugins that the root `analysis_options.yaml` of [tree]
/// declares.
final class const PluginsConfig(
  /// The tree that holds the root config.
  final SourceTree tree,
) {
  /// Creates a reader of the plugins in [tree].
  this;

  static final RegExp _packageName = RegExp(r'^[a-z_][a-z0-9_]*$');

  /// The plugins under `vaixell: plugins:` in the root config, in order, or
  /// none when it has no such key.
  ///
  /// Throws a [ConfigException] when an entry isn't valid.
  Future<List<PluginSource>> load() async {
    const path = ConfigLoader.defaultPath;
    if (!await tree.exists(path)) return const [];
    final node = switch ((await tree.read(path)).parseYaml(path: path)) {
      YamlMap(nodes: {'vaixell': YamlMap(:final nodes)}) => nodes['plugins'],
      _ => null,
    };
    if (node == null || node.value == null) return const [];
    if (node is! YamlMap) {
      throw node.configError(
        '`plugins` must be a map of package names to version constraints '
        'or paths.',
        path: path,
      );
    }
    return [
      for (final MapEntry(:key, :value) in node.nodes.entries)
        _plugin(key as YamlNode, value),
    ];
  }

  PluginSource _plugin(YamlNode key, YamlNode value) {
    const path = ConfigLoader.defaultPath;
    final name = key.value;
    if (name is! String || !_packageName.hasMatch(name)) {
      throw key.configError('`$name` is not a package name.', path: path);
    }
    final line = key.span.start.line + 1;
    final column = key.span.start.column + 1;
    switch (value) {
      case YamlScalar(value: final String constraint)
          when constraint.trim().isNotEmpty && constraint.trim() != 'any':
        return PluginSource(
          name: name,
          constraint: constraint.trim(),
          line: line,
          column: column,
        );
      case YamlMap(nodes: {'path': YamlScalar(value: final String directory)})
          when value.nodes.length == 1:
        return PluginSource(
          name: name,
          path: p.posix.normalize(directory).asTreePath,
          line: line,
          column: column,
        );
      case _:
        throw value.configError(
          '`$name` needs a version constraint other than `any`, such as '
          '`^0.1.0`, or a `path`.',
          path: path,
        );
    }
  }
}
