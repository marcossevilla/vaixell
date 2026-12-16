import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/options/option_value.dart';

/// A [ConfigException] about the option at [key] of a rule, in the
/// options a plugin received as JSON, which have no file, line or column.
final class OptionKeyException extends ConfigException {
  /// Creates an exception with [message] about the option at [key].
  new(super.message, {required this.key})
    : super(path: 'options', line: 1, column: 1);

  /// The keys and list indexes from the rule's options to the value, or
  /// none when the options themselves are the subject.
  final List<Object> key;

  @override
  String toString() => '${key.isEmpty ? 'options' : key.join('.')}: $message';
}

/// An [OptionValue] read from the JSON of a `check` request.
///
/// Its readers throw an [OptionKeyException] with the key path of the
/// value, which a plugin sends back as an option error.
final class JsonOptionValue._(
  final Object? _value,
  final String _name,
  final List<Object> _key, {
  final String? _missing,
}) implements OptionValue {
  /// The options of the rule [name], as decoded from JSON. `null` means
  /// the rule is only enabled.
  new(Object? options, {required String name})
    : this._(options ?? const <String, Object?>{}, name, const []);

  @override
  String asString() => switch (_value) {
    final String value when _missing == null => value,
    _ => throw _mismatch('a string'),
  };

  @override
  List<OptionValue> asList() => switch (_value) {
    final List<Object?> list when _missing == null => [
      for (final (i, item) in list.indexed)
        JsonOptionValue._(item, '$_name[$i]', [..._key, i]),
    ],
    _ => throw _mismatch('a list'),
  };

  @override
  Map<String, OptionValue> asMap() => {
    for (final MapEntry(:key, :value) in _map.entries)
      key: JsonOptionValue._(value, _key.isEmpty ? key : '$_name.$key', [
        ..._key,
        key,
      ]),
  };

  @override
  OptionValue operator [](String key) =>
      asMap()[key] ?? JsonOptionValue._(null, _name, _key, missing: key);

  @override
  void allowOnly(Set<String> keys) {
    for (final key in _map.keys) {
      if (!keys.contains(key)) {
        throw OptionKeyException(
          'Unknown key `$key` under `$_name`. '
          'Expected one of: ${keys.join(', ')}.',
          key: [..._key, key],
        );
      }
    }
  }

  @override
  ConfigException error(String message) =>
      OptionKeyException(message, key: _key);

  Map<String, Object?> get _map => switch (_value) {
    final Map<String, Object?> map when _missing == null => map,
    _ => throw _mismatch('a map'),
  };

  OptionKeyException _mismatch(String kind) =>
      OptionKeyException(switch (_missing) {
        null => '`$_name` must be $kind.',
        final key => '`$_name` needs `$key`.',
      }, key: _key);
}
