import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vaixell/src/config/config.dart';
import 'package:vaixell/src/engine/engine.dart';
import 'package:vaixell/src/engine/package.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/plugin/json_option_value.dart';
import 'package:vaixell/src/plugin/protocol.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/source/source_tree.dart';
import 'package:vaixell/src/violation/violation.dart';

/// {@template plugin}
/// Serves [rules] to vaixell over the plugin protocol, from the
/// `bin/vaixell_plugin.dart` of a plugin package.
///
/// The rules are vaixell's own kind, rules and package rules alike. For
/// each package that vaixell asks about, the plugin runs the ones it
/// enables with vaixell's engine, on the files on disk, and answers with
/// what they found.
///
/// ```dart
/// import 'package:vaixell/plugin.dart';
///
/// Future<void> main() => Plugin(rules).serve();
/// ```
/// {@endtemplate}
final class Plugin(
  /// The rules the plugin provides. Their ids must be unique.
  final List<RuleEntry> rules,
) {
  /// {@macro plugin}
  this;

  static const Engine _engine = Engine();

  /// Reads one request per line from [input], standard input by default,
  /// and writes each response as one line to [output], standard output by
  /// default, until [input] closes.
  Future<void> serve({Stream<List<int>>? input, IOSink? output}) async {
    final sink = output ?? stdout;
    final lines = (input ?? stdin)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final Object? request;
      try {
        request = jsonDecode(line);
      } on FormatException catch (error) {
        sink.writeln(jsonEncode(_error('The request is not JSON: $error')));
        await sink.flush();
        continue;
      }
      sink.writeln(jsonEncode(await respond(request)));
      await sink.flush();
    }
  }

  /// The response to [request], decoded from JSON.
  ///
  /// A request this plugin can't answer, such as one in another protocol
  /// version, gets a response with an `error`.
  Future<Map<String, Object?>> respond(Object? request) async {
    if (request is! Map<String, Object?>) {
      return _error('A request is a JSON object.');
    }
    if (request['protocol'] != pluginProtocol) {
      return _error(
        'The plugin speaks protocol $pluginProtocol and the request is in '
        '${request['protocol']}. Update the one that is older.',
      );
    }
    try {
      return switch (request['method']) {
        'describe' => _describe(),
        'check' => await _check(request),
        final method => _error('Unknown method `$method`.'),
      };
    } on _BadRequest catch (error) {
      return _error(error.message);
    }
  }

  Map<String, Object?> _describe() {
    RuleSet(rules);
    return {
      'protocol': pluginProtocol,
      'rules': [
        for (final rule in rules)
          {'id': rule.id, 'defaultSeverity': rule.defaultSeverity.name},
      ],
    };
  }

  Future<Map<String, Object?>> _check(Map<String, Object?> request) async {
    final ruleSet = RuleSet(rules);
    final root = _field<String>(request, 'root');
    final optionErrors = <Map<String, Object?>>[];
    final packages = [
      for (final item in _field<List<Object?>>(request, 'packages'))
        _package(item, ruleSet, optionErrors),
    ];
    return {
      'protocol': pluginProtocol,
      'findings': optionErrors.isEmpty ? await _findings(root, packages) : [],
      'optionErrors': optionErrors,
    };
  }

  /// The package of [item] in a `check` request, with the [ruleSet] rules
  /// it enables. The errors of their options go to [optionErrors].
  Package _package(
    Object? item,
    RuleSet ruleSet,
    List<Map<String, Object?>> optionErrors,
  ) {
    if (item is! Map<String, Object?>) {
      throw const _BadRequest('A package is a JSON object.');
    }
    final path = _field<String>(item, 'path');
    final enabled = _field<Map<String, Object?>>(item, 'rules');
    final configs = [
      for (final MapEntry(key: id, value: options) in enabled.entries)
        ?_configure(ruleSet, id, options, path, optionErrors),
    ];
    return Package(
      path: path,
      name: item['name'] as String?,
      config: Config(
        rules: [for (final config in configs) ...config.rules],
        packageRules: [for (final config in configs) ...config.packageRules],
        root: path,
      ),
    );
  }

  /// The config that enables the rule [id] of [ruleSet] with [options], or
  /// `null` when they aren't valid, which adds an error to [optionErrors].
  static Config? _configure(
    RuleSet ruleSet,
    String id,
    Object? options,
    String path,
    List<Map<String, Object?>> optionErrors,
  ) {
    final entry = ruleSet[id] ?? (throw _BadRequest('Unknown rule `$id`.'));
    try {
      return Config.configure(
        RuleSet([entry]),
        options: (id) => JsonOptionValue(options, name: id),
        severities: {id: Severity.error},
        recommended: false,
      );
    } on ConfigException catch (error) {
      optionErrors.add({
        'package': path,
        'rule': id,
        'key': error is OptionKeyException ? error.key : const <Object>[],
        'message': error.message,
      });
      return null;
    }
  }

  /// What the rules of [packages] find in the files under [root], without
  /// syntax errors, which vaixell reports itself.
  static Future<List<Map<String, Object?>>> _findings(
    String root,
    List<Package> packages,
  ) async {
    final violations = await _engine.run(
      tree: FileSystemSourceTree(Directory(root)),
      packages: packages,
    );
    return [
      for (final violation in violations)
        if (violation.rule != Config.parseErrorId)
          {
            'rule': violation.rule,
            'path': violation.path,
            'line': violation.line,
            'column': violation.column,
            'message': violation.message,
            'symbol': ?_symbolOf(violation),
          },
    ];
  }

  /// The symbol of [violation], from its id: `rule:path:symbol`, with a
  /// `#n` that vaixell numbers again.
  static String? _symbolOf(Violation violation) {
    final prefix = '${violation.rule}:${violation.path}';
    final rest = violation.id
        .substring(prefix.length)
        .replaceFirst(RegExp(r'#\d+$'), '');
    return rest.isEmpty ? null : rest.substring(1);
  }

  static T _field<T>(Map<String, Object?> json, String key) =>
      switch (json[key]) {
        final T value => value,
        _ => throw _BadRequest('`$key` must be a $T.'),
      };

  static Map<String, Object?> _error(String message) => {
    'protocol': pluginProtocol,
    'error': message,
  };
}

/// A request that doesn't follow the protocol.
final class const _BadRequest(final String message) implements Exception;
