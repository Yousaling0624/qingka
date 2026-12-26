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

    test('vision tier is a pinned GGUF pair merged with the vision LoRA', () {
      final spec = LocalModelCatalog.vision;

      expect(spec.tier, LocalModelTier.vision);
      expect(spec.files, hasLength(2));
      final model = spec.modelFile;
      expect(model.fileName, 'QingKa-Food-Vision-2B-Q4_K_M.gguf');
      expect(
        model.sha256,
        '99f480ef36a36eeecc6a3ead514debb7c89d46caf35b1c714d5eaf4a3e936a91',
      );
      expect(model.sizeBytes, 1322981760);
      final projector = spec.projectorFile;
      expect(projector, isNotNull);
      expect(projector!.fileName, 'QingKa-Food-Vision-2B-mmproj-F16.gguf');
      expect(
        projector.sha256,
        '005b1ab556993e8dfaf4cf9e620176c026ca07562d4e73bd4c7c03c8e31182e9',
      );
      expect(projector.sizeBytes, 668226592);
      for (final file in spec.files) {
        expect(
          file.url,
          contains(
            'yousa0624/qingka-food-vision-2b-gguf/resolve/'
            '0000000000000000000000000000000000000000/',
          ),
        );
        expect(file.url, startsWith('https://huggingface.co/'));
        expect(file.url, endsWith('/${file.fileName}'));
        expect(file.mirrorUrl, startsWith('https://hf-mirror.com/'));
        final hfPath = file.url.replaceFirst('https://huggingface.co/', '');
        final mirrorPath = file.mirrorUrl.replaceFirst(
          'https://hf-mirror.com/',
          '',
        );
        expect(hfPath, mirrorPath);
      }
      expect(spec.totalBytes, model.sizeBytes + projector.sizeBytes);
    });

    test('text LoRA preset is pinned and offered for download', () {
      final preset = LocalModelCatalog.textLora;

      expect(LocalModelCatalog.loraPresets, [preset]);
      expect(LocalModelCatalog.loraPresetById(preset.id), same(preset));
      expect(LocalModelCatalog.loraPresetById(null), isNull);
      expect(LocalModelCatalog.loraPresetById('missing'), isNull);
      expect(preset.displayName, '轻卡中餐文本 LoRA');
      expect(preset.file.fileName, 'QingKa-Food-Text-LoRA-F16.gguf');
      expect(preset.file.fileName, endsWith('.gguf'));
      expect(preset.sizeBytes, 33664640);
      expect(
        preset.sizeBytes,
        lessThanOrEqualTo(LocalModelCatalog.loraMaxBytes),
      );
      expect(
        preset.file.sha256,
        'd02dfaeed4f782adabd089a409d5956a269b5645599633bced25f168fa21f6a8',
      );
      expect(
        preset.file.url,
        'https://huggingface.co/yousa0624/qingka-food-qwen35-2b-lora-gguf/'
        'resolve/5fb3a40fb4d9061d0a3cd2c3e37804dd1e8da61a/'
        'QingKa-Food-Text-LoRA-F16.gguf',
      );
      expect(
        preset.file.mirrorUrl,
        'https://hf-mirror.com/yousa0624/qingka-food-qwen35-2b-lora-gguf/'
        'resolve/5fb3a40fb4d9061d0a3cd2c3e37804dd1e8da61a/'
        'QingKa-Food-Text-LoRA-F16.gguf',
      );
    });

    test('tier capabilities and labels stay aligned', () {
      expect(LocalModelTier.standard.supportsVision, isTrue);
      expect(LocalModelTier.standard.supportsCustomLora, isTrue);
      expect(LocalModelTier.vision.supportsVision, isTrue);
      expect(LocalModelTier.vision.supportsCustomLora, isFalse);
      expect(LocalModelTier.vision.supportsMultiItem, isTrue);
      expect(LocalModelTier.vision.label, '视觉微调 2B');
      expect(LocalModelTier.vision.sizeLabel, '约 1.9 GB');
      expect(LocalModelTier.lite.supportsVision, isFalse);
      expect(LocalModelTier.lite.supportsMultiItem, isFalse);
      expect(LocalModelTier.custom.supportsVision, isFalse);
      expect(LocalModelTier.custom.supportsMultiItem, isTrue);
      expect(LocalModelTier.custom.sizeLabel, '约 2.0 GB');
      expect(LocalModelTier.custom.textOnlyScopeLabel, '仅文字记录与估算');
      expect(LocalModelCatalog.all, [
        LocalModelCatalog.standard,
        LocalModelCatalog.vision,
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
