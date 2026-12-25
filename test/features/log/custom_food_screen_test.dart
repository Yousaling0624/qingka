import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/food_units.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/log/custom_food_screen.dart';

const _config = AiConfig(
  baseUrl: 'https://example.com/v1',
  model: 'test-model',
  apiKey: 'sk-test',
  enabled: true,
);

class _FakeAiService extends AiService {
  _FakeAiService(this.profile);

  final FoodEstimate profile;

  @override
  Future<FoodEstimate> estimateDishProfile({
    required String name,
    required AiConfig config,
  }) async => profile;
}

Future<void> _insertFood(
  AppDatabase db, {
  required String id,
  required String name,
  String category = '菜品',
  double calories = 180,
  double protein = 10,
  double fat = 8,
  double carbs = 12,
  double sodium = 300,
  double portionGrams = 200,
  String portionLabel = '1 盘',
  String unitsJson = '[{"label":"盘","grams":200}]',
  String source = 'custom',
  bool isCustom = true,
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
      source: Value(source),
      isCustom: Value(isCustom),
    ),
  );
}

// Form field order: 0 name, 1 calories, 2 protein, 3 fat, 4 carbs,
// 5 sodium, 6 portion grams, 7 portion label, then unit drafts.
Finder _field(int index) => find.byType(TextField).at(index);

String _text(WidgetTester tester, int index) =>
    tester.widget<TextField>(_field(index)).controller!.text;

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  Widget app(
    Food? existing, {
    AiService? ai,
    ThemeData? theme,
    String? barcode,
    Food? prefill,
    bool autoEstimate = false,
    bool autoLabel = false,
    bool autoPhoto = false,
  }) {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => context.push('/form'),
                child: const Text('打开表单'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/form',
          builder: (context, state) => CustomFoodScreen(
            existing: existing,
            barcode: barcode,
            prefill: prefill,
            autoEstimate: autoEstimate,
            autoLabel: autoLabel,
            autoPhoto: autoPhoto,
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        if (ai != null) aiServiceProvider.overrideWithValue(ai),
        if (ai != null) aiConfigProvider.overrideWith((ref) async => _config),
      ],
      child: MaterialApp.router(
        theme: theme ?? AppTheme.light(),
        routerConfig: router,
      ),
    );
  }

  Future<void> openForm(
    WidgetTester tester,
    Food? existing, {
    AiService? ai,
    Size size = const Size(390, 2600),
    double textScale = 1,
    ThemeData? theme,
    String? barcode,
    Food? prefill,
    bool autoEstimate = false,
    bool autoLabel = false,
    bool autoPhoto = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      app(
        existing,
        ai: ai,
        theme: theme,
        barcode: barcode,
        prefill: prefill,
        autoEstimate: autoEstimate,
        autoLabel: autoLabel,
        autoPhoto: autoPhoto,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开表单'));
    await tester.pumpAndSettle();
  }

  testWidgets('editing prefills fields and preserves ownership on save', (
    tester,
  ) async {
    await _insertFood(
      db,
      id: 'custom-1',
      name: '番茄炒蛋',
      source: 'custom',
      calories: 180,
      protein: 9.5,
      fat: 11.2,
      carbs: 7.8,
      sodium: 410,
      portionGrams: 220,
      portionLabel: '1 盘',
      unitsJson: '[{"label":"盘","grams":220},{"label":"勺","grams":30}]',
    );
    final existing = await db.getFoodById('custom-1');
    expect(existing, isNotNull);

    await openForm(tester, existing);

    expect(find.text('编辑食物'), findsOneWidget);
    expect(_text(tester, 0), '番茄炒蛋');
    expect(_text(tester, 1), '180');
    expect(_text(tester, 2), '9.5');
    expect(_text(tester, 5), '410');
    expect(find.text('盘'), findsWidgets);
    expect(find.text('勺'), findsWidgets);

    await tester.enterText(_field(0), '番茄炒蛋（少油）');
    await tester.enterText(_field(1), '150');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('打开表单'), findsOneWidget);
    expect(find.text('已更新自定义食物：番茄炒蛋（少油）'), findsOneWidget);
    final updated = await db.getFoodById('custom-1');
    expect(updated, isNotNull);
    expect(updated!.name, '番茄炒蛋（少油）');
    expect(updated.caloriesPer100g, 150);
    expect(updated.proteinPer100g, 9.5);
    expect(updated.defaultPortionGrams, 220);
    expect(updated.portionLabel, '1 盘');
    expect(updated.unitsJson, contains('盘'));
    expect(updated.source, 'custom');
    expect(updated.isCustom, isTrue);
    expect(updated.createdAt, existing!.createdAt);
  });

  testWidgets('duplicate name is rejected when creating or renaming', (
    tester,
  ) async {
    await _insertFood(db, id: 'custom-1', name: '番茄炒蛋');
    await _insertFood(db, id: 'custom-2', name: '清炒时蔬');
    final existing = await db.getFoodById('custom-2');

    await openForm(tester, existing);

    await tester.enterText(_field(0), '番茄炒蛋');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('已有同名食物「番茄炒蛋」，换个名字或直接编辑已有食物'), findsOneWidget);
    expect(find.text('编辑食物'), findsOneWidget);
    // The rejected rename leaves the stored row untouched.
    expect((await db.getFoodById('custom-2'))!.name, '清炒时蔬');

    // Let the duplicate error snackbar dismiss before tapping the bottom bar.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    // The original row can still be saved under its own name.
    await tester.enterText(_field(0), '清炒时蔬');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('打开表单'), findsOneWidget);
  });

  testWidgets('creating a new custom food stores a manageable row', (
    tester,
  ) async {
    await openForm(tester, null);

    expect(find.text('自定义食物'), findsOneWidget);
    await tester.enterText(_field(0), '妈妈的红烧肉');
    await tester.enterText(_field(1), '320');
    await tester.enterText(_field(2), '14');
    await tester.enterText(_field(5), '520');
    await tester.enterText(_field(6), '180');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('打开表单'), findsOneWidget);
    expect(find.text('已创建自定义食物：妈妈的红烧肉'), findsOneWidget);
    final created = await db.findFoodByName('妈妈的红烧肉');
    expect(created, isNotNull);
    expect(created!.source, 'custom');
    expect(created.isCustom, isTrue);
    expect(created.caloriesPer100g, 320);
    expect(created.proteinPer100g, 14);
    expect(created.defaultPortionGrams, 180);
  });

  testWidgets('AI one-tap fill sets nutrition, portion and units', (
    tester,
  ) async {
    await openForm(
      tester,
      null,
      ai: _FakeAiService(
        const FoodEstimate(
          name: '小笼汤包',
          grams: 25,
          calories: 55,
          proteinG: 3,
          fatG: 2.5,
          carbsG: 5,
          sodiumMg: 120,
          category: '主食',
          portionLabel: '1个',
          units: [
            FoodUnit(label: '个', grams: 25),
            FoodUnit(label: '笼', grams: 200),
          ],
        ),
      ),
    );

    expect(find.text('拍照添加'), findsOneWidget);
    await tester.enterText(_field(0), '小笼汤包');
    await tester.tap(find.text('AI 一键填写'));
    await tester.pumpAndSettle();

    expect(_text(tester, 1), '220');
    expect(_text(tester, 2), '12');
    expect(_text(tester, 3), '10');
    expect(_text(tester, 4), '20');
    expect(_text(tester, 5), '480');
    expect(_text(tester, 6), '25');
    expect(_text(tester, 7), '1个');
    expect(_text(tester, 8), '个');
    expect(_text(tester, 9), '25');
    expect(_text(tester, 10), '笼');
    expect(_text(tester, 11), '200');
    expect(find.textContaining('已按 AI 估算填入'), findsOneWidget);
  });

  testWidgets('barcode binding allows duplicate names and re-scans locally', (
    tester,
  ) async {
    await _insertFood(db, id: 'custom-existing', name: '冰红茶');
    await openForm(tester, null, barcode: '6921168593910');

    await tester.enterText(_field(0), '冰红茶');
    await tester.enterText(_field(1), '40');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('打开表单'), findsOneWidget);
    final bound = await db.getFoodById('barcode-6921168593910');
    expect(bound, isNotNull);
    expect(bound!.name, '冰红茶');
    expect(bound.caloriesPer100g, 40);
  });

  testWidgets('new barcode-bound food may save with zero calories', (
    tester,
  ) async {
    final now = DateTime(2026, 12, 25);
    final water = Food(
      id: 'barcode-6978193750023',
      name: '天际峰 天然水',
      pinyin: '',
      category: '饮品',
      caloriesPer100g: 0,
      proteinPer100g: 0,
      fatPer100g: 0,
      carbsPer100g: 0,
      sodiumPer100g: 0,
      defaultPortionGrams: 550,
      portionLabel: '1瓶',
      unitsJson: '[{"label":"瓶","grams":550}]',
      source: 'barcode',
      isCustom: false,
      createdAt: now,
      updatedAt: now,
    );
    await openForm(tester, null, prefill: water, barcode: '6978193750023');
    expect(_text(tester, 0), '天际峰 天然水');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('打开表单'), findsOneWidget);
    final bound = await db.getFoodById('barcode-6978193750023');
    expect(bound, isNotNull);
    expect(bound!.name, '天际峰 天然水');
    expect(bound.caloriesPer100g, 0);
    expect(bound.defaultPortionGrams, 550);
    expect(bound.portionLabel, '1瓶');
  });

  testWidgets('editing a saved zero-calorie barcode food is allowed', (
    tester,
  ) async {
    await _insertFood(
      db,
      id: 'barcode-6978193750023',
      name: '天际峰 天然水',
      category: '饮品',
      calories: 0,
      protein: 0,
      fat: 0,
      carbs: 0,
      sodium: 0,
      portionGrams: 550,
      portionLabel: '1瓶',
      unitsJson: '[{"label":"瓶","grams":550}]',
      source: 'barcode',
      isCustom: false,
    );
    final existing = await db.getFoodById('barcode-6978193750023');

    await openForm(tester, existing);
    await tester.enterText(_field(5), '10');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('打开表单'), findsOneWidget);
    final updated = await db.getFoodById('barcode-6978193750023');
    expect(updated!.caloriesPer100g, 0);
    expect(updated.sodiumPer100g, 10);
  });

  testWidgets('manual custom food still rejects zero calories', (tester) async {
    await openForm(tester, null);

    await tester.enterText(_field(0), '白开水');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('每 100g 热量不能为 0'), findsOneWidget);
    expect(await db.findFoodByName('白开水'), isNull);
  });

  testWidgets(
    'autoEstimate fills nutrition for barcode item without nutrition',
    (tester) async {
      final now = DateTime(2026, 12, 25);
      final prefill = Food(
        id: 'barcode-6901668930109',
        name: '奥利奥夹心饼干',
        pinyin: '',
        category: '零食',
        caloriesPer100g: 0,
        proteinPer100g: 0,
        fatPer100g: 0,
        carbsPer100g: 0,
        sodiumPer100g: 0,
        defaultPortionGrams: 97,
        portionLabel: '1盒',
        unitsJson: '[{"label":"盒","grams":97}]',
        source: 'barcode',
        isCustom: false,
        createdAt: now,
        updatedAt: now,
      );
      await openForm(
        tester,
        null,
        prefill: prefill,
        barcode: '6901668930109',
        autoEstimate: true,
        ai: _FakeAiService(
          const FoodEstimate(
            name: '奥利奥夹心饼干',
            grams: 19,
            calories: 90,
            proteinG: 1,
            fatG: 4,
            carbsG: 12,
            sodiumMg: 60,
            category: '零食',
            portionLabel: '1块',
          ),
        ),
      );

      expect(double.parse(_text(tester, 1)), closeTo(473.7, 1));
      expect(_text(tester, 0), '奥利奥夹心饼干');
    },
  );

  testWidgets('autoLabel opens the label photo sheet for a new barcode', (
    tester,
  ) async {
    await openForm(tester, null, barcode: '6978193750023', autoLabel: true);

    expect(find.textContaining('拍下包装上的「营养成分表」'), findsOneWidget);
    expect(find.text('从相册选择'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('autoPhoto opens the photo add sheet for a new barcode', (
    tester,
  ) async {
    await openForm(tester, null, barcode: '6978193750023', autoPhoto: true);

    expect(find.text('拍照添加食物'), findsOneWidget);
    expect(find.text('从相册选择'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI one-tap fill reuses the local library serving', (
    tester,
  ) async {
    await _insertFood(
      db,
      id: 'bun',
      name: '小笼汤包',
      category: '主食',
      calories: 220,
      protein: 12,
      fat: 10,
      carbs: 20,
      sodium: 480,
      portionGrams: 25,
      portionLabel: '1个',
      unitsJson: '[{"label":"个","grams":25}]',
    );
    await openForm(
      tester,
      null,
      ai: _FakeAiService(
        const FoodEstimate(
          name: '不应调用',
          grams: 100,
          calories: 100,
          proteinG: 1,
          fatG: 1,
          carbsG: 1,
          sodiumMg: 1,
        ),
      ),
    );

    await tester.enterText(_field(0), '小笼汤包');
    await tester.tap(find.text('AI 一键填写'));
    await tester.pumpAndSettle();

    expect(_text(tester, 6), '25');
    expect(_text(tester, 7), '1个');
    expect(_text(tester, 8), '个');
    expect(_text(tester, 9), '25');
    expect(find.textContaining('已从本地食物库填入'), findsOneWidget);
  });

  testWidgets('AI and photo buttons fit a small screen at 1.5x in dark theme', (
    tester,
  ) async {
    await openForm(
      tester,
      null,
      size: const Size(360, 640),
      textScale: 1.5,
      theme: AppTheme.dark(),
    );

    expect(find.text('AI 一键填写'), findsOneWidget);
    expect(find.text('拍照添加'), findsOneWidget);
    expect(find.text('拍包装营养表'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
