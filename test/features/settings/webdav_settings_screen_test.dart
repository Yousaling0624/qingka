import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/services/webdav_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/settings/webdav_settings_screen.dart';

void main() {
  testWidgets('loads saved WebDAV config and shows backup actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          webDavConfigProvider.overrideWith(
            (ref) async => const WebDavConfig(
              url: 'https://dav.example.com/qingka/',
              username: 'alice',
              password: 'secret',
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value({
              SettingsKeys.webDavLastSyncAt: '2026-01-15T17:09:00.000',
            }),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const WebDavSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('WebDAV 备份'), findsOneWidget);
    expect(find.text('https://dav.example.com/qingka/'), findsWidgets);
    expect(find.text('alice'), findsWidgets);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('上传备份到云端'), findsOneWidget);
    expect(find.text('从云端恢复最近备份'), findsOneWidget);
    expect(find.text('最近云端备份：1月15日 17:09'), findsOneWidget);
    expect(find.text('保存设置'), findsOneWidget);
  });

  testWidgets('shows 从未 when no cloud backup exists yet', (tester) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          webDavConfigProvider.overrideWith(
            (ref) async => const WebDavConfig(),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const WebDavSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('最近云端备份：从未'), findsOneWidget);
  });

  testWidgets('fits a 360x640 screen at 1.5x text scale', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          webDavConfigProvider.overrideWith(
            (ref) async => const WebDavConfig(
              url: 'https://dav.example.com/qingka/',
              username: 'alice',
              password: 'secret',
            ),
          ),
          settingsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const WebDavSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('保存设置'), findsOneWidget);
  });
}
