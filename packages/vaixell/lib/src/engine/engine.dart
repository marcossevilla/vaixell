import 'dart:collection';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;
import 'package:vaixell/src/config/config.dart';
import 'package:vaixell/src/engine/package.dart';
import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/rules/built_in_rule.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/source/source_tree.dart';
import 'package:vaixell/src/violation/violation.dart';

/// Runs rules over the Dart files of packages.
class const Engine() {
  /// Creates an engine.
  this;

  /// The suffixes of files produced by code generators, which aren't
  /// checked.
  static const List<String> _generatedSuffixes = [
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

  /// Reads files from [tree] and checks every Dart file under each of the
  /// [packages]' `lib/` that isn't generated or excluded by its config, with
  /// the rules enabled in that config. A file that doesn't parse only gets a
  /// `parse-error`, which is always on.
  ///
  /// Then it runs the package rules enabled in each package's config once,
  /// on the package. Their findings can be in any file of the package.
  /// Those in generated or excluded files, or in checked files that don't
  /// parse, are dropped, and ignore comments apply to those in Dart files.
  ///
  /// Returns the violations in an unmodifiable list, sorted by path, line
  /// and column, and at the same position in the order of the rules, then
  /// of the package rules.
  ///
  /// Throws a [StateError] when a package rule reports a path outside its
  /// package or a file that doesn't exist, which is a bug in the rule.
  Future<List<Violation>> run({
    required SourceTree tree,
    required List<Package> packages,
  }) async {
    final byPath = SplayTreeMap<String, List<_Found>>();
    for (final package in packages) {
      final checked = <String, DartFile>{};
      for (final path in await _dartFiles(tree, package)) {
        final file = _parse(package, path, await tree.read(path));
        checked[path] = file;
        byPath[path] = _check(package, file);
      }
      for (final (path, found) in await _packageFindings(
        tree,
        package,
        checked,
      )) {
        (byPath[path] ??= []).add(found);
      }
    }
    return List.unmodifiable([
      for (final MapEntry(key: path, value: found) in byPath.entries)
        ..._violations(path, found),
    ]);
  }

  /// The violations of what was [found] in the file at [path], sorted by
  /// line and column, and in the order of [found] at the same position.
  ///
  /// Ids leave out line numbers, so moving code doesn't change them. The
  /// second occurrence of an id in the file gets `#2`, the third `#3`, and
  /// so on, in that order.
  List<Violation> _violations(String path, List<_Found> found) {
    // Stable, so findings at the same position keep their order.
    mergeSort(
      found,
      compare: (a, b) => switch (a.line.compareTo(b.line)) {
        0 => a.column.compareTo(b.column),
        final order => order,
      },
    );
    final counts = <String, int>{};
    return [
      for (final it in found)
        it.violation(
          path,
          counts.update(it.baseId(path), (n) => n + 1, ifAbsent: () => 1),
        ),
    ];
  }

  Future<List<String>> _dartFiles(SourceTree tree, Package package) async {
    return [
      for (final path in await tree.listFiles(
        p.posix.join(package.path, 'lib'),
      ))
        if (path.endsWith('.dart') && !_skips(package, path)) path,
    ];
  }

  /// Whether [path] is generated or excluded by the config of [package].
  bool _skips(Package package, String path) =>
      _generatedSuffixes.any(path.endsWith) || package.config.excludes(path);

  DartFile _parse(Package package, String path, String content) =>
      DartFile.parse(
        path: path,
        content: content,
        packageRoot: package.path,
        packageName: package.name,
      );

  List<_Found> _check(Package package, DartFile file) {
    return switch (file.errors) {
      [] => _findings(file, package.config.rules),
      final errors => [_parseError(package, file, errors)],
    };
  }

  /// The findings of [rules] in [file], without those an ignore comment
  /// turns off, so they don't take part in numbering ids. A rule turned off
  /// in the whole file doesn't run.
  List<_Found> _findings(DartFile file, List<ConfiguredRule> rules) {
    final ignores = Ignores.of(file);
    return [
      for (final ConfiguredRule(:rule, :severity) in rules)
        if (!ignores.turnsOffFile(rule.id) && rule.shouldCheck(file))
          for (final finding in rule.check(file))
            if (!ignores.turnsOff(rule.id, line: file.lineAt(finding.offset)))
              _Found.at(rule.id, severity, file, finding, docs: _docsOf(rule)),
    ];
  }

  /// The findings of the package rules of [package], by path, in the order
  /// of the rules, without those [_drops] leaves out. [checked] holds the
  /// files the rules checked, by path.
  Future<List<(String, _Found)>> _packageFindings(
    SourceTree tree,
    Package package,
    Map<String, DartFile> checked,
  ) async {
    final dartPackage = DartPackage(path: package.path, name: package.name);
    final unchecked = <String, DartFile>{};
    Future<DartFile> read(String path) async =>
        checked[path] ??
        (unchecked[path] ??= _parse(package, path, await tree.read(path)));
    final found = <(String, _Found)>[];
    for (final ConfiguredPackageRule(:rule, :severity)
        in package.config.packageRules) {
      for (final finding in rule.check(dartPackage)) {
        await _checkPath(tree, package, rule, finding.path);
        if (_skips(package, finding.path)) continue;
        if (finding.path.endsWith('.dart') &&
            _drops(rule, finding, await read(finding.path), checked)) {
          continue;
        }
        found.add((
          finding.path,
          _Found(
            rule.id,
            severity,
            line: finding.line,
            column: finding.column,
            message: finding.message,
            symbol: finding.symbol,
            docs: null,
          ),
        ));
      }
    }
    return found;
  }

  /// Whether [finding] of [rule] in [file] is left out: [file] was
  /// [checked] and doesn't parse, so it only gets a `parse-error`, or an
  /// ignore comment turns [finding] off.
  bool _drops(
    PackageRule rule,
    PackageFinding finding,
    DartFile file,
    Map<String, DartFile> checked,
  ) =>
      (checked.containsKey(file.path) && file.errors.isNotEmpty) ||
      Ignores.of(file).turnsOff(rule.id, line: finding.line);

  /// Throws a [StateError] when [path], which [rule] reported, isn't a file
  /// of [package].
  Future<void> _checkPath(
    SourceTree tree,
    Package package,
    PackageRule rule,
    String path,
  ) async {
    final root = package.path.isEmpty ? '.' : package.path;
    if (!p.posix.isWithin(root, path)) {
      throw StateError(
        '`${rule.id}` reported `$path`, which is outside the package at '
        '`${package.path}`.',
      );
    }
    if (!await tree.exists(path)) {
      throw StateError('`${rule.id}` reported `$path`, which does not exist.');
    }
  }

  /// The page that documents [rule], if it's one of vaixell's.
  Uri? _docsOf(Rule rule) => rule is BuiltInRule ? rule.docs : null;

  /// The only finding of a file that doesn't parse, at its first error.
  _Found _parseError(Package package, DartFile file, List<SyntaxError> errors) {
    final [first, ...rest] = errors;
    return _Found.at(
      Config.parseErrorId,
      package.config.parseErrorSeverity,
      file,
      Finding(
        offset: first.offset,
        message:
            'Syntax error: ${first.message}'
            '${rest.isEmpty ? '' : ' (and ${rest.length} more)'}',
      ),
      docs: const RuleDocs(Config.parseErrorId).url,
    );
  }
}

/// What the rule [rule] found at [line] and [column] of a file, reported
/// at [severity], with the rule's [docs], if any.
final class const _Found(
  final String rule,
  final Severity severity, {
  required final int line,
  required final int column,
  required final String message,
  required final String? symbol,
  required final Uri? docs,
}) {
  /// The [finding] of [rule] in [file].
  new at(
    String rule,
    Severity severity,
    DartFile file,
    Finding finding, {
    Uri? docs,
  }) : this(
         rule,
         severity,
         line: file.lineAt(finding.offset),
         column: file.columnAt(finding.offset),
         message: finding.message,
         symbol: finding.symbol,
         docs: docs,
       );

  /// The id in the file at [path], before numbering.
  String baseId(String path) =>
      symbol == null ? '$rule:$path' : '$rule:$path:$symbol';

  /// The violation in the file at [path], as the [count]th occurrence of
  /// its [baseId] there.
  Violation violation(String path, int count) {
    final base = baseId(path);
    return Violation(
      id: count == 1 ? base : '$base#$count',
      rule: rule,
      severity: severity,
      path: path,
      line: line,
      column: column,
      message: message,
      docs: docs,
    );
  }
}
