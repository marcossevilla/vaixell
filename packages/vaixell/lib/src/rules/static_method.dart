import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/rules/built_in_rule.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/rules/vm_entry_point.dart';

/// Reports static methods, getters and setters, public or private, in
/// classes, mixins, enums, extensions and extension types.
///
/// Static fields and factory constructors aren't methods, so they aren't
/// reported. Neither are:
///
/// - Members whose name is in [allow], for the static methods a framework's
///   conventions ask for.
/// - A static method called `fromJson`, which `generated-json` reports with
///   the advice that applies: make it a factory constructor.
/// - Members annotated `@pragma('vm:entry-point')`, which the VM calls from
///   outside Dart and can't be instance members.
final class const StaticMethodRule({
  /// The names of the static methods, getters and setters that are allowed,
  /// on any type.
  final Set<String> allow = defaultAllow,
}) extends Rule with BuiltInRule, ChecksMembers, SkipsVmEntryPoints {
  /// Creates the rule, which doesn't report the members named in [allow].
  this;

  /// Creates the rule from its [options] in config: `allow`, a list of
  /// member names that replaces [defaultAllow].
  ///
  /// Throws a [ConfigException] when there's another option, or `allow`
  /// isn't a list of strings.
  factory fromOptions(OptionValue options) {
    options.allowOnly(const {_allowKey});
    return switch (options.asMap()[_allowKey]) {
      null => const StaticMethodRule(),
      final allow => StaticMethodRule(
        allow: {for (final name in allow.asList()) name.asString()},
      ),
    };
  }

  /// The rule's id.
  static const String ruleId = 'static-method';

  /// The names allowed without options: the lookups of an inherited widget,
  /// `of` and `maybeOf`, and `route`, which builds the route of a page.
  static const Set<String> defaultAllow = {'of', 'maybeOf', 'route'};

  static const String _allowKey = 'allow';

  @override
  String get id => ruleId;

  @override
  Finding? checkMember(TypeDeclaration type, Member member) => switch (member) {
    Method(isStatic: true, :final name) when allow.contains(name) => null,
    Method(isStatic: true, name: 'fromJson', kind: FunctionKind.function) =>
      null,
    Method(isStatic: true, :final annotations)
        when isVmEntryPoint(annotations) =>
      null,
    Method(isStatic: true, :final kind, :final name) => Finding.at(
      member,
      message:
          'Static ${kind.asMember} `${type.name ?? '<unnamed>'}.$name` is not '
          'allowed. Use an instance member instead.',
    ),
    _ => null,
  };
}
