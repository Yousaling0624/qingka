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

    test(
      'vision tier is a pinned GGUF pair with the route-3 full-modality LoRA',
      () {
        final spec = LocalModelCatalog.vision;

        expect(spec.tier, LocalModelTier.vision);
        expect(spec.files, hasLength(2));
        final model = spec.modelFile;
        expect(model.fileName, 'QingKa-Food-Vision-2B-Q4_K_M.gguf');
        expect(
          model.sha256,
          '0c170e6c7db21b837d8d9f6f080cdd9671a510e8358d280e45ef7dd813119690',
        );
        expect(model.sizeBytes, 1322982240);
        final projector = spec.projectorFile;
        expect(projector, isNotNull);
        expect(projector!.fileName, 'QingKa-Food-Vision-2B-mmproj-F16.gguf');
        expect(
          projector.sha256,
          '22aae29be8506899939121faaa7890778079d93c0e59d8897bd6e1f8778d8561',
        );
        expect(projector.sizeBytes, 668227040);
        for (final file in spec.files) {
          expect(
            file.url,
            contains(
              'yousa0624/qingka-food-vision-2b-gguf/resolve/'
              '1f399f704d8cfc70de1d319bb4b7f205d7995fe9/',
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
      },
    );

    test('text LoRA preset is pinned and offered for download', () {
      final preset = LocalModelCatalog.textLora;

      expect(LocalModelCatalog.loraPresets, [
        LocalModelCatalog.dbAlignedLora,
        LocalModelCatalog.visionTextLora,
        preset,
      ]);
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

    test('vision LoRA preset extracts language layers as an external GGUF', () {
      final preset = LocalModelCatalog.visionTextLora;

      expect(preset.id, 'qingka-vision-text-2b');
      expect(preset.displayName, '轻卡中餐视觉增强 LoRA');
      expect(preset.file.fileName, 'QingKa-Food-Vision-Text-LoRA-F16.gguf');
      expect(preset.sizeBytes, 33664224);
      expect(
        preset.sizeBytes,
        lessThanOrEqualTo(LocalModelCatalog.loraMaxBytes),
      );
      expect(
        preset.file.sha256,
        '8281ca25075ecacb2e944b4ade38f041c666215e20c8496af3239012dd2b86cb',
      );
      expect(
        preset.file.url,
        'https://huggingface.co/yousa0624/qingka-food-qwen35-2b-lora-gguf/'
        'resolve/ca9d7f887c9007261624473cc5a3523b730c81d4/'
        'QingKa-Food-Vision-Text-LoRA-F16.gguf',
      );
      expect(
        preset.file.mirrorUrl,
        'https://hf-mirror.com/yousa0624/qingka-food-qwen35-2b-lora-gguf/'
        'resolve/ca9d7f887c9007261624473cc5a3523b730c81d4/'
        'QingKa-Food-Vision-Text-LoRA-F16.gguf',
      );
    });

    test('DB-aligned LoRA preset is recommended first and pinned to HF', () {
      final preset = LocalModelCatalog.dbAlignedLora;

      expect(LocalModelCatalog.loraPresets.first, same(preset));
      expect(LocalModelCatalog.loraPresetById(preset.id), same(preset));
      expect(preset.id, 'qingka-db-aligned-lora-2b');
      expect(preset.displayName, '轻卡食物库对齐视觉+文本 LoRA');
      expect(preset.file.fileName, 'QingKa-Food-DB-Aligned-LoRA-F16.gguf');
      expect(preset.sizeBytes, 33664224);
      expect(
        preset.sizeBytes,
        lessThanOrEqualTo(LocalModelCatalog.loraMaxBytes),
      );
      expect(
        preset.file.sha256,
        '5a60fc0097c7a9a251a9ce0cc76ad9114ecf1a0d9ce4118b36f4bace04281aa2',
      );
      expect(
        preset.file.url,
        'https://huggingface.co/yousa0624/qingka-food-qwen35-2b-lora-gguf/'
        'resolve/65b81bd35458c804f005cc7406404ee43439fd35/'
        'QingKa-Food-DB-Aligned-LoRA-F16.gguf',
      );
      expect(
        preset.file.mirrorUrl,
        'https://hf-mirror.com/yousa0624/qingka-food-qwen35-2b-lora-gguf/'
        'resolve/65b81bd35458c804f005cc7406404ee43439fd35/'
        'QingKa-Food-DB-Aligned-LoRA-F16.gguf',
      );
    });

    test('detects phone SoC vendor, chip label and Hexagon generation', () {
      const snapdragon = LocalDeviceInfo(
        manufacturer: 'Xiaomi',
        model: '23116PN5BC',
        socManufacturer: 'QTI',
        socModel: 'SM8650',
        boardPlatform: 'kalama',
        hardware: 'qcom',
        sdkInt: 34,
      );
      expect(snapdragon.npuVendor, LocalNpuVendor.qualcomm);
      expect(snapdragon.chipLabel, '高通骁龙 SM8650');
      expect(snapdragon.hexagonVersion, 'v75');
      expect(
        LocalModelCatalog.npuRuntimeForDevice(snapdragon),
        same(LocalModelCatalog.npuQualcomm),
      );

      const dimensity = LocalDeviceInfo(
        socManufacturer: 'Mediatek',
        socModel: 'MT6989',
        boardPlatform: 'mt6989',
      );
      expect(dimensity.npuVendor, LocalNpuVendor.mediaTek);
      expect(dimensity.chipLabel, '联发科天玑 MT6989');
      expect(dimensity.hexagonVersion, isNull);
      expect(
        LocalModelCatalog.npuRuntimeForDevice(dimensity),
        same(LocalModelCatalog.npuMediaTek),
      );

      const tensor = LocalDeviceInfo(
        socManufacturer: 'Google',
        socModel: 'Tensor G4',
        boardPlatform: 'zumapro',
        sdkInt: 35,
      );
      expect(tensor.npuVendor, LocalNpuVendor.googleTensor);
      expect(tensor.chipLabel, 'Tensor G4');
      expect(
        LocalModelCatalog.npuRuntimeForDevice(tensor),
        same(LocalModelCatalog.npuGoogleTensor),
      );

      const exynos = LocalDeviceInfo(
        socManufacturer: 'samsung',
        socModel: 's5e9945',
        boardPlatform: 'exynos',
      );
      expect(exynos.npuVendor, LocalNpuVendor.samsung);
      expect(LocalModelCatalog.npuRuntimeForDevice(exynos), isNull);

      const unknown = LocalDeviceInfo(model: 'Unknown');
      expect(unknown.npuVendor, LocalNpuVendor.unknown);
      expect(LocalModelCatalog.npuRuntimeForDevice(unknown), isNull);
      expect(LocalModelCatalog.npuRuntimeForDevice(null), isNull);
    });

    test('official NPU runtime specs are pinned and pick Hexagon files', () {
      for (final spec in LocalModelCatalog.npuRuntimeSpecs) {
        expect(spec.archives, isNotEmpty, reason: spec.vendor.name);
        expect(spec.totalDownloadBytes, greaterThan(0));
        for (final archive in spec.archives) {
          expect(archive.file.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
          expect(archive.file.sizeBytes, greaterThan(0));
          final expectedBase =
              spec.vendor == LocalNpuVendor.qualcomm &&
                  archive.file.fileName.contains('litert-npu-runtime')
              ? 'https://dl.google.com/dl/android/maven2/'
              : spec.vendor == LocalNpuVendor.mediaTek ||
                    spec.vendor == LocalNpuVendor.googleTensor
              ? 'https://dl.google.com/dl/android/maven2/'
              : 'https://repo1.maven.org/maven2/';
          expect(archive.file.url, startsWith(expectedBase));
          expect(
            archive.file.mirrorUrl,
            startsWith('https://maven.aliyun.com/repository/'),
          );
          expect(archive.file.url, endsWith('/${archive.file.fileName}'));
          expect(archive.entries, isNotEmpty);
          for (final entry in archive.entries) {
            expect(entry.fileName, endsWith('.so'));
            expect(entry.sizeBytes, greaterThan(0));
          }
        }
      }
      expect(
        LocalModelCatalog.npuQualcomm
            .entriesForHexagon('v75')
            .map((e) => e.fileName),
        containsAll([
          'libLiteRtDispatch_Qualcomm.so',
          'libLiteRtCompilerPlugin_Qualcomm.so',
          'libQnnSystem.so',
          'libQnnHtp.so',
          'libQnnHtpV75Stub.so',
          'libQnnHtpV75Skel.so',
        ]),
      );
      expect(
        LocalModelCatalog.npuQualcomm
            .entriesForHexagon('v75')
            .where((e) => e.fileName.contains('libQnnHtpV')),
        hasLength(2),
      );
      expect(
        LocalModelCatalog.npuQualcomm
            .entriesForHexagon('v75')
            .every((e) => !e.fileName.contains('V73')),
        isTrue,
      );
      // Unknown Hexagon generation keeps every variant so the probe can pick.
      expect(
        LocalModelCatalog.npuQualcomm
            .entriesForHexagon(null)
            .where((e) => e.fileName.contains('libQnnHtpV')),
        hasLength(14),
      );
      expect(
        LocalModelCatalog.npuGoogleTensor.unsupportedReason(
          const LocalDeviceInfo(sdkInt: 35),
        ),
        contains('Android 16'),
      );
      expect(
        LocalModelCatalog.npuGoogleTensor.unsupportedReason(
          const LocalDeviceInfo(sdkInt: 36),
        ),
        isNull,
      );
      expect(
        LocalModelCatalog.npuGoogleTensor.unsupportedReason(
          const LocalDeviceInfo(sdkInt: 36, buildId: 'BP2A.250605.031'),
        ),
        isNotNull,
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
