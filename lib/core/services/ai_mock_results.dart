import '../data/food_categories.dart';
import '../models/models.dart';

/// Deterministic demo outputs used when no AI model is configured.
abstract final class AiMockResults {
  static const describe = AiDescribeResult(
    mock: true,
    reply: '演示解析：已理解成 2 项食物，可以改份量或继续补充。',
    note: '演示结果：配置 API Key 后会解析你的真实描述。',
    items: [
      AiFoodItem(
        name: '米饭',
        grams: 300,
        quantity: 2,
        unit: '碗',
        calories: 348,
        proteinG: 7.8,
        fatG: 0.9,
        carbsG: 77.7,
        sodiumMg: 6,
        confidence: 0.9,
        assumptions: ['按一碗 150g 估算'],
        category: FoodCategories.staple,
      ),
      AiFoodItem(
        name: '番茄炒蛋',
        grams: 200,
        calories: 270,
        proteinG: 12.4,
        fatG: 19.6,
        carbsG: 11.2,
        sodiumMg: 680,
        confidence: 0.7,
        assumptions: ['按家常做法估算'],
        category: FoodCategories.dish,
      ),
    ],
  );

  static const image = AiFoodResult(
    items: [
      AiFoodItem(
        name: '宫保鸡丁',
        grams: 220,
        calories: 440,
        proteinG: 33,
        fatG: 26.4,
        carbsG: 17.6,
        sodiumMg: 1540,
        confidence: 0.72,
        gramsMin: 160,
        gramsMax: 300,
        caloriesMin: 320,
        caloriesMax: 540,
        assumptions: ['按餐馆做法估算', '未包含米饭'],
        category: FoodCategories.dish,
      ),
      AiFoodItem(
        name: '米饭',
        grams: 150,
        calories: 174,
        proteinG: 3.9,
        fatG: 0.45,
        carbsG: 38.85,
        sodiumMg: 3,
        confidence: 0.9,
        gramsMin: 120,
        gramsMax: 200,
        caloriesMin: 140,
        caloriesMax: 230,
        assumptions: ['按一碗估算'],
        category: FoodCategories.staple,
      ),
    ],
    note: '演示识别：接入模型后会替换为真实结果。',
    imageQuality: 'good',
    mock: true,
  );
}
