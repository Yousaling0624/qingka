import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/utils/food_source.dart';

void main() {
  group('foodSourceInfo', () {
    test('labels every stored source and keeps estimates distinct', () {
      expect(foodSourceInfo('cnf').label, '中国食物成分表');
      expect(foodSourceInfo('cnf').shortLabel, '成分表');
      expect(foodSourceInfo('cnf').estimated, isFalse);

      expect(foodSourceInfo('curated').label, '精选食物库');
      expect(foodSourceInfo('curated').estimated, isFalse);

      expect(foodSourceInfo('chain').label, '连锁餐饮');
      expect(foodSourceInfo('chain').shortLabel, '连锁');
      expect(foodSourceInfo('chain').estimated, isFalse);

      expect(foodSourceInfo('estimate').label, '份量估算');
      expect(foodSourceInfo('estimate').shortLabel, '估算');
      expect(foodSourceInfo('estimate').estimated, isTrue);

      expect(foodSourceInfo('ai').label, 'AI 估算');
      expect(foodSourceInfo('ai').estimated, isTrue);

      expect(foodSourceInfo('custom').label, '自定义');
      expect(foodSourceInfo('custom').estimated, isFalse);

      expect(foodSourceInfo('barcode').label, '条码营养库');
      expect(foodSourceInfo('barcode').shortLabel, '条码');
      expect(foodSourceInfo('barcode').estimated, isFalse);
    });

    test('unknown sources fall back to a generic library label', () {
      final info = foodSourceInfo('legacy');
      expect(info.label, '本地食物库');
      expect(info.shortLabel, '食物库');
      expect(info.estimated, isFalse);
    });
  });
}
