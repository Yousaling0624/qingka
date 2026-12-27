import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/log/add_food_screen.dart';
import '../features/log/barcode_scan_screen.dart';
import '../features/log/custom_food_list_screen.dart';
import '../features/log/custom_food_screen.dart';
import '../features/log/describe_log_screen.dart';
import '../features/log/photo_flow_screen.dart';
import '../features/settings/ai_settings_screen.dart';
import '../features/settings/backup_screen.dart';
import '../features/settings/fasting_settings_screen.dart';
import '../features/settings/health_settings_screen.dart';
import '../features/settings/local_model_screen.dart';
import '../features/settings/new_plan_screen.dart';
import '../features/settings/plans_screen.dart';
import '../features/settings/profile_screen.dart';
import '../features/settings/reminders_screen.dart';
import '../features/settings/sync_settings_screen.dart';
import '../features/settings/targets_screen.dart';
import '../features/shell/root_gate.dart';
import '../core/db/app_database.dart' show Food;
import 'providers.dart';
import 'utils/dates.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final clock = ref.watch(clockProvider);
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (context, state) => const RootGate()),
      GoRoute(
        path: '/add-food',
        builder: (context, state) {
          final now = clock();
          return AddFoodScreen(
            mealType: _mealFrom(state, now),
            day: _dayFrom(state, now),
          );
        },
      ),
      GoRoute(
        path: '/photo',
        builder: (context, state) {
          final now = clock();
          return PhotoFlowScreen(
            mealType: _mealFrom(state, now),
            day: _dayFrom(state, now),
            initialSource: _sourceFrom(state),
          );
        },
      ),
      GoRoute(
        path: '/describe',
        builder: (context, state) {
          final now = clock();
          return DescribeLogScreen(
            mealType: _mealFrom(state, now),
            day: _dayFrom(state, now),
          );
        },
      ),
      GoRoute(
        path: '/scan',
        builder: (context, state) {
          final now = clock();
          return BarcodeScanScreen(
            mealType: _mealFrom(state, now),
            day: _dayFrom(state, now),
          );
        },
      ),
      GoRoute(
        path: '/food/new',
        builder: (context, state) {
          final extra = state.extra;
          if (extra is CustomFoodDraft) {
            return CustomFoodScreen(
              existing: extra.existing,
              prefill: extra.prefill,
              barcode: extra.barcode,
              autoEstimate: extra.autoEstimate,
              autoLabel: extra.autoLabel,
              autoPhoto: extra.autoPhoto,
            );
          }
          return CustomFoodScreen(
            existing: extra is Food ? extra : null,
            barcode: state.uri.queryParameters['barcode'],
          );
        },
      ),
      GoRoute(
        path: '/food/manage',
        builder: (context, state) => const CustomFoodListScreen(),
      ),
      GoRoute(
        path: '/settings/profile',
        builder: (context, state) => const ProfileScreen(),
      ),
      GoRoute(
        path: '/settings/targets',
        builder: (context, state) => const TargetsScreen(),
      ),
      GoRoute(
        path: '/settings/plans',
        builder: (context, state) => const PlansScreen(),
      ),
      GoRoute(
        path: '/settings/plans/new',
        builder: (context, state) => const NewPlanScreen(),
      ),
      GoRoute(
        path: '/settings/ai',
        builder: (context, state) => const AiSettingsScreen(),
      ),
      GoRoute(
        path: '/settings/ai/local',
        builder: (context, state) => const LocalModelScreen(),
      ),
      GoRoute(
        path: '/settings/health',
        builder: (context, state) => const HealthSettingsScreen(),
      ),
      GoRoute(
        path: '/settings/fasting',
        builder: (context, state) => const FastingSettingsScreen(),
      ),
      GoRoute(
        path: '/settings/reminders',
        builder: (context, state) => const RemindersScreen(),
      ),
      GoRoute(
        path: '/settings/backup',
        builder: (context, state) => const BackupScreen(),
      ),
      GoRoute(
        path: '/settings/sync',
        builder: (context, state) => const SyncSettingsScreen(),
      ),
    ],
  );
});

String _mealFrom(GoRouterState state, DateTime now) {
  final raw = state.uri.queryParameters['meal'];
  if (raw != null &&
      const {'breakfast', 'lunch', 'dinner', 'snack'}.contains(raw)) {
    return raw;
  }
  return mealTypeForTime(now);
}

DateTime _dayFrom(GoRouterState state, DateTime now) {
  final raw = state.uri.queryParameters['day'];
  final parsed = raw == null ? null : DateTime.tryParse(raw);
  return parsed == null ? startOfDay(now) : startOfDay(parsed);
}

String? _sourceFrom(GoRouterState state) {
  final raw = state.uri.queryParameters['source'];
  return raw == 'camera' || raw == 'gallery' ? raw : null;
}
