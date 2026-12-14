import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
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
    expect(find.text('数据默认只保存在本机，可选备份到你自己的 WebDAV'), findsOneWidget);
    expect(find.text('导出 JSON 备份'), findsOneWidget);
    expect(find.text('含记录、体重、目标、食谱，不含 API Key'), findsOneWidget);
    expect(find.text('从备份恢复'), findsOneWidget);
    expect(find.text('会覆盖现有数据'), findsOneWidget);
    expect(find.text('WebDAV 备份'), findsOneWidget);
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
}
