# Write your own rule

vaixell's rules are the ones most Dart and Flutter projects can agree on.
The rules that make your architecture yours, such as "the domain layer has no
`dynamic`" or "no class is called `Helper`", are yours to write. A rule is a
small Dart class, and your repository runs it next to vaixell's from an entry
point of its own.

This page goes from nothing to a rule that fails a pull request:

1. [Set up a tool package](#1-set-up-a-tool-package)
2. [Write a rule](#2-write-a-rule)
3. [Write a rule with options](#3-write-a-rule-with-options)
4. [Test the rules](#4-test-the-rules)
5. [Run them](#5-run-them)
6. [Configure them](#6-configure-them)
7. [Run them in CI](#7-run-them-in-ci)

It ends with [config for common kinds of package](#config-for-common-kinds-of-package).

If all you need is "these files can't import that", you don't need a rule
of your own: configure [`forbidden-import`](rules/forbidden-import.md).

## 1. Set up a tool package

Rules live in a small package of the repository, so they don't become
dependencies of your app. `tool/` is the usual place:

```text
tool/
  pubspec.yaml
  vaixell.dart              # the entry point
  rules/
    no_dynamic_rule.dart
    vague_name_rule.dart
  test/
    rules_test.dart
    fixtures/
      vague_name.yaml
```

```yaml
# tool/pubspec.yaml
name: my_app_tool
publish_to: none

environment:
  sdk: ^3.13.0

dependencies:
  vaixell: <version>
  vaixell_cli: <version>

dev_dependencies:
  test: ^1.33.0
```

Use the current version of each package on pub.dev. While vaixell is in its
`0.1.0-dev` prereleases the version has to be written out, as in
`^0.1.0-dev.3`, since pub only picks a prerelease when asked for one.

`vaixell` has the API for rules and `vaixell_cli` the command that runs
them. Everything a rule uses comes from `package:vaixell/vaixell.dart`.

## 2. Write a rule

A rule extends `Rule`, has an `id`, and mixes in what it wants to be asked
about. This one reports `dynamic` wherever it's written as a type:

```dart
import 'package:vaixell/vaixell.dart';

/// Reports `dynamic` wherever it's written as a type.
final class const NoDynamicRule() extends Rule with ChecksTypeAnnotations {
  @override
  String get id => 'no-dynamic';

  @override
  Severity get defaultSeverity => Severity.warning;

  @override
  Finding? checkTypeAnnotation(TypeAnnotation type) => switch (type) {
    TypeAnnotation(name: 'dynamic') => Finding.at(
      type,
      message: '`dynamic` turns type checking off. Use a type or `Object?`.',
    ),
    _ => null,
  };
}
```

- **`id`** is what config, ignore comments and baselines call the rule. Use
  lowercase words with hyphens.
- **`defaultSeverity`** is `error` unless the rule says otherwise.
- **`Finding.at(element, message: …)`** points at something in the file.
  vaixell turns it into a violation with a path, a line and an id that
  doesn't change when the code moves.
- **The message** says what's wrong and what to do about it. It's all the
  reader gets.

The `Checks…` mixins ask about one kind of element at a time, and a rule
can mix in several:

| Mixin                   | Asks about                                      |
| ----------------------- | ----------------------------------------------- |
| `ChecksDeclarations`    | top-level types, functions and variables        |
| `ChecksMembers`         | the methods, constructors and fields of a type  |
| `ChecksImports`         | `import` directives                             |
| `ChecksDirectives`      | `import`, `export` and `part` directives        |
| `ChecksExpressions`     | every expression, such as calls and references  |
| `ChecksTypeAnnotations` | every type written in the file                  |

For anything else, override `check(DartFile file)` and return the findings.

vaixell parses files and doesn't resolve types, so a rule sees what's
written and not what it means: `User(…)` is a call to something called
`User`, and vaixell can't tell you where `User` is declared. Rules about
names, shapes and imports work well. Rules that need the type of an
expression don't.

Don't put paths in a rule. Which files a rule checks is config's to say,
with [`files` and `exclude`](README.md#files-and-exclude-of-a-rule), so
the same rule works in a repository laid out differently.

## 3. Write a rule with options

A rule that takes options is registered as a `RuleFactory`, which builds
the rule from its entry in config. This one reports classes whose name ends
in a suffix from a list:

```dart
import 'package:vaixell/vaixell.dart';

/// Registers `vague-name`, which takes a `suffixes` option.
const vagueName = RuleFactory('vague-name', VagueNameRule.fromOptions);

/// Reports classes whose name ends in one of [suffixes], such as `Helper`.
final class const VagueNameRule(final List<String> suffixes)
    extends Rule
    with ChecksDeclarations {
  /// Reads `suffixes`, a list of strings, from the rule's options.
  factory fromOptions(OptionValue options) {
    options.allowOnly({'suffixes'});
    return VagueNameRule([
      for (final suffix in options['suffixes'].asList()) suffix.asString(),
    ]);
  }

  @override
  String get id => 'vague-name';

  @override
  Finding? checkDeclaration(Declaration declaration) => switch (declaration) {
    ClassDeclaration(:final name) when suffixes.any(name.endsWith) =>
      Finding.at(
        declaration,
        message: '`$name` says nothing about what the class does. Rename it.',
      ),
    _ => null,
  };
}
```

- **`options.allowOnly`** makes a misspelled option an error and not a
  silent no-op.
- **`options['suffixes'].asList()`** and **`asString()`** read the values.
  When one is missing or has the wrong type, they throw an error with the
  config file's path, line and column, so you don't validate by hand.
- **`options.error('…')`** makes the same kind of error for a value that
  reads fine but isn't valid, such as a pattern that doesn't parse. Throw
  it.
- The factory runs once per config, not once per file.

`severity`, `files` and `exclude` never reach the factory. vaixell reads
them for every rule, so don't name an option after them.

## 4. Test the rules

`package:vaixell/testing.dart` has a `RuleTester` that runs a rule on a
string of source and builds a rule from a YAML file of options. It has no
matchers of its own, so it works with `package:test` or anything else.

```dart
import 'package:test/test.dart';
import 'package:vaixell/testing.dart';
import 'package:vaixell/vaixell.dart';

import '../rules/no_dynamic_rule.dart';
import '../rules/vague_name_rule.dart';

void main() {
  const tester = RuleTester();

  test('no-dynamic reports dynamic', () {
    final findings = tester.checkSource(
      const NoDynamicRule(),
      'class User {\n  dynamic id;\n  Object? name;\n}\n',
    );
    expect(findings.map((finding) => finding.symbol), ['User.id']);
  });

  test('vague-name reports the suffixes in its options', () {
    final rule = tester.createRule(
      vagueName,
      fixture: 'test/fixtures/vague_name.yaml',
    );
    final findings = tester.checkSource(
      rule,
      'class DateHelper {}\nclass Calendar {}\n',
      path: 'lib/dates.dart',
    );
    expect(findings.map((finding) => finding.symbol), ['DateHelper']);
  });

  test('vague-name needs its suffixes', () {
    expect(
      () => tester.createRule(vagueName, fixture: 'test/fixtures/empty.yaml'),
      throwsA(isA<ConfigException>()),
    );
  });
}
```

```yaml
# tool/test/fixtures/vague_name.yaml
suffixes: [Helper, Utils, Manager]
```

- **`checkSource`** returns the findings sorted by position. It throws when
  the source doesn't parse, so a typo in a test doesn't pass as "no
  findings".
- **`path`** places the source in the package, `lib/a.dart` by default.
  Pass it when the rule looks at where a file is.
- **`createRule`** reads the fixture as the rule's entry in config, without
  `severity`. An empty file is the rule enabled without options.
- A finding's **`symbol`** is the part of the violation id that names what
  was found, so asserting on it also pins your baselines.

Run them from the tool package:

```sh
cd tool
dart pub get
dart test
```

## 5. Run them

The entry point is the `vaixell` command with your rules in it:

```dart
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
```

`rules` replaces vaixell's rules, it doesn't add to them. Spread
`Recommended.rules` in to keep them, as above, or leave them out to run
only yours.

Run it from the root of the repository, where it takes every command and
flag `vaixell` does:

```sh
dart run tool/vaixell.dart check
dart run tool/vaixell.dart check packages/app --format=json
```

## 6. Configure them

Your rules are configured like vaixell's, under `vaixell:` in a package's
`analysis_options.yaml`. A rule is on at its default severity unless its
`recommended` getter returns `false`, so config is only for what differs:

```yaml
vaixell:
  rules:
    no-dynamic:
      severity: error
      files: [lib/domain/**]
    vague-name:
      suffixes: [Helper, Utils, Manager]
      exclude: [lib/legacy/**]
```

- `no-dynamic` only checks the domain layer, and fails the run there.
- `vague-name` gets its options, and skips the legacy code.

A rule that needs options and gets none is a config error, so every package
that the entry point checks has to configure `vague-name` or turn it `off`.
To make such a rule opt-in, register it with `recommended: false`:

```dart
const vagueName = RuleFactory(
  'vague-name',
  VagueNameRule.fromOptions,
  recommended: false,
);
```

Ignore comments work with your ids too. Write them with underscores:
`// ignore: vague_name`. See [Ignore comments](README.md#ignore-comments).

Running the plain `vaixell` command on a config that names your rules fails
with "Unknown rule", since it doesn't have them. Use the entry point
everywhere, your editor tasks and git hooks included.

## 7. Run them in CI

On GitHub Actions, `--format=github` turns each violation into an
annotation on the line of the pull request, and writes a summary of the
run:

```yaml
# .github/workflows/vaixell.yaml
name: vaixell

on:
  pull_request:

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0 # --git-diff needs the history of both branches
      - uses: dart-lang/setup-dart@v1
      - run: dart pub get
        working-directory: tool
      - run: dart test
        working-directory: tool
      - run: >
          dart run tool/vaixell.dart check
          --format=github
          --git-diff=origin/${{ github.base_ref }}
```

In a pub workspace, where `tool` is a member, run `dart pub get` at the
root instead.

There are three ways to decide what fails the build:

- **Everything.** `check` with no flags fails on any error. Right for a new
  repository, or once the old findings are fixed.
- **Only what the pull request adds.** `--git-diff=<ref>` compares with
  the merge-base of `<ref>` and reports the violations added since. Old
  code can stay as it is, and new code has to comply. It needs no file in
  the repository.
- **Everything but a list.** `--write-baseline=vaixell_baseline.json`
  writes the ids of today's violations to a file you commit, and
  `--baseline=vaixell_baseline.json` hides them. Unlike `--git-diff`, it
  also works on the main branch, and the file shows how much is left.

```sh
dart run tool/vaixell.dart check --write-baseline=vaixell_baseline.json
dart run tool/vaixell.dart check --format=github --baseline=vaixell_baseline.json
```

Warnings are reported and don't fail the run. Add `--fatal-warnings` to
fail on the new ones too.

## Config for common kinds of package

vaixell checks `lib/` with rules that fit most packages. Some kinds of
package need a few lines of config to fit.

### A Dart Frog server

Dart Frog calls top-level functions by name: `onRequest` in each route,
`middleware` in each `_middleware.dart`, and the functions that build
middleware. In `routes/` they're the framework's idiom and not helpers that
lost their class, so check the directory and leave that one rule out of it:

```yaml
vaixell:
  directories: [lib, routes]
  rules:
    top-level-function:
      exclude: [routes/**]
```

The other rules still apply to the routes. To keep the routes away from the
database, add a boundary:

```yaml
vaixell:
  directories: [lib, routes]
  rules:
    top-level-function:
      exclude: [routes/**]
    forbidden-import:
      files: [routes/**]
      imports:
        - forbid: [package:postgres/]
```

### A command-line app

`bin/` holds the entry points, where a top-level `main` is already allowed:

```yaml
vaixell:
  directories: [lib, bin]
```

### A rule only for tests

Rules check `lib/`, and tests have idioms of their own: helpers at the top
level, mocks, a `main` in every file. So don't add `test` to
`directories`. Give `files` to the one rule that's about tests:

```yaml
vaixell:
  rules:
    forbidden-import:
      files: [test/**]
      imports:
        - forbid: [package:mockito/]
```

### An app with Riverpod providers

Providers are top-level variables by design. Exclude where they live, or
turn the rule off if they're everywhere:

```yaml
vaixell:
  rules:
    top-level-variable:
      exclude: ["**/providers/**", "**_provider.dart"]
```

### Code a generator writes

vaixell skips files with a generated suffix or header. For a generator
that writes neither, list its output:

```yaml
vaixell:
  generated:
    - "**/*.g.dart"
    - "**/*.freezed.dart"
    - lib/l10n/gen/**
```

See [Generated files](README.md#generated-files) for the defaults, which
`generated` replaces.
