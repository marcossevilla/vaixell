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

  /// Reads files from [tree] and checks every Dart file in the checked
  /// directories of each of the [packages], `lib` by default, that isn't
  /// generated or excluded by its config, with the rules enabled in that
  /// config. A file that doesn't parse only gets a `parse-error`, which is
  /// always on.
  ///
  /// Each rule checks the files its [RuleScope] covers. A rule whose scope
  /// names files outside the checked directories has those read too, for
  /// that rule only, unless they're directly in the package's directory, in
  /// a hidden directory or `build`, or in a package nested in it.
  ///
  /// A file is generated when its config says so by its name, or when it
  /// has a [GeneratedHeader]. Such a file gets no findings at all, not even
  /// a `parse-error`.
  ///
  /// Then it runs the package rules enabled in each package's config once,
  /// on the package. Their findings can be in any file of the package.
  /// Those in generated or excluded files, in checked files that don't
  /// parse, or in files that [tree] lacks are dropped, and ignore comments
  /// apply to those in Dart files. A package rule can't see which files
  /// [tree] has, and the base tree of `--git-diff` lacks those added since.
  ///
  /// Returns the violations in an unmodifiable list, sorted by path, line
  /// and column, and at the same position in the order of the rules, then
  /// of the package rules.
  ///
  /// Throws a [StateError] when a package rule reports a path that is
  /// outside its package, in a package nested in it, or not normalized,
  /// which is a bug in the rule.
  Future<List<Violation>> run({
    required SourceTree tree,
    required List<Package> packages,
  }) async {
    final byPath = SplayTreeMap<String, List<_Found>>();
    for (final package in packages) {
      final checked = <String, _Checked>{};
      final nested = _nested(package, packages);
      for (final path in await _dartFiles(tree, package, nested)) {
        final file = _parse(package, path, await tree.read(path));
        final generated = GeneratedHeader.of(file).isPresent;
        checked[path] = (
          parses: file.errors.isEmpty,
          ignores: Ignores.of(file),
          generated: generated,
        );
        if (!generated) byPath[path] = _check(package, file);
      }
      for (final found in await _packageFindings(
        tree,
        package,
        nested,
        checked,
      )) {
        (byPath[found.path] ??= []).add(found);
      }
    }
    return List.unmodifiable([
      for (final found in byPath.values) ..._violations(found),
    ]);
  }

  /// The violations of what was [found] in one file, sorted by line and
  /// column, and in the order of [found] at the same position.
  ///
  /// Ids leave out line numbers, so moving code doesn't change them. The
  /// second occurrence of an id in the file gets `#2`, the third `#3`, and
  /// so on, in that order.
  List<Violation> _violations(List<_Found> found) {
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
        it.violation(counts.update(it.baseId, (n) => n + 1, ifAbsent: () => 1)),
    ];
  }

  /// The sorted paths of the Dart files of [package] that at least one of
  /// its rules checks, or that are in its checked directories, without
  /// those that are generated or excluded. Files in the [nested] packages
  /// aren't its own.
  Future<List<String>> _dartFiles(
    SourceTree tree,
    Package package,
    List<String> nested,
  ) async {
    final config = package.config;
    final paths = SplayTreeSet<String>();
    for (final directory in await _listed(tree, package)) {
      for (final path in await tree.listFiles(
        p.posix.join(package.path, directory),
      )) {
        if (!path.endsWith('.dart') || _skips(package, path)) continue;
        if (nested.any((other) => p.posix.isWithin(other, path))) continue;
        final packagePath = _packagePath(package, path);
        final inDirectories = config.inDirectories(packagePath);
        if (inDirectories ||
            config.rules.any(
              (rule) => rule.scope.covers(packagePath, inDirectories: false),
            )) {
          paths.add(path);
        }
      }
    }
    return paths.toList();
  }

  /// The directories of [package] to list, relative to it: its checked
  /// directories, and when a rule's `files` reach outside them, the
  /// top-level directories those globs can match.
  Future<Set<String>> _listed(SourceTree tree, Package package) async {
    final config = package.config;
    final globs = [
      for (final ConfiguredRule(:scope) in config.rules) ...?scope.files,
    ];
    if (globs.isEmpty) return {...config.directories};
    final topLevel = [
      for (final path in await tree.listDirectories(package.path))
        if (p.posix.basename(path) case final name
            when !name.startsWith('.') && name != 'build')
          name,
    ];
    return {
      ...config.directories,
      for (final glob in globs)
        ...switch (p.posix.split(glob.pattern)) {
          [final first, _, ...] when _isLiteral(first) => [first],
          [final only] when !only.contains('**') => const <String>[],
          _ => topLevel,
        },
    };
  }

  /// The characters that make part of a glob match more than itself.
  static final RegExp _globSyntax = RegExp(r'[*?\[\]{}\\]');

  /// Whether [segment], one part of a glob's path, only matches itself.
  bool _isLiteral(String segment) => !_globSyntax.hasMatch(segment);

  /// [path], which is in [package], relative to it.
  String _packagePath(Package package, String path) =>
      package.path.isEmpty ? path : path.substring(package.path.length + 1);

  /// Whether [path] is generated, going by its name, or excluded by the
  /// config of [package].
  bool _skips(Package package, String path) =>
      package.config.isGenerated(path) || package.config.excludes(path);

  List<_Found> _check(Package package, DartFile file) {
    return switch (file.errors) {
      [] => _findings(file, package.config),
      final errors => [_parseError(package, file, errors)],
    };
  }

  /// The findings in [file] of the rules of [config] whose scope covers
  /// it, without those an ignore comment turns off, so they don't take part
  /// in numbering ids. A rule turned off in the whole file doesn't run.
  List<_Found> _findings(DartFile file, Config config) {
    final ignores = Ignores.of(file);
    final inDirectories = config.inDirectories(file.packagePath);
    return [
      for (final ConfiguredRule(:rule, :severity, :scope) in config.rules)
        if (scope.covers(file.packagePath, inDirectories: inDirectories) &&
            !ignores.turnsOffFile(rule.id) &&
            rule.shouldCheck(file))
          for (final finding in rule.check(file))
            if (!ignores.turnsOff(rule.id, line: file.lineAt(finding.offset)))
              _Found.at(rule.id, severity, file, finding, docs: _docsOf(rule)),
    ];
  }

  /// The findings of the package rules of [package], in the order of the
  /// rules, without those outside the rule's scope, in generated or
  /// excluded files, in files that
  /// [tree] lacks, in [checked] files that don't parse, or that an ignore
  /// comment turns off. [checked] holds what the engine keeps of the files
  /// the rules checked, by path, and [nested] the paths of the packages
  /// inside [package].
  Future<List<_Found>> _packageFindings(
    SourceTree tree,
    Package package,
    List<String> nested,
    Map<String, _Checked> checked,
  ) async {
    final dartPackage = DartPackage(path: package.path, name: package.name);
    final files = _Reported(tree, package, checked);
    final found = <_Found>[];
    for (final ConfiguredPackageRule(:rule, :severity, :scope)
        in package.config.packageRules) {
      for (final finding in rule.checkPaths(dartPackage)) {
        _checkNested(rule, finding.path, nested);
        // A package rule reports in any file, so without `files` they all
        // count as being in the checked directories.
        final covered = scope.covers(
          _packagePath(package, finding.path),
          inDirectories: true,
        );
        if (covered && await _keeps(files, rule.id, finding)) {
          found.add(_Found.ofPackage(rule.id, severity, finding));
        }
      }
    }
    return found;
  }

  /// Whether the engine keeps the [finding] of the package rule with the id
  /// [rule], whose file is among [files]: not when the file is generated or
  /// excluded, doesn't exist or was checked and doesn't parse, or when an
  /// ignore comment turns the finding off.
  Future<bool> _keeps(
    _Reported files,
    String rule,
    PackageFinding finding,
  ) async {
    final path = finding.path;
    if (_skips(files.package, path)) return false;
    if (!await files.exists(path)) return false;
    if (!path.endsWith('.dart')) return true;
    final (:parses, :ignores, :generated) = await files.read(path);
    if (generated || !parses) return false;
    return !ignores.turnsOff(rule, line: finding.line);
  }

  /// The paths of the [packages] inside [package], whose files aren't its
  /// own.
  List<String> _nested(Package package, List<Package> packages) {
    final root = package.path.isEmpty ? '.' : package.path;
    return [
      for (final Package(:path) in packages)
        if (path != package.path && p.posix.isWithin(root, path)) path,
    ];
  }

  /// Throws a [StateError] when [path], which [rule] reported, is in one of
  /// the [nested] packages. Its findings there would mix with those of the
  /// nested package's own rules, under another config.
  void _checkNested(PackageRule rule, String path, List<String> nested) {
    for (final package in nested) {
      if (p.posix.isWithin(package, path)) {
        throw StateError(
          '`${rule.id}` reported `$path`, which is in the nested package at '
          '`$package`.',
        );
      }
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

/// What the engine keeps of a Dart file it read: whether it parses, its
/// ignore comments and whether its header says it's generated, not the
/// file, so a run holds one syntax tree at a time.
typedef _Checked = ({bool parses, Ignores ignores, bool generated});

/// The Dart file at [path] of [package] with [content].
DartFile _parse(Package package, String path, String content) {
  return DartFile.parse(
    path: path,
    content: content,
    packageRoot: package.path,
    packageName: package.name,
  );
}

/// The files of [package] that its package rules report, read from [tree].
/// [checked] holds what the engine keeps of the files the rules checked, by
/// path.
///
/// It asks [tree] whether a file exists once, and reads and parses a Dart
/// file the rules didn't check once, however many findings are in it.
final class _Reported(
  final SourceTree tree,
  final Package package,
  final Map<String, _Checked> checked,
) {
  /// Whether [tree] has each file the rules didn't check, by path.
  final Map<String, bool> _exists = {};

  /// What the engine keeps of the Dart files the rules didn't check, by
  /// path.
  final Map<String, _Checked> _unchecked = {};

  /// Whether the file at [path] exists. A file the rules checked does.
  Future<bool> exists(String path) async {
    if (checked.containsKey(path)) return true;
    return _exists[path] ??= await tree.exists(path);
  }

  /// What the engine keeps of the Dart file at [path]. Whether it parses is
  /// only known of a file the rules checked: any other counts as parsing.
  Future<_Checked> read(String path) async {
    final known = checked[path] ?? _unchecked[path];
    if (known != null) return known;
    final file = _parse(package, path, await tree.read(path));
    return _unchecked[path] = (
      parses: true,
      ignores: Ignores.of(file),
      generated: GeneratedHeader.of(file).isPresent,
    );
  }
}

/// What the rule [rule] found at [line] and [column] of the file at
/// [path], reported at [severity], with the rule's [docs], if any.
final class const _Found(
  final String rule,
  final Severity severity, {
  required final String path,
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
         path: file.path,
         line: file.lineAt(finding.offset),
         column: file.columnAt(finding.offset),
         message: finding.message,
         symbol: finding.symbol,
         docs: docs,
       );

  /// The [finding] of the package rule [rule].
  new ofPackage(String rule, Severity severity, PackageFinding finding)
    : this(
        rule,
        severity,
        path: finding.path,
        line: finding.line,
        column: finding.column,
        message: finding.message,
        symbol: finding.symbol,
        docs: null,
      );

  /// The id, before numbering.
  String get baseId => symbol == null ? '$rule:$path' : '$rule:$path:$symbol';

  /// The violation, as the [count]th occurrence of its [baseId] in the
  /// file.
  Violation violation(int count) {
    return Violation(
      id: count == 1 ? baseId : '$baseId#$count',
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
