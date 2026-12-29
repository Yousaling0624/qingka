import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:drift/native.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/training_export_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/backup_screen.dart';

void main() {
  testWidgets('backup shows the privacy note, rows and last backup time', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            (ref) => Stream.value({
              SettingsKeys.lastBackupAt: '2026-01-15T17:09:00.000',
            }),
          ),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const BackupScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('备份与恢复'), findsOneWidget);
    expect(find.text('数据只保存在你的手机，不上云'), findsOneWidget);
    expect(find.text('导出 JSON 备份'), findsOneWidget);
    expect(find.text('含记录、体重、目标，不含 API Key'), findsOneWidget);
    expect(find.text('从备份恢复'), findsOneWidget);
    expect(find.text('会覆盖现有数据'), findsOneWidget);
    expect(find.text('最近备份：1月15日 17:09'), findsOneWidget);
  });

  testWidgets('backup shows 从未 when no backup has been made', (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const BackupScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('最近备份：从未'), findsOneWidget);
  });

  mainTrainingExportTest();
}

class _FailingTrainingExport extends TrainingExportService {
  _FailingTrainingExport(super.db);

  @override
  Future<TrainingExportResult> shareDatasetZip() async {
    throw TrainingExportException('暂无可导出的含照片记录，请先拍照记录');
  }
}

void mainTrainingExportTest() {
  testWidgets(
    'backup screen shows training dataset export row and empty-data feedback',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(
              (ref) => Stream.value(const <String, String>{}),
            ),
            trainingExportServiceProvider.overrideWithValue(
              _FailingTrainingExport(db),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const BackupScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('导出微调数据集（含照片 ZIP）'), findsOneWidget);
      expect(find.textContaining('打包含照片的饮食记录'), findsOneWidget);

      await tester.tap(find.text('导出微调数据集（含照片 ZIP）'));
      await tester.pumpAndSettle();

      expect(find.textContaining('暂无可导出的含照片记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'backup screen training row fits 360x640 dark mode with 1.5x text scale',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(
              (ref) => Stream.value(const <String, String>{}),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: ThemeMode.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: const BackupScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('导出微调数据集（含照片 ZIP）'), 100);
      await tester.pumpAndSettle();
      expect(find.text('导出微调数据集（含照片 ZIP）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
