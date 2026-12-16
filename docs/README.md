# Rules

vaixell checks Dart files by parsing them, without resolving types or running
`pub get`. The `recommended` preset, which runs when a package has no
`vaixell:` config, enables every rule below at its default severity, except
`forbidden-import`, which does nothing until config says what to forbid.

To run rules of your own next to these, see
[Write your own rule](custom-rules.md).

It checks the Dart files in a package's `lib/`. To check other directories,
or to say which files one rule checks, see
[Which files are checked](#which-files-are-checked).

These files are never checked:

- Generated files: those with a generated suffix, such as `.g.dart`,
  `.freezed.dart` or `.mocks.dart`, and those whose header says so. See
  [Generated files](#generated-files).
- Files that match a glob under `analyzer: exclude:` in the package's own
  `analysis_options.yaml`, with or without a `vaixell:` key, or in the
  `analysis_options.yaml` that the package's `vaixell:` config comes from.
- Files that match a glob under `vaixell: exclude:`.

| Rule                                                      | Default | Description                                            |
| --------------------------------------------------------- | ------- | ------------------------------------------------------ |
| [`parse-error`](rules/parse-error.md)                     | error   | Files must parse without syntax errors.                |
| [`top-level-function`](rules/top-level-function.md)       | error   | Don't declare top-level functions, getters or setters. |
| [`top-level-variable`](rules/top-level-variable.md)       | error   | Don't declare top-level variables or constants.        |
| [`extension-declaration`](rules/extension-declaration.md) | error   | Don't extend a type that the same file declares.       |
| [`static-method`](rules/static-method.md)                 | error   | Don't declare static methods, getters or setters.      |
| [`throwaway-instance`](rules/throwaway-instance.md)       | warning | Don't create an instance only to call a method on it.  |
| [`raw-json`](rules/raw-json.md)                           | error   | Keep raw JSON handling inside model classes.           |
| [`generated-json`](rules/generated-json.md)               | error   | Use json_serializable for `fromJson` and `toJson`.     |
| [`await-receiver`](rules/await-receiver.md)               | warning | Name an awaited value before using it.                 |
| [`forbidden-import`](rules/forbidden-import.md)           | error   | Don't import what a layer isn't allowed to depend on.  |

## Configuration

Configure rules under a `vaixell:` key in a package's `analysis_options.yaml`:

```yaml
vaixell:
  include: recommended
  directories: [lib, bin]
  rules:
    static-method: warning
    raw-json: off
  exclude:
    - lib/legacy/**
  generated:
    - "**/*.g.dart"
    - lib/src/database/migrations.dart
```

- `include`: a preset name, or a list of them. Defaults to `recommended`.
- `rules`: a map of rule ids to `off`, `info`, `warning` or `error`. Errors
  fail the run, and warnings are only reported unless `vaixell check` runs
  with `--fatal-warnings`. Info is only reported, even with
  `--fatal-warnings`, for rules you want to observe without enforcing them.

  Rules that take options use the long form, with the severity next to the
  options. Without `severity`, the rule is on at its default severity:

  ```yaml
  vaixell:
    rules:
      static-method: warning # short form
      some-rule: # long form
        severity: error
        some-option: [a, b]
  ```

  Options are only valid for rules that take them; anything else is an
  error at its line. Every rule takes `files` and `exclude` in its long
  form, which say which files it checks. See
  [Which files are checked](#which-files-are-checked).
- `directories`: the directories of the package whose Dart files are
  checked, relative to the package. Defaults to `[lib]`.
- `exclude`: globs, relative to this file, for files that aren't checked.
  The globs under `analyzer: exclude:` in the same file apply too, so there's
  no need to repeat them.
- `generated`: globs, relative to this file, for the files a code
  generator writes, which aren't checked. They replace the default suffixes.
  See [Generated files](#generated-files).

A package without a `vaixell:` key takes the config of the nearest
`analysis_options.yaml` above it that has one. The globs under
`analyzer: exclude:` in the package's own file still apply, relative to the
package, since the analyzer skips those files too. Those of files in between
don't, and the analyzer's `include:` is never followed.

Unknown keys, rules and presets are errors. `parse-error` can't be turned off.

## Which files are checked

By default every rule checks the Dart files under `lib/`. Two things change
that: `directories`, for the whole package, and `files` and `exclude`, for
one rule.

### `directories`

A package has architecture outside `lib/` too: `bin/` in a command-line
app, `routes/` in a server with file-based routing. List the directories to
check, relative to the package:

```yaml
vaixell:
  directories: [lib, bin, routes]
```

- The list replaces the default, so keep `lib` in it.
- A directory that doesn't exist is skipped, so a config shared by several
  packages can name the directories of any of them.
- `exclude`, `analyzer: exclude:` and the rules for generated files apply
  in every directory.
- Baselines and `--git-diff` work the same for these files, since a
  violation's id has its path.

### `files` and `exclude` of a rule

A rule often applies to part of a package: one feature, everything but the
entry points, only the tests. Say so in the rule's long form:

```yaml
vaixell:
  rules:
    raw-json:
      exclude: [lib/src/http/**, lib/src/auth/token_verifier.dart]
    top-level-function:
      severity: warning
      files: [lib/history/**]
      exclude: ["lib/main_*.dart"]
    static-method:
      files: [lib/**, test/**]
```

- `files`: globs, relative to the package, for the files the rule checks.
  Without it, the rule checks every file in `directories`.
- `exclude`: globs, relative to the package, for the files the rule skips,
  after `files`.
- A glob of `files` outside `directories` widens what that rule reads. In
  the example, `static-method` also checks `test/`, and the other rules
  still check only `lib/`. A file that only such a rule reads gets a
  `parse-error` if it doesn't parse.
- A rule with `files` no longer checks the rest of `directories`, so list
  `lib/**` too when you want both.
- The package's `exclude` and the rules for generated files still apply to
  the files a rule's `files` names.
- Globs of `files` don't reach files directly in the package's directory,
  such as `main.dart` next to `pubspec.yaml`, hidden directories, `build/`
  or other packages inside this one.
- Both work for every rule: vaixell's, your own, and package rules, whose
  findings are kept only in the files they cover.

`files` and `exclude` are reserved. vaixell reads them, so a rule never gets
them among its options, and no rule can have an option with either name.
The same goes for `severity`. `parse-error` takes neither: use the
package's `exclude`.

Globs here are relative to the package that's checked, also when its config
comes from an `analysis_options.yaml` above it. The package-level `exclude`
and `generated` are relative to the file they're written in.

## Generated files

Nobody can fix a finding in code a generator writes, so vaixell doesn't
check generated files. It tells them in two ways.

**By name.** Without config, a file is generated when it ends in `.g.dart`,
`.freezed.dart`, `.gr.dart`, `.gen.dart`, `.mocks.dart`, `.pb.dart`,
`.pbenum.dart`, `.pbgrpc.dart`, `.pbjson.dart` or `.pbserver.dart`. The
`generated` key replaces that list with your own globs, so repeat the
suffixes you still need:

```yaml
vaixell:
  generated:
    - "**/*.g.dart"
    - "**/*.freezed.dart"
    - lib/src/database/migrations.dart
```

**By header.** A file is generated when a comment before its first
directive or declaration contains one of these phrases, whatever the config
says:

- `GENERATED CODE`, which build_runner writes, as in
  `// GENERATED CODE - DO NOT MODIFY BY HAND`.
- `File generated by`, which the FlutterFire CLI writes in
  `firebase_options.dart`.

The match is case-sensitive, and the same text later in the file doesn't
count. A generator that writes neither a suffix nor one of these headers,
such as `flutter gen-l10n` without its `header` option, needs a glob under
`generated`, or under the `analyzer: exclude:` you may already have for it.

Use `generated` for what a tool writes and `exclude` for code of yours that
vaixell shouldn't check.

## Baselines

To adopt a rule in an existing repository without fixing every finding at
once, write a baseline and check against it. Findings in the baseline are
hidden, so only new ones are reported:

```sh
vaixell check --write-baseline=vaixell_baseline.json
vaixell check --baseline=vaixell_baseline.json
```

With `--git-diff` or `--baseline`, only new violations fail the run, and
`--fatal-warnings` applies only to them.

## Ignore comments

To keep one violation that's justified, such as a static method a framework
requires, put an ignore comment on the line above the line vaixell reports,
or at the end of that line:

```dart
class Routes {
  // ignore: static_method
  static Route<void> route() => MaterialPageRoute(builder: (_) => const Home());

  static Route<void> other() => route(); // ignore: static_method
}
```

To ignore a rule in a whole file, put an `ignore_for_file` comment anywhere
in it:

```dart
// ignore_for_file: static_method, top_level_function
```

- Both comments take rule ids separated by commas. Write them with
  underscores, like analyzer codes: `static_method` turns off
  `static-method`. Ids keep their hyphens everywhere else: in config,
  findings, baselines and `--format=json`.
- The hyphenated id works too, but prefer underscores. The analyzer stops
  reading a comment at the first id with a `-`, so in
  `// ignore: static-method, avoid_print` it doesn't see `avoid_print`, and
  tools that recognize ignore comments by the shape of their ids take
  `// ignore: static-method` for a plain comment.
- Ids vaixell doesn't know, such as analyzer codes, are skipped, so one
  comment can serve both tools: `// ignore: static_method, avoid_print`.
- Text after the ids, such as `// ignore: static_method // a framework
  requires it`, is skipped, so you can say why.
- An `ignore` comment applies only to the line right below it, so stacked
  comments don't combine: the upper one applies to the comment under it.
  Put every id, vaixell's and the analyzer's, in one comment.
- The line vaixell reports is the one with the name of what it points at,
  so a comment above an annotation or a doc comment doesn't apply.
- Doc comments (`///`), block comments and strings aren't ignore comments.
- `parse-error` can't be ignored, in either form.

Use a baseline for violations to fix later, and an ignore comment for the
ones that should stay.
