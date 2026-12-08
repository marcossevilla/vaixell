# vaixell

vaixell checks architecture rules in Dart and Flutter repositories, parsing files without resolving types.

## Rules

**Rule** (`Rule`):
An architecture constraint, identified by an id, that reads one Dart file and returns findings.
_Avoid_: lint, check, model rule

**Rule factory** (`RuleFactory`):
Builds a configured rule from one package's rule options. Rules that take options are registered this way.
_Avoid_: rule builder, configurable rule

**Package rule** (`PackageRule`):
An architecture constraint, identified by an id like a rule's, that reads one package and returns package findings.
_Avoid_: project rule, global rule

**Package rule factory** (`PackageRuleFactory`):
Builds a configured package rule from one package's rule options, as a rule factory does for a rule.
_Avoid_: package rule builder

**Rule entry** (`RuleEntry`):
What vaixell is given for each rule id: a rule or a package rule, or its factory when it takes options. Config names them all under `rules:`.
_Avoid_: injected entry, rule provider, rule source

**Rule options** (`OptionValue`):
The settings under a rule's id in a package's config, other than its severity.
_Avoid_: rule config, rule settings, parameters

**Built-in rule** (`Recommended.rules`):
A rule that ships with vaixell, such as `static-method` or `raw-json`. The CLI checks them by default; other callers can extend the list or remove rules from it.
_Avoid_: core rule, default rule

## Configuration

**Package**:
A Dart package in the repository, with its own `vaixell:` config, checked on its own.
_Avoid_: project, module

**Severity** (`Severity`):
How a rule's violations affect the run: `error` fails it, `warning` fails it only with `--fatal-warnings`, and `info` never does.
_Avoid_: level, priority

**Preset**:
A named set of rules at their default severities that a package's config includes, such as `recommended`.
_Avoid_: profile, ruleset

**Baseline** (`Baseline`):
A file of violation ids that are known and accepted, so only new violations are reported.
_Avoid_: allowlist, ignore list, snapshot

**Ignore comment** (`Ignores`):
A `// ignore:` comment that turns rules off on one line, or a `// ignore_for_file:` comment that turns them off in the whole file.
_Avoid_: suppression, exemption, pragma

## Findings

**Finding** (`Finding`):
What a rule reports at one place in a file: an offset, a message and an optional symbol.
_Avoid_: issue, lint, diagnostic, problem

**Package finding** (`PackageFinding`):
What a package rule reports at one place in a file of its package: a path, a line and column, a message and an optional symbol. The file may not be Dart, such as `pubspec.yaml`.
_Avoid_: package issue, package diagnostic

**Violation** (`Violation`):
A finding or a package finding after vaixell gives it a violation id, a severity and, for a finding, a line and column.
_Avoid_: error, issue

**Violation id**:
The stable identity of a violation, made of the rule id, the file's path and the finding's symbol, without line numbers.
_Avoid_: key, fingerprint

**Symbol**:
The name of what a finding points at within its file, such as `Container.member`, `member` or `Container`.
_Avoid_: path, element name

**Qualifier**:
The part a rule appends to a symbol after `@` to tell apart findings in the same place, as in `ApiClient.getUser@decode`.
_Avoid_: suffix, tag

## The model

**Dart file** (`DartFile`):
One parsed Dart file as a rule sees it: its path, imports, syntax errors, declarations, expressions and type annotations.
_Avoid_: parsed file, source file, compilation unit

**Dart package** (`DartPackage`):
One package as a package rule sees it: its path and its `pubspec.yaml` name.
_Avoid_: project, module

**Reportable** (`Reportable`):
A part of a Dart file that a finding can point at, because it has an offset and a symbol.
_Avoid_: located, element, node

**Enclosed** (`Enclosed`):
An expression or type annotation, seen together with the declaration and member it is written in.
_Avoid_: code, nested, inner

**Reference** (`Reference`):
An expression that reads a name without calling it, optionally through a target, as in `name` or `target.name`.
_Avoid_: identifier, property access, name reference

**Instance creation** (`InstanceCreation`):
A constructor call written with `const` or `new`, as in `const X()` or `new X.named()`. Without types, `X()` and `X.named()` are method calls.
_Avoid_: constructor call, instantiation, object creation

**Called name** (`Expression.calledName`):
The name an expression calls, creates or reads: `fetch` in `api.fetch()`, `X` in `X()`, `const X()` and `new X()`, `named` in `const X.named()`, and `value` in `api.value`. An expression that names nothing, such as a literal, has none.
_Avoid_: callee, method name, function name

**Type annotation** (`TypeAnnotation`):
A type written in source, such as `Map<String, dynamic>`, `void Function()` or `(int, String)`.
_Avoid_: type reference, type

**Use** (`Use`):
The position an expression's value fills in the code around it, ignoring parentheses and casts: a receiver, the operand of `!`, an argument of a call, or something else.
_Avoid_: usage, role, position, context
