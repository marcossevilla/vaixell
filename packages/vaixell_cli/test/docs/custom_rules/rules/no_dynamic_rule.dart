import 'package:vaixell/vaixell.dart';

/// Reports `dynamic` wherever it's written as a type.
final class const NoDynamicRule() extends Rule with ChecksTypeAnnotations {
  @override
  String get id => 'no-dynamic';

  @override
  Severity get defaultSeverity => Severity.warning;

  @override
  Finding? checkTypeAnnotation(TypeAnnotation type) => switch (type) {
    TypeAnnotation(name: 'dynamic') => Finding.at(
      type,
      message: '`dynamic` turns type checking off. Use a type or `Object?`.',
    ),
    _ => null,
  };
}
