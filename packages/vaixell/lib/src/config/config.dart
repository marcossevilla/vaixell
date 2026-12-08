import 'package:glob/glob.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/violation/violation.dart';

/// The files of a package that one rule checks, set with `files` and
/// `exclude` in the rule's long form in config. The engine applies it; the
/// rule never sees it.
final class const RuleScope({
  /// Globs, relative to the package, for the files the rule checks, or
  /// `null` for every file in the package's checked directories.
  ///
  /// A glob outside those directories widens what the rule reads, so one
  /// rule can check `test/` while the others keep to `lib/`.
  final List<Glob>? files,

  /// Globs, relative to the package, for the files the rule skips, after
  /// [files].
  final List<Glob> exclude = const [],
}) {
  /// Creates the scope of a rule that checks [files], without [exclude].
  this;

  /// Whether the rule checks the file at [packagePath], relative to its
  /// package. [inDirectories] says whether the file is in one of the
  /// package's checked directories, which is what counts without [files].
  bool covers(String packagePath, {required bool inDirectories}) {
    final included =
        files?.any((glob) => glob.matches(packagePath)) ?? inDirectories;
    return included && !exclude.any((glob) => glob.matches(packagePath));
  }
}

/// A rule that a [Config] enables, with the severity of its violations.
final class const ConfiguredRule(
  /// The rule, built with the config's options.
  final Rule rule,

  /// The severity of the rule's violations.
  final Severity severity, {

  /// The files of each package that the rule checks.
  final RuleScope scope = const RuleScope(),
}) {
  /// Creates the [rule] that config enables at [severity] for the files in
  /// [scope].
  this;
}

/// A package rule that a [Config] enables, with the severity of its
/// violations.
final class const ConfiguredPackageRule(
  /// The package rule, built with the config's options.
  final PackageRule rule,

  /// The severity of the rule's violations.
  final Severity severity, {

  /// The files of each package that the rule's findings can be in. Without
  /// [RuleScope.files], that's any file of the package.
  final RuleScope scope = const RuleScope(),
}) {
  /// Creates the package [rule] that config enables at [severity], whose
  /// findings are kept in the files in [scope].
  this;
}

/// The resolved `vaixell:` configuration for a package.
class const Config({
  /// The enabled rules, each with its severity, in reporting order.
  ///
  /// Rules that are missing are off.
  required final List<ConfiguredRule> rules,

  /// The enabled package rules, each with its severity, in reporting order.
  ///
  /// Package rules that are missing are off.
  final List<ConfiguredPackageRule> packageRules = const [],

  /// The severity of syntax errors, which are always reported.
  final Severity parseErrorSeverity = Severity.error,

  /// Globs, relative to [root], for files that aren't checked.
  final List<Glob> exclude = const [],

  /// The directory of the file that declared this config, relative to the
  /// repository root, or `''` for the root itself.
  final String root = '',

  /// Globs, relative to [root], for the files that a code generator writes,
  /// which aren't checked, or `null` for the files that end in one of the
  /// [generatedSuffixes].
  final List<Glob>? generated,

  /// The directories of each package whose Dart files are checked, relative
  /// to the package.
  final List<String> directories = defaultDirectories,

  /// Globs, relative to [packageRoot], for more files that aren't checked:
  /// those under `analyzer: exclude:` in the `analysis_options.yaml` of a
  /// package that takes this config from another file.
  final List<Glob> packageExclude = const [],

  /// The directory of the package that the [packageExclude] globs are
  /// relative to, relative to the repository root, or `''` for the root
  /// itself.
  final String packageRoot = '',
}) {
  /// Creates a config that runs [rules] and [packageRules] on the Dart
  /// files in the [directories] of a package, and skips files that match
  /// any of the [exclude] or [generated] globs, which are relative to
  /// [root], or any of the [packageExclude] globs, which are relative to
  /// [packageRoot].
  this;

  /// Creates the config that runs each of [rules], file and package rules
  /// alike, at its severity in [severities], or else, when [recommended], at
  /// its default severity if it's [RuleEntry.recommended]. Each rule is
  /// built with the [options] for its id, once.
  ///
  /// [severities] maps the ids that config sets, including [parseErrorId],
  /// to their severity, or to `null` when they're off. [scopes] maps the
  /// ids of the rules that config limits to some files to those files.
  factory configure(
    RuleSet rules, {
    required OptionValue Function(String id) options,
    Map<String, Severity?> severities = const {},
    Map<String, RuleScope> scopes = const {},
    List<String> directories = defaultDirectories,
    bool recommended = true,
    List<Glob> exclude = const [],
    String root = '',
    List<Glob>? generated,
  }) {
    Severity? severityOf(RuleEntry entry) =>
        switch (severities.containsKey(entry.id)) {
          true => severities[entry.id],
          false when recommended && entry.recommended => entry.defaultSeverity,
          false => null,
        };
    final configured = <ConfiguredRule>[];
    final configuredPackage = <ConfiguredPackageRule>[];
    for (final entry in rules.entries) {
      final severity = severityOf(entry);
      if (severity == null) continue;
      final given = options(entry.id);
      final scope = scopes[entry.id] ?? const RuleScope();
      // Exhaustive over the sealed family, so a new kind of entry fails to
      // compile here instead of being left out of the config.
      switch (entry) {
        case Rule():
          configured.add(
            ConfiguredRule(entry.build(given), severity, scope: scope),
          );
        case RuleFactory():
          configured.add(
            ConfiguredRule(entry.build(given), severity, scope: scope),
          );
        case PackageRule():
          configuredPackage.add(
            ConfiguredPackageRule(entry.build(given), severity, scope: scope),
          );
        case PackageRuleFactory():
          configuredPackage.add(
            ConfiguredPackageRule(entry.build(given), severity, scope: scope),
          );
      }
    }
    return Config(
      rules: List.unmodifiable(configured),
      packageRules: List.unmodifiable(configuredPackage),
      parseErrorSeverity: severities[parseErrorId] ?? Severity.error,
      exclude: List.unmodifiable(exclude),
      root: root,
      generated: generated == null ? null : List.unmodifiable(generated),
      directories: List.unmodifiable(directories),
    );
  }

  /// Creates the `recommended` config for the [rules] a caller runs: every
  /// rule at its default severity, except those that aren't
  /// [RuleEntry.recommended].
  ///
  /// It's the config used when there's no config file. Factories build
  /// their rules without options, and report errors at the start of the
  /// root `analysis_options.yaml`, where options would go.
  factory recommended(RuleSet rules) => Config.configure(
    rules,
    options: (id) =>
        YamlOptionValue.empty(name: id, path: 'analysis_options.yaml'),
  );

  /// The id of the syntax errors the engine reports. It isn't a rule, but
  /// its severity is set under `rules:` like one.
  static const String parseErrorId = 'parse-error';

  /// The directories checked without `directories` in config: `lib`.
  static const List<String> defaultDirectories = ['lib'];

  /// The suffixes of the files that code generators write, which count as
  /// generated unless config lists its own [generated] globs.
  static const List<String> generatedSuffixes = [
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
  ];

  /// This config for the package at [packageRoot], which takes it from
  /// another file: it also skips the files that match any of the
  /// [packageExclude] globs, which are relative to [packageRoot].
  Config forPackage(String packageRoot, List<Glob> packageExclude) => Config(
    rules: rules,
    packageRules: packageRules,
    parseErrorSeverity: parseErrorSeverity,
    exclude: exclude,
    root: root,
    generated: generated,
    directories: directories,
    packageExclude: List.unmodifiable(packageExclude),
    packageRoot: packageRoot,
  );

  /// Whether [path], relative to the repository root, matches one of the
  /// [exclude] or [packageExclude] globs.
  bool excludes(String path) =>
      _matches(exclude, root, path) ||
      _matches(packageExclude, packageRoot, path);

  /// Whether the file at [packagePath], relative to its package, is in one
  /// of the [directories].
  bool inDirectories(String packagePath) =>
      directories.any((directory) => packagePath.startsWith('$directory/'));

  /// Whether a code generator writes the file at [path], relative to the
  /// repository root, going by its name: it matches one of the [generated]
  /// globs, or without them, ends in one of the [generatedSuffixes].
  bool isGenerated(String path) => switch (generated) {
    null => generatedSuffixes.any(path.endsWith),
    final globs => _matches(globs, root, path),
  };

  /// Whether [path] matches one of the [globs], which are relative to
  /// [root].
  static bool _matches(List<Glob> globs, String root, String path) {
    if (root.isEmpty) return globs.any((glob) => glob.matches(path));
    if (!path.startsWith('$root/')) return false;
    final relative = path.substring(root.length + 1);
    return globs.any((glob) => glob.matches(relative));
  }
}

/// The rules a caller runs, each with its own id, in reporting order.
final class RuleSet(Iterable<RuleEntry> rules) {
  /// Creates the set of [rules].
  ///
  /// Throws an [ArgumentError] when two [rules] share an id, or one is
  /// [Config.parseErrorId], since config and violation ids couldn't tell
  /// them apart.
  this {
    final seen = <String>{};
    for (final RuleEntry(:id) in entries) {
      if (id == Config.parseErrorId) {
        throw ArgumentError.value(
          entries,
          'rules',
          '`$id` is reported by the engine, not by a rule.',
        );
      }
      if (!seen.add(id)) {
        throw ArgumentError.value(
          entries,
          'rules',
          'Two rules have the id `$id`.',
        );
      }
    }
  }

  /// The rules, in reporting order.
  final List<RuleEntry> entries = List.unmodifiable(rules);

  /// The ids that config can name: [Config.parseErrorId], then the id of
  /// each rule, in order.
  List<String> get configIds => [
    Config.parseErrorId,
    for (final entry in entries) entry.id,
  ];

  /// The rule with [id], or `null` when there's none.
  RuleEntry? operator [](String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}
