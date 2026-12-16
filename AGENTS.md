# AGENTS.md

vaixell checks architecture rules in Dart and Flutter repositories by parsing
files, without resolving types or running `pub get`. It is a
[pub workspace][workspace] with two packages, both published to pub.dev:

| Package                | What it is                                  |
| ---------------------- | ------------------------------------------- |
| `packages/vaixell`     | The library: the model, the engine, rules   |
| `packages/vaixell_cli` | The `vaixell` command, built on the library |

The words of the code are in [`GLOSSARY.md`](GLOSSARY.md), and a name in the
code uses them. The rules are documented in [`docs`](docs/README.md), and how
to write one in [`docs/spec`](docs/spec).

## Before pushing

```sh
dart pub get                           # from the root: both packages
dart analyze                           # from the root
dart format --set-exit-if-changed .    # from the root
dart test --coverage=coverage          # in each package that changed
```

CI runs the same in `vaixell.yaml` and `vaixell_cli.yaml`, on the stable SDK
and on the lower bound of `environment: sdk` in the root `pubspec.yaml`, and
fails under 100% coverage. `main.yaml` checks the title of the pull request,
the spelling of the Markdown and the workflows, with zizmor.

## A new rule

1. Its class in `packages/vaixell/lib/src/rules`, added to `recommended.dart`
   when the `recommended` preset enables it.
2. Its test in `packages/vaixell/test/src/rules`, with the same name.
3. Its page in `docs/rules/<id>.md` and its row in the table of
   `docs/README.md`.
4. Its terms in `GLOSSARY.md`, when it brings new ones.

## Releases

- [release-please][release-please] releases each package on its own, as
  `0.1.0-dev.N` prereleases, from the configuration and the manifest at the
  root. Merging a release pull request tags it, and `release_please` starts
  `vaixell_publish` or `vaixell_cli_publish`, which publish to pub.dev with
  OIDC.
- Before merging a release pull request, check that the `version` it writes to
  `pubspec.yaml` is the one of its title. The publish fails when
  `CHANGELOG.md` does not mention it.
- When `vaixell_cli` needs a new release of `vaixell`, the pull request that
  needs it raises the constraint in `packages/vaixell_cli/pubspec.yaml`.

## Conventions

- Commits follow [Conventional Commits][conventional-commits], because the
  versions and the changelogs are made from them. Pull requests are squashed,
  so their title is the commit. A scope, when there is one, names what
  changes, such as `fix(cli):` or `fix(generated_json):`.
- Every package keeps 100% test coverage. Tests mirror `lib` under `test`.
- The actions are pinned to a release, which Dependabot raises once a week.

[conventional-commits]: https://www.conventionalcommits.org
[release-please]: https://github.com/googleapis/release-please
[workspace]: https://dart.dev/tools/pub/workspaces
