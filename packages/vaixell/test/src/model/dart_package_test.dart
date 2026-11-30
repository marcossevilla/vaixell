import 'package:test/test.dart';
import 'package:vaixell/src/model/model.dart';

void main() {
  group(DartPackage, () {
    test('keeps its path and name', () {
      final package = DartPackage(path: 'packages/a', name: 'a');
      expect(package.path, equals('packages/a'));
      expect(package.name, equals('a'));
    });

    test('has no name by default', () {
      expect(DartPackage(path: '').name, isNull);
    });
  });
}
