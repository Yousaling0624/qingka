import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';

/// Exception thrown when a training dataset export has nothing to export.
class TrainingExportException implements Exception {
  TrainingExportException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Summary of one training dataset ZIP export.
class TrainingExportResult {
  const TrainingExportResult({
    required this.zipPath,
    required this.fileName,
    required this.recordCount,
    required this.photoCount,
    required this.entryCount,
  });

  final String zipPath;
  final String fileName;

  /// Number of training samples (one per distinct photo in `records.jsonl`).
  final int recordCount;
  final int photoCount;

  /// Total `meal_entries` rows aggregated into [recordCount] samples.
  final int entryCount;
}

/// Exports food-log records that have a real on-device photo into a fine-tuning
/// dataset ZIP (`manifest.json` + `records.jsonl` + `photos/<filename>`).
///
/// Pure [buildDatasetZip] is separated from [shareDatasetZip] so tests can
/// verify the archive structure with in-memory Drift databases and temporary
/// image files without invoking the platform share sheet.
class TrainingExportService {
  TrainingExportService(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  /// Writes `qingka-training-export-<timestamp>.zip` into [outputDir] (or the
  /// temporary directory) and returns the archive summary.
  ///
  /// Throws [TrainingExportException] when no log record has an existing,
  /// non-empty photo file.
  Future<TrainingExportResult> buildDatasetZip({Directory? outputDir}) async {
    final entries = await db.select(db.mealEntries).get();
    final foods = await db.select(db.foods).get();
    final foodById = {for (final f in foods) f.id: f};

    final entriesWithPhotos = [
      for (final entry in entries)
        if (entry.photoPath != null && entry.photoPath!.trim().isNotEmpty)
          entry,
    ]..sort((a, b) => a.eatenAt.compareTo(b.eatenAt));

    // Group entries by real photo path so one image maps to one training
    // sample with its complete `items` list (matches VLM {"dishes":[...]}).
    final grouped = <String, List<MealEntry>>{};
    final photoRelBySource = <String, String>{};
    final photos = <String, List<int>>{};
    var skippedMissingPhotos = 0;

    for (final entry in entriesWithPhotos) {
      final sourcePath = entry.photoPath!;
      if (!grouped.containsKey(sourcePath)) {
        final source = File(sourcePath);
        if (!await source.exists()) {
          skippedMissingPhotos++;
          continue;
        }
        final bytes = await source.readAsBytes();
        if (bytes.isEmpty) {
          skippedMissingPhotos++;
          continue;
        }
        final ext = _imageExtension(sourcePath);
        final relPath =
            'photos/photo_${photos.length.toString().padLeft(4, '0')}_'
            '${const Uuid().v4().substring(0, 8)}$ext';
        photos[relPath] = bytes;
        photoRelBySource[sourcePath] = relPath;
        grouped[sourcePath] = [];
      }
      grouped[sourcePath]!.add(entry);
    }

    final jsonLines = <String>[];
    var includedEntries = 0;
    for (final group in grouped.entries) {
      final items = group.value;
      includedEntries += items.length;
      final first = items.first;
      jsonLines.add(
        jsonEncode({
          'photo': photoRelBySource[group.key],
          'meal_type': first.mealType,
          'date': first.eatenAt.toIso8601String(),
          'items': [
            for (final entry in items)
              () {
                final food = entry.foodId == null
                    ? null
                    : foodById[entry.foodId];
                return {
                  'name': entry.name,
                  'food_id': entry.foodId,
                  'food_source': food?.source,
                  'grams': entry.grams,
                  'unit': entry.unitLabel.isEmpty ? null : entry.unitLabel,
                  'unit_amount': entry.unitAmount,
                  'unit_grams': entry.unitGrams,
                  'calories': entry.calories,
                  'protein_g': entry.proteinG,
                  'fat_g': entry.fatG,
                  'carbs_g': entry.carbsG,
                  'sodium_mg': entry.sodiumMg,
                  'from_library': entry.foodId != null,
                };
              }(),
          ],
        }),
      );
    }

    if (jsonLines.isEmpty || photos.isEmpty) {
      throw TrainingExportException(
        skippedMissingPhotos > 0
            ? '有 $skippedMissingPhotos 条记录带有照片路径，但原图文件已被清理或不存在，暂无可导出的照片数据'
            : '暂无可导出的含照片记录：请先通过「拍照识别」记录并保存几餐（含照片）后再导出微调数据包',
      );
    }

    final now = _clock();
    final timestamp = _timestamp(now);
    final fileName = 'qingka-training-export-$timestamp.zip';
    final archive = Archive();
    final manifest = <String, dynamic>{
      'app': 'qingka',
      'format_version': 1,
      'exported_at': now.toIso8601String(),
      'record_count': jsonLines.length,
      'entry_count': includedEntries,
      'photo_count': photos.length,
      'skipped_missing_photo_entries': skippedMissingPhotos,
      'files': ['manifest.json', 'records.jsonl', 'photos/'],
    };
    final manifestBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest),
    );
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );

    final jsonlBytes = utf8.encode('${jsonLines.join('\n')}\n');
    archive.addFile(
      ArchiveFile('records.jsonl', jsonlBytes.length, jsonlBytes),
    );

    for (final entry in photos.entries) {
      final bytes = entry.value;
      archive.addFile(
        ArchiveFile(entry.key, bytes.length, bytes)
          ..compression = CompressionType.none,
      );
    }

    final dir = outputDir ?? await getTemporaryDirectory();
    await dir.create(recursive: true);
    final zipFile = File('${dir.path}/$fileName');
    final encoded = ZipEncoder().encodeBytes(archive);
    await zipFile.writeAsBytes(encoded, flush: true);

    return TrainingExportResult(
      zipPath: zipFile.path,
      fileName: fileName,
      recordCount: jsonLines.length,
      photoCount: photos.length,
      entryCount: includedEntries,
    );
  }

  /// Builds the dataset ZIP and opens the system share sheet (mirroring
  /// `BackupService.shareBackup`).
  Future<TrainingExportResult> shareDatasetZip() async {
    final result = await buildDatasetZip();
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(result.zipPath)],
        text:
            '轻卡微调数据集（含照片 ${result.photoCount} 张 / 记录 ${result.recordCount} 条）',
        subject: '轻卡微调数据集',
      ),
    );
    return result;
  }

  static String _imageExtension(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return '.png';
    if (lower.endsWith('.webp')) return '.webp';
    if (lower.endsWith('.jpeg')) return '.jpeg';
    return '.jpg';
  }

  static String _timestamp(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}${two(dt.month)}${two(dt.day)}_'
        '${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
  }
}
