/// Serves vaixell rules from a plugin package, which a repository declares
/// under `vaixell: plugins:` in its root `analysis_options.yaml`.
///
/// A plugin has a `bin/vaixell_plugin.dart` that serves its rules:
///
/// ```dart
/// import 'package:vaixell/plugin.dart';
///
/// Future<void> main() => Plugin(rules).serve();
/// ```
library;

export 'src/plugin/json_option_value.dart'
    show JsonOptionValue, OptionKeyException;
export 'src/plugin/plugin.dart' show Plugin;
