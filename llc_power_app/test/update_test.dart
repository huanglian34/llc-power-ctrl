import 'package:flutter_test/flutter_test.dart';
import 'package:llc_power_app/data/repositories/update_repository.dart';

void main() {
  group('UpdateRepository version comparison', () {
    test('normalizes leading v and build suffixes', () {
      expect(UpdateRepository.normalizeVersion('v1.2.3+4'), '1.2.3');
      expect(UpdateRepository.normalizeVersion('V2.0.1-beta.1'), '2.0.1');
      expect(UpdateRepository.normalizeVersion('1.0.0'), '1.0.0');
    });

    test('compares semantic versions numerically', () {
      expect(UpdateRepository.compareSemVer('v1.1.0', '1.0.0'), greaterThan(0));
      expect(UpdateRepository.compareSemVer('v1.10.0', '1.2.0'), greaterThan(0));
      expect(UpdateRepository.compareSemVer('v1.0.0', '1.0.0'), equals(0));
      expect(UpdateRepository.compareSemVer('v0.9.9', '1.0.0'), lessThan(0));
      expect(UpdateRepository.compareSemVer('v1.0.1', '1.0.0+5'), greaterThan(0));
    });
  });
}
