import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/describe_log_screen.dart';

final _day = DateTime(2026, 1, 15);

const _config = AiConfig(
  baseUrl: 'https://example.com/v1',
  model: 'test-model',
  apiKey: 'sk-test',
  enabled: true,
);

class _FakeAiService extends AiService {
  _FakeAiService(this.handler);

  final Future<AiDescribeResult> Function(
    String message,
    List<AiFoodItem> draft,
  )
  handler;
  final List<String> messages = [];
  final List<List<AiFoodItem>> drafts = [];

  @override
  Future<AiDescribeResult> describeMeal({
    required String message,
    required List<AiFoodItem> draft,
    required AiConfig config,
  }) {
    messages.add(message);
    drafts.add(List.of(draft));
    return handler(message, draft);
  }
}

AiFoodItem _riceFromAi({
  double grams = 300,
  double quantity = 2,
  String? unit = '碗',
  double calories = 999,
}) {
  return AiFoodItem(
    name: '米饭',
    grams: grams,
    quantity: quantity,
    unit: unit,
    calories: calories,
    proteinG: 99,
    fatG: 99,
    carbsG: 99,
    sodiumMg: 99,
    confidence: 0.8,
    assumptions: const ['模型估算'],
    category: '主食',
  );
}

const _tomatoEgg = AiFoodItem(
  name: '番茄炒蛋',
  grams: 200,
  calories: 270,
  proteinG: 12.4,
  fatG: 19.6,
  carbsG: 11.2,
  sodiumMg: 680,
  confidence: 0.7,
  assumptions: ['按家常做法估算'],
  category: '菜品',
);

Future<AppDatabase> _seedDb() async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  await db.addCustomFood(
    FoodsCompanion.insert(
      id: 'rice',
      name: '米饭',
      category: '主食',
      caloriesPer100g: 116,
      proteinPer100g: 2.6,
      fatPer100g: 0.3,
      carbsPer100g: 25.9,
      sodiumPer100g: 2,
      defaultPortionGrams: const Value(150),
      portionLabel: const Value('1碗'),
      unitsJson: const Value('[{"label":"碗","grams":150}]'),
    ),
  );
  return db;
}

Future<void> _pumpDescribe(
  WidgetTester tester, {
  required AppDatabase db,
  required _FakeAiService ai,
  Size size = const Size(390, 1800),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        aiServiceProvider.overrideWithValue(ai),
        aiConfigProvider.overrideWith((ref) async => _config),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        theme: theme ?? AppTheme.light(),
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  navigatorKey.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => DescribeLogScreen(mealType: 'breakfast', day: _day),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
  await tester.pumpAndSettle();
}

TextField _field(WidgetTester tester, String label) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((field) => field.decoration?.labelText == label);
}

void main() {
  testWidgets('parses a description, applies local nutrition and saves', (
    tester,
  ) async {
    final db = await _seedDb();
    addTearDown(db.close);
    final ai = _FakeAiService(
      (message, draft) async => AiDescribeResult(
        items: [_riceFromAi(), _tomatoEgg],
        reply: '已记下 2 碗米饭和 1 份番茄炒蛋。',
        mealType: 'lunch',
      ),
    );
    await _pumpDescribe(tester, db: db, ai: ai);

    expect(find.text('一句话记录'), findsOneWidget);
    expect(find.text('像聊天一样记录'), findsOneWidget);
    const example = '中午吃了两碗米饭、番茄炒蛋和半杯可乐';
    expect(find.text(example), findsOneWidget);

    // Tapping an example fills the composer; sending parses it.
    await tester.tap(find.text(example));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      example,
    );
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(ai.messages, [example]);
    expect(ai.drafts.single, isEmpty);
    expect(find.text('已记下 2 碗米饭和 1 份番茄炒蛋。'), findsOneWidget);
    expect(find.text('待记录 2 项 · 618 kcal'), findsOneWidget);
    expect(find.text('本次待记录'), findsOneWidget);
    expect(find.text('本次合计'), findsOneWidget);
    expect(find.text('2碗 · 300 g'), findsOneWidget);
    expect(find.text('348 kcal'), findsOneWidget);
    expect(find.text('270 kcal'), findsOneWidget);
    expect(find.text('食物库'), findsOneWidget);
    expect(find.text('AI 估算'), findsOneWidget);
    expect(find.text('假设：按家常做法估算'), findsOneWidget);
    expect(find.text('618 kcal'), findsOneWidget);

    // An explicit meal slot in the sentence switches the selection; the user
    // can still override it before saving.
    expect(find.text('保存到午餐 · 618 kcal'), findsOneWidget);
    await tester.tap(find.text('晚餐'));
    await tester.pumpAndSettle();
    expect(find.text('保存到晚餐 · 618 kcal'), findsOneWidget);

    await tester.tap(find.text('保存到晚餐 · 618 kcal'));
    await tester.pumpAndSettle();

    expect(find.byType(DescribeLogScreen), findsNothing);
    expect(find.text('已记入晚餐 · 2 项 · 618 kcal'), findsOneWidget);

    final entries = await db.getEntriesBetween(
      DateTime(2026, 1, 15),
      DateTime(2026, 1, 16),
    );
    expect(entries, hasLength(2));

    final rice = entries.firstWhere((e) => e.name == '米饭');
    expect(rice.mealType, 'dinner');
    expect(rice.eatenAt, DateTime(2026, 1, 15, 18));
    expect(rice.grams, 300);
    expect(rice.unitLabel, '碗');
    expect(rice.unitGrams, 150);
    expect(rice.unitAmount, 2);
    expect(rice.calories, closeTo(348, 0.001));
    expect(rice.proteinG, closeTo(7.8, 0.001));
    expect(rice.sodiumMg, closeTo(6, 0.001));
    expect(rice.foodId, 'rice');
    expect(rice.aiConfidence, closeTo(0.8, 0.001));

    final egg = entries.firstWhere((e) => e.name == '番茄炒蛋');
    expect(egg.foodId, isNotNull);
    expect(egg.foodId, isNot('rice'));
    expect(egg.grams, 200);
    expect(egg.calories, 270);
    expect(egg.unitLabel, '');
    expect(egg.unitGrams, isNull);
    expect(egg.unitAmount, isNull);
    expect(egg.aiConfidence, closeTo(0.7, 0.001));

    final savedFood = await db.getFoodById(egg.foodId!);
    expect(savedFood?.source, 'ai');
    expect(savedFood?.caloriesPer100g, closeTo(135, 0.001));
  });

  testWidgets('follow-up messages revise the full draft list', (tester) async {
    final db = await _seedDb();
    addTearDown(db.close);
    final ai = _FakeAiService((message, draft) async {
      switch (message) {
        case '中午两碗米饭':
          return AiDescribeResult(
            items: [_riceFromAi()],
            reply: '已记下 2 碗米饭。',
            mealType: 'lunch',
          );
        case '米饭改成半碗':
          return AiDescribeResult(
            items: [_riceFromAi(grams: 150, quantity: 1, calories: 888)],
            reply: '已把米饭改成 1 碗。',
          );
        default:
          return const AiDescribeResult(
            // The follow-up omits quantity/unit for the untouched rice; the
            // service carries the draft wording over.
            items: [
              AiFoodItem(
                name: '米饭',
                grams: 150,
                calories: 888,
                proteinG: 3,
                fatG: 1,
                carbsG: 30,
                sodiumMg: 3,
                confidence: 0.8,
              ),
              AiFoodItem(
                name: '苹果',
                grams: 180,
                calories: 95,
                proteinG: 0.5,
                fatG: 0.3,
                carbsG: 24,
                sodiumMg: 2,
                confidence: 0.7,
                assumptions: ['按一个中等苹果估算'],
                category: '水果',
              ),
            ],
            reply: '又加了一个苹果。',
          );
      }
    });
    await _pumpDescribe(tester, db: db, ai: ai);

    await _send(tester, '中午两碗米饭');
    expect(find.text('2碗 · 300 g'), findsOneWidget);
    // One item: its card and the totals card both show 348 kcal.
    expect(find.text('348 kcal'), findsNWidgets(2));

    await _send(tester, '米饭改成半碗');
    expect(find.text('已记下 2 碗米饭。'), findsOneWidget);
    expect(find.text('已把米饭改成 1 碗。'), findsOneWidget);
    expect(find.text('2碗 · 300 g'), findsNothing);
    expect(find.text('1碗 · 150 g'), findsOneWidget);
    // One item: its card and the totals card both show 174 kcal.
    expect(find.text('174 kcal'), findsNWidgets(2));

    await _send(tester, '再加一个苹果');
    expect(find.text('又加了一个苹果。'), findsOneWidget);
    expect(find.text('苹果'), findsOneWidget);
    expect(find.text('AI 估算'), findsOneWidget);
    expect(find.text('待记录 2 项 · 269 kcal'), findsOneWidget);
    expect(find.text('1碗 · 150 g'), findsOneWidget);
    expect(find.text('174 kcal'), findsOneWidget);
    expect(find.text('95 kcal'), findsOneWidget);

    expect(ai.messages, ['中午两碗米饭', '米饭改成半碗', '再加一个苹果']);
    expect(ai.drafts, hasLength(3));
    expect(ai.drafts[0], isEmpty);
    expect(ai.drafts[1].single.name, '米饭');
    expect(ai.drafts[1].single.grams, 300);
    expect(ai.drafts[1].single.quantity, 2);
    expect(ai.drafts[1].single.unit, '碗');
    expect(ai.drafts[2].single.name, '米饭');
    expect(ai.drafts[2].single.grams, 150);
    expect(ai.drafts[2].single.quantity, 1);
  });

  testWidgets('portion dialog and edit sheet rescale nutrition and units', (
    tester,
  ) async {
    final db = await _seedDb();
    addTearDown(db.close);
    final ai = _FakeAiService(
      (message, draft) async =>
          AiDescribeResult(items: [_riceFromAi()], reply: '已记下 2 碗米饭。'),
    );
    await _pumpDescribe(tester, db: db, ai: ai);
    await _send(tester, '两碗米饭');

    // Quick portion change: 300g → 150g scales both grams and unit amount.
    await tester.tap(find.text('2碗 · 300 g'));
    await tester.pumpAndSettle();
    expect(find.text('修改 米饭 的份量'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '150',
    );
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('1碗 · 150 g'), findsOneWidget);
    expect(find.text('174 kcal'), findsNWidgets(2));

    // Full edit sheet: name opens it, grams recalculate, library tag stays.
    await tester.tap(find.text('米饭'));
    await tester.pumpAndSettle();
    expect(find.text('修改食物'), findsOneWidget);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.labelText == '份量',
      ),
      '450',
    );
    await tester.pump();
    expect(_field(tester, '热量').controller!.text, '522');
    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();

    expect(find.text('3碗 · 450 g'), findsOneWidget);
    expect(find.text('522 kcal'), findsNWidgets(2));
    expect(find.text('食物库'), findsOneWidget);
  });

  testWidgets('error bubble keeps the draft and retry resends the turn', (
    tester,
  ) async {
    final db = await _seedDb();
    addTearDown(db.close);
    var attempts = 0;
    final ai = _FakeAiService((message, draft) async {
      attempts++;
      if (attempts == 1) {
        throw AiException('网络开小差了，请稍后再试');
      }
      return AiDescribeResult(items: [_riceFromAi()], reply: '已记下 2 碗米饭。');
    });
    await _pumpDescribe(tester, db: db, ai: ai);

    await _send(tester, '两碗米饭');
    expect(find.text('网络开小差了，请稍后再试'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('先手动添加'), findsOneWidget);
    expect(find.text('本次待记录'), findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('网络开小差了，请稍后再试'), findsNothing);
    expect(find.text('已记下 2 碗米饭。'), findsOneWidget);
    expect(find.text('2碗 · 300 g'), findsOneWidget);
    expect(ai.messages, ['两碗米饭', '两碗米饭']);
    expect(ai.drafts.every((draft) => draft.isEmpty), isTrue);
  });

  testWidgets('empty input cannot send; demo result shows the mock notice', (
    tester,
  ) async {
    final db = await _seedDb();
    addTearDown(db.close);
    final ai = _FakeAiService(
      (message, draft) async => AiDescribeResult(
        mock: true,
        items: [_riceFromAi()],
        reply: '演示解析：已理解成 1 项食物。',
        note: '演示结果：配置 API Key 后会解析你的真实描述。',
      ),
    );
    await _pumpDescribe(tester, db: db, ai: ai);

    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    expect(ai.messages, isEmpty);

    await _send(tester, '两碗米饭');
    expect(find.text('这是演示解析。配置 API Key 后可解析你的真实描述。'), findsOneWidget);
    expect(find.text('去配置'), findsOneWidget);
    expect(find.text('演示结果：配置 API Key 后会解析你的真实描述。'), findsOneWidget);
    expect(find.text('2碗 · 300 g'), findsOneWidget);

    await tester.tap(find.byTooltip('移除'));
    await tester.pumpAndSettle();
    expect(find.text('本次待记录'), findsNothing);
    expect(find.text('保存到早餐 · 348 kcal'), findsNothing);

    await tester.tap(find.text('重来'));
    await tester.pumpAndSettle();
    expect(find.text('像聊天一样记录'), findsOneWidget);
    expect(find.text('这是演示解析。配置 API Key 后可解析你的真实描述。'), findsNothing);
  });

  testWidgets('local model result shows the offline notice', (tester) async {
    final db = await _seedDb();
    addTearDown(db.close);
    final ai = _FakeAiService(
      (message, draft) async => AiDescribeResult(
        items: [_riceFromAi(calories: 348)],
        reply: '已记下 1 碗米饭。',
        local: true,
      ),
    );
    await _pumpDescribe(tester, db: db, ai: ai);

    await _send(tester, '一碗米饭');

    expect(find.text('正在使用本地模型离线识别，图片和文字不会上传。'), findsOneWidget);
    expect(find.text('模型'), findsOneWidget);
    expect(find.text('已记下 1 碗米饭。'), findsOneWidget);
  });

  testWidgets('result layout fits a small screen at 1.5x text in dark theme', (
    tester,
  ) async {
    final db = await _seedDb();
    addTearDown(db.close);
    final ai = _FakeAiService(
      (message, draft) async => AiDescribeResult(
        items: [_riceFromAi(), _tomatoEgg],
        reply: '已记下 2 碗米饭和 1 份番茄炒蛋。',
      ),
    );
    await _pumpDescribe(
      tester,
      db: db,
      ai: ai,
      size: const Size(360, 640),
      textScale: 1.5,
      theme: AppTheme.dark(),
    );

    await _send(tester, '中午吃了两碗米饭和番茄炒蛋');
    expect(tester.takeException(), isNull);
    expect(find.text('本次待记录'), findsOneWidget);
    expect(find.text('已记下 2 碗米饭和 1 份番茄炒蛋。'), findsOneWidget);
  });
}
