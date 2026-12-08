import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:vaixell/src/model/model.dart';
import 'package:vaixell/src/options/config_exception.dart';
import 'package:vaixell/src/options/option_value.dart';
import 'package:vaixell/src/rules/built_in_rule.dart';
import 'package:vaixell/src/rules/rule.dart';
import 'package:vaixell/src/violation/violation.dart';

/// Reports an instance created without arguments only to call a method or
/// read a getter on it, as in `const Parser().parse(source)`.
///
/// Flags `const Foo()`, `new Foo()`, `const Foo.named()` and `Foo()`
/// followed by `.` or `?.`, looking through parentheses. Without types,
/// `Foo.named()` can't be told apart from a static method or a factory such
/// as `DateTime.now()`, so it isn't reported unless it's `const` or `new`.
/// Cascades are allowed, since their value is the instance itself, and so
/// are constructors with arguments, whose instance carries that data.
///
/// An instance of a type whose name matches one of the `allow` globs isn't
/// reported, whatever is used on it, for APIs whose instances are values
/// rather than helpers, such as typed routes.
///
/// Ids use the enclosing declaration and the name of the member, such as
/// `Config.recommended@check`.
final class ThrowawayInstanceRule({Iterable<String> allow = defaultAllow})
    extends Rule
    with BuiltInRule, ChecksExpressions {
  /// Creates the rule, which doesn't report instances of the types whose
  /// name matches one of the [allow] globs.
  ///
  /// Throws a [FormatException] when one of them isn't a valid glob.
  this;

  /// Creates the rule from its [options] in config: `allow`, a list of
  /// globs for type names that replaces [defaultAllow].
  ///
  /// Throws a [ConfigException] when there's another option, or `allow`
  /// isn't a list of valid globs.
  factory fromOptions(OptionValue options) {
    options.allowOnly(const {_allowKey});
    final allow = options.asMap()[_allowKey];
    if (allow == null) return ThrowawayInstanceRule();
    final patterns = <String>[];
    for (final item in allow.asList()) {
      final pattern = item.asString();
      try {
        Glob(pattern);
      } on FormatException catch (error) {
        throw item.error('Invalid glob `$pattern`: ${error.message}');
      }
      patterns.add(pattern);
    }
    return ThrowawayInstanceRule(allow: patterns);
  }

  /// The rule's id.
  static const String ruleId = 'throwaway-instance';

  /// The globs allowed without options: `*Route`, for the typed routes a
  /// code generator makes, where navigating is a method of the route, as in
  /// `const ProfileRoute().go(context)`.
  static const List<String> defaultAllow = ['*Route'];

  static const String _allowKey = 'allow';

  /// The globs for the names of the types whose instances aren't reported.
  final List<Glob> _allow = [
    for (final pattern in allow)
      Glob(pattern, context: p.posix, caseSensitive: true),
  ];

  @override
  String get id => ruleId;

  @override
  Severity get defaultSeverity => Severity.warning;

  @override
  Finding? checkExpression(Expression expression) => switch (expression) {
    MethodCall(:final target?, :final operator, :final name) ||
    Reference(:final target?, :final operator, :final name)
        when _isAccess(operator) && _isThrowaway(target.unparenthesized) =>
      Finding.at(
        target.unparenthesized,
        qualifier: name,
        message:
            'An instance is created only to use `$name` on it. Move `$name` '
            'to the type whose data it works on, or take the instance as a '
            'dependency.',
      ),
    _ => null,
  };

  bool _isAccess(AccessOperator? operator) => switch (operator) {
    AccessOperator.period || AccessOperator.questionPeriod => true,
    _ => false,
  };

  bool _isThrowaway(Expression target) => switch (target) {
    InstanceCreation(arguments: [], :final typeName) => !_allows(typeName),
    MethodCall(target: null, arguments: [], :final name) =>
      _isTypeName(name) && !_allows(name),
    _ => false,
  };

  /// Whether instances of the type called [name] are allowed.
  bool _allows(String name) => _allow.any((glob) => glob.matches(name));

  /// A leading run of `_` and `$`.
  static final RegExp _leadingPrivacy = RegExp(r'^[_$]+');

  /// Whether [name] is written like a type, in UpperCamelCase, ignoring a
  /// leading `_` or `$`.
  bool _isTypeName(String name) =>
      switch (name.replaceFirst(_leadingPrivacy, '')) {
        '' => false,
        final rest => rest[0] != rest[0].toLowerCase(),
      };
}
