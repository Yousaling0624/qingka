import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/local_model.dart';

void main() {
  group('LocalModelCatalog', () {
    test('custom tier is a pinned LiteRT-LM text-only bundle', () {
      final spec = LocalModelCatalog.custom;

      expect(spec.tier, LocalModelTier.custom);
      expect(spec.files, hasLength(1));
      final file = spec.modelFile;
      expect(file.fileName, 'QingKa-Food-Qwen3.5-2B-GPU.litertlm');
      expect(file.fileName, endsWith('.litertlm'));
      expect(
        file.sha256,
        'ad81cbd01cf3912604d17dd6b5aca2a363e8a6304804c9e08eb6f0dfe58c20be',
      );
      expect(file.sizeBytes, 2045526016);
      expect(
        file.url,
        contains(
          'yousa0624/qingka-food-qwen35-2b-litertlm/resolve/'
          '04111b0fc4862fdbf46121e88143327a04442a63/',
        ),
      );
      expect(file.url, startsWith('https://huggingface.co/'));
      expect(file.url, endsWith('/${file.fileName}'));
      expect(file.mirrorUrl, startsWith('https://hf-mirror.com/'));
      expect(file.mirrorUrl, endsWith('/${file.fileName}'));
      // Both endpoints must pin the same immutable repo revision and path.
      final hfPath = file.url.replaceFirst('https://huggingface.co/', '');
      final mirrorPath = file.mirrorUrl.replaceFirst(
        'https://hf-mirror.com/',
        '',
      );
      expect(hfPath, mirrorPath);
      expect(hfPath, contains(RegExp(r'/[0-9a-f]{40}/')));
      expect(spec.projectorFile, isNull);
      expect(spec.totalBytes, file.sizeBytes);
    });

    test('tier capabilities and labels stay aligned', () {
      expect(LocalModelTier.standard.supportsVision, isTrue);
      expect(LocalModelTier.lite.supportsVision, isFalse);
      expect(LocalModelTier.lite.supportsMultiItem, isFalse);
      expect(LocalModelTier.custom.supportsVision, isFalse);
      expect(LocalModelTier.custom.supportsMultiItem, isTrue);
      expect(LocalModelTier.custom.sizeLabel, '约 2.0 GB');
      expect(LocalModelTier.custom.textOnlyScopeLabel, '仅文字记录与估算');
      expect(LocalModelCatalog.all, [
        LocalModelCatalog.standard,
        LocalModelCatalog.lite,
        LocalModelCatalog.custom,
      ]);
    });

    test('every pinned file has a valid digest, size and URL', () {
      for (final spec in LocalModelCatalog.all) {
        expect(spec.files, isNotEmpty, reason: spec.tier.name);
        for (final file in spec.files) {
          expect(file.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
          expect(file.sizeBytes, greaterThan(0));
          expect(file.url, contains('/resolve/'));
          expect(file.url, endsWith('/${file.fileName}'));
          expect(file.mirrorUrl, endsWith('/${file.fileName}'));
        }
      }
    });
  });
}
