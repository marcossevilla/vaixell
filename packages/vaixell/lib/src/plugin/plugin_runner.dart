import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vaixell/src/config/plugins_config.dart';
import 'package:vaixell/src/plugin/protocol.dart';

/// A plugin that couldn't start, failed, or answered with something that
/// doesn't follow the protocol.
final class const PluginException(
  /// A description of the problem.
  final String message, {

  /// The name of the plugin.
  required final String plugin,

  /// Whether the plugin couldn't start at all, as when `dart` isn't on the
  /// path.
  final bool unavailable = false,
}) implements Exception {
  /// Creates an exception about [plugin].
  this;

  @override
  String toString() => 'Plugin `$plugin`: $message';
}

/// A running plugin, which answers one request at a time.
abstract interface class PluginConnection {
  /// Sends [request] and returns the response, both decoded from JSON.
  ///
  /// Throws a [PluginException] when the plugin ends before it answers or
  /// answers with something that isn't a JSON object.
  Future<Map<String, Object?>> send(Map<String, Object?> request);

  /// Ends the plugin.
  Future<void> close();
}

/// Starts plugins.
abstract interface class PluginRunner {
  /// Starts the plugin of [source] for the repository at [root].
  ///
  /// Throws a [PluginException] when it can't start.
  Future<PluginConnection> start(PluginSource source, {required String root});
}

/// Starts each plugin as a process with `dart run`, in the repository root
/// for one at a version constraint and in its directory for a path plugin.
final class const ProcessPluginRunner({
  /// The `dart` executable.
  final String dart = 'dart',
}) implements PluginRunner {
  /// Creates a runner that starts plugins with [dart].
  this;

  @override
  Future<PluginConnection> start(
    PluginSource source, {
    required String root,
  }) async {
    final (directory, arguments) = switch (source) {
      PluginSource(:final String path) => (
        p.normalize(p.join(root, path)),
        ['run', 'bin/$pluginExecutable.dart'],
      ),
      PluginSource(:final name, :final constraint) => (
        root,
        ['run', '$name:$pluginExecutable@$constraint'],
      ),
    };
    try {
      final process = await Process.start(
        dart,
        arguments,
        workingDirectory: directory,
      );
      return _ProcessConnection(source.name, process);
    } on ProcessException catch (error) {
      throw PluginException(
        'It could not start with `$dart ${arguments.join(' ')}` in '
        '`$directory`: ${error.message}',
        plugin: source.name,
        unavailable: true,
      );
    }
  }
}

/// A plugin running as [_process].
final class _ProcessConnection implements PluginConnection {
  new(this._name, this._process)
    : _lines = StreamIterator(
        _process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ) {
    _stderr = _process.stderr
        .transform(utf8.decoder)
        .listen(_errors.write)
        .asFuture<void>();
  }

  final String _name;
  final Process _process;
  final StreamIterator<String> _lines;
  final StringBuffer _errors = StringBuffer();
  late final Future<void> _stderr;

  @override
  Future<Map<String, Object?>> send(Map<String, Object?> request) async {
    _process.stdin.writeln(jsonEncode(request));
    await _process.stdin.flush();
    while (await _lines.moveNext()) {
      final line = _lines.current;
      // `dart run` can write lines of its own, such as resolution progress,
      // before the plugin's first response.
      if (!line.startsWith('{')) continue;
      try {
        if (jsonDecode(line) case final Map<String, Object?> response) {
          return response;
        }
      } on FormatException {
        // Reported below, with the line.
      }
      throw PluginException('It answered with `$line`.', plugin: _name);
    }
    final code = await _process.exitCode;
    await _stderr;
    throw PluginException(
      'It exited with code $code before it answered.'
      '${_errors.isEmpty ? '' : '\n$_errors'}',
      plugin: _name,
    );
  }

  @override
  Future<void> close() async {
    await _process.stdin.close();
    await _process.exitCode;
    await _lines.cancel();
  }
}
