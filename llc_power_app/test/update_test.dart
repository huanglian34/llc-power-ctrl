import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:llc_power_app/data/repositories/update_repository.dart';
import 'package:llc_power_app/models/power_models.dart';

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

  group('UpdateRepository multi-source routing and SHA-256', () {
    test('normalizes mirror prefixes and SHA-256 digests', () {
      expect(
        UpdateRepository.normalizeMirrorPrefix('edgeone.gh-proxy.com'),
        'https://edgeone.gh-proxy.com/',
      );
      expect(
        UpdateRepository.normalizeMirrorPrefix(' https://gh.catmak.name/ '),
        'https://gh.catmak.name/',
      );
      expect(UpdateRepository.normalizeMirrorPrefix(''), isNull);
      expect(UpdateRepository.normalizeMirrorPrefix('ftp://example.com'), isNull);

      final hex = 'A' * 64;
      expect(UpdateRepository.normalizeSha256('sha256:$hex'), 'a' * 64);
      expect(UpdateRepository.normalizeSha256('not-a-hash'), isNull);
    });

    test('builds ordered candidate URLs for all UpdateSourceMode values', () {
      const tag = 'v1.0.1';
      const name = 'llc_power_app-v1.0.1-arm64.apk';
      final gcUrl = UpdateRepository.buildGitcodeAssetUrl(tag, name);
      final ghUrl = UpdateRepository.buildGithubAssetUrl(tag, name);

      final autoUrls = UpdateRepository.buildAssetCandidateUrls(
        tagName: tag,
        fileName: name,
        primaryUrl: gcUrl,
        mode: UpdateSourceMode.auto,
        customMirror: 'my.mirror.test',
      );
      expect(autoUrls.first, gcUrl);
      expect(autoUrls[1], 'https://my.mirror.test/$ghUrl');
      expect(autoUrls.last, ghUrl);
      expect(
        autoUrls.contains('https://edgeone.gh-proxy.com/$ghUrl'),
        isTrue,
      );

      final gcOnly = UpdateRepository.buildAssetCandidateUrls(
        tagName: tag,
        fileName: name,
        primaryUrl: gcUrl,
        mode: UpdateSourceMode.gitcode,
      );
      expect(gcOnly, [gcUrl]);

      final ghOnly = UpdateRepository.buildAssetCandidateUrls(
        tagName: tag,
        fileName: name,
        primaryUrl: gcUrl,
        mode: UpdateSourceMode.github,
      );
      expect(ghOnly, [ghUrl]);

      final customUrls = UpdateRepository.buildAssetCandidateUrls(
        tagName: tag,
        fileName: name,
        primaryUrl: gcUrl,
        mode: UpdateSourceMode.customMirror,
        customMirror: 'https://custom.example',
      );
      expect(customUrls.first, 'https://custom.example/$ghUrl');
      expect(customUrls, contains(ghUrl));
      expect(customUrls, contains(gcUrl));
    });

    test('verifies downloaded file SHA-256 digest', () async {
      final tmp = await Directory.systemTemp.createTemp('llc_sha_test_');
      addTearDown(() => tmp.delete(recursive: true));
      final f = File('${tmp.path}${Platform.pathSeparator}sample.bin');
      await f.writeAsString('hello');
      // Known SHA-256 of "hello"
      const helloSha =
          '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';
      expect(await UpdateRepository.verifyFileSha256(f.path, helloSha), isTrue);
      expect(
        await UpdateRepository.verifyFileSha256(f.path, 'sha256:$helloSha'),
        isTrue,
      );
      expect(
        await UpdateRepository.verifyFileSha256(f.path, '0' * 64),
        isFalse,
      );
    });
  });
}
