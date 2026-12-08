part of '../model.dart';

/// The URI, kind and path every directive resolves the same way. It
/// doesn't implement [Directive], so that switches over [Directive] stay
/// exhaustive with its three public subtypes.
mixin _AstDirective {
  _AstDartFile get file;

  ast.UriBasedDirective get node;

  String get uri => node.uri.stringValue ?? '';

  String get symbol => uri;

  UriKind get kind => switch (uri) {
    _ when uri.startsWith('dart:') => UriKind.dart,
    _ when uri.startsWith('package:') => UriKind.package,
    _ => UriKind.relative,
  };

  String? get path => switch ((kind, file.packageName)) {
    _ when node.uri.stringValue == null => null,
    (UriKind.relative, _) => p.posix.normalize(
      p.posix.join(p.posix.dirname(file.path), uri),
    ),
    (UriKind.package, final name?) when uri.startsWith('package:$name/') =>
      p.posix.join(
        file.packageRoot,
        'lib',
        uri.substring('package:$name/'.length),
      ),
    _ => null,
  };
}

/// The combinators and `if` branches of imports and exports.
mixin _AstNamespaceDirective on _AstDirective {
  @override
  ast.NamespaceDirective get node;

  late final List<String> shownNames = List.unmodifiable([
    for (final combinator in node.combinators)
      if (combinator is ast.ShowCombinator)
        for (final name in combinator.shownNames) name.name,
  ]);

  late final List<String> hiddenNames = List.unmodifiable([
    for (final combinator in node.combinators)
      if (combinator is ast.HideCombinator)
        for (final name in combinator.hiddenNames) name.name,
  ]);

  late final List<String> conditionalUris = List.unmodifiable([
    for (final configuration in node.configurations)
      configuration.uri.stringValue ?? '',
  ]);
}

final class _AstImport(
  @override final _AstDartFile file,
  @override final ast.ImportDirective node,
) with _AstDirective, _AstNamespaceDirective implements Import {
  @override
  int get offset => node.importKeyword.offset;

  @override
  String? get prefix => node.prefix?.name;

  @override
  bool get isDeferred => node.deferredKeyword != null;
}

final class _AstExport(
  @override final _AstDartFile file,
  @override final ast.ExportDirective node,
) with _AstDirective, _AstNamespaceDirective implements Export {
  @override
  int get offset => node.exportKeyword.offset;
}

final class _AstPart(
  @override final _AstDartFile file,
  @override final ast.PartDirective node,
) with _AstDirective implements Part {
  @override
  int get offset => node.partKeyword.offset;
}
