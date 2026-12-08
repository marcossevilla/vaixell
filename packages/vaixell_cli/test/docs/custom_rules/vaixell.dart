import 'dart:io';

import 'package:vaixell/vaixell.dart';
import 'package:vaixell_cli/vaixell_cli.dart';

import 'rules/no_dynamic_rule.dart';
import 'rules/vague_name_rule.dart';

Future<void> main(List<String> args) async {
  exitCode = await VaixellCommandRunner(
    rules: [...Recommended.rules, const NoDynamicRule(), vagueName],
  ).run(args);
}
