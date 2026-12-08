part of '../model.dart';

/// An expression.
///
/// The forms rules tell apart have their own type. The rest are
/// [OtherExpression]s, whose parts are still in [DartFile.expressions].
sealed class Expression implements Enclosed {
  /// How the value is used, looking through parentheses and `as` casts.
  ///
  /// Unlike [unwrapped], this stops at `!`, which is a use of its own,
  /// [NullCheckUse].
  Use get use;

  /// This expression without any parentheses around it.
  Expression get unparenthesized;

  /// This expression without any parentheses, `as` casts or `!` around it,
  /// as `json` in `(json! as Map<String, dynamic>)`.
  ///
  /// It looks inward, from a wrapper to the value it wraps. [use] and
  /// [isPositionalArgumentOf] look outward and stop at `!`, since a null
  /// check is a use of its own.
  Expression get unwrapped;

  /// The name of the method, function, constructor, getter or variable this
  /// calls or reads, looking through parentheses, or `null` when it has
  /// none:
  ///
  /// - [MethodCall.name] of a [MethodCall], as `fetch` in `api.fetch()` and
  ///   `X` in `X(a: 1)`.
  /// - [InstanceCreation.name] of an [InstanceCreation], as `X` in
  ///   `const X(a: 1)` and `new X(a: 1)`, and `named` in `const X.named()`.
  ///   So a call to a constructor has the same name with or without `const`
  ///   or `new`.
  /// - [Reference.name] of a [Reference], as `value` in `api.value`.
  /// - That of the callee of a [FunctionCall], as `fetch` in
  ///   `api.fetch()()`.
  String? get calledName;

  /// Whether this, looking through parentheses and `as` casts, is a
  /// positional argument of a [MethodCall] or [InstanceCreation] named
  /// [name], as `json` in `User.fromJson(json)`. It goes through [use], so
  /// `json` in `User.fromJson(json!)` isn't one, though `json!` is.
  bool isPositionalArgumentOf(String name);
}

/// `await operand`.
abstract interface class Await implements Expression {
  /// What is awaited.
  Expression get operand;
}

/// Something called with an argument list.
sealed class Call implements Expression {
  /// The arguments, in source order.
  List<Argument> get arguments;
}

/// `name(…)`, `target.name(…)`, `target?.name(…)` or `..name(…)`.
///
/// Without types, `User(…)` and `User.fromJson(…)` are method calls too.
abstract interface class MethodCall implements Call {
  /// What [name] is called on, `null` for `name(…)`. In a cascade, the
  /// cascade's target.
  Expression? get target;

  /// How [name] is accessed on [target], `null` when there's no [target].
  AccessOperator? get operator;

  /// The name of what's called.
  String get name;
}

/// `new …(…)` or `const …(…)`.
abstract interface class InstanceCreation implements Call {
  /// The last name before the arguments: `fromJson` in
  /// `new User.fromJson(…)`, `User` in `const User()`.
  String get name;

  /// The name of the type that's created, without prefix or type arguments:
  /// `User` in `const User()`, `new User.fromJson(…)` and
  /// `const prefix.User.fromJson(…)`.
  ///
  /// Without types, `const a.b()` is read as the constructor `b` of the
  /// type `a`, unless the file imports something `as a`. Then it's the
  /// unnamed constructor of the type `b`.
  String get typeName;
}

/// Any other expression called, as in `(await f)()`.
abstract interface class FunctionCall implements Call {
  /// What's called.
  Expression get callee;
}

/// `name`, `target.name`, `target?.name` or `..name`.
abstract interface class Reference implements Expression {
  /// What [name] is read from, `null` for `name`. In a cascade, the
  /// cascade's target.
  Expression? get target;

  /// How [name] is accessed on [target], `null` when there's no [target].
  AccessOperator? get operator;

  /// The name.
  String get name;
}

/// How a [MethodCall] or [Reference] reaches its name.
enum AccessOperator {
  /// `.`
  period,

  /// `?.`
  questionPeriod,

  /// `..`
  cascade,

  /// `?..`
  questionCascade,
}

/// `operand as type`.
abstract interface class Cast implements Expression {
  /// What's cast.
  Expression get operand;

  /// The type it's cast to.
  TypeAnnotation get type;
}

/// `operand!`.
abstract interface class NullCheck implements Expression {
  /// What's null-checked.
  Expression get operand;
}

/// `this`.
abstract interface class This implements Expression;

/// A list, set or map literal.
abstract interface class CollectionLiteral implements Expression;

/// `(expression)`.
abstract interface class Parenthesized implements Expression {
  /// The expression in the parentheses.
  Expression get expression;
}

/// An expression of a form rules don't tell apart.
abstract interface class OtherExpression implements Expression;
