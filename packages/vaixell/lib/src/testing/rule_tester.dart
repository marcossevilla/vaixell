import 'dart:io';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;
import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/rules/rule.dart';

/// The package that [RuleTester.checkSource] places its file in, or that
/// [RuleTester.checkPackage] checks: its directory, relative to the
/// repository root, and its `pubspec.yaml` name.
///
/// The testing API has its own type because the package types vaixell
/// discovers and checks aren't part of its public API.
final class const TestPackage({
  /// The package directory, relative to the repository root, where `''` is
  /// the root itself.
  required final String path,

  /// The package's `pubspec.yaml` name, or `null` when it has none.
  final String? name,
}) {
  /// Creates a package at [path] named [name].
  this;
}

/// Runs rules on source and builds rules from option fixtures, the way
/// vaixell does, for rule tests.
final class const RuleTester() {
  /// Creates the tester.
  this;

  /// The findings of [rule] in [source], sorted by offset, as if [source]
  /// were the file at [path] of [package]. Paths are relative to the
  /// repository root, the form vaixell reports.
  ///
  /// Throws an [ArgumentError] when [path] isn't under the `lib/` of
  /// [package], and a [FormatException] that names each syntax error with
  /// its line and column when [source] doesn't parse.
  List<Finding> checkSource(
    Rule rule,
    String source, {
    String path = 'lib/a.dart',
    TestPackage package = const TestPackage(path: ''),
  }) {
    final lib = p.posix.join(package.path, 'lib');
    if (!p.posix.isWithin(lib, path)) {
      throw ArgumentError.value(path, 'path', 'Must be under `$lib/`');
    }
    final file = DartFile.parse(
      path: path,
      content: source,
      packageRoot: package.path,
      packageName: package.name,
    );
    if (file.errors.isNotEmpty) throw _syntaxErrors(file);
    if (!rule.shouldCheck(file)) return const [];
    final findings = rule.check(file).toList();
    mergeSort(findings, compare: (a, b) => a.offset.compareTo(b.offset));
    return findings;
  }

  /// The findings of [rule] in [package], made of [files] by path relative
  /// to the package, sorted by path, line and column. Their paths are
  /// relative to the repository root, the form vaixell reports.
  ///
  /// Throws a [StateError] when a finding is outside [package] or in a file
  /// that isn't one of [files], as vaixell does.
  List<PackageFinding> checkPackage(
    PackageRule rule, {
    required Map<String, String> files,
    TestPackage package = const TestPackage(path: ''),
  }) {
    final paths = {
      for (final path in files.keys) p.posix.join(package.path, path),
    };
    final root = package.path.isEmpty ? '.' : package.path;
    final findings = rule.check(
      DartPackage(path: package.path, name: package.name),
    );
    for (final PackageFinding(:path) in findings) {
      if (!p.posix.isWithin(root, path)) {
        throw StateError(
          '`${rule.id}` reported `$path`, which is outside the package at '
          '`${package.path}`.',
        );
      }
      if (!paths.contains(path)) {
        throw StateError(
          '`${rule.id}` reported `$path`, which does not exist.',
        );
      }
    }
    final sorted = [...findings];
    mergeSort(sorted, compare: _byPosition);
    return sorted;
  }

  /// Orders findings by path, line and column, keeping ties in order.
  static int _byPosition(PackageFinding a, PackageFinding b) =>
      switch (a.path.compareTo(b.path)) {
        0 => switch (a.line.compareTo(b.line)) {
          0 => a.column.compareTo(b.column),
          final order => order,
        },
        final order => order,
      };

  /// The rule [factory] builds from the options in the YAML file at
  /// [fixture]: the rule's entry in config, without `severity`. An empty
  /// file means the rule is enabled without options.
  ///
  /// Throws a [ConfigException] with [fixture]'s path, line and column when
  /// the options aren't valid.
  Rule createRule(RuleFactory factory, {required String fixture}) {
    final node = File(fixture).readAsStringSync().parseYaml(path: fixture);
    final options = node.value == null
        ? YamlOptionValue.empty(name: factory.id, path: fixture)
        : YamlOptionValue.of(node, name: factory.id, path: fixture);
    return factory.build(options);
  }

  FormatException _syntaxErrors(DartFile file) {
    return FormatException(
      [
        '`${file.path}` has syntax errors:',
        for (final SyntaxError(:offset, :message) in file.errors)
          '  ${file.lineAt(offset)}:${file.columnAt(offset)}: $message',
      ].join('\n'),
    );
  }
}
