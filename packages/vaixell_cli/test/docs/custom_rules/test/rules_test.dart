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
