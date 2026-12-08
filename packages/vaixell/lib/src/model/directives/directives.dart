part of '../model.dart';

/// An `import`, `export` or `part` directive. Its offset is its keyword's
/// and its symbol is its [uri].
sealed class Directive implements Reportable {
  /// The URI as written, for example `package:flutter/material.dart`, or
  /// `''` when it isn't a plain string.
  String get uri;

  /// Whether [uri] is a `dart:`, `package:` or relative URI.
  UriKind get kind;

  /// The file [uri] points at, relative to the repository root, for
  /// relative URIs and URIs of the file's own package (by its
  /// `pubspec.yaml` name). `null` otherwise, and when the URI isn't a plain
  /// string.
  ///
  /// The URIs of `if` branches aren't resolved.
  String? get path;
}

/// An `import` directive.
abstract interface class Import implements Directive {
  /// The name after `as`, or `null` when there's none.
  String? get prefix;

  /// Whether it's `deferred as`.
  bool get isDeferred;

  /// The names after `show`, in source order, across every `show`.
  List<String> get shownNames;

  /// The names after `hide`, in source order, across every `hide`.
  List<String> get hiddenNames;

  /// The URIs of its `if` branches, in source order, each as written or
  /// `''` when it isn't a plain string.
  List<String> get conditionalUris;
}

/// An `export` directive.
abstract interface class Export implements Directive {
  /// The names after `show`, in source order, across every `show`.
  List<String> get shownNames;

  /// The names after `hide`, in source order, across every `hide`.
  List<String> get hiddenNames;

  /// The URIs of its `if` branches, in source order, each as written or
  /// `''` when it isn't a plain string.
  List<String> get conditionalUris;
}

/// A `part` directive. `part of` isn't one: it's [DartFile.partOf].
abstract interface class Part implements Directive;

/// The kinds of [Directive.uri].
enum UriKind {
  /// A `dart:` URI.
  dart,

  /// A `package:` URI.
  package,

  /// A URI relative to the file.
  relative,
}
