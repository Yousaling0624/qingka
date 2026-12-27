import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/services/notification_health_service.dart';

const _huawei = 'com.huawei.health';
final _now = DateTime(2026, 1, 15, 12);

NotificationHealthItem _item(
  String text, {
  String package = _huawei,
  String title = '华为运动健康',
  DateTime? at,
}) {
  return NotificationHealthItem(
    packageName: package,
    title: title,
    text: text,
    postedAt: at ?? _now,
  );
}

NotificationHealthSample? _parse(
  String text, {
  String package = _huawei,
  DateTime? at,
  DateTime? now,
}) {
  return NotificationHealthParser.parseToday([
    _item(text, package: package, at: at),
  ], now: now ?? _now);
}

class _FakeAdapter implements NotificationHealthAdapter {
  _FakeAdapter({
    required this.platform,
    Stream<NotificationHealthPlatformState>? changes,
  }) : _changes = changes ?? const Stream.empty();

  NotificationHealthPlatformState platform;
  final Stream<NotificationHealthPlatformState> _changes;
  bool opened = false;
  bool cleared = false;
  int refreshCount = 0;
  bool? enabled;

  @override
  Future<NotificationHealthPlatformState> getState() async => platform;

  @override
  Future<bool> openSettings() async {
    opened = true;
    return true;
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    this.enabled = enabled;
  }

  @override
  Future<void> refresh() async {
    refreshCount++;
  }

  @override
  Future<void> clear() async {
    cleared = true;
  }

  @override
  Stream<NotificationHealthPlatformState> get changes => _changes;
}

void main() {
  group('NotificationHealthParser', () {
    test('parses Huawei-style activity calories and steps', () {
      final sample = _parse('今日活动热量 320 千卡，步数 8,234 步');
      expect(sample, isNotNull);
      expect(sample!.activeCalories, 320);
      expect(sample.steps, 8234);
      expect(sample.sourceLabel, '华为运动健康');
    });

    test('uses the injected clock when now is omitted', () {
      final sample = NotificationHealthParser.parseToday([
        _item('今日步数 6,600 步', at: DateTime(2026, 5, 1, 9)),
      ], clock: () => DateTime(2026, 5, 1, 12));
      expect(sample, isNotNull);
      expect(sample!.steps, 6600);
    });

    test('normalises full-width digits and punctuation', () {
      final sample = _parse('今日步数 ８，２３４ 步\n活动热量 ３２０．５ 千卡');
      expect(sample!.steps, 8234);
      expect(sample.activeCalories, 320.5);
    });

    test('keeps a steps-only notification', () {
      final sample = _parse('今天走了 9,120 步');
      expect(sample!.steps, 9120);
      expect(sample.activeCalories, 0);
    });

    test('keeps a calories-only notification', () {
      final sample = _parse('活动消耗 280 千卡');
      expect(sample!.activeCalories, 280);
      expect(sample.steps, 0);
    });

    test('accepts a bare activity label with a calorie unit', () {
      final sample = _parse('活动 320 千卡');
      expect(sample!.activeCalories, 320);
    });

    test('parses a compact Huawei steps title with bare calories', () {
      final sample = _parse('47步\n3千卡');
      expect(sample!.steps, 47);
      expect(sample.activeCalories, 3);
    });

    test('parses calories with thousands separators', () {
      final sample = _parse('活动热量 1,200 千卡');
      expect(sample!.activeCalories, 1200);
    });

    test('ignores bare target or intake calories', () {
      expect(_parse('目标 500 千卡'), isNull);
      expect(_parse('今日摄入 1,500 千卡'), isNull);
      expect(_parse('还需 300 千卡'), isNull);
    });

    test('ignores the target figure and keeps the completed figure', () {
      final sample = _parse('目标 10,000 步，已完成 8,532 步');
      expect(sample!.steps, 8532);
    });

    test('ignores a target immediately before the step label', () {
      expect(_parse('步数目标 10,000'), isNull);
    });

    test('ignores target calories but keeps consumed calories', () {
      final sample = _parse('目标消耗 500 千卡，已消耗 320 千卡');
      expect(sample!.activeCalories, 320);
    });

    test('ignores workout-session calories', () {
      expect(_parse('本次运动消耗 450 千卡'), isNull);
      expect(_parse('今日运动 30 分钟，消耗 220 千卡'), isNull);
      expect(_parse('本次运动 30 分钟，活动热量 220 千卡'), isNull);
    });

    test(
      'keeps daily totals when the same notification mentions a workout',
      () {
        final sample = _parse('今日运动 30 分钟，活动热量 320 千卡，步数 8,234 步');
        expect(sample, isNotNull);
        expect(sample!.activeCalories, 320);
        expect(sample.steps, 8234);
      },
    );

    test(
      'keeps today figure while ignoring session calories in the same text',
      () {
        final sample = _parse('运动记录：慢跑 3 公里，消耗 450 千卡，今日活动热量 320 千卡');
        expect(sample, isNotNull);
        expect(sample!.activeCalories, 320);
      },
    );

    test('ignores workout steps and keeps a separate daily step total', () {
      final sample = _parse('本次运动 6,000 步，今日步数 8,000 步');
      expect(sample, isNotNull);
      expect(sample!.steps, 8000);
    });

    test('ignores weekly summaries without a today marker', () {
      expect(_parse('本周活动热量 3,200 千卡'), isNull);
    });

    test('keeps the today part of a weekly-and-today summary', () {
      final sample = _parse('本周已走 50,000 步，今日 8,000 步');
      expect(sample!.steps, 8000);
    });

    test('ignores implausible values', () {
      expect(_parse('步数 999999 步'), isNull);
      expect(_parse('活动热量 6000 千卡'), isNull);
    });

    test('parses English notification text', () {
      final sample = _parse('Active calories 420 kcal · 8,120 steps');
      expect(sample!.activeCalories, 420);
      expect(sample.steps, 8120);
    });

    test('takes the newest value for each metric without summing', () {
      final sample = NotificationHealthParser.parseToday([
        _item('今日活动热量 300 千卡，步数 5,000 步', at: DateTime(2026, 1, 15, 10)),
        _item('今日步数 6,200 步', at: DateTime(2026, 1, 15, 11)),
      ], now: _now);
      expect(sample!.steps, 6200);
      expect(sample.activeCalories, 300);
      expect(sample.updatedAt, DateTime(2026, 1, 15, 11));
    });

    test('ignores notifications from previous days', () {
      final sample = NotificationHealthParser.parseToday([
        _item('今日步数 8,000 步', at: DateTime(2026, 1, 14, 20)),
      ], now: _now);
      expect(sample, isNull);
    });

    test('falls back to a generic label for unknown packages', () {
      final sample = _parse('今日步数 7,000 步', package: 'com.example.health');
      expect(sample!.sourceLabel, '健康通知');
    });

    test('labels OPPO and OnePlus health notifications', () {
      expect(
        _parse('今日步数 7,000 步', package: 'com.heytap.health')!.sourceLabel,
        'OPPO 健康',
      );
      expect(
        _parse(
          'Today 7,000 steps',
          package: 'com.oneplus.health.international',
        )!.sourceLabel,
        'OnePlus 健康',
      );
    });

    test('native allow-list accepts every Dart notification source', () {
      final store = File(
        'android/app/src/main/kotlin/com/yousa/qingka/NotificationHealthStore.kt',
      ).readAsStringSync();
      for (final package in notificationHealthSourceLabels.keys) {
        expect(store, contains('"$package"'));
      }
    });
  });

  group('NotificationHealthService', () {
    test('loads parsed today values when access is granted', () async {
      final adapter = _FakeAdapter(
        platform: NotificationHealthPlatformState(
          supported: true,
          accessGranted: true,
          items: [_item('今日活动热量 310 千卡，步数 7,200 步')],
        ),
      );
      final service = NotificationHealthService(
        adapter: adapter,
        clock: () => _now,
      );
      final state = await service.load();
      expect(state.supported, isTrue);
      expect(state.accessGranted, isTrue);
      expect(state.isReady, isTrue);
      expect(state.today!.activeCalories, 310);
      expect(state.today!.steps, 7200);
    });

    test('does not parse when notification access is denied', () async {
      final adapter = _FakeAdapter(
        platform: NotificationHealthPlatformState(
          supported: true,
          accessGranted: false,
          items: [_item('今日活动热量 310 千卡')],
        ),
      );
      final service = NotificationHealthService(
        adapter: adapter,
        clock: () => _now,
      );
      final state = await service.load();
      expect(state.accessGranted, isFalse);
      expect(state.today, isNull);
    });

    test('unsupported platforms report a quiet unsupported state', () async {
      final service = NotificationHealthService(
        adapter: _FakeAdapter(
          platform: NotificationHealthPlatformState.unsupported,
        ),
      );
      final state = await service.load();
      expect(state.supported, isFalse);
      expect(state.today, isNull);
    });

    test('watch emits the initial state and later updates', () async {
      final controller = StreamController<NotificationHealthPlatformState>();
      final adapter = _FakeAdapter(
        platform: NotificationHealthPlatformState(
          supported: true,
          accessGranted: true,
          items: [_item('今日步数 5,000 步')],
        ),
        changes: controller.stream,
      );
      final service = NotificationHealthService(
        adapter: adapter,
        clock: () => _now,
      );
      controller.add(
        NotificationHealthPlatformState(
          supported: true,
          accessGranted: true,
          items: [_item('今日步数 6,500 步')],
        ),
      );
      final states = await service.watch(enabled: true).take(2).toList();
      expect(states.first.today!.steps, 5000);
      expect(states.last.today!.steps, 6500);
      expect(adapter.enabled, isTrue);
      await controller.close();
    });

    test('watch mirrors a disabled toggle to native storage', () async {
      final adapter = _FakeAdapter(
        platform: NotificationHealthPlatformState.unsupported,
      );
      final service = NotificationHealthService(adapter: adapter);
      await service.watch(enabled: false).take(1).toList();
      expect(adapter.enabled, isFalse);
    });

    test('delegates settings and clear actions', () async {
      final adapter = _FakeAdapter(
        platform: NotificationHealthPlatformState.unsupported,
      );
      final service = NotificationHealthService(adapter: adapter);
      expect(await service.openSettings(), isTrue);
      await service.clear();
      expect(adapter.opened, isTrue);
      expect(adapter.cleared, isTrue);
    });

    test('refresh re-captures native notifications before loading', () async {
      final adapter = _FakeAdapter(
        platform: NotificationHealthPlatformState(
          supported: true,
          accessGranted: true,
          items: [_item('今日步数 5,000 步')],
        ),
      );
      final service = NotificationHealthService(
        adapter: adapter,
        clock: () => _now,
      );

      adapter.platform = NotificationHealthPlatformState(
        supported: true,
        accessGranted: true,
        items: [_item('今日步数 6,200 步')],
      );
      final state = await service.refresh();

      expect(adapter.refreshCount, 1);
      expect(state.today!.steps, 6200);
    });
  });
}
