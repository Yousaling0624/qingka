import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/local_model.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/local_model_runtime.dart';
import 'package:qingka/core/services/local_model_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/bento.dart';
import 'package:qingka/core/widgets/common.dart';
import 'package:qingka/features/settings/local_model_screen.dart';

import '../../support/local_model_fakes.dart';

LocalLoraImport _loraImport({
  String name = 'qingka-food-lora.gguf',
  int sizeBytes = 2048,
}) {
  return LocalLoraImport(
    name: name,
    sizeBytes: sizeBytes,
    openRead: () => Stream<List<int>>.value(const [0x47, 0x47, 0x55, 0x46]),
  );
}

Future<void> _pumpScreen(
  WidgetTester tester,
  LocalModelService service, {
  Size size = const Size(360, 3000),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [localModelServiceProvider.overrideWithValue(service)],
      child: MaterialApp(
        key: UniqueKey(),
        theme: theme ?? AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const LocalModelScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapDisclosure(
  WidgetTester tester,
  String title,
  bool Function() isExpanded,
) async {
  final header = find.text(title);
  if (header.evaluate().isEmpty) {
    for (var i = 0; i < 30 && header.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
      await tester.pumpAndSettle();
    }
  }
  await tester.ensureVisible(header);
  await tester.pumpAndSettle();
  if (!isExpanded()) {
    await tester.tap(header);
    await tester.pumpAndSettle();
  }
}

Future<void> _expandMoreModels(WidgetTester tester) => _tapDisclosure(
  tester,
  '更多模型',
  () => find.text('按需选择：更小体积或中餐优化').evaluate().isNotEmpty,
);

Future<void> _expandAdvanced(WidgetTester tester) => _tapDisclosure(
  tester,
  '高级设置',
  () => find.text('加速方式').evaluate().isNotEmpty,
);

Future<void> _expandLora(WidgetTester tester) => _tapDisclosure(
  tester,
  '模型微调（可选）',
  () => find.text('轻卡中餐文本 LoRA').evaluate().isNotEmpty,
);

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('shows the recommended model first and hides expert sections', (
    tester,
  ) async {
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3600));

    expect(find.text('本地模型'), findsOneWidget);
    expect(find.text('离线也能识别'), findsOneWidget);
    expect(find.text('还没有可用的模型'), findsOneWidget);
    expect(find.text('选择模型'), findsOneWidget);
    expect(find.text('2B 主力档'), findsOneWidget);
    expect(find.text('推荐'), findsOneWidget);
    expect(find.text('拍照识餐、一句话记录、菜名估算都能用'), findsOneWidget);
    expect(find.text('约 2.0 GB'), findsOneWidget);
    expect(find.text('建议 6GB 以上内存'), findsOneWidget);
    expect(find.text('支持拍照 / 营养表'), findsOneWidget);
    expect(find.text('未下载'), findsOneWidget);
    expect(find.text('下载并使用'), findsOneWidget);
    expect(find.text('视觉微调 2B'), findsNothing);
    expect(find.text('轻卡中餐文本 LoRA'), findsNothing);
    expect(find.text('下载源'), findsNothing);
    expect(find.text('加速方式'), findsNothing);
    expect(find.text('导入 LoRA 文件'), findsNothing);
    expect(find.text('模型只保存在手机里，不写入备份或同步。'), findsOneWidget);
    expect(service.state.initialized, isTrue);
    expect(store.locateCalls, LocalModelTier.values);
  });

  testWidgets('expands more models with plain-language summaries', (
    tester,
  ) async {
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3600));
    await _expandMoreModels(tester);

    expect(find.text('2B 主力档'), findsOneWidget);
    expect(find.text('视觉微调 2B'), findsOneWidget);
    expect(find.text('0.8B 极速档'), findsOneWidget);
    expect(find.text('中餐定制 2B'), findsOneWidget);
    expect(find.text('中餐照片识别更准，同样支持拍照与文字记录'), findsOneWidget);
    expect(find.text('体积小、省内存，只支持文字记录单个食物'), findsOneWidget);
    expect(find.text('中餐文字描述更准，不支持拍照'), findsOneWidget);
    expect(find.text('约 2.0 GB'), findsNWidgets(2));
    expect(find.text('约 1.9 GB'), findsOneWidget);
    expect(find.text('约 0.53 GB'), findsOneWidget);
    expect(find.text('建议 6GB 以上内存'), findsNWidgets(3));
    expect(find.text('建议 3GB 以上内存'), findsOneWidget);
    expect(find.text('支持拍照 / 营养表'), findsNWidgets(2));
    expect(find.text('仅文字'), findsNWidgets(2));
    expect(find.text('未下载'), findsNWidgets(4));
    expect(find.text('下载并使用'), findsNWidgets(4));
    expect(find.text('取消下载'), findsNothing);
    expect(find.text('删除'), findsNothing);
  });

  testWidgets('download source defaults to domestic and can switch', (
    tester,
  ) async {
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);

    expect(service.state.downloadSource, LocalModelDownloadSource.domestic);
    expect(find.text('下载源'), findsOneWidget);
    expect(find.text('国内镜像'), findsOneWidget);
    expect(find.text('Hugging Face'), findsOneWidget);
    expect(
      find.text('当前优先 hf-mirror.com；不可用时自动回退 huggingface.co。'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<AppSegmentedControl<LocalModelDownloadSource>>(
            find.byType(AppSegmentedControl<LocalModelDownloadSource>),
          )
          .selected,
      LocalModelDownloadSource.domestic,
    );

    await tester.tap(find.text('Hugging Face'));
    await tester.pumpAndSettle();

    expect(service.state.downloadSource, LocalModelDownloadSource.huggingFace);
    expect(
      await db.getSetting(SettingsKeys.localModelSource),
      LocalModelDownloadSource.huggingFace.name,
    );
    expect(
      find.text('当前优先 huggingface.co；不可用时自动回退 hf-mirror.com。'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<AppSegmentedControl<LocalModelDownloadSource>>(
            find.byType(AppSegmentedControl<LocalModelDownloadSource>),
          )
          .selected,
      LocalModelDownloadSource.huggingFace,
    );

    await tester.tap(find.text('国内镜像'));
    await tester.pumpAndSettle();
    expect(service.state.downloadSource, LocalModelDownloadSource.domestic);
    expect(
      await db.getSetting(SettingsKeys.localModelSource),
      LocalModelDownloadSource.domestic.name,
    );
  });

  testWidgets('restores the saved download source on open', (tester) async {
    await db.setSetting(
      SettingsKeys.localModelSource,
      LocalModelDownloadSource.huggingFace.name,
    );
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);

    expect(service.state.downloadSource, LocalModelDownloadSource.huggingFace);
    expect(
      tester
          .widget<AppSegmentedControl<LocalModelDownloadSource>>(
            find.byType(AppSegmentedControl<LocalModelDownloadSource>),
          )
          .selected,
      LocalModelDownloadSource.huggingFace,
    );
    expect(
      find.text('当前优先 huggingface.co；不可用时自动回退 hf-mirror.com。'),
      findsOneWidget,
    );
  });

  testWidgets('download source tap during download explains it is ignored', (
    tester,
  ) async {
    final store = FakeLocalStore()..downloadGate = Completer<void>();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await tester.tap(find.text('下载并使用').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始下载'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.state.isDownloading, isTrue);

    await _expandAdvanced(tester);
    await tester.tap(find.text('Hugging Face'));
    await tester.pump();
    expect(find.text('模型下载中，请等待完成或取消后再切换下载源'), findsOneWidget);
    expect(service.state.downloadSource, LocalModelDownloadSource.domestic);

    await tester.ensureVisible(find.text('取消下载'));
    await tester.tap(find.text('取消下载'));
    await tester.pump();
    store.downloadGate!.complete();
    await tester.pumpAndSettle();
    expect(service.state.isDownloading, isFalse);
    expect(service.state.downloadSource, LocalModelDownloadSource.domestic);
  });

  testWidgets('downloads a tier after confirmation and selects it', (
    tester,
  ) async {
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await tester.tap(find.text('下载并使用').first);
    await tester.pumpAndSettle();

    expect(find.text('下载2B 主力档？'), findsOneWidget);
    expect(find.textContaining('约 2.0 GB'), findsWidgets);

    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();

    expect(service.state.isInstalled(LocalModelTier.standard), isTrue);
    expect(service.state.selectedTier, LocalModelTier.standard);
    expect(find.text('当前使用：2B 主力档'), findsOneWidget);
    expect(find.text('当前使用 · 已下载'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('设为当前'), findsNothing);
    expect(find.text('模型只保存在手机里，不写入备份或同步。'), findsOneWidget);
  });

  testWidgets('downloads and selects the custom Chinese-food tier', (
    tester,
  ) async {
    final store = FakeLocalStore();
    final runtime = FakeLocalRuntime();
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 2400));
    await _expandMoreModels(tester);
    final customButtons = find.widgetWithText(PillButton, '下载并使用');
    await tester.ensureVisible(customButtons.last);
    await tester.pumpAndSettle();
    await tester.tap(customButtons.last);
    await tester.pumpAndSettle();

    expect(find.text('下载中餐定制 2B？'), findsOneWidget);
    expect(find.textContaining('不含视觉投影'), findsNothing);

    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();

    expect(service.state.isInstalled(LocalModelTier.custom), isTrue);
    expect(service.state.selectedTier, LocalModelTier.custom);
    expect(store.downloadCalls, [LocalModelTier.custom]);
    expect(service.state.isReady, isTrue);

    await service.complete(
      tier: LocalModelTier.custom,
      messages: const [LocalPromptMessage.user('一碗米饭')],
      maxTokens: 10,
    );
    expect(runtime.loadedPaths.single, contains('QingKa-Food'));
    expect(runtime.projectorPaths.single, isEmpty);
  });

  testWidgets('shows progress and cancels an active download', (tester) async {
    final store = FakeLocalStore()..downloadGate = Completer<void>();
    final runtime = FakeLocalRuntime();
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3600));
    await tester.tap(find.text('下载并使用').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始下载'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(service.state.isDownloading, isTrue);
    expect(find.textContaining('下载中'), findsOneWidget);
    expect(find.text('正在下载：2B 主力档'), findsOneWidget);
    expect(find.text('取消下载'), findsOneWidget);
    expect(find.textContaining('MB /'), findsOneWidget);

    await tester.tap(find.text('取消下载'));
    await tester.pump();
    store.downloadGate!.complete();
    await tester.pumpAndSettle();

    expect(service.state.isDownloading, isFalse);
    expect(service.state.isInstalled(LocalModelTier.standard), isFalse);
    expect(find.text('未下载'), findsOneWidget);
    expect(find.text('还没有可用的模型'), findsOneWidget);
    expect(runtime.loadCount, 0);
  });

  testWidgets('loaded tier can release memory and delete files', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime();
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service, size: const Size(360, 3600));
    expect(find.text('当前使用：2B 主力档'), findsOneWidget);
    expect(find.text('当前使用 · 已就绪'), findsOneWidget);
    expect(find.text('释放内存'), findsOneWidget);

    await tester.tap(find.text('释放内存'));
    await tester.pumpAndSettle();
    expect(service.state.loadedTier, isNull);
    expect(find.text('当前使用 · 已下载'), findsOneWidget);
    expect(find.text('释放内存'), findsNothing);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除2B 主力档？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(service.state.installedTiers, isEmpty);
    expect(store.removed, [LocalModelTier.standard]);
    expect(find.text('未下载'), findsOneWidget);
    expect(find.text('还没有可用的模型'), findsOneWidget);
  });

  testWidgets('unsupported device shows the reason and disables download', (
    tester,
  ) async {
    final service = makeLocalModelService(
      db,
      platform: const LocalModelPlatformSupport(
        supported: false,
        reason: '当前设备为 32 位架构，暂不支持本地模型推理',
      ),
    );
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3600));

    expect(find.text('当前设备不支持离线识别'), findsOneWidget);
    expect(find.text('当前设备为 32 位架构，暂不支持本地模型推理'), findsOneWidget);
    expect(find.text('还没有可用的模型'), findsNothing);
    await _expandMoreModels(tester);
    final buttons = tester
        .widgetList<PillButton>(find.widgetWithText(PillButton, '下载并使用'))
        .toList();
    expect(buttons, hasLength(4));
    expect(buttons.every((button) => button.onPressed == null), isTrue);
    await _expandLora(tester);
    final presetButtons = tester
        .widgetList<PillButton>(find.widgetWithText(PillButton, '下载并启用'))
        .toList();
    expect(presetButtons, hasLength(3));
    expect(presetButtons.every((button) => button.onPressed == null), isTrue);
  });

  testWidgets('accelerator defaults to GPU-first and switches to CPU only', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.gpu;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service, size: const Size(360, 1800));
    await _expandAdvanced(tester);

    expect(service.state.accelerator, LocalModelAccelerator.auto);
    expect(find.text('加速方式'), findsOneWidget);
    expect(find.text('GPU 优先'), findsOneWidget);
    expect(find.text('仅 CPU'), findsOneWidget);
    expect(find.text('GPU 加速'), findsOneWidget);
    expect(find.text('当前 2B 主力档 运行在 GPU'), findsOneWidget);
    expect(
      tester
          .widget<AppSegmentedControl<LocalModelAccelerator>>(
            find.byType(AppSegmentedControl<LocalModelAccelerator>),
          )
          .selected,
      LocalModelAccelerator.auto,
    );

    await tester.tap(find.text('仅 CPU'));
    await tester.pumpAndSettle();

    expect(service.state.accelerator, LocalModelAccelerator.cpu);
    expect(
      await db.getSetting(SettingsKeys.localModelAccelerator),
      LocalModelAccelerator.cpu.name,
    );
    expect(service.state.loadedTier, isNull);
    expect(runtime.unloadCount, 1);
    expect(find.text('GPU 加速'), findsNothing);
    expect(find.textContaining('运行在'), findsNothing);
    expect(
      tester
          .widget<AppSegmentedControl<LocalModelAccelerator>>(
            find.byType(AppSegmentedControl<LocalModelAccelerator>),
          )
          .selected,
      LocalModelAccelerator.cpu,
    );
  });

  testWidgets('reports CPU fallback when the GPU could not be used', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.cpu
      ..fellBackToCpuValue = true;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service, size: const Size(360, 1800));
    await _expandAdvanced(tester);

    expect(find.text('CPU（GPU 已回退）'), findsOneWidget);
    expect(find.text('当前 2B 主力档 运行在 CPU（GPU 不可用，已自动回退 CPU）'), findsOneWidget);
    expect(find.text('已就绪，GPU 不可用，已改用 CPU'), findsOneWidget);
  });

  testWidgets('restores CPU-only accelerator on open', (tester) async {
    await db.setSetting(
      SettingsKeys.localModelAccelerator,
      LocalModelAccelerator.cpu.name,
    );
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);

    expect(service.state.accelerator, LocalModelAccelerator.cpu);
    expect(
      tester
          .widget<AppSegmentedControl<LocalModelAccelerator>>(
            find.byType(AppSegmentedControl<LocalModelAccelerator>),
          )
          .selected,
      LocalModelAccelerator.cpu,
    );
  });

  testWidgets('accelerator tap during download explains it is ignored', (
    tester,
  ) async {
    final store = FakeLocalStore()..downloadGate = Completer<void>();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await tester.tap(find.text('下载并使用').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始下载'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.state.isDownloading, isTrue);

    await _expandAdvanced(tester);
    await tester.tap(find.text('仅 CPU'));
    await tester.pump();
    expect(find.text('模型下载中，请等待完成或取消后再切换加速方式'), findsOneWidget);
    expect(service.state.accelerator, LocalModelAccelerator.auto);

    await tester.ensureVisible(find.text('取消下载'));
    await tester.tap(find.text('取消下载'));
    await tester.pump();
    store.downloadGate!.complete();
    await tester.pumpAndSettle();
    expect(service.state.isDownloading, isFalse);
  });

  testWidgets('accelerator tap while another operation runs explains it', (
    tester,
  ) async {
    final unloadGate = Completer<void>();
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.gpu
      ..unloadGate = unloadGate;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);
    await tester.ensureVisible(find.text('释放内存'));
    await tester.tap(find.text('释放内存'));
    await tester.pump();
    expect(service.state.loadedTier, LocalModelTier.standard);

    await tester.tap(find.text('仅 CPU'));
    await tester.pump();
    expect(find.text('请等待当前操作完成后再切换加速方式'), findsOneWidget);
    expect(service.state.accelerator, LocalModelAccelerator.auto);

    unloadGate.complete();
    await tester.pumpAndSettle();
    expect(service.state.loadedTier, isNull);
    expect(runtime.unloadCount, 1);
  });

  testWidgets('shows CPU-only status labels when running without fallback', (
    tester,
  ) async {
    await db.setSetting(
      SettingsKeys.localModelAccelerator,
      LocalModelAccelerator.cpu.name,
    );
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.cpu;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service, size: const Size(360, 1800));
    await _expandAdvanced(tester);

    expect(find.text('CPU 推理'), findsOneWidget);
    expect(find.text('当前 2B 主力档 运行在 CPU'), findsOneWidget);
    expect(find.text('已就绪，正在用 CPU 运行'), findsOneWidget);
    expect(find.text('GPU 加速'), findsNothing);
    expect(find.textContaining('已自动回退'), findsNothing);
  });

  testWidgets('renders without overflow across sizes, scale and themes', (
    tester,
  ) async {
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    final cases = <(Size, double, ThemeData)>[
      (const Size(360, 640), 1.0, AppTheme.light()),
      (const Size(360, 640), 1.5, AppTheme.light()),
      (const Size(390, 844), 1.0, AppTheme.dark()),
      (const Size(800, 1200), 1.0, AppTheme.light()),
    ];
    for (final (size, scale, theme) in cases) {
      await _pumpScreen(
        tester,
        service,
        size: size,
        textScale: scale,
        theme: theme,
      );
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -2600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('shows the LoRA section with an import action', (tester) async {
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3800));

    expect(find.text('模型微调（可选）'), findsOneWidget);
    expect(find.text('让「2B 主力档」更懂中餐文字'), findsOneWidget);
    await _expandLora(tester);

    expect(find.textContaining('GGUF 格式适配器'), findsOneWidget);
    expect(find.text('轻卡食物库对齐视觉+文本 LoRA'), findsOneWidget);
    expect(find.text('轻卡中餐视觉增强 LoRA'), findsOneWidget);
    expect(find.text('轻卡中餐文本 LoRA'), findsOneWidget);
    expect(find.text('下载并启用'), findsNWidgets(3));
    expect(find.widgetWithText(PillButton, '导入 LoRA 文件'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '移除'), findsNothing);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('downloads and enables the text LoRA preset', (tester) async {
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3800));
    await _expandLora(tester);
    final button = find.widgetWithText(PillButton, '下载并启用').last;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text('下载「轻卡中餐文本 LoRA」？'), findsOneWidget);
    expect(find.textContaining('32 MB'), findsWidgets);
    expect(find.textContaining('会替换当前的 LoRA 适配器'), findsNothing);

    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();

    final preset = LocalModelCatalog.textLora;
    expect(store.downloadLoraCalls, [preset.id]);
    expect(store.downloadLoraSources, [LocalModelDownloadSource.domestic]);
    expect(service.state.isLoraPresetInstalled(preset), isTrue);
    expect(service.state.loraEnabled, isTrue);
    expect(find.text('已下载并启用'), findsOneWidget);
    expect(find.text('下载并启用'), findsNWidgets(2));
    expect(find.text('QingKa-Food-Text-LoRA-F16.gguf'), findsOneWidget);
    expect(find.text('下次载入 2B 主力档时生效；调整强度会重新载入模型。'), findsOneWidget);
  });

  testWidgets(
    'downloads the vision text LoRA preset onto the installed 2B tier',
    (tester) async {
      final store = FakeLocalStore(installed: {LocalModelTier.standard});
      final service = makeLocalModelService(db, store: store);
      addTearDown(service.dispose);

      await _pumpScreen(tester, service, size: const Size(360, 3800));
      await _expandLora(tester);
      expect(find.textContaining('无需重新下载 2B 模型'), findsWidgets);
      final button = find.widgetWithText(PillButton, '下载并启用').at(1);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.text('下载「轻卡中餐视觉增强 LoRA」？'), findsOneWidget);
      expect(find.textContaining('33 MB'), findsWidgets);

      await tester.tap(find.text('开始下载'));
      await tester.pumpAndSettle();

      final preset = LocalModelCatalog.visionTextLora;
      expect(store.downloadLoraCalls, [preset.id]);
      expect(service.state.isLoraPresetInstalled(preset), isTrue);
      expect(
        find.text('QingKa-Food-Vision-Text-LoRA-F16.gguf'),
        findsOneWidget,
      );
      expect(find.text('已下载并启用'), findsOneWidget);
    },
  );

  testWidgets('downloads the DB-aligned LoRA preset first in list', (
    tester,
  ) async {
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3800));
    await _expandLora(tester);
    final button = find.widgetWithText(PillButton, '下载并启用').first;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text('下载「轻卡食物库对齐视觉+文本 LoRA」？'), findsOneWidget);
    expect(find.textContaining('会替换当前的 LoRA 适配器'), findsNothing);

    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();

    final preset = LocalModelCatalog.dbAlignedLora;
    expect(store.downloadLoraCalls, [preset.id]);
    expect(service.state.isLoraPresetInstalled(preset), isTrue);
    expect(find.text('QingKa-Food-DB-Aligned-LoRA-F16.gguf'), findsOneWidget);
    expect(find.text('已下载并启用'), findsOneWidget);
  });

  testWidgets('warns before a preset download replaces an imported adapter', (
    tester,
  ) async {
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);
    await service.importLora(_loraImport());

    await _pumpScreen(tester, service, size: const Size(360, 3800));
    await _expandLora(tester);
    final button = find.widgetWithText(PillButton, '下载并启用').last;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.textContaining('会替换当前的 LoRA 适配器'), findsOneWidget);

    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();

    expect(store.downloadLoraCalls, [LocalModelCatalog.textLora.id]);
    expect(service.state.loraAdapter?.presetId, LocalModelCatalog.textLora.id);
    expect(find.text('已下载并启用'), findsOneWidget);
  });

  testWidgets('shows LoRA preset progress and cancels the download', (
    tester,
  ) async {
    final store = FakeLocalStore()..loraDownloadGate = Completer<void>();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3800));
    await _expandLora(tester);
    final button = find.widgetWithText(PillButton, '下载并启用').last;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始下载'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(service.state.isDownloadingLora, isTrue);
    expect(find.text('下载中 25%'), findsOneWidget);
    expect(find.text('取消下载'), findsOneWidget);
    expect(find.text('8 MB / 32 MB'), findsOneWidget);
    expect(find.text('已下载并启用'), findsNothing);
    expect(find.text('正在下载模型微调'), findsOneWidget);
    final tierButton = tester.widget<PillButton>(
      find.widgetWithText(PillButton, '下载并使用').first,
    );
    expect(tierButton.onPressed, isNull);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    await _expandAdvanced(tester);
    await tester.tap(find.text('仅 CPU'));
    await tester.pump();
    expect(find.text('LoRA 下载中，请等待完成或取消后再切换加速方式'), findsOneWidget);
    expect(service.state.accelerator, LocalModelAccelerator.auto);

    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('性能优先'));
    await tester.pump();
    expect(find.text('LoRA 下载中，请等待完成或取消后再切换性能模式'), findsOneWidget);
    expect(service.state.performanceMode, LocalModelPerformanceMode.balanced);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消下载'));
    await tester.pump();
    store.loraDownloadGate!.complete();
    await tester.pumpAndSettle();

    expect(service.state.isDownloading, isFalse);
    expect(service.state.isDownloadingLora, isFalse);
    expect(service.state.loraAdapter, isNull);
    expect(find.text('下载并启用'), findsNWidgets(3));
    expect(find.text('已下载并启用'), findsNothing);
    final enabledTierButton = tester.widget<PillButton>(
      find.widgetWithText(PillButton, '下载并使用').first,
    );
    expect(enabledTierButton.onPressed, isNotNull);
  });

  testWidgets('shows an imported LoRA with toggle, strength and remove', (
    tester,
  ) async {
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);
    await service.importLora(_loraImport());

    await _pumpScreen(tester, service, size: const Size(360, 3800));
    await _expandLora(tester);

    expect(find.text('qingka-food-lora.gguf'), findsOneWidget);
    expect(find.textContaining('仅用于 2B 主力档'), findsNWidgets(2));
    expect(find.text('×1.0'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byType(FeatureSwitch), findsOneWidget);
    expect(find.widgetWithText(PillButton, '更换文件'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '移除'), findsOneWidget);
    expect(find.text('下次载入 2B 主力档时生效；调整强度会重新载入模型。'), findsOneWidget);

    await tester.tap(find.byType(FeatureSwitch));
    await tester.pumpAndSettle();
    expect(service.state.loraEnabled, isFalse);
    expect(await db.getSetting(SettingsKeys.localModelLoraEnabled), 'false');
    expect(find.text('已停用，2B 主力档会按原始基座运行。'), findsOneWidget);

    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeEnd!(0.6);
    await tester.pumpAndSettle();
    expect(service.state.loraScale, 0.6);
    expect(await db.getSetting(SettingsKeys.localModelLoraScale), '0.60');
    expect(find.text('×0.6'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(PillButton, '移除'));
    await tester.tap(find.widgetWithText(PillButton, '移除'));
    await tester.pumpAndSettle();
    expect(find.text('移除 LoRA 适配器？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '移除'));
    await tester.pumpAndSettle();

    expect(service.state.loraAdapter, isNull);
    expect(store.removeLoraCalls, 1);
    expect(find.widgetWithText(PillButton, '导入 LoRA 文件'), findsOneWidget);
  });

  testWidgets('explains that LoRA only applies to the 2B tier', (tester) async {
    final store = FakeLocalStore(installed: {LocalModelTier.custom});
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);
    await service.importLora(_loraImport());
    await service.selectTier(LocalModelTier.custom);

    await _pumpScreen(tester, service, size: const Size(360, 3800));
    await _expandLora(tester);

    expect(find.text('当前档位「中餐定制 2B」不会应用 LoRA；切换到 2B 主力档后生效。'), findsOneWidget);
  });

  testWidgets('loaded 2B tier shows the applied LoRA chip and status', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.gpu;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.importLora(_loraImport());
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service, size: const Size(360, 3800));
    await _expandLora(tester);

    expect(find.text('当前 2B 主力档已应用 LoRA（×1.0）。'), findsOneWidget);
    expect(find.text('LoRA ×1.0'), findsOneWidget);
    expect(runtime.loraPaths.single, '/models/lora/lora_adapter.gguf');
  });

  testWidgets('downloads the vision fine-tuned tier with its projector', (
    tester,
  ) async {
    final gate = Completer<void>();
    final store = FakeLocalStore()..downloadGate = gate;
    final runtime = FakeLocalRuntime();
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service, size: const Size(360, 3600));
    await _expandMoreModels(tester);
    final visionButton = find.widgetWithText(PillButton, '下载并使用').at(1);
    await tester.ensureVisible(visionButton);
    await tester.pumpAndSettle();
    await tester.tap(visionButton);
    await tester.pumpAndSettle();

    expect(find.text('下载视觉微调 2B？'), findsOneWidget);
    expect(find.textContaining('中餐照片识别更准'), findsWidgets);

    await tester.tap(find.text('开始下载'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(service.state.isDownloadingTier(LocalModelTier.vision), isTrue);
    expect(find.text('正在下载：视觉微调 2B'), findsOneWidget);

    await tester.ensureVisible(find.text('取消下载'));
    await tester.tap(find.text('取消下载'));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(service.state.isDownloading, isFalse);
    store.downloadGate = null;

    await tester.tap(visionButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();

    expect(service.state.isInstalled(LocalModelTier.vision), isTrue);
    expect(service.state.selectedTier, LocalModelTier.vision);
    expect(store.downloadCalls, [LocalModelTier.vision, LocalModelTier.vision]);
    expect(find.text('当前使用 · 已下载'), findsOneWidget);

    await service.complete(
      tier: LocalModelTier.vision,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );
    expect(
      runtime.loadedPaths.single,
      '/models/QingKa-Food-Vision-2B-Q4_K_M.gguf',
    );
    expect(
      runtime.projectorPaths.single,
      '/models/QingKa-Food-Vision-2B-mmproj-F16.gguf',
    );
  });

  testWidgets('renders LoRA state without overflow across sizes and themes', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.gpu;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.importLora(
      _loraImport(
        name: 'a-very-long-qingka-chinese-food-lora-adapter-filename-for-overflow-check.gguf',
        sizeBytes: 88 * 1024 * 1024,
      ),
    );
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    final cases = <(Size, double, ThemeData)>[
      (const Size(360, 640), 1.0, AppTheme.light()),
      (const Size(360, 640), 1.5, AppTheme.light()),
      (const Size(390, 844), 1.0, AppTheme.dark()),
      (const Size(800, 1200), 1.0, AppTheme.light()),
    ];
    for (final (size, scale, theme) in cases) {
      await _pumpScreen(
        tester,
        service,
        size: size,
        textScale: scale,
        theme: theme,
      );
      expect(tester.takeException(), isNull);
      await _expandMoreModels(tester);
      await _expandLora(tester);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('renders loaded state without overflow across sizes and themes', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.gpu;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    final cases = <(Size, double, ThemeData)>[
      (const Size(360, 640), 1.0, AppTheme.light()),
      (const Size(360, 640), 1.5, AppTheme.light()),
      (const Size(390, 844), 1.0, AppTheme.dark()),
      (const Size(800, 1200), 1.0, AppTheme.light()),
    ];
    for (final (size, scale, theme) in cases) {
      await _pumpScreen(
        tester,
        service,
        size: size,
        textScale: scale,
        theme: theme,
      );
      expect(tester.takeException(), isNull);
      await _expandAdvanced(tester);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('offers one-tap NPU adaptation with detected chip info', (
    tester,
  ) async {
    const info = LocalDeviceInfo(
      manufacturer: 'Xiaomi',
      model: '23116PN5BC',
      socManufacturer: 'QTI',
      socModel: 'SM8650',
      boardPlatform: 'kalama',
      hardware: 'qcom',
      sdkInt: 34,
    );
    final store = FakeLocalStore(installed: {LocalModelTier.custom});
    final service = makeLocalModelService(
      db,
      store: store,
      npuProbe: (dir) async => availableNpuProbe(dir),
      deviceInfoProbe: () async => info,
    );
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);

    expect(find.text('NPU 优先'), findsOneWidget);
    expect(find.text('NPU 加速'), findsOneWidget);
    expect(find.text('高通骁龙 SM8650 · 支持一键适配 NPU'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '一键适配 NPU'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '导入 NPU 运行库'), findsNothing);
    expect(find.widgetWithText(PillButton, '进阶 / 手动导入'), findsOneWidget);
    expect(
      find.byType(AppSegmentedControl<LocalModelPerformanceMode>),
      findsOneWidget,
    );
    expect(find.text('均衡'), findsOneWidget);
    expect(find.text('性能优先'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(PillButton, '一键适配 NPU'));
    await tester.tap(find.widgetWithText(PillButton, '一键适配 NPU'));
    await tester.pumpAndSettle();
    expect(find.text('一键适配 NPU？'), findsOneWidget);
    await tester.tap(find.text('开始适配'));
    await tester.pumpAndSettle();

    expect(store.downloadNpuCalls, [LocalModelCatalog.npuQualcomm]);
    expect(store.downloadNpuHexagons, ['v75']);
    expect(service.state.npuAvailable, isTrue);
    expect(service.state.accelerator, LocalModelAccelerator.npu);
    expect(find.textContaining('已适配 Qualcomm NPU'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '一键适配 NPU'), findsNothing);
  });

  testWidgets('keeps GPU acceleration quietly for unsupported chips', (
    tester,
  ) async {
    final store = FakeLocalStore(installed: {LocalModelTier.custom});
    final service = makeLocalModelService(
      db,
      store: store,
      deviceInfoProbe: () async => const LocalDeviceInfo(
        manufacturer: 'samsung',
        socManufacturer: 'samsung',
        socModel: 's5e9945',
      ),
    );
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);

    expect(find.text('三星 Exynos s5e9945 · 自动使用 GPU 加速'), findsOneWidget);
    expect(find.text('当前手机自动使用 GPU 加速，无需额外配置。'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '一键适配 NPU'), findsNothing);
    expect(find.widgetWithText(PillButton, '导入 NPU 运行库'), findsNothing);
  });

  testWidgets('asks for confirmation before importing native NPU code', (
    tester,
  ) async {
    final store = FakeLocalStore();
    final service = makeLocalModelService(db, store: store);
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);
    final manualButton = find.widgetWithText(PillButton, '进阶 / 手动导入');
    await tester.ensureVisible(manualButton);
    await tester.tap(manualButton);
    await tester.pumpAndSettle();
    final importButton = find.widgetWithText(PillButton, '导入 .so 文件');
    await tester.ensureVisible(importButton);
    await tester.tap(importButton);
    await tester.pumpAndSettle();

    expect(find.text('导入第三方 NPU 运行库？'), findsOneWidget);
    expect(find.textContaining('会在应用进程中执行的原生代码'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('导入第三方 NPU 运行库？'), findsNothing);
  });

  testWidgets('shows NPU adaptation progress and supports cancelling', (
    tester,
  ) async {
    const info = LocalDeviceInfo(
      socManufacturer: 'QTI',
      socModel: 'SM8650',
      boardPlatform: 'kalama',
    );
    final store = FakeLocalStore()..npuDownloadGate = Completer<void>();
    final service = makeLocalModelService(
      db,
      store: store,
      npuProbe: (dir) async => availableNpuProbe(dir),
      deviceInfoProbe: () async => info,
    );
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);
    final adaptButton = find.widgetWithText(PillButton, '一键适配 NPU');
    await tester.ensureVisible(adaptButton);
    await tester.tap(adaptButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始适配'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(service.state.isDownloadingNpu, isTrue);
    expect(find.text('正在适配 NPU 运行库'), findsOneWidget);
    expect(find.textContaining('正在下载并安装'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '取消下载'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(PillButton, '取消下载'));
    await tester.tap(find.widgetWithText(PillButton, '取消下载'));
    store.npuDownloadGate!.complete();
    await tester.pumpAndSettle();

    expect(service.state.isDownloadingNpu, isFalse);
    expect(service.state.accelerator, LocalModelAccelerator.auto);
    expect(find.widgetWithText(PillButton, '一键适配 NPU'), findsOneWidget);
  });

  testWidgets('switches to NPU-first and shows the NPU device', (tester) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.npu;
    final store = FakeLocalStore(installed: {LocalModelTier.custom});
    final service = makeLocalModelService(
      db,
      runtime: runtime,
      store: store,
      npuProbe: (dir) async {
        return const LocalNpuProbeResult(available: true, vendor: 'Qualcomm');
      },
    );
    addTearDown(service.dispose);
    await service.selectTier(LocalModelTier.custom);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);
    expect(
      find.text('已检测到 Qualcomm NPU 运行库，点「启用 NPU」即可切换为「NPU 优先」。'),
      findsOneWidget,
    );

    await tester.tap(find.text('NPU 优先'));
    await tester.pumpAndSettle();
    expect(service.state.accelerator, LocalModelAccelerator.npu);
    expect(await db.getSetting(SettingsKeys.localModelAccelerator), 'npu');

    await service.complete(
      tier: LocalModelTier.custom,
      messages: const [LocalPromptMessage.user('一碗米饭')],
      maxTokens: 10,
    );
    await tester.pumpAndSettle();
    expect(find.text('NPU 加速'), findsWidgets);
    expect(find.text('当前 中餐定制 2B 运行在 NPU'), findsOneWidget);
  });

  testWidgets('reports NPU fallback to GPU and CPU', (tester) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.gpu
      ..fellBackFromNpuValue = true;
    final store = FakeLocalStore(installed: {LocalModelTier.custom});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await db.setSetting(
      SettingsKeys.localModelAccelerator,
      LocalModelAccelerator.npu.name,
    );
    await service.complete(
      tier: LocalModelTier.custom,
      messages: const [LocalPromptMessage.user('一碗米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);
    await _expandMoreModels(tester);
    expect(find.text('GPU 加速'), findsOneWidget);
    expect(find.text('当前 中餐定制 2B 运行在 GPU（NPU 不可用，已自动回退 GPU）'), findsOneWidget);

    runtime.activeDeviceValue = LocalModelDevice.cpu;
    runtime.fellBackToCpuValue = true;
    runtime.fellBackFromNpuValue = true;
    await service.complete(
      tier: LocalModelTier.custom,
      messages: const [LocalPromptMessage.user('一碗米饭')],
      maxTokens: 10,
    );
    await tester.pumpAndSettle();
    expect(find.text('CPU（NPU 已回退）'), findsOneWidget);
    expect(find.text('当前 中餐定制 2B 运行在 CPU（NPU 不可用，已自动回退 CPU）'), findsOneWidget);
  });

  testWidgets('shows an imported NPU runtime with remove action', (
    tester,
  ) async {
    final store = FakeLocalStore(installed: {LocalModelTier.custom})
      ..npuDispatch = const LocalNpuDispatch(
        directoryPath: '/models/npu',
        fileNames: ['libLiteRtDispatch_Qualcomm.so'],
        sizeBytes: 2 * 1024 * 1024,
      );
    final service = makeLocalModelService(
      db,
      store: store,
      npuProbe: (dir) async {
        return const LocalNpuProbeResult(available: true, vendor: 'Qualcomm');
      },
    );
    addTearDown(service.dispose);

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);
    expect(
      find.text('已检测到 Qualcomm NPU 运行库，点「启用 NPU」即可切换为「NPU 优先」。'),
      findsOneWidget,
    );
    final manualButton = find.widgetWithText(PillButton, '进阶 / 手动导入');
    await tester.ensureVisible(manualButton);
    await tester.tap(manualButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('libLiteRtDispatch_Qualcomm.so'), findsWidgets);
    expect(find.widgetWithText(PillButton, '更换文件'), findsOneWidget);
    expect(find.widgetWithText(PillButton, '移除'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(PillButton, '移除'));
    await tester.tap(find.widgetWithText(PillButton, '移除'));
    await tester.pumpAndSettle();
    expect(find.text('移除 NPU 运行库？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '移除'));
    await tester.pumpAndSettle();
    expect(service.state.npuDispatch, isNull);
    expect(store.removeNpuCalls, 1);
    expect(find.widgetWithText(PillButton, '导入 .so 文件'), findsOneWidget);
  });

  testWidgets('performance mode defaults to balanced and switches', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.gpu;
    final store = FakeLocalStore(installed: {LocalModelTier.standard});
    final service = makeLocalModelService(db, runtime: runtime, store: store);
    addTearDown(service.dispose);
    await service.complete(
      tier: LocalModelTier.standard,
      messages: const [LocalPromptMessage.user('米饭')],
      maxTokens: 10,
    );

    await _pumpScreen(tester, service);
    await _expandAdvanced(tester);
    expect(
      tester
          .widget<AppSegmentedControl<LocalModelPerformanceMode>>(
            find.byType(AppSegmentedControl<LocalModelPerformanceMode>),
          )
          .selected,
      LocalModelPerformanceMode.balanced,
    );
    expect(find.textContaining('给手机留出余量'), findsOneWidget);

    await tester.tap(find.text('性能优先'));
    await tester.pumpAndSettle();
    expect(
      service.state.performanceMode,
      LocalModelPerformanceMode.performance,
    );
    expect(
      await db.getSetting(SettingsKeys.localModelPerformance),
      'performance',
    );
    expect(service.state.loadedTier, isNull);
    expect(find.textContaining('优先追求速度'), findsOneWidget);
  });

  testWidgets('renders NPU runtime state without overflow across sizes', (
    tester,
  ) async {
    final runtime = FakeLocalRuntime()
      ..activeDeviceValue = LocalModelDevice.npu;
    final store = FakeLocalStore(installed: {LocalModelTier.custom})
      ..npuDispatch = const LocalNpuDispatch(
        directoryPath: '/models/npu',
        fileNames: [
          'libLiteRtDispatch_Qualcomm.so',
          'libLiteRtCompilerPlugin_Qualcomm.so',
          'libLiteRtCompilerPlugin_VeryLongVendorName.so',
        ],
        sizeBytes: 88 * 1024 * 1024,
      );
    final service = makeLocalModelService(
      db,
      runtime: runtime,
      store: store,
      npuProbe: (dir) async {
        return const LocalNpuProbeResult(available: true, vendor: 'Qualcomm');
      },
    );
    addTearDown(service.dispose);
    await db.setSetting(
      SettingsKeys.localModelAccelerator,
      LocalModelAccelerator.npu.name,
    );
    await service.complete(
      tier: LocalModelTier.custom,
      messages: const [LocalPromptMessage.user('一碗米饭')],
      maxTokens: 10,
    );

    final cases = <(Size, double, ThemeData)>[
      (const Size(360, 640), 1.0, AppTheme.light()),
      (const Size(360, 640), 1.5, AppTheme.light()),
      (const Size(390, 844), 1.0, AppTheme.dark()),
      (const Size(800, 1200), 1.0, AppTheme.light()),
    ];
    for (final (size, scale, theme) in cases) {
      await _pumpScreen(
        tester,
        service,
        size: size,
        textScale: scale,
        theme: theme,
      );
      expect(tester.takeException(), isNull);
      await _expandAdvanced(tester);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
