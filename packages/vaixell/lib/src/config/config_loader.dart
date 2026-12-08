import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:vaixell/src/config/config.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/source/source_tree.dart';
import 'package:vaixell/src/violation/violation.dart';
import 'package:yaml/yaml.dart';

/// Loads the `vaixell:` section of `analysis_options.yaml`.
///
/// Only the `vaixell:` key and `analyzer: exclude:` are read. The analyzer's
/// own top-level `include:` is never followed, so the target repo needs no
/// `pub get`.
class const ConfigLoader(
  /// The tree that holds the config files.
  final SourceTree tree,

  /// The rules that configs can enable, in reporting order.
  final RuleSet rules,
) {
  /// Creates a loader that reads configs from [tree] and configures
  /// [rules]. Config can only name these rules and `parse-error`.
  this;

  /// The path of the root config file.
  static const String defaultPath = 'analysis_options.yaml';

  /// Returns the config at [path] in [tree], or `null` when the file or its
  /// `vaixell:` key is missing. An empty `vaixell:` key counts as present.
  ///
  /// Throws a [ConfigException] when the file isn't valid YAML or the
  /// `vaixell:` section is invalid.
  Future<Config?> loadIfPresent({String path = defaultPath}) async =>
      (await _file(path))?.config(rules);

  /// The config file at [path] in [tree], or `null` when there's none.
  Future<_ConfigFile?> _file(String path) async {
    if (!await tree.exists(path)) return null;
    return _ConfigFile.parse(path, await tree.read(path));
  }
}

/// One config file at [path], with its `vaixell:` [section] and the globs
/// of its `analyzer: exclude:`.
final class _ConfigFile(
  /// The path of the file, for error locations and the exclude root.
  final String path,

  /// The `vaixell:` section, or `null` when the file has no `vaixell:` key.
  final YamlNode? section,

  /// The globs under `analyzer: exclude:`, for files that aren't checked.
  final List<Glob> analyzerExclude,
) {
  /// Parses [content] as the config file at [path].
  ///
  /// Throws a [ConfigException] when [content] isn't valid YAML.
  factory parse(String path, String content) =>
      switch (content.parseYaml(path: path)) {
        final YamlMap root => _ConfigFile(
          path,
          root.nodes['vaixell'],
          _analyzerExclude(root.nodes['analyzer']),
        ),
        _ => _ConfigFile(path, null, const []),
      };

  /// The globs under `exclude:` in the `analyzer:` section at [node].
  ///
  /// The analyzer validates its own section, so anything that isn't a valid
  /// glob is skipped rather than reported.
  static List<Glob> _analyzerExclude(YamlNode? node) => [
    if (node case YamlMap(nodes: {'exclude': YamlList(:final nodes)}))
      for (final item in nodes)
        if (item.value case final String pattern) ?_tryGlob(pattern),
  ];

  static Glob? _tryGlob(String pattern) {
    try {
      return Glob(pattern, context: p.posix);
    } on FormatException {
      return null;
    }
  }

  static const List<String> _keys = [
    'include',
    'rules',
    'exclude',
    'generated',
    'directories',
  ];
  static const String _recommended = 'recommended';

  /// The directory of [path], which the `exclude` globs are relative to.
  String get _root => p.posix.dirname(path).asTreePath;

  /// The config that the [section] sets for [rules], or `null` when there's
  /// no section. An empty section enables the recommended rules.
  ///
  /// Throws a [ConfigException] when the section is invalid.
  Config? config(RuleSet rules) => switch (section) {
    null => null,
    final section when section.value == null => _configure(rules, section),
    final YamlMap section => _section(rules, section),
    final section => throw section.configError(
      '`vaixell` must be a map.',
      path: path,
    ),
  };

  Config _section(RuleSet rules, YamlMap section) {
    var recommended = true;
    var overrides = const <String, _RuleConfig>{};
    var exclude = const <Glob>[];
    List<Glob>? generated;
    var directories = Config.defaultDirectories;
    for (final MapEntry(:key, :value) in section.nodes.entries) {
      switch ((key as YamlNode).value) {
        case 'include':
          recommended = _includesRecommended(value);
        case 'rules':
          overrides = _rules(rules, value);
        case 'exclude':
          exclude = _globs(value, 'exclude');
        case 'generated':
          generated = _globs(value, 'generated');
        case 'directories':
          directories = _directories(value);
        case final name:
          throw key.configError(
            'Unknown key `$name` under `vaixell`. '
            'Expected one of: ${_keys.join(', ')}.',
            path: path,
          );
      }
    }

    return _configure(
      rules,
      section,
      recommended: recommended,
      overrides: overrides,
      exclude: exclude,
      generated: generated,
      directories: directories,
    );
  }

  /// The config that enables the recommended rules, when [recommended], and
  /// applies [overrides]. Rules without options in config get none, at
  /// [section].
  Config _configure(
    RuleSet rules,
    YamlNode section, {
    bool recommended = true,
    Map<String, _RuleConfig> overrides = const {},
    List<Glob> exclude = const [],
    List<Glob>? generated,
    List<String> directories = Config.defaultDirectories,
  }) => Config.configure(
    rules,
    severities: {
      for (final MapEntry(key: id, value: override) in overrides.entries)
        id: override.severityFor(rules[id]),
    },
    scopes: {
      for (final MapEntry(key: id, value: override) in overrides.entries)
        id: ?override.scope,
    },
    options: (id) =>
        overrides[id]?.options(path) ??
        YamlOptionValue.empty(name: id, path: path, at: section),
    recommended: recommended,
    exclude: [...analyzerExclude, ...exclude],
    root: _root,
    generated: generated,
    directories: directories,
  );

  /// Whether the `include` at [node] names the `recommended` preset, the
  /// only one there is, rather than none.
  bool _includesRecommended(YamlNode node) {
    final items = node is YamlList ? node.nodes : [node];
    for (final item in items) {
      switch (item.value) {
        case _recommended:
          continue;
        case final String name:
          throw item.configError(
            'Unknown preset `$name`. Available presets: $_recommended.',
            path: path,
          );
        case _:
          throw item.configError(
            '`include` must be a preset name or a list of preset names.',
            path: path,
          );
      }
    }
    return items.isNotEmpty;
  }

  Map<String, _RuleConfig> _rules(RuleSet rules, YamlNode node) {
    if (node.value == null) return const {};
    if (node is! YamlMap) {
      throw node.configError(
        '`rules` must be a map of rule ids to severities.',
        path: path,
      );
    }
    return {
      for (final MapEntry(:key, :value) in node.nodes.entries)
        _id(key as YamlNode, rules.configIds): _rule(
          key,
          value,
          takesOptions: switch (rules[key.value as String]) {
            RuleFactory() || PackageRuleFactory() => true,
            Rule() || PackageRule() || null => false,
          },
        ),
    };
  }

  String _id(YamlNode key, List<String> ids) => switch (key.value) {
    final String id when ids.contains(id) => id,
    final id => throw key.configError(
      'Unknown rule `$id`. Available rules: ${ids.join(', ')}.',
      path: path,
    ),
  };

  /// The config of the rule at [key]: `id: severity`, or
  /// `id: {severity: …, files: […], exclude: […], <options>}`, with
  /// options only when it [takesOptions].
  _RuleConfig _rule(
    YamlNode key,
    YamlNode value, {
    required bool takesOptions,
  }) {
    final id = key.value as String;
    if (value is! YamlMap) {
      return _RuleConfig(key, _severityName(value, id), null, null);
    }
    final scoped = id != Config.parseErrorId;
    for (final option in value.nodes.keys.cast<YamlNode>()) {
      final reserved =
          option.value == _RuleConfig.severityKey ||
          (scoped && _RuleConfig.scopeKeys.contains(option.value));
      if (!reserved && !takesOptions) {
        throw option.configError('`$id` takes no options.', path: path);
      }
    }
    return _RuleConfig(
      key,
      switch (value.nodes[_RuleConfig.severityKey]) {
        final severity? => _severityName(severity, id),
        null => null,
      },
      value,
      scoped ? _scope(value) : null,
    );
  }

  /// The files that the long form at [entry] limits its rule to, or `null`
  /// when it has neither `files` nor `exclude`.
  RuleScope? _scope(YamlMap entry) {
    final files = entry.nodes[_RuleConfig.filesKey];
    final exclude = entry.nodes[_RuleConfig.excludeKey];
    if (files == null && exclude == null) return null;
    return RuleScope(
      files: files == null ? null : _globs(files, _RuleConfig.filesKey),
      exclude: exclude == null
          ? const []
          : _globs(exclude, _RuleConfig.excludeKey),
    );
  }

  /// The directories in the list at [node], the value of `directories`.
  /// An empty key keeps the default.
  List<String> _directories(YamlNode node) {
    if (node.value == null) return Config.defaultDirectories;
    if (node is! YamlList) {
      throw node.configError(
        '`directories` must be a list of directories.',
        path: path,
      );
    }
    return [
      for (final item in node.nodes)
        switch (item.value) {
          final String directory when _isDirectory(directory) => directory,
          final String directory => throw item.configError(
            'Invalid directory `$directory`: write it relative to the '
            'package, as in `lib` or `lib/src`.',
            path: path,
          ),
          _ => throw item.configError(
            '`directories` must be a list of directories.',
            path: path,
          ),
        },
    ];
  }

  /// Whether [directory] is a normalized path into a package, such as
  /// `lib` or `lib/src`, and not the package itself or a path out of it.
  bool _isDirectory(String directory) =>
      directory.isNotEmpty &&
      directory != '.' &&
      p.posix.isRelative(directory) &&
      p.posix.normalize(directory) == directory &&
      directory != '..' &&
      !directory.startsWith('../');

  /// The severity name in [node], for the rule [id].
  String _severityName(YamlNode node, String id) {
    final severity = node.value;
    if (severity is! String || !_RuleConfig.severities.containsKey(severity)) {
      throw node.configError(
        'Invalid severity `$severity` for `$id`. '
        'Expected one of: ${_RuleConfig.severities.keys.join(', ')}.',
        path: path,
      );
    }
    if (severity == 'off' && id == Config.parseErrorId) {
      throw node.configError("`$id` can't be turned off.", path: path);
    }
    return severity;
  }

  /// The globs in the list at [node], the value of [key]. An empty key has
  /// none.
  List<Glob> _globs(YamlNode node, String key) {
    if (node.value == null) return const [];
    if (node is! YamlList) {
      throw node.configError('`$key` must be a list of globs.', path: path);
    }
    return [
      for (final item in node.nodes)
        switch (item.value) {
          final String pattern => _glob(item, pattern),
          _ => throw item.configError(
            '`$key` must be a list of globs.',
            path: path,
          ),
        },
    ];
  }

  Glob _glob(YamlNode node, String pattern) {
    try {
      return Glob(pattern, context: p.posix);
    } on FormatException catch (error) {
      throw node.configError(
        'Invalid glob `$pattern`: ${error.message}',
        path: path,
      );
    }
  }
}

/// How config sets one rule under `rules:`.
class const _RuleConfig(
  /// The rule's key, where it's enabled.
  final YamlNode key,

  /// The severity name, or `null` when the long form leaves it out.
  final String? severityName,

  /// The long form's map, or `null` for the short form.
  final YamlMap? entry,

  /// The files the long form limits the rule to, or `null` when it doesn't.
  final RuleScope? scope,
) {
  static const Map<String, Severity?> severities = {
    'off': null,
    'info': Severity.info,
    'warning': Severity.warning,
    'error': Severity.error,
  };

  static const String severityKey = 'severity';
  static const String filesKey = 'files';
  static const String excludeKey = 'exclude';

  /// The keys of the long form that say which files a rule checks. The
  /// engine reads them, so a rule never gets them among its options.
  static const Set<String> scopeKeys = {filesKey, excludeKey};

  /// The severity, the default of [rule] when config leaves it out, or
  /// `null` when it's off. `parse-error` has no [rule], and is an error by
  /// default.
  Severity? severityFor(RuleEntry? rule) => switch (severityName) {
    null => rule?.defaultSeverity ?? Severity.error,
    final name => severities[name],
  };

  /// The rule's options from the file at [path], without `severity`,
  /// `files` and `exclude`: the long form's map, or none at its key for the
  /// short form.
  OptionValue options(String path) => switch (entry) {
    final entry? => YamlOptionValue.of(
      entry,
      name: key.value as String,
      path: path,
      without: const {severityKey, ...scopeKeys},
    ),
    null => YamlOptionValue.empty(
      name: key.value as String,
      path: path,
      at: key,
    ),
  };
}

/// Finds the config for each package: the nearest `analysis_options.yaml`
/// with a `vaixell:` key, from the package directory up to the root.
///
/// Configs are never merged. The `analyzer: exclude:` globs of the package's
/// own `analysis_options.yaml` always apply, though, with or without a
/// `vaixell:` key, since the analyzer skips those files too.
class const ConfigResolver(
  /// The loader that reads the config files.
  final ConfigLoader loader,
) {
  /// Creates a resolver that reads configs with [loader].
  this;

  /// Returns the config for each package directory in [packages], relative
  /// to the root, keyed by directory: the nearest one, or the
  /// [Config.recommended] one for the loader's rules when no file up to the
  /// root has a `vaixell:` key. When it doesn't come from the package's own
  /// file, it also excludes the globs under `analyzer: exclude:` in that
  /// file, relative to the package. Each file is read at most once per call.
  ///
  /// Throws a [ConfigException] for the first invalid file on the way.
  Future<Map<String, Config>> forPackages(Iterable<String> packages) async {
    final cache = <String, Future<_Loaded?>>{};
    return {
      for (final package in packages)
        package: await _forPackage(package, cache),
    };
  }

  Future<Config> _forPackage(
    String package,
    Map<String, Future<_Loaded?>> cache,
  ) async {
    var packageExclude = const <Glob>[];
    for (var dir = package; ; dir = p.posix.dirname(dir).asTreePath) {
      final path = p.posix.join(dir, ConfigLoader.defaultPath);
      final loaded = await cache.putIfAbsent(path, () => _load(path));
      if (loaded?.config case final config?) {
        return _excluding(config, package, packageExclude);
      }
      if (dir == package) packageExclude = loaded?.analyzerExclude ?? const [];
      if (dir.isEmpty) {
        return _excluding(
          Config.recommended(loader.rules),
          package,
          packageExclude,
        );
      }
    }
  }

  /// What the file at [path] sets, or `null` when there's no file.
  Future<_Loaded?> _load(String path) async =>
      switch (await loader._file(path)) {
        null => null,
        final file => (
          config: file.config(loader.rules),
          analyzerExclude: file.analyzerExclude,
        ),
      };

  /// The [config] that also skips the files of [package] that match its
  /// [packageExclude] globs, or the [config] itself when there are none.
  Config _excluding(Config config, String package, List<Glob> packageExclude) =>
      packageExclude.isEmpty
      ? config
      : config.forPackage(package, packageExclude);
}

/// What one config file sets: its [Config], or `null` without a `vaixell:`
/// key, and the globs of its `analyzer: exclude:`.
typedef _Loaded = ({Config? config, List<Glob> analyzerExclude});
