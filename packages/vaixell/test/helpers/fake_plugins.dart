import 'package:vaixell/plugin.dart';
import 'package:vaixell/vaixell.dart';

/// Answers a request to a fake plugin.
typedef Answer = Future<Map<String, Object?>> Function(
  Map<String, Object?> request,
);

/// A [PluginRunner] that starts each plugin by name with its [answers],
/// without a process.
final class FakePluginRunner(final Map<String, Answer> answers)
    implements PluginRunner {
  /// The names of the plugins started, in order.
  final List<String> started = [];

  /// The names of the plugins closed, in order.
  final List<String> closed = [];

  /// The requests sent, in order.
  final List<Map<String, Object?>> requests = [];

  @override
  Future<PluginConnection> start(
    PluginSource source, {
    required String root,
  }) async {
    final answer = answers[source.name];
    if (answer == null) {
      throw PluginException('No such plugin.', plugin: source.name);
    }
    started.add(source.name);
    return _FakeConnection(this, source.name, answer);
  }
}

/// A [FakePluginRunner] whose plugins serve vaixell rules with [Plugin].
FakePluginRunner servingRules(Map<String, List<RuleEntry>> plugins) =>
    FakePluginRunner({
      for (final MapEntry(key: name, value: rules) in plugins.entries)
        name: Plugin(rules).respond,
    });

final class const _FakeConnection(
  final FakePluginRunner runner,
  final String name,
  final Answer answer,
) implements PluginConnection {
  @override
  Future<Map<String, Object?>> send(Map<String, Object?> request) {
    runner.requests.add(request);
    return answer(request);
  }

  @override
  Future<void> close() async => runner.closed.add(name);
}
