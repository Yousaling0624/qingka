import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('bundled food seed', () {
    late List<Map<String, dynamic>> foods;

    setUpAll(() {
      final raw = File('assets/seed_foods.json').readAsStringSync();
      foods = (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>();
    });

    test(
      'is bundled in the Flutter asset manifest for runtime loading',
      () async {
        final raw = await rootBundle.loadString('assets/seed_foods.json');
        expect((jsonDecode(raw) as List<dynamic>).length, foods.length);

        final font = await rootBundle.load('assets/fonts/Manrope-400.ttf');
        expect(font.lengthInBytes, greaterThan(0));
        final license = await rootBundle.loadString('assets/fonts/OFL.txt');
        expect(license, isNotEmpty);
      },
    );

    test('has a broad, duplicate-free library', () {
      expect(foods.length, greaterThanOrEqualTo(6000));
      final names = foods.map((food) => food['name'] as String).toList();
      expect(names.toSet().length, names.length);
      expect(
        foods.map((food) => food['category']).toSet(),
        containsAll(<String>[
          '主食',
          '肉蛋',
          '水产',
          '蔬菜',
          '水果',
          '豆奶',
          '菜品',
          '套餐',
          '汤粥',
          '零食',
          '饮品',
          '调味',
        ]),
      );
      for (final name in [
        '米饭',
        '馒头',
        '鸡蛋',
        '苹果',
        '牛奶',
        '西兰花',
        '三文鱼',
        '热干面',
        '皮蛋瘦肉粥',
        '照烧鸡腿饭',
        '黑巧克力',
      ]) {
        expect(names, contains(name));
      }
    });

    test('includes chain and estimated rows from major brands', () {
      final byName = {for (final food in foods) food['name']: food};
      final sourceCounts = <String, int>{};
      for (final food in foods) {
        final source = food['source'] as String;
        sourceCounts[source] = (sourceCounts[source] ?? 0) + 1;
      }
      expect(sourceCounts['curated'], greaterThanOrEqualTo(300));
      expect(sourceCounts['cnf'], greaterThanOrEqualTo(150));
      expect(sourceCounts['chain'], greaterThanOrEqualTo(500));
      expect(sourceCounts['estimate'], greaterThanOrEqualTo(4000));

      for (final name in [
        '麦当劳巨无霸',
        '肯德基香辣鸡腿堡',
        '瑞幸生椰拿铁',
        '星巴克拿铁',
        '蜜雪冰城冰鲜柠檬水',
        '711三文鱼饭团',
        '海底捞招牌虾滑',
        '太二酸菜鱼老坛子酸菜鱼',
        '山姆烤鸡',
        '杨铭宇黄焖鸡米饭黄焖鸡米饭（小份）',
        '康师傅红烧牛肉面',
        '伊利纯牛奶',
        '三只松鼠每日坚果',
        '杨国福麻辣烫杯装番茄麻辣烫（番茄味 125g）',
      ]) {
        expect(byName, contains(name));
      }

      // Official / published-table values are labelled as chain data, while
      // recipe-based brand estimates stay clearly marked as estimates.
      expect(byName['麦当劳巨无霸']!['source'], 'chain');
      expect(byName['肯德基香辣鸡腿堡']!['source'], 'chain');
      expect(byName['伊利纯牛奶']!['source'], 'chain');
      expect(byName['蜜雪冰城冰鲜柠檬水']!['source'], 'estimate');
    });

    test('every row has valid nutrition, portion and units', () {
      for (final food in foods) {
        final name = food['name'] as String;
        expect(name.trim(), isNotEmpty, reason: name);
        expect(food['pinyin'], isA<String>(), reason: name);
        expect(
          (food['pinyin'] as String),
          matches(RegExp(r'^[a-z0-9]+$')),
          reason: name,
        );

        for (final key in ['calories', 'protein', 'fat', 'carbs', 'sodium']) {
          final value = (food[key] as num).toDouble();
          expect(value.isFinite, isTrue, reason: '$name $key');
          expect(value, greaterThanOrEqualTo(0), reason: '$name $key');
        }
        expect(food['calories'] as num, greaterThanOrEqualTo(0), reason: name);

        final portion = (food['portionGrams'] as num).toDouble();
        expect(portion.isFinite, isTrue, reason: name);
        expect(
          portion,
          allOf(greaterThanOrEqualTo(0.1), lessThanOrEqualTo(3000)),
          reason: name,
        );

        final units = food['units'] as List<dynamic>;
        final labels = <String>{};
        for (final rawUnit in units) {
          final unit = rawUnit as Map<String, dynamic>;
          final label = unit['label'] as String;
          final grams = (unit['grams'] as num).toDouble();
          expect(label.trim(), isNotEmpty, reason: name);
          expect(labels.add(label), isTrue, reason: '$name duplicate $label');
          expect(grams.isFinite, isTrue, reason: '$name $label');
          expect(grams, greaterThan(0), reason: '$name $label');
          expect(grams, lessThanOrEqualTo(5000), reason: '$name $label');
        }
        expect(food['portionLabel'], isA<String>(), reason: name);
        expect(
          food['source'],
          isIn(<String>['curated', 'cnf', 'chain', 'estimate']),
          reason: name,
        );
      }
    });

    test('energy values stay plausible per 100 g', () {
      for (final food in foods) {
        final name = food['name'] as String;
        final calories = (food['calories'] as num).toDouble();
        expect(calories, lessThanOrEqualTo(900), reason: name);
        for (final key in ['protein', 'fat', 'carbs']) {
          expect(
            (food[key] as num).toDouble(),
            lessThanOrEqualTo(100),
            reason: '$name $key',
          );
        }
        expect(
          (food['sodium'] as num).toDouble(),
          lessThanOrEqualTo(40000),
          reason: name,
        );
      }
    });

    test('chain and estimated rows keep energy consistent with macros', () {
      for (final food in foods) {
        final source = food['source'] as String;
        if (source != 'chain' && source != 'estimate') continue;
        final name = food['name'] as String;
        final calories = (food['calories'] as num).toDouble();
        final atwater =
            4 * (food['protein'] as num) +
            4 * (food['carbs'] as num) +
            9 * (food['fat'] as num);
        // Zero-calorie drinks (unsweetened tea, soda water) are exempt.
        if (calories <= 10 && atwater <= 15) continue;
        final tolerance = math.max(30.0, 0.25 * math.max(calories, atwater));
        expect(
          (atwater - calories).abs(),
          lessThanOrEqualTo(tolerance),
          reason: '$name: $calories kcal vs 4P+4C+9F=$atwater',
        );
      }
    });
  });
}
