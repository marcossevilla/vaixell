import 'package:test/test.dart';
import 'package:vaixell/plugin.dart';

/// Expects [read] to throw an [OptionKeyException] with [message] at [key].
void _throws(Object? Function() read, List<Object> key, String message) =>
    expect(
      read,
      throwsA(
        isA<OptionKeyException>()
            .having((e) => e.key, 'key', key)
            .having((e) => e.message, 'message', message),
      ),
    );

void main() {
  group(JsonOptionValue, () {
    final options = JsonOptionValue({
      'a': 'x',
      'b': ['y', 3],
      'c': {'d': 'w'},
    }, name: 'my-rule');

    test('reads strings, lists and maps', () {
      expect(options['a'].asString(), 'x');
      expect(options['b'].asList().first.asString(), 'y');
      expect(options['c']['d'].asString(), 'w');
      expect(options.asMap().keys, ['a', 'b', 'c']);
      expect(() => options.allowOnly({'a', 'b', 'c'}), returnsNormally);
    });

    test('has no options when the rule is only enabled', () {
      expect(JsonOptionValue(null, name: 'my-rule').asMap(), isEmpty);
    });

    test('names the key of a value that does not match', () {
      _throws(() => options['a'].asList(), ['a'], '`a` must be a list.');
      _throws(() => options['b'].asList()[1].asString(), [
        'b',
        1,
      ], '`b[1]` must be a string.');
      _throws(() => options['c']['d'].asMap(), [
        'c',
        'd',
      ], '`c.d` must be a map.');
      _throws(() => options['e'].asString(), [], '`my-rule` needs `e`.');
      _throws(() => options.allowOnly({'a'}), [
        'b',
      ], 'Unknown key `b` under `my-rule`. Expected one of: a.');
      expect(
        options['c'].error('Not valid.'),
        isA<OptionKeyException>().having((e) => e.key, 'key', ['c']),
      );
    });

    test('prints the key of its exception', () {
      expect('${OptionKeyException('Bad.', key: const ['a', 0])}', 'a.0: Bad.');
      expect('${OptionKeyException('Bad.', key: const [])}', 'options: Bad.');
    });
  });
}
