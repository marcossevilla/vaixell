part of 'model.dart';

/// One package as a package rule sees it.
abstract interface class DartPackage {
  /// Creates the package at [path], relative to the repository root, where
  /// `''` is the root itself, with the `pubspec.yaml` [name].
  factory({required String path, String? name}) = _DartPackage;

  /// The package directory, relative to the repository root, or `''`.
  String get path;

  /// The `name` in `pubspec.yaml`, or `null` when there's none.
  String? get name;
}

final class const _DartPackage({
  @override required final String path,
  @override final String? name,
}) implements DartPackage;
