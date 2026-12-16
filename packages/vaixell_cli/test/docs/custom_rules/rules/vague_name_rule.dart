import 'package:vaixell/vaixell.dart';

/// Registers `vague-name`, which takes a `suffixes` option.
const vagueName = RuleFactory('vague-name', VagueNameRule.fromOptions);

/// Reports classes whose name ends in one of [suffixes], such as `Helper`.
final class const VagueNameRule(final List<String> suffixes)
    extends Rule
    with ChecksDeclarations {
  /// Reads `suffixes`, a list of strings, from the rule's options.
  factory fromOptions(OptionValue options) {
    options.allowOnly({'suffixes'});
    return VagueNameRule([
      for (final suffix in options['suffixes'].asList()) suffix.asString(),
    ]);
  }

  @override
  String get id => 'vague-name';

  @override
  Finding? checkDeclaration(Declaration declaration) => switch (declaration) {
    ClassDeclaration(:final name) when suffixes.any(name.endsWith) =>
      Finding.at(
        declaration,
        message: '`$name` says nothing about what the class does. Rename it.',
      ),
    _ => null,
  };
}
