import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/shell/camera_quick_sheet.dart';

void main() {
  testWidgets('quick sheet groups primary and secondary log methods', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var camera = 0;
    var gallery = 0;
    var text = 0;
    var scan = 0;
    var describe = 0;
    var manual = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: CameraQuickSheet(
                      mealType: 'lunch',
                      onCamera: () => camera++,
                      onGallery: () => gallery++,
                      onText: () => text++,
                      onScan: () => scan++,
                      onDescribe: () => describe++,
                      onManual: () => manual++,
                    ),
                  ),
                ),
                child: const Text('打开快捷记录'),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> openSheet() async {
      await tester.tap(find.text('打开快捷记录'));
      await tester.pumpAndSettle();
    }

    await openSheet();
    expect(find.text('记录一餐'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('拍照识别'), findsOneWidget);
    expect(find.text('一句话记录'), findsOneWidget);
    expect(find.text('扫码添加'), findsOneWidget);
    expect(find.text('搜索添加'), findsOneWidget);
    expect(find.text('相册导入'), findsOneWidget);
    expect(find.text('新建食物'), findsOneWidget);
    expect(find.text('先创建食物，再去记录页加入某一餐'), findsNothing);

    // Camera sits above the secondary grid in the visual hierarchy.
    expect(
      tester.getTopLeft(find.text('拍照识别')).dy,
      lessThan(tester.getTopLeft(find.text('一句话记录')).dy),
    );
    expect(
      tester.getTopLeft(find.text('相册导入')).dy,
      lessThan(tester.getTopLeft(find.text('新建食物')).dy),
    );

    Future<void> tapAndExpect(String label, int Function() read) async {
      if (find.text('记录一餐').evaluate().isEmpty) {
        await openSheet();
      }
      final before = read();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(read(), before + 1);
      // The sheet closes before the chosen flow starts.
      expect(find.text('记录一餐'), findsNothing);
    }

    await tapAndExpect('拍照识别', () => camera);
    await tapAndExpect('一句话记录', () => describe);
    await tapAndExpect('扫码添加', () => scan);
    await tapAndExpect('搜索添加', () => text);
    await tapAndExpect('相册导入', () => gallery);
    await tapAndExpect('新建食物', () => manual);
  });

  testWidgets('quick sheet fits a 360x640 dark screen at 1.5x text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: CameraQuickSheet(
                  mealType: 'dinner',
                  onCamera: () {},
                  onGallery: () {},
                  onText: () {},
                  onScan: () {},
                  onDescribe: () {},
                  onManual: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('拍照识别'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('新建食物'), 200);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
