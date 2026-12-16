import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/rules/built_in_rule.dart';
import 'package:vaixell/src/rules/rule.dart';

/// Reports imports that cross a boundary declared in config, as "files
/// under `lib/domain/` can't import `package:flutter/`".
///
/// It only reads the URIs of the imports, including those of their `if`
/// branches, so it needs no type resolution. It does nothing without
/// options, so `recommended` leaves it off.
///
/// Ids use the URI of the import, so reordering imports doesn't change
/// them.
final class ForbiddenImportRule(Iterable<ImportBoundary> boundaries)
    extends Rule
    with BuiltInRule, ChecksImports {
  /// Creates the rule that reports the imports its [boundaries] forbid.
  this;

  /// Creates the rule from its [options] in config: `imports`, a list of
  /// boundaries, each as [ImportBoundary.fromOptions] reads it.
  ///
  /// Throws a [ConfigException] when `imports` is missing or isn't a list
  /// of valid boundaries, or when there's another option.
  factory fromOptions(OptionValue options) {
    options.allowOnly(const {_importsKey});
    return ForbiddenImportRule([
      for (final entry in options[_importsKey].asList())
        ImportBoundary.fromOptions(entry),
    ]);
  }

  /// The rule's id.
  static const String ruleId = 'forbidden-import';

  static const String _importsKey = 'imports';

  /// The boundaries, in the order of config. The first that forbids an
  /// import reports it.
  final List<ImportBoundary> boundaries = List.unmodifiable(boundaries);

  @override
  String get id => ruleId;

  @override
  bool get recommended => false;

  @override
  Finding? checkImport(DartFile file, Import import) {
    for (final boundary in boundaries) {
      if (!boundary.appliesTo(file)) continue;
      final forbidden = boundary.forbidden(file, import);
      if (forbidden == null) continue;
      return Finding.at(
        import,
        message:
            'Importing `${import.uri}` is not allowed '
            '${boundary.where}: it matches `$forbidden`. Move the code that '
            'needs it to a layer that can import it.',
      );
    }
    return null;
  }
}

/// One entry of `imports`: the files it applies to and what they can't
/// import.
final class ImportBoundary({
  required Iterable<String> forbid,
  Iterable<String> files = const [],
  Iterable<String> exclude = const [],
}) {
  /// Creates a boundary for the files that match one of the [files] globs,
  /// or for every file without them, and none of the [exclude] globs. Both
  /// are relative to the package.
  ///
  /// Each entry of [forbid] is either the start of a URI, as
  /// `package:flutter/` or `dart:io`, or a glob for files of the same
  /// package, relative to it, as `lib/data/**`. A glob matches the file a
  /// relative import or an import of the package itself points at.
  ///
  /// Throws a [FormatException] when a glob doesn't parse.
  this;

  /// Creates the boundary of one entry of `imports` in config: `forbid`, a
  /// list, and optionally `files` and `exclude`, each a glob or a list of
  /// them.
  ///
  /// Throws a [ConfigException] when `forbid` is missing or empty, a value
  /// has the wrong type, a glob doesn't parse or there's another key.
  factory fromOptions(OptionValue entry) {
    entry.allowOnly(const {_filesKey, _excludeKey, _forbidKey});
    final options = entry.asMap();
    final forbid = entry[_forbidKey];
    final forbidden = [for (final item in forbid.asList()) _checked(item)];
    if (forbidden.isEmpty) {
      throw forbid.error('`$_forbidKey` must list at least one import.');
    }
    return ImportBoundary(
      forbid: forbidden,
      files: _globs(options[_filesKey]),
      exclude: _globs(options[_excludeKey]),
    );
  }

  static const String _filesKey = 'files';
  static const String _excludeKey = 'exclude';
  static const String _forbidKey = 'forbid';

  /// The globs in [value], a glob or a list of them, or none when it's
  /// `null`.
  static List<String> _globs(OptionValue? value) {
    if (value == null) return const [];
    final List<OptionValue> items;
    try {
      items = value.asList();
    } on ConfigException {
      return [_checked(value, isGlob: true)];
    }
    return [for (final item in items) _checked(item, isGlob: true)];
  }

  /// The string in [value], once it's known to parse as a glob when it's
  /// one: always when [isGlob], and otherwise unless it's the start of a
  /// URI.
  static String _checked(OptionValue value, {bool isGlob = false}) {
    final text = value.asString();
    if (!isGlob && _isUri(text)) return text;
    try {
      Glob(text);
    } on FormatException catch (error) {
      throw value.error('Invalid glob `$text`: ${error.message}');
    }
    return text;
  }

  /// Whether [text] is the start of a `dart:` or `package:` URI, and not a
  /// glob for files.
  static bool _isUri(String text) =>
      text.startsWith('dart:') || text.startsWith('package:');

  static Glob _glob(String pattern) =>
      Glob(pattern, context: p.posix, caseSensitive: true);

  /// The globs of the files this applies to, as written. Empty for every
  /// file.
  final List<String> files = List.unmodifiable(files);

  /// What the files can't import, as written.
  final List<String> forbid = List.unmodifiable(forbid);

  final List<Glob> _files = [for (final pattern in files) _glob(pattern)];

  final List<Glob> _exclude = [for (final pattern in exclude) _glob(pattern)];

  /// The entries of [forbid] that are globs for files, by pattern.
  final Map<String, Glob> _forbiddenFiles = {
    for (final pattern in forbid)
      if (!_isUri(pattern)) pattern: _glob(pattern),
  };

  /// Where this applies, for a message: `in <files>`, or `here` for every
  /// file.
  String get where => files.isEmpty
      ? 'here'
      : 'in ${files.map((pattern) => '`$pattern`').join(', ')}';

  /// Whether this applies to [file].
  bool appliesTo(DartFile file) {
    final path = file.packagePath;
    if (_exclude.any((glob) => glob.matches(path))) return false;
    return _files.isEmpty || _files.any((glob) => glob.matches(path));
  }

  /// The entry of [forbid] that [import], written in [file], matches, or
  /// `null` when it's allowed.
  String? forbidden(DartFile file, Import import) {
    final uris = [import.uri, ...import.conditionalUris];
    final imported = _packagePath(file, import.path);
    for (final pattern in forbid) {
      final matches = switch (_forbiddenFiles[pattern]) {
        null => uris.any((uri) => uri.startsWith(pattern)),
        final glob => imported != null && glob.matches(imported),
      };
      if (matches) return pattern;
    }
    return null;
  }

  /// [path], relative to the repository root, relative to the package of
  /// [file], or `null` when it's outside the package or there's no path.
  String? _packagePath(DartFile file, String? path) {
    if (path == null) return null;
    final root = file.path.substring(
      0,
      file.path.length - file.packagePath.length,
    );
    return path.startsWith(root) ? path.substring(root.length) : null;
  }
}
