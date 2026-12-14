import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/log/add_food_screen.dart';
import '../features/log/barcode_scan_screen.dart';
import '../features/log/custom_food_list_screen.dart';
import '../features/log/custom_food_screen.dart';
import '../features/log/photo_flow_screen.dart';
import '../features/log/recipe_editor_screen.dart';
import '../features/log/recipe_list_screen.dart';
import '../features/settings/ai_settings_screen.dart';
import '../features/settings/backup_screen.dart';
import '../features/settings/fasting_settings_screen.dart';
import '../features/settings/health_settings_screen.dart';
import '../features/settings/profile_screen.dart';
import '../features/settings/reminders_screen.dart';
import '../features/settings/targets_screen.dart';
import '../features/settings/webdav_settings_screen.dart';
import '../features/shell/root_gate.dart';
import '../core/db/app_database.dart' show Food, Recipe;
import 'utils/dates.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (context, state) => const RootGate()),
      GoRoute(
        path: '/add-food',
        builder: (context, state) =>
            AddFoodScreen(mealType: _mealFrom(state), day: _dayFrom(state)),
      ),
      GoRoute(
        path: '/photo',
        builder: (context, state) => PhotoFlowScreen(
          mealType: _mealFrom(state),
          day: _dayFrom(state),
          initialSource: _sourceFrom(state),
        ),
      ),
      GoRoute(
        path: '/barcode',
        builder: (context, state) =>
            BarcodeScanScreen(mealType: _mealFrom(state), day: _dayFrom(state)),
      ),
      GoRoute(
        path: '/recipes',
        builder: (context, state) {
          final hasMeal = state.uri.queryParameters.containsKey('meal');
          final hasDay = state.uri.queryParameters.containsKey('day');
          return RecipeListScreen(
            mealType: hasMeal ? _mealFrom(state) : null,
            day: hasDay ? _dayFrom(state) : null,
          );
        },
      ),
      GoRoute(
        path: '/recipes/new',
        builder: (context, state) => const RecipeEditorScreen(),
      ),
      GoRoute(
        path: '/recipes/edit',
        builder: (context, state) => RecipeEditorScreen(
          existing: state.extra is Recipe ? state.extra as Recipe : null,
        ),
      ),
      GoRoute(
        path: '/food/new',
        builder: (context, state) => CustomFoodScreen(
          existing: state.extra is Food ? state.extra as Food : null,
          initialName: state.uri.queryParameters['name'] ?? '',
          barcode: state.uri.queryParameters['barcode'],
        ),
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
        path: '/settings/ai',
        builder: (context, state) => const AiSettingsScreen(),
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
        path: '/settings/webdav',
        builder: (context, state) => const WebDavSettingsScreen(),
      ),
    ],
  );
});

String _mealFrom(GoRouterState state) {
  final raw = state.uri.queryParameters['meal'];
  if (raw != null &&
      const {'breakfast', 'lunch', 'dinner', 'snack'}.contains(raw)) {
    return raw;
  }
  return mealTypeForTime(DateTime.now());
}

DateTime _dayFrom(GoRouterState state) {
  final raw = state.uri.queryParameters['day'];
  final parsed = raw == null ? null : DateTime.tryParse(raw);
  return parsed == null ? startOfDay(DateTime.now()) : startOfDay(parsed);
}

String? _sourceFrom(GoRouterState state) {
  final raw = state.uri.queryParameters['source'];
  return raw == 'camera' || raw == 'gallery' ? raw : null;
}
