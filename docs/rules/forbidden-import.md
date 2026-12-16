# forbidden-import

Don't import what a layer isn't allowed to depend on.

**Default:** error · **Preset:** none, since it needs options

## Details

An architecture is mostly a list of dependencies that mustn't exist: the
domain doesn't know Flutter, a feature doesn't reach into the data layer,
only the entry point creates the data sources. Nothing in the code says so,
and one convenient import breaks it.

This rule lets you write those boundaries down. Each entry of `imports`
names some files and what they can't import, and the rule reports every
`import` in those files that matches.

It reads only the URIs of the imports, so it needs no type resolution. An
import with `if` branches is reported when any of its URIs is forbidden.
Exports and parts aren't checked.

**BAD** (`lib/cart/view/cart_page.dart`, with the config below):

```dart
import 'package:remote_storage/remote_storage.dart';

class CartPage extends StatelessWidget {
  const CartPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => CartBloc(cartRepository: CartRepository(RemoteStorage())),
      child: const CartView(),
    );
  }
}
```

**GOOD** (`lib/main_production.dart` creates it, and the page reads the
repository):

```dart
import 'package:remote_storage/remote_storage.dart';

void main() {
  bootstrap(cartRepository: CartRepository(RemoteStorage()));
}
```

```dart
class CartPage extends StatelessWidget {
  const CartPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) =>
          CartBloc(cartRepository: context.read<CartRepository>()),
      child: const CartView(),
    );
  }
}
```

## Options

```yaml
vaixell:
  rules:
    forbidden-import:
      severity: error
      imports:
        - files: lib/domain/**
          forbid:
            - package:flutter/
            - dart:io
        - files: lib/**
          exclude: ["lib/main_*.dart", lib/bootstrap.dart]
          forbid:
            - package:remote_storage/
            - package:local_storage/
        - files: lib/*/view/**
          forbid:
            - lib/data/**
        - forbid:
            - package:mockito/
```

- `imports`: the boundaries, a list. It's required: the rule does nothing
  without it. An import is reported once, for the first entry that forbids
  it.

Each entry takes:

- `forbid`: what the files can't import, a list with at least one item.
  Each item is one of:
  - **The start of a URI**, when it begins with `dart:` or `package:`.
    `package:flutter/` forbids every library of the package, and
    `package:flutter/material.dart` only that one. Keep the `/` at the end
    of a package: `package:flutter` also matches `package:flutter_bloc/`.
  - **A glob for files of the same package**, relative to it, as
    `lib/data/**`. It matches the file an import points at, whether it's
    written as a relative path, `../data/api.dart`, or with the package's
    own name, `package:app/data/api.dart`.
- `files`: a glob, or a list of them, for the files the entry applies to,
  relative to the package. Without it, the entry applies to every file the
  rule checks.
- `exclude`: a glob, or a list of them, for the files the entry skips, after
  `files`. It's for a boundary with a known exception, such as the entry
  points that wire everything together.

These are the globs of one boundary. To say which files the whole rule
checks, such as `test/` too, use the rule's own `files` and `exclude`, next
to `severity`. See
[Which files are checked](../README.md#which-files-are-checked):

```yaml
vaixell:
  rules:
    forbidden-import:
      files: [lib/**, test/**]
      imports:
        - files: test/**
          forbid: [package:flutter/material.dart]
```

Not supported yet: a list of the only imports a layer may have, and globs
in a URI, as in `package:*_repository/`.

## Usage

The rule is off unless config turns it on, which the long form does:

```yaml
vaixell:
  rules:
    forbidden-import:
      imports:
        - files: lib/domain/**
          forbid: [package:flutter/]
```
