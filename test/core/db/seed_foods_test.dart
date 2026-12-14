import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bundled food seed', () {
    late List<Map<String, dynamic>> foods;

    setUpAll(() {
      final raw = File('assets/seed_foods.json').readAsStringSync();
      foods = (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>();
    });

    test('has a broad, duplicate-free library', () {
      expect(foods.length, greaterThanOrEqualTo(500));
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
        expect(food['source'], isIn(<String>['curated', 'cnf']), reason: name);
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
  });
}
