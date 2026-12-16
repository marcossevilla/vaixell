import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/rules/rule.dart';

/// Tells the functions the VM calls from outside Dart, which are annotated
/// `@pragma('vm:entry-point')`: handlers of background messages, callbacks
/// of background work and other isolate entry points. They have to be
/// top-level or static, so the rules against those leave them alone.
base mixin SkipsVmEntryPoints on Rule {
  /// Whether one of [annotations] is `@pragma('vm:entry-point')`, with or
  /// without an import prefix and further arguments. Other pragmas, such as
  /// `@pragma('vm:prefer-inline')`, don't count.
  bool isVmEntryPoint(List<Annotation> annotations) => annotations.any(
    (annotation) => switch (annotation) {
      Annotation(
        name: 'pragma',
        arguments: [Argument(name: null, literal: 'vm:entry-point'), ...],
      ) =>
        true,
      _ => false,
    },
  );
}
