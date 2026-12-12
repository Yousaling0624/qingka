import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/services/ai_recommendation_service.dart';

import '../../support/fixtures.dart';

void main() {
  List<Food> testFoods() => [
    makeFood(
      id: 'chicken',
      name: '鸡胸肉',
      category: '肉蛋',
      caloriesPer100g: 133,
      proteinPer100g: 24,
      fatPer100g: 5,
      carbsPer100g: 0,
      sodiumPer100g: 60,
    ),
    makeFood(
      id: 'rice',
      name: '米饭',
      category: '主食',
      caloriesPer100g: 116,
      proteinPer100g: 2.6,
      fatPer100g: 0.3,
      carbsPer100g: 25.9,
      sodiumPer100g: 2,
    ),
    makeFood(
      id: 'broccoli',
      name: '西兰花',
      category: '蔬菜',
      caloriesPer100g: 34,
      proteinPer100g: 2.8,
      fatPer100g: 0.4,
      carbsPer100g: 6.6,
      sodiumPer100g: 33,
    ),
    makeFood(
      id: 'egg',
      name: '鸡蛋',
      category: '肉蛋',
      caloriesPer100g: 144,
      proteinPer100g: 13,
      fatPer100g: 9,
      carbsPer100g: 1,
      sodiumPer100g: 130,
    ),
    makeFood(
      id: 'tofu',
      name: '豆腐',
      category: '豆奶',
      caloriesPer100g: 80,
      proteinPer100g: 8,
      fatPer100g: 4,
      carbsPer100g: 3,
      sodiumPer100g: 7,
    ),
  ];

  Map<String, dynamic> item(String id, [num grams = 100]) => {
    'food_id': id,
    'grams': grams,
  };

  String payload(List<Map<String, dynamic>> groups) =>
      jsonEncode({'recommendations': groups});

  test('parses valid JSON and recomputes all nutrition locally', () {
    const content = '''
{"recommendations":[{"title":"主推荐","reason":"蛋白质还差 38g，优先补蛋白","tag":"即食","items":[{"food_id":"chicken","grams":200,"calories":9999,"protein_g":1},{"food_id":"rice","grams":150}]}]}
''';

    final recs = AiRecommendationService.parse(content, testFoods());

    expect(recs, hasLength(1));
    final rec = recs!.single;
    expect(rec.fromAi, isTrue);
    expect(rec.title, '主推荐');
    expect(rec.reason, '蛋白质还差 38g，优先补蛋白');
    expect(rec.tag, '即食');
    expect(rec.items, hasLength(2));

    final chicken = rec.items.first;
    expect(chicken.food.id, 'chicken');
    expect(chicken.grams, 200);
    expect(chicken.calories, closeTo(266, 0.0001));
    expect(chicken.proteinG, closeTo(48, 0.0001));
    expect(chicken.fatG, closeTo(10, 0.0001));
    expect(chicken.carbsG, closeTo(0, 0.0001));
    expect(chicken.sodiumMg, closeTo(120, 0.0001));

    final rice = rec.items.last;
    expect(rice.grams, 150);
    expect(rice.calories, closeTo(174, 0.0001));
    expect(rice.proteinG, closeTo(3.9, 0.0001));

    expect(rec.calories, closeTo(440, 0.0001));
    expect(rec.proteinG, closeTo(51.9, 0.0001));
    expect(rec.fatG, closeTo(10.45, 0.0001));
    expect(rec.carbsG, closeTo(38.85, 0.0001));
    expect(rec.sodiumMg, closeTo(123, 0.0001));
  });

  test('drops unknown and duplicate ids and clamps grams to 20-600', () {
    final content = payload([
      {
        'items': [
          item('chicken', 10),
          item('missing', 100),
          item('chicken', 300),
          item('rice', 900),
          item('broccoli', 50),
        ],
      },
    ]);

    final rec = AiRecommendationService.parse(content, testFoods())!.single;

    expect(rec.items.map((i) => i.food.id).toList(), [
      'chicken',
      'rice',
      'broccoli',
    ]);
    expect(rec.items.map((i) => i.grams).toList(), [20.0, 600.0, 50.0]);
    expect(rec.items.first.calories, closeTo(133 * 0.2, 0.0001));
    expect(rec.items[1].calories, closeTo(116 * 6, 0.0001));
  });

  test('keeps at most four items per group', () {
    final content = payload([
      {
        'items': [
          item('chicken'),
          item('rice'),
          item('broccoli'),
          item('egg'),
          item('tofu'),
        ],
      },
    ]);

    final rec = AiRecommendationService.parse(content, testFoods())!.single;

    expect(rec.items, hasLength(4));
    expect(rec.items.map((i) => i.food.id).toList(), [
      'chicken',
      'rice',
      'broccoli',
      'egg',
    ]);
  });

  test('drops groups with fewer than two valid items', () {
    final content = payload([
      {
        'items': [item('chicken')],
      },
      {
        'items': [item('rice'), item('unknown')],
      },
      {
        'items': [item('egg'), item('tofu')],
      },
    ]);

    final recs = AiRecommendationService.parse(content, testFoods());

    expect(recs, hasLength(1));
    final rec = recs!.single;
    expect(rec.title, '主推荐');
    expect(rec.tag, 'AI');
    expect(rec.items.map((i) => i.food.id).toList(), ['egg', 'tofu']);
  });

  test('returns null when no group is usable', () {
    expect(
      AiRecommendationService.parse(
        payload([
          {
            'items': [item('chicken')],
          },
        ]),
        testFoods(),
      ),
      isNull,
    );
    expect(
      AiRecommendationService.parse(
        payload([
          {
            'items': [item('unknown'), item('missing')],
          },
        ]),
        testFoods(),
      ),
      isNull,
    );
    expect(
      AiRecommendationService.parse('{"recommendations":[]}', testFoods()),
      isNull,
    );
    expect(AiRecommendationService.parse('{"foods":[]}', testFoods()), isNull);
    expect(AiRecommendationService.parse('不是 JSON', testFoods()), isNull);
  });

  test('parses fenced JSON and JSON surrounded by extra text', () {
    final valid = payload([
      {
        'items': [item('egg'), item('tofu')],
      },
    ]);
    final fenced = '```json\n$valid\n```';
    final chatty = '这是搭配建议：$valid 希望喜欢';

    expect(AiRecommendationService.parse(fenced, testFoods()), hasLength(1));
    expect(AiRecommendationService.parse(chatty, testFoods()), hasLength(1));
  });

  test('caps groups at three and fills default titles', () {
    final group = {
      'items': [item('egg'), item('tofu')],
    };
    final content = payload([group, group, group, group]);

    final recs = AiRecommendationService.parse(content, testFoods())!;

    expect(recs, hasLength(3));
    expect(recs.map((rec) => rec.title).toList(), ['主推荐', '替换 2', '替换 3']);
    for (final rec in recs) {
      expect(rec.fromAi, isTrue);
      expect(rec.tag, 'AI');
    }
  });

  test('truncates overlong reason to 30 runes', () {
    const longReason = '优先补充蛋白质并贴近今天的剩余热量，让晚餐更均衡也更满足，继续保持记录';
    final content = payload([
      {
        'reason': longReason,
        'items': [item('egg'), item('tofu')],
      },
    ]);

    final rec = AiRecommendationService.parse(content, testFoods())!.single;

    expect(rec.reason.runes.length, 30);
    expect(longReason.startsWith(rec.reason), isTrue);
  });
}
