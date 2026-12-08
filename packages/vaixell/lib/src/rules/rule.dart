import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/violation/violation.dart';

/// Something a [Rule] found in a file, before it gets an id.
///
/// Findings are equal when their [offset], [message] and [symbol] are, so
/// rule tests can compare them directly.
@immutable
final class const Finding({
  /// The character offset of the finding in the file.
  required final int offset,

  /// A human-readable description of the finding.
  required final String message,

  /// The symbol path that identifies the finding within its file, for
  /// example `Foo.bar`, or `null` when the file itself is the subject.
  final String? symbol,
}) {
  /// Creates a finding at [offset] in the file.
  this;

  /// A finding at [element]. Its symbol is the element's, followed by
  /// `@qualifier` when there's one, as in `ApiClient.getUser@decode`.
  new at(Reportable element, {required String message, String? qualifier})
    : this(
        offset: element.offset,
        message: message,
        symbol: qualifier == null
            ? element.symbol
            : '${element.symbol ?? ''}@$qualifier',
      );

  @override
  bool operator ==(Object other) =>
      other is Finding &&
      other.offset == offset &&
      other.message == message &&
      other.symbol == symbol;

  @override
  int get hashCode => Object.hash(offset, message, symbol);

  @override
  String toString() =>
      'Finding($offset${symbol == null ? '' : ' $symbol'}: $message)';
}

/// Something a [PackageRule] found in a file of its package.
///
/// It has a line and column rather than an offset, since the file may not
/// be Dart, such as `pubspec.yaml`. Package findings are equal when all
/// their fields are, so rule tests can compare them directly.
@immutable
final class const PackageFinding({
  /// The file, relative to the repository root. It must be in the package.
  required final String path,

  /// The 1-based line in the file.
  required final int line,

  /// The 1-based column in the file.
  required final int column,

  /// A human-readable description of the finding.
  required final String message,

  /// The symbol path that identifies the finding within its file, or
  /// `null` when the file itself is the subject.
  final String? symbol,
}) {
  /// Creates a finding at [line] and [column] of the file at [path].
  this
    : assert(line >= 1, 'Lines are 1-based.'),
      assert(column >= 1, 'Columns are 1-based.');

  /// A finding at [element] of [file]. Its symbol is the element's,
  /// followed by `@qualifier` when there's one.
  new at(
    DartFile file,
    Reportable element, {
    required String message,
    String? qualifier,
  }) : this(
         path: file.path,
         line: file.lineAt(element.offset),
         column: file.columnAt(element.offset),
         message: message,
         symbol: qualifier == null
             ? element.symbol
             : '${element.symbol ?? ''}@$qualifier',
       );

  /// A finding about the whole file at [path], at line 1, column 1.
  const new file(String path, {required String message})
    : this(path: path, line: 1, column: 1, message: message);

  @override
  bool operator ==(Object other) =>
      other is PackageFinding &&
      other.path == path &&
      other.line == line &&
      other.column == column &&
      other.message == message &&
      other.symbol == symbol;

  @override
  int get hashCode => Object.hash(path, line, column, message, symbol);

  @override
  String toString() =>
      'PackageFinding($path:$line:$column'
      '${symbol == null ? '' : ' $symbol'}: $message)';
}

/// An entry of the list of rules that vaixell runs: a [Rule] or a
/// [RuleFactory] that builds one from options, or a [PackageRule] or a
/// [PackageRuleFactory] that builds one.
sealed class RuleEntry {
  /// The id used in config and in violation ids, for example
  /// `static-method`.
  String get id;

  /// The severity used by `recommended` and when config only enables the
  /// rule.
  Severity get defaultSeverity;

  /// Whether `recommended` enables it.
  bool get recommended;

  /// What runs for one config, built with its [options]: a [Rule] or a
  /// [PackageRule], as each entry declares.
  ///
  /// Throws a [StateError] when what it builds has another [id], which is a
  /// bug in the rule, not in config.
  RuleEntry build(OptionValue options);
}

/// An architecture rule.
///
/// A rule overrides [check], or mixes in [ChecksDeclarations],
/// [ChecksMembers], [ChecksImports], [ChecksDirectives], [ChecksExpressions]
/// or [ChecksTypeAnnotations], which implement [check] by asking about one
/// kind of element at a time. They chain through `super`, so they combine
/// in any order.
abstract base class const Rule() implements RuleEntry {
  /// Allows subclasses to be const.
  this;

  @override
  Severity get defaultSeverity => Severity.error;

  @override
  bool get recommended => true;

  /// This rule itself, since it takes no options.
  @override
  Rule build(OptionValue options) => this;

  /// Whether to check [file] at all. When it's `false`, vaixell and
  /// `RuleTester` don't call [check].
  ///
  /// The `Checks…` mixins also return nothing when it's `false`, so calling
  /// their [check] directly honors it. A rule that overrides [check] without
  /// them only gets that from vaixell's callers, so a direct call doesn't
  /// honor it unless [check] asks [shouldCheck] itself.
  bool shouldCheck(DartFile file) => true;

  /// The findings in [file], in any order.
  List<Finding> check(DartFile file) => const [];

  /// [inherited] plus the findings [visit] returns, sorted by offset, or
  /// nothing when [shouldCheck] is `false` for [file].
  List<Finding> _addFindings(
    DartFile file,
    List<Finding> inherited,
    Iterable<Finding?> Function() visit,
  ) {
    if (!shouldCheck(file)) return const [];
    final findings = [...inherited, ...visit().nonNulls];
    // Stable, so findings at the same offset keep their order.
    mergeSort(findings, compare: (a, b) => a.offset.compareTo(b.offset));
    return findings;
  }
}

/// A rule that takes options, registered as what builds it from them.
///
/// The config loader calls [create] once for each config that enables the
/// rule, with the rule's entry without `severity`, or with no options when
/// it's only enabled. Readers of [OptionValue] report bad options at their
/// position in the config file.
final class const RuleFactory(
  @override final String id,

  /// Builds the rule from one config's options. The rule's
  /// [RuleEntry.id] must be [id].
  final Rule Function(OptionValue options) create, {
  @override final Severity defaultSeverity = Severity.error,
  @override final bool recommended = true,
}) implements RuleEntry {
  /// Creates a factory for the rule [id] that [create] builds. Its
  /// [defaultSeverity] and [recommended] count, not the built rule's.
  this;

  /// The rule that [create] builds from [options].
  @override
  Rule build(OptionValue options) => switch (create(options)) {
    final rule when rule.id == id => rule,
    final rule => throw StateError(
      'The factory for `$id` built a rule with id `${rule.id}`.',
    ),
  };
}

/// An architecture rule that reads a whole package rather than one file.
abstract base class const PackageRule() implements RuleEntry {
  /// Allows subclasses to be const.
  this;

  @override
  Severity get defaultSeverity => Severity.error;

  @override
  bool get recommended => true;

  /// This package rule itself, since it takes no options.
  @override
  PackageRule build(OptionValue options) => this;

  /// The findings of [check] in [package], once their paths are known to be
  /// its own. Vaixell and `RuleTester` call it instead of [check], so both
  /// reject the same paths.
  ///
  /// Throws a [StateError] when a finding's path is outside [package] or
  /// isn't normalized, as `lib/./a.dart` isn't, which is a bug in the rule.
  @internal
  @nonVirtual
  List<PackageFinding> checkPaths(DartPackage package) {
    final root = package.path.isEmpty ? '.' : package.path;
    final findings = check(package);
    for (final PackageFinding(:path) in findings) {
      if (!p.posix.isWithin(root, path)) {
        throw StateError(
          '`$id` reported `$path`, which is outside the package at '
          '`${package.path}`.',
        );
      }
      if (p.posix.normalize(path) != path) {
        throw StateError(
          '`$id` reported `$path`, which is not normalized. Report '
          '`${p.posix.normalize(path)}` instead.',
        );
      }
    }
    return findings;
  }

  /// The findings in [package], in any order.
  List<PackageFinding> check(DartPackage package);
}

/// A package rule that takes options, registered as what builds it from
/// them, with the same contract as [RuleFactory].
final class const PackageRuleFactory(
  @override final String id,

  /// Builds the package rule from one config's options. The rule's
  /// [RuleEntry.id] must be [id].
  final PackageRule Function(OptionValue options) create, {
  @override final Severity defaultSeverity = Severity.error,
  @override final bool recommended = true,
}) implements RuleEntry {
  /// Creates a factory for the package rule [id] that [create] builds. Its
  /// [defaultSeverity] and [recommended] count, not the built rule's.
  this;

  /// The package rule that [create] builds from [options].
  @override
  PackageRule build(OptionValue options) => switch (create(options)) {
    final rule when rule.id == id => rule,
    final rule => throw StateError(
      'The factory for `$id` built a package rule with id `${rule.id}`.',
    ),
  };
}

/// Calls [checkDeclaration] for every top-level declaration in the file.
base mixin ChecksDeclarations on Rule {
  /// The finding for [declaration], if any.
  Finding? checkDeclaration(Declaration declaration);

  @override
  List<Finding> check(DartFile file) => _addFindings(
    file,
    super.check(file),
    () => file.declarations.map(checkDeclaration),
  );
}

/// Calls [checkMember] for every member of every class, mixin, enum,
/// extension and extension type in the file.
base mixin ChecksMembers on Rule {
  /// The finding for [member] of [type], if any.
  Finding? checkMember(TypeDeclaration type, Member member);

  @override
  List<Finding> check(DartFile file) => _addFindings(
    file,
    super.check(file),
    () => [
      for (final type in file.declarations.whereType<TypeDeclaration>())
        for (final member in type.members) checkMember(type, member),
    ],
  );
}

/// Calls [checkImport] for every `import` in the file.
base mixin ChecksImports on Rule {
  /// The finding for [import] in [file], if any.
  Finding? checkImport(DartFile file, Import import);

  @override
  List<Finding> check(DartFile file) => _addFindings(
    file,
    super.check(file),
    () => [for (final import in file.imports) checkImport(file, import)],
  );
}

/// Calls [checkDirective] for every `import`, `export` and `part` in the
/// file, in source order. A rule that mixes in [ChecksImports] too is asked
/// about each import twice.
base mixin ChecksDirectives on Rule {
  /// The finding for [directive] in [file], if any.
  Finding? checkDirective(DartFile file, Directive directive);

  @override
  List<Finding> check(DartFile file) => _addFindings(
    file,
    super.check(file),
    () => [
      for (final directive in <Directive>[
        ...file.imports,
        ...file.exports,
        ...file.parts,
      ]..sort((a, b) => a.offset.compareTo(b.offset)))
        checkDirective(file, directive),
    ],
  );
}

/// Calls [checkExpression] for every expression in the file.
base mixin ChecksExpressions on Rule {
  /// The finding for [expression], if any.
  Finding? checkExpression(Expression expression);

  @override
  List<Finding> check(DartFile file) => _addFindings(
    file,
    super.check(file),
    () => file.expressions.map(checkExpression),
  );
}

/// Calls [checkTypeAnnotation] for every type annotation in the file.
base mixin ChecksTypeAnnotations on Rule {
  /// The finding for [type], if any.
  Finding? checkTypeAnnotation(TypeAnnotation type);

  @override
  List<Finding> check(DartFile file) => _addFindings(
    file,
    super.check(file),
    () => file.typeAnnotations.map(checkTypeAnnotation),
  );
}

/// Skips files under any of [skippedDirectories], such as `models`.
base mixin SkipsDirectories on Rule {
  /// The directory names whose files aren't checked, at any depth.
  Set<String> get skippedDirectories;

  @override
  bool shouldCheck(DartFile file) =>
      !file.directories.any(skippedDirectories.contains) &&
      super.shouldCheck(file);
}
