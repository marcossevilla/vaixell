# Rules

vaixell checks Dart files by parsing them, without resolving types or running
`pub get`. The `recommended` preset, which runs when a package has no
`vaixell:` config, enables every rule below at its default severity.

These files are never checked:

- Files with a generated suffix, such as `.g.dart`, `.freezed.dart` or
  `.mocks.dart`.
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

## Configuration

Configure rules under a `vaixell:` key in a package's `analysis_options.yaml`:

```yaml
vaixell:
  include: recommended
  rules:
    static-method: warning
    raw-json: off
  exclude:
    - lib/legacy/**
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
      raw-json: warning # short form
      static-method: # long form
        severity: error
        allow: [of, maybeOf, route, show]
  ```

  Options are only valid for rules that take them; anything else is an
  error at its line.
- `exclude`: globs, relative to the package, for files that aren't checked.
  The globs under `analyzer: exclude:` in the same file apply too, so there's
  no need to repeat them.

A package without a `vaixell:` key takes the config of the nearest
`analysis_options.yaml` above it that has one. The globs under
`analyzer: exclude:` in the package's own file still apply, relative to the
package, since the analyzer skips those files too. Those of files in between
don't, and the analyzer's `include:` is never followed.

Unknown keys, rules and presets are errors. `parse-error` can't be turned off.

## Plugins

Rules that live in a package of their own, such as the rules of one
project, run with the stock `vaixell` once the root `analysis_options.yaml`
declares that package as a plugin:

```yaml
# analysis_options.yaml, at the repository root
vaixell:
  plugins:
    app_rules:
      path: packages/app_rules # a directory, relative to the root
    my_rules: ^0.1.0 # or a version constraint, from pub.dev
```

Then any package's config enables the plugin's rules like vaixell's own:

```yaml
vaixell:
  rules:
    select-over-watch: error
```

- `plugins` is only read from the root `analysis_options.yaml`. Each entry
  is a package name with a version constraint other than `any`, or a map
  with a `path`.
- Declaring a plugin turns none of its rules on: a package enables each
  rule it follows. A plugin rule whose id is taken by another rule is an
  error.
- vaixell starts each plugin once per run with `dart run`: a path plugin as
  `dart run bin/vaixell_plugin.dart` in its directory, which must be
  resolved, and one at a constraint as
  `dart run <package>:vaixell_plugin@<constraint>` in the root, which needs
  the network the first time. A repository without plugins starts nothing.
- Their findings are violations like any other, with the same ids,
  severities, ignore comments, excludes and baselines. Plugins read the
  files on disk, so with `--git-diff` their violations are on both sides
  and are only new in a file the base lacks.
- A plugin that can't start or fails stops the run with exit code 69 or 65.

A plugin is a package with a `bin/vaixell_plugin.dart` that serves its
rules, written like vaixell's own, with `package:vaixell/plugin.dart`:

```dart
import 'package:vaixell/plugin.dart';
import 'package:app_rules/app_rules.dart';

Future<void> main() => Plugin(appRules).serve();
```

The [plugins spec](spec/plugins.md) describes the protocol, one JSON object
per line between vaixell and the plugin.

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
