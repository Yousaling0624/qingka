import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/services/training_export_service.dart';

void main() {
  late AppDatabase db;
  late Directory tempDir;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tempDir = Directory.systemTemp.createTempSync('qingka_training_export_');
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<String> createImage(String name, int fillByte) async {
    final file = File('${tempDir.path}/$name');
    await file.writeAsBytes(List.filled(128, fillByte));
    return file.path;
  }

  Future<void> insertFood(String id, String name, String source) {
    return db.addCustomFood(
      FoodsCompanion.insert(
        id: id,
        name: name,
        category: '主食',
        caloriesPer100g: 230,
        proteinPer100g: 12,
        fatPer100g: 10,
        carbsPer100g: 25,
        sodiumPer100g: 400,
        source: Value(source),
      ),
    );
  }

  Future<void> insertEntry({
    required String id,
    required String name,
    String? foodId,
    String? photoPath,
    String unitLabel = '个',
    double? unitAmount = 1,
    double? unitGrams = 200,
    required DateTime eatenAt,
  }) {
    return db.addMealEntry(
      MealEntriesCompanion.insert(
        id: id,
        eatenAt: eatenAt,
        mealType: 'lunch',
        foodId: Value(foodId),
        name: name,
        grams: 200,
        unitLabel: Value(unitLabel),
        unitAmount: Value(unitAmount),
        unitGrams: Value(unitGrams),
        calories: 460,
        proteinG: 24,
        fatG: 20,
        carbsG: 50,
        sodiumMg: 800,
        photoPath: Value(photoPath),
      ),
    );
  }

  test('packs manifest.json, records.jsonl and photos/ with real files and skips missing ones', () async {
    final p1 = await createImage('dish_a.jpg', 10);
    final p2 = await createImage('meal_b.png', 20);

    await insertFood('food-1', '汉堡王大皇堡', 'chain');
    // Two entries share the exact same photo path (two dishes in one meal):
    // records are per-entry and the photo file is deduplicated inside photos/.
    await insertEntry(
      id: 'e1',
      name: '汉堡王大皇堡',
      foodId: 'food-1',
      photoPath: p1,
      eatenAt: DateTime(2026, 12, 28, 12),
    );
    await insertEntry(
      id: 'e2',
      name: '薯条（中）',
      foodId: null,
      photoPath: p1,
      unitLabel: '',
      unitAmount: null,
      unitGrams: null,
      eatenAt: DateTime(2026, 12, 28, 12, 1),
    );
    await insertEntry(
      id: 'e3',
      name: '牛肉面',
      foodId: null,
      photoPath: p2,
      eatenAt: DateTime(2026, 12, 29, 12),
    );
    // Missing file and null photo should both be skipped gracefully.
    await insertEntry(
      id: 'e4',
      name: '已丢失照片',
      photoPath: '${tempDir.path}/does_not_exist.jpg',
      eatenAt: DateTime(2026, 12, 29, 13),
    );
    await insertEntry(
      id: 'e5',
      name: '纯文字记录',
      photoPath: null,
      eatenAt: DateTime(2026, 12, 29, 14),
    );

    final service = TrainingExportService(
      db,
      clock: () => DateTime(2026, 12, 29, 15, 30, 45),
    );
    final result = await service.buildDatasetZip(outputDir: tempDir);

    expect(result.fileName, 'qingka-training-export-20261229_153045.zip');
    expect(File(result.zipPath).existsSync(), isTrue);
    expect(result.recordCount, 2);
    expect(result.entryCount, 3);
    expect(result.photoCount, 2);

    final archive = ZipDecoder().decodeBytes(
      await File(result.zipPath).readAsBytes(),
    );
    final names = archive.files.map((f) => f.name).toSet();
    expect(names, containsAll(<String>['manifest.json', 'records.jsonl']));

    final manifestFile = archive.files.firstWhere(
      (f) => f.name == 'manifest.json',
    );
    final manifest = jsonDecode(
      utf8.decode(manifestFile.content as List<int>),
    ) as Map<String, dynamic>;
    expect(manifest['record_count'], 2);
    expect(manifest['entry_count'], 3);
    expect(manifest['photo_count'], 2);
    expect(manifest['exported_at'], '2026-12-29T15:30:45.000');

    final photoEntries = archive.files
        .where((f) => f.name.startsWith('photos/') && !f.name.endsWith('/'))
        .toList();
    expect(photoEntries, hasLength(2));

    final jsonlFile = archive.files.firstWhere(
      (f) => f.name == 'records.jsonl',
    );
    final lines = const LineSplitter()
        .convert(utf8.decode(jsonlFile.content as List<int>))
        .where((l) => l.trim().isNotEmpty)
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();
    expect(lines, hasLength(2));

    final first = lines.first;
    expect(first['meal_type'], 'lunch');
    expect(
      first['photo'],
      isA<String>().having((s) => s.startsWith('photos/'), 'prefix', isTrue),
    );
    // Two entries sharing one photo aggregate into one sample with 2 items.
    expect(first['items'], isA<List>().having((l) => l.length, 'items len', 2));
    final firstItem = (first['items'] as List).first as Map<String, dynamic>;
    expect(firstItem['name'], '汉堡王大皇堡');
    expect(firstItem['food_id'], 'food-1');
    expect(firstItem['food_source'], 'chain');
    expect(firstItem['from_library'], isTrue);
    expect(firstItem['grams'], 200);
    expect(firstItem['unit'], '个');
    expect(firstItem['unit_amount'], 1);
    expect(firstItem['unit_grams'], 200);
    expect(firstItem['calories'], 460);
    expect(firstItem['protein_g'], 24);
    expect(firstItem['fat_g'], 20);
    expect(firstItem['carbs_g'], 50);
    expect(firstItem['sodium_mg'], 800);

    final secondItemInFirst =
        (first['items'] as List)[1] as Map<String, dynamic>;
    expect(secondItemInFirst['food_source'], isNull);
    expect(secondItemInFirst['unit'], isNull);
    expect(secondItemInFirst['from_library'], isFalse);

    final secondPhotoSample =
        (lines[1]['items'] as List).first as Map<String, dynamic>;
    expect(secondPhotoSample['name'], '牛肉面');
    expect(lines[1]['photo'], isNot(first['photo']));
  });

  test(
    'throws TrainingExportException with helpful message on empty data',
    () async {
      final service = TrainingExportService(db);
      await expectLater(
        service.buildDatasetZip(outputDir: tempDir),
        throwsA(
          isA<TrainingExportException>().having(
            (e) => e.message,
            'message',
            contains('暂无可导出的含照片记录'),
          ),
        ),
      );

      // Only missing-photo records exist -> distinct guidance.
      await insertEntry(
        id: 'missing',
        name: '缓存已清',
        photoPath: '${tempDir.path}/gone.jpg',
        eatenAt: DateTime(2026, 12, 1),
      );
      await expectLater(
        service.buildDatasetZip(outputDir: tempDir),
        throwsA(
          isA<TrainingExportException>().having(
            (e) => e.message,
            'message',
            contains('已被清理或不存在'),
          ),
        ),
      );
    },
  );
}
