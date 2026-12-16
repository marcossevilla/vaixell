import 'package:path/path.dart' as p;
import 'package:vaixell/src/config/plugins_config.dart';
import 'package:vaixell/src/engine/package.dart';
import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/plugin/plugin_runner.dart';
import 'package:vaixell/src/plugin/protocol.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/violation/violation.dart';

/// A rule that a plugin described, as a config enables it with [options].
///
/// The engine runs it as a package rule, which reports what the plugin
/// found in each package, so plugin findings get the ids, order, ignore
/// comments and excludes of package findings.
final class PluginPackageRule(
  @override final String id,

  /// The name of the plugin that runs the rule.
  final String plugin,

  /// The options of the rule in the config that enables it.
  final OptionValue options,
) extends PackageRule {
  /// Creates the rule [id] of [plugin], enabled with [options].
  this;

  final Map<String, List<PackageFinding>> _findings = {};

  /// Keeps [findings] as what the rule found in the package at [path].
  void found(String path, List<PackageFinding> findings) =>
      (_findings[path] ??= []).addAll(findings);

  @override
  List<PackageFinding> check(DartPackage package) =>
      _findings[package.path] ?? const [];
}

/// The plugins of a run: started, described and ready to check packages.
final class PluginHost._(
  final String _root,
  final List<(PluginSource, PluginConnection)> _plugins,
  final List<RuleEntry> _rules,
) {
  /// Starts each of [sources] with [runner] for the repository at [root]
  /// and asks it to describe its rules. [taken] are the ids of the rules
  /// that vaixell already runs.
  ///
  /// Throws a [PluginException] when a plugin fails, and a
  /// [ConfigException] when a plugin rule takes an id that is taken. The
  /// plugins started so far are closed first.
  static Future<PluginHost> start(
    List<PluginSource> sources, {
    required String root,
    required PluginRunner runner,
    required Set<String> taken,
  }) async {
    final plugins = <(PluginSource, PluginConnection)>[];
    final rules = <RuleEntry>[];
    final owners = <String, String>{for (final id in taken) id: 'vaixell'};
    try {
      for (final source in sources) {
        final connection = await runner.start(
          source,
          root: p.normalize(p.absolute(root)),
        );
        plugins.add((source, connection));
        final response = _checked(
          source.name,
          await connection.send({
            'protocol': pluginProtocol,
            'method': 'describe',
          }),
        );
        for (final rule in _list(source.name, response, 'rules')) {
          final (id, severity) = _describedRule(source.name, rule);
          if (owners[id] case final owner?) {
            throw source.error(
              'The rule `$id` of the plugin `${source.name}` has the id of '
              'a rule of ${owner == 'vaixell' ? 'vaixell' : '`$owner`'}.',
            );
          }
          owners[id] = source.name;
          rules.add(
            PackageRuleFactory(
              id,
              (options) => PluginPackageRule(id, source.name, options),
              defaultSeverity: severity,
              recommended: false,
            ),
          );
        }
      }
    } on Object {
      for (final (_, connection) in plugins) {
        await connection.close();
      }
      rules.clear();
      rethrow;
    }
    return PluginHost._(p.normalize(p.absolute(root)), plugins, rules);
  }

  /// The rules the plugins described, which configs can enable.
  List<RuleEntry> get rules => List.unmodifiable(_rules);

  /// Asks each plugin to check the [packages] whose configs enable one of
  /// its rules, and keeps what it found in those rules.
  ///
  /// Throws a [ConfigException] at the option that a plugin rejects, and a
  /// [PluginException] when a plugin fails.
  Future<void> check(List<Package> packages) async {
    for (final (source, connection) in _plugins) {
      final enabled = _enabled(source.name, packages);
      if (enabled.isEmpty) continue;
      final response = _checked(
        source.name,
        await connection.send(_checkRequest(enabled)),
      );
      for (final error in _list(source.name, response, 'optionErrors')) {
        throw _optionError(source.name, error, enabled);
      }
      for (final item in _list(source.name, response, 'findings')) {
        final (rule, package, finding) = _finding(source.name, item, enabled);
        rule.found(package, [finding]);
      }
    }
  }

  /// The rules of [plugin] that each of [packages] enables, for those that
  /// enable one.
  static Map<Package, List<PluginPackageRule>> _enabled(
    String plugin,
    List<Package> packages,
  ) => {
    for (final package in packages)
      package: [
        for (final configured in package.config.packageRules)
          if (configured.rule case final PluginPackageRule rule
              when rule.plugin == plugin)
            rule,
      ],
  }..removeWhere((_, rules) => rules.isEmpty);

  /// The `check` request for the [enabled] rules of each package.
  Map<String, Object?> _checkRequest(
    Map<Package, List<PluginPackageRule>> enabled,
  ) => {
    'protocol': pluginProtocol,
    'method': 'check',
    'root': _root,
    'packages': [
      for (final MapEntry(key: package, value: rules) in enabled.entries)
        {
          'path': package.path,
          'name': package.name,
          'rules': {for (final rule in rules) rule.id: _json(rule.options)},
        },
    ],
  };

  /// Ends every plugin.
  Future<void> close() async {
    for (final (_, connection) in _plugins) {
      await connection.close();
    }
  }

  static Object? _json(OptionValue options) =>
      options is YamlOptionValue ? options.toJson() : null;

  /// The [response] of [plugin], unless it's in another protocol or an
  /// error.
  static Map<String, Object?> _checked(
    String plugin,
    Map<String, Object?> response,
  ) {
    if (response['protocol'] != pluginProtocol) {
      throw PluginException(
        'It speaks protocol ${response['protocol']} and vaixell speaks '
        '$pluginProtocol. Update the one that is older.',
        plugin: plugin,
      );
    }
    if (response['error'] case final String message) {
      throw PluginException(message, plugin: plugin);
    }
    return response;
  }

  static List<Map<String, Object?>> _list(
    String plugin,
    Map<String, Object?> json,
    String key,
  ) => switch (json[key]) {
    null => const [],
    final List<Object?> items when items.every((item) => item is Map) => [
      for (final item in items) item! as Map<String, Object?>,
    ],
    _ => throw PluginException(
      '`$key` must be a list of objects.',
      plugin: plugin,
    ),
  };

  static (String, Severity) _describedRule(
    String plugin,
    Map<String, Object?> json,
  ) {
    final id = json['id'];
    final severity = Severity.values
        .where((severity) => severity.name == json['defaultSeverity'])
        .firstOrNull;
    if (id is! String || id.isEmpty || severity == null) {
      throw PluginException(
        'A rule needs an `id` and a `defaultSeverity` of `error`, `warning` '
        'or `info`: $json.',
        plugin: plugin,
      );
    }
    return (id, severity);
  }

  /// The [ConfigException] at the option that the [error] of [plugin]
  /// names.
  static Exception _optionError(
    String plugin,
    Map<String, Object?> error,
    Map<Package, List<PluginPackageRule>> enabled,
  ) {
    final rule = [
      for (final MapEntry(key: package, value: rules) in enabled.entries)
        if (package.path == error['package'])
          for (final rule in rules)
            if (rule.id == error['rule']) rule,
    ].firstOrNull;
    final key = error['key'];
    final message = error['message'];
    if (rule == null || key is! List<Object?> || message is! String) {
      return PluginException(
        'It sent the option error $error.',
        plugin: plugin,
      );
    }
    return _at(rule.options, key).error(message);
  }

  /// The value at [key] of [options], or the deepest one on the way when
  /// config doesn't have it.
  static OptionValue _at(OptionValue options, List<Object?> key) {
    var value = options;
    try {
      for (final part in key) {
        value = _child(value, part);
      }
    } on ConfigException {
      // The key path is not in config: report at the deepest value found.
    }
    return value;
  }

  /// The value at [part], a key or a list index, of [value], or [value]
  /// itself when it has none.
  static OptionValue _child(OptionValue value, Object? part) => switch (part) {
    final String name => value[name],
    final int index => switch (value.asList()) {
      final list when index >= 0 && index < list.length => list[index],
      _ => value,
    },
    _ => value,
  };

  /// The rule, the package path and the finding of [json], a finding of
  /// [plugin] that has to be in one of the [enabled] packages, for a rule
  /// that the package enables.
  static (PluginPackageRule, String, PackageFinding) _finding(
    String plugin,
    Map<String, Object?> json,
    Map<Package, List<PluginPackageRule>> enabled,
  ) {
    final [id, path, line, column, message, symbol] = [
      for (final key in ['rule', 'path', 'line', 'column', 'message', 'symbol'])
        json[key],
    ];
    if (id is! String ||
        path is! String ||
        line is! int ||
        column is! int ||
        line < 1 ||
        column < 1 ||
        message is! String ||
        (symbol != null && symbol is! String)) {
      throw PluginException('It sent the finding $json.', plugin: plugin);
    }
    if (p.posix.normalize(path) != path) {
      throw PluginException(
        'It reported `$path`, which is not normalized.',
        plugin: plugin,
      );
    }
    final owner = enabled.keys
        .where(
          (package) =>
              package.path.isEmpty || p.posix.isWithin(package.path, path),
        )
        .fold<Package?>(
          null,
          (deepest, package) =>
              deepest == null || package.path.length > deepest.path.length
              ? package
              : deepest,
        );
    final rule = owner == null
        ? null
        : enabled[owner]!.where((rule) => rule.id == id).firstOrNull;
    if (owner == null || rule == null) {
      throw PluginException(
        'It reported `$id` at `$path`, which is not in a package that '
        'enables it.',
        plugin: plugin,
      );
    }
    return (
      rule,
      owner.path,
      PackageFinding(
        path: path,
        line: line,
        column: column,
        message: message,
        symbol: symbol as String?,
      ),
    );
  }
}
