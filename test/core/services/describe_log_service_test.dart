import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/food_units.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/models/recognition_progress.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/describe_log_service.dart';

class _FakeAiService extends AiService {
  _FakeAiService(this.result);

  AiDescribeResult result;
  final List<String> messages = [];
  final List<List<AiFoodItem>> drafts = [];

  @override
  Future<AiDescribeResult> describeMeal({
    required String message,
    required List<AiFoodItem> draft,
    required AiConfig config,
    void Function(RecognitionProgress)? onProgress,
  }) async {
    messages.add(message);
    drafts.add(List.of(draft));
    return result;
  }
}

const _config = AiConfig(
  baseUrl: 'https://example.com/v1',
  model: 'test-model',
  apiKey: 'sk-test',
  enabled: true,
);

AiFoodItem _aiFood(
  String name, {
  double grams = 100,
  double? quantity,
  String? unit,
  double calories = 100,
  double protein = 5,
  double fat = 3,
  double carbs = 10,
  double sodium = 200,
  double confidence = 0.6,
  String? category,
}) {
  return AiFoodItem(
    name: name,
    grams: grams,
    quantity: quantity,
    unit: unit,
    calories: calories,
    proteinG: protein,
    fatG: fat,
    carbsG: carbs,
    sodiumMg: sodium,
    confidence: confidence,
    assumptions: const ['模型估算'],
    category: category,
  );
}

Future<void> _insertFood(
  AppDatabase db, {
  required String id,
  required String name,
  String category = '主食',
  double calories = 116,
  double protein = 2.6,
  double fat = 0.3,
  double carbs = 25.9,
  double sodium = 2,
  double portionGrams = 150,
  String portionLabel = '1碗',
  String unitsJson = '[{"label":"碗","grams":150}]',
}) {
  return db.addCustomFood(
    FoodsCompanion.insert(
      id: id,
      name: name,
      category: category,
      caloriesPer100g: calories,
      proteinPer100g: protein,
      fatPer100g: fat,
      carbsPer100g: carbs,
      sodiumPer100g: sodium,
      defaultPortionGrams: Value(portionGrams),
      portionLabel: Value(portionLabel),
      unitsJson: Value(unitsJson),
    ),
  );
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await _insertFood(db, id: 'rice', name: '米饭');
  });

  tearDown(() => db.close());

  group('matchLocal', () {
    DescribeLogService service() => DescribeLogService(
      db,
      _FakeAiService(const AiDescribeResult(items: [])),
    );

    test('uses the library row and the household unit weight', () async {
      final item = await service().matchLocal(
        _aiFood(
          '米饭',
          grams: 300,
          quantity: 2,
          unit: '碗',
          calories: 999,
          protein: 99,
          fat: 99,
          carbs: 99,
          sodium: 99,
          confidence: 0.8,
          category: '主食',
        ),
      );

      expect(item, isNotNull);
      final resolved = item!;
      expect(resolved.name, '米饭');
      expect(resolved.grams, 300);
      expect(resolved.calories, closeTo(348, 0.001));
      expect(resolved.proteinG, closeTo(7.8, 0.001));
      expect(resolved.fatG, closeTo(0.9, 0.001));
      expect(resolved.carbsG, closeTo(77.7, 0.001));
      expect(resolved.sodiumMg, closeTo(6, 0.001));
      expect(resolved.fromLibrary, isTrue);
      expect(resolved.quantity, 2);
      expect(resolved.unit, '碗');
      expect(resolved.confidence, 0.8);
      expect(resolved.assumptions, ['来自本地食物库']);
    });

    test(
      'keeps AI grams when the described unit is not in the library',
      () async {
        final item = await service().matchLocal(
          _aiFood('米饭', grams: 180, quantity: 1, unit: '份', calories: 999),
        );

        expect(item, isNotNull);
        final resolved = item!;
        expect(resolved.grams, 180);
        expect(resolved.calories, closeTo(208.8, 0.001));
        expect(resolved.fromLibrary, isTrue);
        expect(resolved.quantity, 1);
        expect(resolved.unit, '份');
      },
    );

    test('uses the model grams for a gram-only description', () async {
      final item = await service().matchLocal(
        _aiFood('米饭', grams: 150, calories: 999),
      );

      expect(item, isNotNull);
      expect(item!.grams, 150);
      expect(item.calories, closeTo(174, 0.001));
      expect(item.quantity, isNull);
      expect(item.unit, isNull);
    });

    test('resolves combo aliases before giving up', () async {
      await _insertFood(
        db,
        id: 'pepper-rice',
        name: '黑椒猪扒饭',
        category: '套餐',
        calories: 150,
        protein: 8,
        fat: 5,
        carbs: 18,
        sodium: 300,
        portionLabel: '1份',
        unitsJson: '[{"label":"份","grams":400}]',
      );

      final item = await service().matchLocal(
        _aiFood('黑椒猪排饭', grams: 400, quantity: 1, unit: '份', calories: 999),
      );

      expect(item, isNotNull);
      expect(item!.name, '黑椒猪扒饭');
      expect(item.grams, 400);
      expect(item.calories, closeTo(600, 0.001));
      expect(item.fromLibrary, isTrue);
    });

    test('resolves a bare dish name to a brand-prefixed chain row', () async {
      await _insertFood(
        db,
        id: 'bigmac',
        name: '麦当劳巨无霸',
        category: '主食',
        calories: 233,
        protein: 12,
        fat: 12,
        carbs: 19,
        sodium: 437,
        portionGrams: 220,
        portionLabel: '1个',
        unitsJson: '[{"label":"个","grams":220}]',
      );

      final item = await service().matchLocal(
        _aiFood('巨无霸', grams: 200, quantity: 1, unit: '个', calories: 999),
      );

      expect(item, isNotNull);
      expect(item!.name, '麦当劳巨无霸');
      expect(item.grams, 220);
      expect(item.calories, closeTo(512.6, 0.001));
      expect(item.fromLibrary, isTrue);
    });

    test('returns null for an unknown dish or invalid input', () async {
      final svc = service();
      expect(await svc.matchLocal(_aiFood('不存在的菜', grams: 200)), isNull);
      expect(await svc.matchLocal(_aiFood('米饭', grams: 0)), isNull);
      expect(await svc.matchLocal(_aiFood('  ', grams: 100)), isNull);
    });

    test('does not turn 猪肉玉米包 into 卤肉饭 through combo keywords', () async {
      await _insertFood(
        db,
        id: 'luroufan',
        name: '卤肉饭',
        category: '套餐',
        portionGrams: 350,
        portionLabel: '1份',
        unitsJson: '[{"label":"份","grams":350}]',
      );
      final svc = service();

      expect(
        await svc.matchLocal(
          _aiFood('猪肉玉米包', grams: 120, quantity: 2, unit: '个'),
        ),
        isNull,
      );
      expect(
        await svc.matchLocal(
          _aiFood('玉米猪肉包', grams: 120, quantity: 2, unit: '个'),
        ),
        isNull,
      );
    });
  });

  test('matchUnit prefers exact labels and longest partial matches', () {
    const units = [
      FoodUnit(label: '小碗', grams: 100),
      FoodUnit(label: '大碗', grams: 200),
      FoodUnit(label: '碗', grams: 150),
    ];

    expect(DescribeLogService.matchUnit(units, '碗')?.grams, 150);
    expect(DescribeLogService.matchUnit(units, '大碗')?.grams, 200);
    expect(DescribeLogService.matchUnit(units, '超大碗')?.grams, 200);
    expect(DescribeLogService.matchUnit(units, '杯'), isNull);
    expect(DescribeLogService.matchUnit(units, ' '), isNull);
  });

  group('parse', () {
    test('prefers local nutrition and passes draft/reply through', () async {
      final ai = _FakeAiService(
        AiDescribeResult(
          items: [
            _aiFood(
              '米饭',
              grams: 300,
              quantity: 2,
              unit: '碗',
              calories: 999,
              confidence: 0.8,
              category: '主食',
            ),
            _aiFood(
              '自制炖菜',
              grams: 250,
              calories: 320,
              protein: 20,
              fat: 18,
              carbs: 20,
              sodium: 800,
            ),
          ],
          reply: '已记下 2 项。',
          mealType: 'lunch',
          note: '估算说明',
        ),
      );
      final service = DescribeLogService(db, ai);
      final draft = [_aiFood('旧条目', grams: 100)];

      final result = await service.parse(
        message: '中午两碗米饭和一份炖菜',
        draft: draft,
        config: _config,
      );

      expect(ai.messages, ['中午两碗米饭和一份炖菜']);
      expect(ai.drafts.single.map((e) => e.name), ['旧条目']);
      expect(result.mealType, 'lunch');
      expect(result.reply, '已记下 2 项。');
      expect(result.note, '估算说明');
      expect(result.mock, isFalse);
      expect(result.items, hasLength(2));

      final rice = result.items.first;
      expect(rice.calories, closeTo(348, 0.001));
      expect(rice.fromLibrary, isTrue);
      expect(rice.quantity, 2);
      expect(rice.unit, '碗');
      expect(rice.confidence, 0.8);
      expect(rice.assumptions, ['来自本地食物库']);

      final stew = result.items.last;
      expect(stew.name, '自制炖菜');
      expect(stew.calories, 320);
      expect(stew.fromLibrary, isFalse);
      expect(stew.confidence, 0.6);
      expect(stew.assumptions, ['模型估算']);
    });

    test('carries draft unit wording when a follow-up omits it', () async {
      final ai = _FakeAiService(
        AiDescribeResult(
          items: [
            _aiFood('米饭', grams: 300, calories: 888),
            _aiFood('苹果', grams: 180, calories: 95),
          ],
          reply: '又加了一个苹果。',
        ),
      );
      final service = DescribeLogService(db, ai);
      final draft = [
        _aiFood('米饭', grams: 300, quantity: 2, unit: '碗', calories: 348),
      ];

      final result = await service.parse(
        message: '再加一个苹果',
        draft: draft,
        config: _config,
      );

      final rice = result.items.first;
      expect(rice.grams, 300);
      expect(rice.quantity, 2);
      expect(rice.unit, '碗');
      expect(rice.fromLibrary, isTrue);
      expect(rice.calories, closeTo(348, 0.001));

      final apple = result.items.last;
      expect(apple.name, '苹果');
      expect(apple.quantity, isNull);
      expect(apple.unit, isNull);
      expect(apple.fromLibrary, isFalse);
      expect(apple.calories, 95);
    });

    test('does not carry a stale unit when grams changed', () async {
      final ai = _FakeAiService(
        AiDescribeResult(
          items: [_aiFood('米饭', grams: 150, calories: 888)],
          reply: '改成半碗了。',
        ),
      );
      final service = DescribeLogService(db, ai);
      final draft = [
        _aiFood('米饭', grams: 300, quantity: 2, unit: '碗', calories: 348),
      ];

      final result = await service.parse(
        message: '米饭改成半碗',
        draft: draft,
        config: _config,
      );

      final rice = result.items.single;
      expect(rice.grams, 150);
      expect(rice.quantity, isNull);
      expect(rice.unit, isNull);
      expect(rice.fromLibrary, isTrue);
      expect(rice.calories, closeTo(174, 0.001));
    });

    test('returns an empty list when the model explains no food', () async {
      final ai = _FakeAiService(
        const AiDescribeResult(items: [], reply: '没有听出食物，可以换个说法。'),
      );
      final service = DescribeLogService(db, ai);

      final result = await service.parse(
        message: '今天天气不错',
        draft: const [],
        config: _config,
      );

      expect(result.items, isEmpty);
      expect(result.reply, '没有听出食物，可以换个说法。');
    });

    test('throws when every returned item lacks usable nutrition', () async {
      final ai = _FakeAiService(
        AiDescribeResult(
          items: [_aiFood('神秘料理', grams: 100, calories: 0)],
          reply: '已记下。',
        ),
      );
      final service = DescribeLogService(db, ai);

      await expectLater(
        service.parse(message: '吃点东西', draft: const [], config: _config),
        throwsA(isA<AiException>()),
      );
    });

    test('keeps empty items without reply but drops unusable ones', () async {
      final ai = _FakeAiService(
        AiDescribeResult(
          items: [
            _aiFood('米饭', grams: 150, calories: 0),
            _aiFood('神秘料理', grams: 100, calories: 0),
          ],
          reply: null,
        ),
      );
      final service = DescribeLogService(db, ai);

      final result = await service.parse(
        message: '一碗米饭',
        draft: const [],
        config: _config,
      );

      expect(result.items, hasLength(1));
      expect(result.items.single.name, '米饭');
      expect(result.items.single.calories, closeTo(174, 0.001));
    });

    test('auto-creates AI-estimated dishes with their unit', () async {
      await _insertFood(
        db,
        id: 'luroufan',
        name: '卤肉饭',
        category: '套餐',
        portionGrams: 350,
        portionLabel: '1份',
        unitsJson: '[{"label":"份","grams":350}]',
      );
      final ai = _FakeAiService(
        AiDescribeResult(
          items: [
            _aiFood(
              '猪肉玉米包',
              grams: 120,
              quantity: 2,
              unit: '个',
              calories: 260,
              protein: 10,
              fat: 8,
              carbs: 36,
              sodium: 400,
              category: '主食',
            ),
          ],
          reply: '已记下 2 个猪肉玉米包。',
        ),
      );
      final service = DescribeLogService(db, ai);

      final result = await service.parse(
        message: '两个猪肉玉米包',
        draft: const [],
        config: _config,
      );

      final bun = result.items.single;
      expect(bun.name, '猪肉玉米包');
      expect(bun.fromLibrary, isFalse);
      expect(bun.calories, 260);

      final created = await db.findFoodByName('猪肉玉米包');
      expect(created, isNotNull);
      expect(created!.source, 'ai');
      expect(created.caloriesPer100g, closeTo(260 * 100 / 120, 0.001));
      expect(created.unitsJson, contains('个'));
      expect(created.defaultPortionGrams, closeTo(60, 0.001));
      expect(created.portionLabel, '1个');
      expect(await db.findFoodByName('卤肉饭'), isNotNull);
    });
  });
}
