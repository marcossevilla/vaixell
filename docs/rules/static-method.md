# static-method

Don't declare static methods, getters or setters.

**Default:** error · **Preset:** `recommended`

## Details

Static members are global functions in disguise: callers depend on them
directly, so they can't be mocked or replaced. This rule reports public and
private static methods, getters and setters in classes, mixins, enums,
extensions and extension types.

Put the behavior on the type it works on, as an instance member, or in an
extension when you don't own the type. When callers need to swap it out in
tests, put it in a class passed through a constructor. Don't keep the
member in a class only to call it on a throwaway instance, as in
`const DateUtils().isWeekend(date)`: that call can't be swapped out either,
and [`throwaway-instance`](throwaway-instance.md) reports it.

Static fields and factory constructors aren't methods, so they aren't
reported. Neither are these:

- **Members named in `allow`.** Some static methods are a convention of the
  framework and not a helper that lost its type. By default the rule allows
  `of` and `maybeOf`, the lookups of an inherited widget, and `route`, which
  builds the route of a page. See [Options](#options).
- **A static `fromJson` method.**
  [`generated-json`](generated-json.md) reports it, with the advice that
  applies: make it a factory constructor. "Use an instance member" would
  contradict it, and an instance `fromJson` makes no sense.
- **Members annotated `@pragma('vm:entry-point')`.** The VM calls them from
  outside Dart, as it does with the handler of a background message or the
  callback of background work, so they have to be static or top-level. Other
  pragmas, such as `@pragma('vm:prefer-inline')`, don't count.

**BAD:**

```dart
class DateUtils {
  static bool isWeekend(DateTime date) => date.weekday > 5;
}
```

**GOOD:**

```dart
extension Weekend on DateTime {
  static const int daysPerWeek = 7;

  bool get isWeekend => weekday > 5;
}
```

```dart
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  static Route<void> route() {
    return MaterialPageRoute(builder: (_) => const HomePage());
  }

  @override
  Widget build(BuildContext context) => const Placeholder();
}

class Notifications {
  @pragma('vm:entry-point')
  static Future<void> onBackground(RemoteMessage message) async {}
}
```

## Options

- `allow`: the names of the static methods, getters and setters that aren't
  reported, on any type. Defaults to `[of, maybeOf, route]`.

The list replaces the default, so repeat the names you want to keep. This
config also allows a widget's static `show`, which opens it as a dialog:

```yaml
vaixell:
  rules:
    static-method:
      allow: [of, maybeOf, route, show]
```

With it, `ConfirmDialog.show` isn't reported, and `Dates.isWeekend` still
is:

```dart
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({super.key});

  static Future<bool?> show(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (_) => const ConfirmDialog(),
    );
  }

  @override
  Widget build(BuildContext context) => const Text('Are you sure?');
}
```

`allow: []` reports every static method. A name is allowed on any type, so
`allow: [show]` also allows `Dates.show`.

## Usage

```yaml
vaixell:
  rules:
    static-method: warning # or off
```

With options, the severity goes next to them:

```yaml
vaixell:
  rules:
    static-method:
      severity: warning
      allow: [of, maybeOf, route, page]
```
