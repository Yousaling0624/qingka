import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/services/backup_service.dart';
import 'package:qingka/core/services/sync_base_store.dart';
import 'package:qingka/core/services/webdav_client.dart';
import 'package:qingka/core/services/webdav_config.dart';
import 'package:qingka/core/services/webdav_sync_service.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/common.dart';
import 'package:qingka/features/settings/sync_settings_screen.dart';

class _FakeConfigStore implements WebDavConfigStore {
  _FakeConfigStore(this.config);

  WebDavConfig config;
  int saves = 0;

  @override
  AppDatabase get db => throw UnimplementedError();

  @override
  Future<WebDavConfig> load() async => config;

  @override
  Future<void> save(WebDavConfig config) async {
    saves++;
    this.config = config;
  }
}

class _FakeSyncService implements WebDavSyncService {
  _FakeSyncService(this.outcome);

  final SyncOutcome outcome;
  int calls = 0;

  @override
  AppDatabase get db => throw UnimplementedError();

  @override
  BackupService get backup => throw UnimplementedError();

  @override
  WebDavClient get client => throw UnimplementedError();

  @override
  SyncBaseStore get baseStore => throw UnimplementedError();

  @override
  Future<SyncOutcome> sync(WebDavConfig config) async {
    calls++;
    return outcome;
  }
}

class _MemoryBaseStore implements SyncBaseStore {
  String? content;

  @override
  Future<String?> read() async => content;

  @override
  Future<void> write(String content) async => this.content = content;

  @override
  Future<void> clear() async => content = null;
}

class _FakeWebDavClient extends WebDavClient {
  _FakeWebDavClient({this.error});

  final WebDavException? error;
  int tests = 0;

  @override
  Future<void> testConnection(WebDavConfig config) async {
    tests++;
    if (error != null) throw error!;
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required WebDavConfig config,
  required _FakeConfigStore store,
  required _FakeSyncService syncService,
  Map<String, String> settings = const {},
  Size size = const Size(360, 1800),
  double textScale = 1,
  bool dark = false,
  WebDavClient? client,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        webDavConfigProvider.overrideWith((ref) async => store.config),
        webDavConfigStoreProvider.overrideWithValue(store),
        webDavSyncServiceProvider.overrideWithValue(syncService),
        webDavClientProvider.overrideWithValue(client ?? _FakeWebDavClient()),
        syncBaseStoreProvider.overrideWithValue(_MemoryBaseStore()),
        settingsProvider.overrideWith((ref) => Stream.value(settings)),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        initialRoute: '/settings/sync',
        routes: {
          '/': (_) => const Scaffold(body: SizedBox.shrink()),
          '/settings/sync': (_) => const SyncSettingsScreen(),
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sync settings shows fields, masked password and last sync', (
    tester,
  ) async {
    final store = _FakeConfigStore(
      const WebDavConfig(
        baseUrl: 'https://dav.example.com/dav',
        username: 'alice',
        password: 'app-password',
        remotePath: 'qingka',
        enabled: true,
      ),
    );
    final syncService = _FakeSyncService(
      SyncOutcome(
        syncedAt: DateTime(2026, 2, 1, 10),
        changedLocal: false,
        changedRemote: true,
      ),
    );
    await _pump(
      tester,
      config: store.config,
      store: store,
      syncService: syncService,
      settings: const {
        SettingsKeys.webdavLastSyncAt: '2026-02-01T10:00:00.000',
      },
    );

    expect(find.text('WebDAV 同步'), findsOneWidget);
    expect(find.text('自动同步'), findsOneWidget);
    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('https://dav.example.com/dav'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('••••••'), findsOneWidget);
    expect(find.text('app-password'), findsNothing);
    expect(find.text('远程目录'), findsOneWidget);
    expect(find.text('qingka'), findsOneWidget);
    expect(find.text('立即同步'), findsOneWidget);
    expect(find.textContaining('最近同步'), findsWidgets);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    expect(
      tester.widget<FeatureSwitch>(find.byType(FeatureSwitch)).value,
      isTrue,
    );

    await tester.tap(find.byIcon(Icons.visibility_off_rounded));
    await tester.pumpAndSettle();
    expect(find.text('app-password'), findsOneWidget);
  });

  testWidgets('manual sync triggers the notifier and reports result', (
    tester,
  ) async {
    final store = _FakeConfigStore(
      const WebDavConfig(baseUrl: 'https://dav.example.com/dav', enabled: true),
    );
    final syncService = _FakeSyncService(
      SyncOutcome(
        syncedAt: DateTime(2026, 2, 1, 10),
        changedLocal: true,
        changedRemote: false,
      ),
    );
    await _pump(
      tester,
      config: store.config,
      store: store,
      syncService: syncService,
    );

    await tester.tap(find.text('立即同步'));
    await tester.pumpAndSettle();

    expect(syncService.calls, 1);
    expect(find.text('同步完成，已从云端更新本机数据'), findsOneWidget);
  });

  testWidgets('save persists the config and validates the URL', (tester) async {
    final store = _FakeConfigStore(
      const WebDavConfig(
        baseUrl: 'https://dav.example.com/dav',
        username: 'alice',
        password: 'pw',
        remotePath: 'qingka',
        enabled: false,
      ),
    );
    final syncService = _FakeSyncService(
      SyncOutcome(
        syncedAt: DateTime(2026, 2, 1, 10),
        changedLocal: false,
        changedRemote: false,
      ),
    );
    await _pump(
      tester,
      config: store.config,
      store: store,
      syncService: syncService,
    );

    // Edit the remote path row.
    await tester.tap(find.text('qingka'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '/sync/qingka/');
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pumpAndSettle();
    expect(find.text('/sync/qingka/'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(store.saves, 1);
    expect(store.config.remotePath, 'sync/qingka');
    expect(store.config.baseUrl, 'https://dav.example.com/dav');
    expect(store.config.password, 'pw');
  });

  testWidgets('test connection reports auth errors inline and in a snack', (
    tester,
  ) async {
    final store = _FakeConfigStore(
      const WebDavConfig(
        baseUrl: 'https://dav.example.com/dav',
        username: 'alice',
        password: 'wrong',
        enabled: false,
      ),
    );
    final syncService = _FakeSyncService(
      SyncOutcome(
        syncedAt: DateTime(2026, 2, 1, 10),
        changedLocal: false,
        changedRemote: false,
      ),
    );
    final client = _FakeWebDavClient(
      error: WebDavException('WebDAV 认证失败，请检查用户名和密码'),
    );
    await _pump(
      tester,
      config: store.config,
      store: store,
      syncService: syncService,
      client: client,
    );

    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();

    expect(client.tests, 1);
    expect(find.textContaining('认证失败'), findsWidgets);
    expect(find.text('失败'), findsOneWidget);
  });

  testWidgets('layout survives a small dark screen with large text', (
    tester,
  ) async {
    final store = _FakeConfigStore(
      const WebDavConfig(
        baseUrl: 'http://192.168.1.2:8080/dav',
        username: 'alice',
        password: 'pw',
        remotePath: 'qingka',
        enabled: true,
      ),
    );
    final syncService = _FakeSyncService(
      SyncOutcome(
        syncedAt: DateTime(2026, 2, 1, 10),
        changedLocal: false,
        changedRemote: false,
      ),
    );
    await _pump(
      tester,
      config: store.config,
      store: store,
      syncService: syncService,
      size: const Size(360, 640),
      textScale: 1.5,
      dark: true,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('自动同步'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('立即同步'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('立即同步'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('http，账号密码和同步数据会以明文传输'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('http，账号密码和同步数据会以明文传输'), findsOneWidget);
  });
}
