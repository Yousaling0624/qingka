import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart' show Color, ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/meal_combos.dart';
import 'db/app_database.dart';
import 'models/local_model.dart';
import 'models/models.dart';
import 'models/period_report.dart';
import 'models/reminders.dart';
import 'models/trend_advice.dart';
import 'services/ai_recommendation_service.dart';
import 'services/ai_service.dart';
import 'services/ai_target_service.dart';
import 'services/app_startup_service.dart';
import 'services/backup_service.dart';
import 'services/barcode_food_service.dart';
import 'services/daily_copy_service.dart';
import 'services/describe_log_service.dart';
import 'services/food_library_service.dart';
import 'services/health_service.dart';
import 'services/home_widget_service.dart';
import 'services/local_model_service.dart';
import 'services/online_food_search_service.dart';
import 'services/milestone_service.dart';
import 'services/notification_health_service.dart';
import 'services/photo_crop_service.dart';
import 'services/recommendation_engine.dart';
import 'services/reminder_service.dart';
import 'services/training_export_service.dart';
import 'services/trend_advice_service.dart';
import 'services/weight_log_service.dart';
import 'services/weight_plan_service.dart';
import 'services/webdav_client.dart';
import 'services/webdav_config.dart';
import 'services/webdav_sync_service.dart';
import 'services/sync_base_store.dart';
import 'theme/ui_preferences.dart';
import 'utils/dates.dart';
import 'utils/food_history.dart';
import 'utils/milestones.dart';
import 'utils/nutrition.dart';
import 'utils/streak.dart';

final uiPreferencesStoreProvider = Provider<UiPreferencesStore>((ref) {
  // main.dart overrides this with a SharedPreferences-backed store.
  return UiPreferencesStore.memory();
});

class UiPreferencesNotifier extends Notifier<UiPreferences> {
  @override
  UiPreferences build() => ref.read(uiPreferencesStoreProvider).load();

  Future<void> setThemeMode(ThemeMode mode) async {
    if (state.themeMode == mode) return;
    state = state.copyWith(themeMode: mode);
    await ref.read(uiPreferencesStoreProvider).saveThemeMode(mode);
  }

  Future<void> setAccent({required String id, required Color seed}) async {
    state = state.copyWith(accentId: id, accentSeed: seed);
    await ref.read(uiPreferencesStoreProvider).saveAccent(id, seed);
  }
}

final uiPreferencesProvider =
    NotifierProvider<UiPreferencesNotifier, UiPreferences>(
      UiPreferencesNotifier.new,
    );

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(() {
    db.close();
  });
  return db;
});

/// On-device GGUF model service. Deliberately lazy: constructing or watching
/// it touches neither the database nor path_provider until [initialize] runs.
final localModelServiceProvider = Provider<LocalModelService>((ref) {
  final service = LocalModelService(getDb: () => ref.read(databaseProvider));
  ref.onDispose(service.dispose);
  return service;
});

class LocalModelNotifier extends Notifier<LocalModelState> {
  LocalModelService get _service => ref.read(localModelServiceProvider);

  @override
  LocalModelState build() {
    final service = ref.watch(localModelServiceProvider);
    void sync() => state = service.state;
    service.addListener(sync);
    ref.onDispose(() => service.removeListener(sync));
    return service.state;
  }

  Future<void> initialize() => _service.initialize();

  Future<void> selectTier(LocalModelTier tier) => _service.selectTier(tier);

  Future<void> download(LocalModelTier tier) => _service.download(tier);

  Future<void> setDownloadSource(LocalModelDownloadSource source) =>
      _service.setDownloadSource(source);

  Future<void> setAccelerator(LocalModelAccelerator accelerator) =>
      _service.setAccelerator(accelerator);

  Future<void> setPerformanceMode(LocalModelPerformanceMode mode) =>
      _service.setPerformanceMode(mode);

  Future<void> adaptNpu() => _service.adaptNpu();

  Future<void> importNpuLibrary(LocalNpuLibraryImport source) =>
      _service.importNpuLibrary(source);

  Future<void> removeNpuLibrary() => _service.removeNpuLibrary();

  Future<void> importLora(LocalLoraImport source) =>
      _service.importLora(source);

  Future<void> downloadLoraPreset(LocalLoraPreset preset) =>
      _service.downloadLoraPreset(preset);

  Future<void> setLoraEnabled(bool enabled) => _service.setLoraEnabled(enabled);

  Future<void> setLoraScale(double scale) => _service.setLoraScale(scale);

  Future<void> removeLora() => _service.removeLora();

  void cancelDownload() => _service.cancelDownload();

  Future<void> deleteTier(LocalModelTier tier) => _service.deleteTier(tier);

  Future<void> unload() => _service.unload();

  Future<void> resetAll() => _service.resetAll();
}

final localModelProvider =
    NotifierProvider<LocalModelNotifier, LocalModelState>(
      LocalModelNotifier.new,
    );

final aiServiceProvider = Provider<AiService>((ref) {
  return AiService(localModel: ref.watch(localModelServiceProvider));
});

final onlineFoodSearchServiceProvider = Provider<OnlineFoodSearchService>((
  ref,
) {
  return OnlineFoodSearchService();
});

final foodLibraryServiceProvider = Provider<FoodLibraryService>((ref) {
  return FoodLibraryService(
    ref.watch(databaseProvider),
    ref.watch(aiServiceProvider),
  );
});

final barcodeFoodServiceProvider = Provider<BarcodeFoodService>((ref) {
  final db = ref.watch(databaseProvider);
  final ai = ref.watch(aiServiceProvider);
  return BarcodeFoodService(
    db,
    foodLibrary: ref.watch(foodLibraryServiceProvider),
    aiConfigLoader: () => ai.loadConfig(db),
    clock: ref.watch(clockProvider),
  );
});

final describeLogServiceProvider = Provider<DescribeLogService>((ref) {
  return DescribeLogService(
    ref.watch(databaseProvider),
    ref.watch(aiServiceProvider),
  );
});

final photoCropServiceProvider = Provider<PhotoCropService>(
  (ref) => PhotoCropService(clock: ref.watch(clockProvider)),
);

final seedProvider = FutureProvider<void>((ref) async {
  final db = ref.watch(databaseProvider);
  await AppStartupService(db, clock: ref.watch(clockProvider)).run();
});

final profileProvider = StreamProvider<Profile?>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchProfile();
});

final targetsProvider = StreamProvider<Target?>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchLatestTarget();
});

final weightPlanServiceProvider = Provider<WeightPlanService>((ref) {
  return WeightPlanService(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

final weightPlansProvider = StreamProvider<List<WeightPlan>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchWeightPlans();
});

final activePlanProvider = StreamProvider<WeightPlan?>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchActivePlan();
});

final settingsProvider = StreamProvider<Map<String, String>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllSettings();
});

/// User's planned daily calorie deficit.
///
/// An explicitly saved value wins (0 means "no planned deficit"). Existing
/// installs that predate the field derive it from their weekly weight-loss
/// rate, so the home budget does not silently jump to maintenance.
final plannedDeficitProvider = Provider<double>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  final raw = settings[SettingsKeys.fixedDeficit];
  if (raw != null && raw.trim().isNotEmpty) {
    final parsed = double.tryParse(raw.trim());
    if (parsed == null || !parsed.isFinite) return 0;
    return parsed.clamp(0.0, 1000.0).toDouble();
  }
  final profile = ref.watch(profileProvider).value;
  if (profile == null) return 0;
  final derived = NutritionMath.dailyDeficitFromWeeklyRate(
    profile.weeklyRateKg,
  );
  if (!derived.isFinite || derived <= 0) return 0;
  return derived.clamp(0.0, 1000.0).toDouble();
});

final onboardingDoneProvider = Provider<bool>((ref) {
  final profile = ref.watch(profileProvider).value;
  return profile?.onboardingDone ?? false;
});

final macroTargetsProvider = Provider<MacroTargets?>((ref) {
  final target = ref.watch(targetsProvider).value;
  if (target == null) return null;
  final stored = MacroTargets(
    calories: target.calories,
    proteinG: target.proteinG,
    fatG: target.fatG,
    carbsG: target.carbsG,
    sodiumMg: target.sodiumMg,
  );
  // The home card's calorie target is the live budget (BMR + 7-day average
  // activity - deficit). Keep the macro grams on the same calorie budget so
  // the rings and the AI meal allocation never show a different total.
  final budget = ref.watch(dailyEnergyBudgetProvider);
  if (budget == null) return stored;
  return NutritionMath.scaleMacros(stored, budget.calorieBudget.round());
});

/// Injectable wall clock for date-boundary logic and deterministic tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class SelectedDayNotifier extends Notifier<DateTime> {
  late DateTime _lastToday;

  @override
  DateTime build() {
    final today = startOfDay(ref.read(clockProvider)());
    _lastToday = today;
    return today;
  }

  void select(DateTime day) => state = startOfDay(day);

  void today() {
    _lastToday = startOfDay(ref.read(clockProvider)());
    state = _lastToday;
  }

  /// Moves the selection to the new day at midnight, but only when the user
  /// was already looking at "today". Browsing a past day is left untouched.
  void rollOver(DateTime now) {
    final today = startOfDay(now);
    if (isSameDay(state, _lastToday) && !isSameDay(today, _lastToday)) {
      state = today;
    }
    _lastToday = today;
  }
}

final selectedDayProvider = NotifierProvider<SelectedDayNotifier, DateTime>(
  SelectedDayNotifier.new,
);

final nowProvider = StreamProvider<DateTime>((ref) {
  final clock = ref.watch(clockProvider);
  return Stream<DateTime>.periodic(const Duration(seconds: 20), (_) => clock());
});

/// Hour-bucketed clock. The 20-second [nowProvider] tick rebuilds dependents
/// only when the hour changes, so fallback copy and meal boundaries stay
/// correct without churning network providers every tick.
final clockHourProvider = Provider<DateTime>((ref) {
  final now = ref.watch(nowProvider).value ?? ref.watch(clockProvider)();
  return DateTime(now.year, now.month, now.day, now.hour);
});

final mealTypeProvider = Provider<String>((ref) {
  return mealTypeForTime(ref.watch(clockHourProvider));
});

final todayEntriesProvider = StreamProvider<List<MealEntry>>((ref) {
  final db = ref.watch(databaseProvider);
  final day = ref.watch(selectedDayProvider);
  return db.watchEntriesForDay(day);
});

/// Entries logged on the calendar day before the currently selected day.
/// Drives the "复制前一天的记录" action on the log screen.
final previousDayEntriesProvider = StreamProvider<List<MealEntry>>((ref) {
  final db = ref.watch(databaseProvider);
  final day = ref.watch(selectedDayProvider);
  final previous = DateTime(day.year, day.month, day.day - 1);
  return db.watchEntriesForDay(previous);
});

/// Recent and frequent foods from the last 60 days, used by the add-food
/// screen shortcuts. Invalidate after changing the foods table.
final foodHistoryProvider = StreamProvider<FoodHistory>((ref) {
  final db = ref.watch(databaseProvider);
  final now = ref.watch(clockProvider)();
  final start = DateTime(now.year, now.month, now.day - 59);
  final end = DateTime(now.year, now.month, now.day + 1);
  return db.watchEntriesBetween(start, end).asyncMap((entries) async {
    // Only foods referenced by recent entries can appear in the history; avoid
    // loading the whole food library on every entry change.
    final ids = <String>{
      for (final entry in entries)
        if (entry.foodId != null && entry.foodId!.isNotEmpty) entry.foodId!,
    };
    if (ids.isEmpty) return FoodHistory.empty;
    final foods = await db.getFoodsByIds(ids);
    return buildFoodHistory(entries: entries, foods: foods);
  });
});

final dayTotalsProvider = Provider<DayTotals>((ref) {
  final entries = ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
  return DayTotals.fromEntries(entries);
});

/// Stored health sample for the day selected on the log tab.
///
/// Past days must use the activity recorded on that day; reading today's live
/// summary would replace every historical target with today's budget.
final selectedDayHealthSampleProvider = StreamProvider<HealthSample?>((ref) {
  final db = ref.watch(databaseProvider);
  final day = ref.watch(selectedDayProvider);
  return db
      .watchHealthSample(day)
      .map(
        (sample) => sample?.source == HealthSampleSource.demo ? null : sample,
      );
});

/// The single source of truth for "还可吃" and the selected day's calorie
/// budget.
///
/// Today uses the live health summary and activity fallback shown on the home
/// card. Past days use the health sample stored for that calendar day (with
/// the same fallback and profile BMR as the trends summary), so browsing
/// history never substitutes today's activity for the selected day's.
final dailyEnergyBudgetProvider = Provider<DailyEnergyBudget?>((ref) {
  final profile = ref.watch(profileProvider).value;
  if (profile == null) return null;
  final selectedDay = ref.watch(selectedDayProvider);
  final now = ref.watch(clockProvider)();
  final today = startOfDay(now);
  final average = ref.watch(sevenDayAverageProvider).value ?? 0;
  final plannedDeficit = ref.watch(plannedDeficitProvider);
  final intake = ref.watch(dayTotalsProvider).calories;
  if (isSameDay(selectedDay, today)) {
    final health = ref.watch(todayHealthProvider).value;
    return _dailyEnergyBudget(
      profile: profile,
      health: health,
      sevenDayAverage: average,
      plannedDeficit: plannedDeficit,
      intake: intake,
      now: now,
    );
  }
  final sample = ref.watch(selectedDayHealthSampleProvider).value;
  return _historicalEnergyBudget(
    profile: profile,
    sample: sample,
    sevenDayAverage: average,
    plannedDeficit: plannedDeficit,
    intake: intake,
    now: now,
  );
});

double _formulaBmr(Profile profile, {required DateTime now}) =>
    NutritionMath.bmr(
      sex: profile.sex,
      weightKg: profile.weightKg,
      heightCm: profile.heightCm,
      age: NutritionMath.ageFromBirthYear(profile.birthYear, now: now),
    );

double _plannedActiveCalories({
  required Profile profile,
  required double sevenDayAverage,
}) {
  return sevenDayAverage > 0
      ? sevenDayAverage
      : NutritionMath.estimatedActiveCalories(profile.activityLevel);
}

DailyEnergyBudget _historicalEnergyBudget({
  required Profile profile,
  required HealthSample? sample,
  required double sevenDayAverage,
  required double plannedDeficit,
  required double intake,
  required DateTime now,
}) {
  final fallbackActive = _plannedActiveCalories(
    profile: profile,
    sevenDayAverage: sevenDayAverage,
  );
  return DailyEnergyBudget(
    bmr: _formulaBmr(profile, now: now),
    activeCalories: sample?.activeCalories ?? fallbackActive,
    plannedDeficit: plannedDeficit,
    intake: intake,
    sex: profile.sex,
  );
}

DailyEnergyBudget _dailyEnergyBudget({
  required Profile profile,
  required HealthSummary? health,
  required double sevenDayAverage,
  required double plannedDeficit,
  required double intake,
  required DateTime now,
}) {
  // The daily target uses the past seven-day average activity, not today's
  // partial-day reading: a morning sync of a few kcal must not collapse the
  // target onto BMR and diverge from the AI/local target plan. Before any
  // complete day exists (first day), fall back to the profile activity level.
  final targetActive = _plannedActiveCalories(
    profile: profile,
    sevenDayAverage: sevenDayAverage,
  );
  // Health Connect's BMR record (when the user has granted it) is the best
  // available measurement; fall back to Mifflin-St Jeor otherwise.
  final bmr = health?.hasBasalCalories == true
      ? health!.basalCalories!
      : _formulaBmr(profile, now: now);
  return DailyEnergyBudget(
    bmr: bmr,
    activeCalories: targetActive,
    plannedDeficit: plannedDeficit,
    intake: intake,
    sex: profile.sex,
  );
}

/// Today's real entries regardless of which day the log tab is browsing.
final todayActualEntriesProvider = StreamProvider<List<MealEntry>>((ref) {
  final db = ref.watch(databaseProvider);
  // Hourly tick so the widget rolls over to the new day at midnight.
  final clock = ref.watch(clockHourProvider);
  final today = startOfDay(clock);
  return db.watchEntriesForDay(today);
});

/// Snapshot pushed to the Android home-screen widget. Null until a profile
/// exists, so a fresh install leaves the widget in its "打开轻卡" state.
final homeWidgetPayloadProvider = Provider<HomeWidgetPayload?>((ref) {
  final profile = ref.watch(profileProvider).value;
  if (profile == null) return null;
  final health = ref.watch(todayHealthProvider).value;
  final average = ref.watch(sevenDayAverageProvider).value ?? 0;
  final entries =
      ref.watch(todayActualEntriesProvider).value ?? const <MealEntry>[];
  final now = ref.watch(clockProvider)();
  final totals = DayTotals.fromEntries(entries);
  final budget = _dailyEnergyBudget(
    profile: profile,
    health: health,
    sevenDayAverage: average,
    plannedDeficit: ref.watch(plannedDeficitProvider),
    intake: totals.calories,
    now: now,
  );
  // Watch the hour bucket so the day boundary refreshes the snapshot, but
  // stamp the payload with the real clock time of this rebuild.
  ref.watch(clockHourProvider);
  return buildHomeWidgetPayload(budget: budget, totals: totals, now: now);
});

final homeWidgetServiceProvider = Provider<HomeWidgetService>((ref) {
  return const HomeWidgetService();
});

final healthDemoProvider = Provider<bool>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  return settings[SettingsKeys.demoHealth] != 'false';
});

final notificationHealthServiceProvider = Provider<NotificationHealthService>(
  (ref) => NotificationHealthService(clock: ref.watch(clockProvider)),
);

/// In-app switch for reading health notifications. Defaults on until the
/// settings stream loads, matching the onboarding default.
final notificationHealthEnabledProvider = Provider<bool>((ref) {
  final settings = ref.watch(settingsProvider).value;
  return settings == null ||
      settings[SettingsKeys.notificationHealthEnabled] != 'false';
});

/// Live notification state: an initial read followed by updates from the
/// Android listener service. Unsupported platforms resolve to an unsupported
/// state instead of erroring.
///
/// The in-app toggle is mirrored to native storage here so turning it off
/// actually stops capture instead of only hiding the parsed values.
final notificationHealthStateProvider = StreamProvider<NotificationHealthState>(
  (ref) {
    final settings = ref.watch(settingsProvider).value;
    final enabled = settings == null
        ? null
        : settings[SettingsKeys.notificationHealthEnabled] != 'false';
    return ref.watch(notificationHealthServiceProvider).watch(enabled: enabled);
  },
);

final healthServiceProvider = Provider<HealthService>((ref) {
  return HealthService(
    ref.watch(databaseProvider),
    notificationHealth: ref.watch(notificationHealthServiceProvider),
    clock: ref.watch(clockProvider),
  );
});

final todayHealthProvider = FutureProvider<HealthSummary>((ref) async {
  final demo = ref.watch(healthDemoProvider);
  // Rebuild when the notification toggle changes so a disabled source stops
  // contributing to the home card immediately.
  ref.watch(notificationHealthEnabledProvider);
  final service = ref.watch(healthServiceProvider);
  return service.fetchToday(demo: demo);
});

/// Health Connect permission/connection state, used by the health settings
/// page even while the home card is showing demo numbers or notification data.
/// Never requests authorization and never falls back to notifications.
final healthStatusProvider = FutureProvider<HealthSummary>((ref) async {
  return ref.watch(healthServiceProvider).fetchHealthConnectStatus();
});

final sevenDayAverageProvider = FutureProvider<double>((ref) async {
  // Today's notification sample is written by todayHealthProvider; rebuild the
  // average after that write so trends see the same number as the home card.
  ref.watch(todayHealthProvider);
  final service = ref.watch(healthServiceProvider);
  return service.sevenDayAverageActiveCalories();
});

final fastingPlanProvider = Provider<FastingPlan>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  final enabled = settings[SettingsKeys.fastingEnabled] != 'false';
  final start =
      int.tryParse(settings[SettingsKeys.fastingStartHour] ?? '') ?? 12;
  if (start < 0 || start > 23) return FastingPlan.defaults;
  return FastingPlan(
    enabled: enabled,
    startHour: start,
    mealPlan: FastingMealPlan.fromStorage(
      settings[SettingsKeys.fastingMealPlan],
    ),
  );
});

final fastingStatusProvider = Provider<FastingStatus>((ref) {
  final plan = ref.watch(fastingPlanProvider);
  final now = ref.watch(nowProvider).value ?? ref.watch(clockProvider)();
  return plan.status(now);
});

final reminderSettingsProvider = Provider<ReminderSettings>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  return ReminderSettings.fromSettings(settings);
});

final reminderServiceProvider = Provider<ReminderService>((ref) {
  return ReminderService(
    LocalNotificationBackend(clock: ref.watch(clockProvider)),
  );
});

class ReminderSyncState {
  const ReminderSyncState({this.syncing = false, this.error});

  final bool syncing;
  final String? error;
}

class ReminderSyncNotifier extends Notifier<ReminderSyncState> {
  @override
  ReminderSyncState build() => const ReminderSyncState();

  Future<void> sync({
    required ReminderSettings settings,
    required FastingPlan fastingPlan,
  }) async {
    state = const ReminderSyncState(syncing: true);
    final result = await ref
        .read(reminderServiceProvider)
        .sync(settings: settings, fastingPlan: fastingPlan);
    state = ReminderSyncState(error: result.ok ? null : result.message);
  }
}

final reminderSyncProvider =
    NotifierProvider<ReminderSyncNotifier, ReminderSyncState>(
      ReminderSyncNotifier.new,
    );

final reminderSettingsStoreProvider = Provider<ReminderSettingsStore>((ref) {
  return DbReminderSettingsStore(ref.watch(databaseProvider));
});

/// Changes only when the reminder schedule (or the fasting window it follows)
/// changes, so unrelated settings writes do not re-post alarms.
final reminderSignatureProvider = Provider<String>((ref) {
  final settings = ref.watch(reminderSettingsProvider);
  final plan = ref.watch(fastingPlanProvider);
  return '${settings.scheduleSignature}#${plan.enabled ? 1 : 0}'
      '|${plan.startHour}|${plan.endHour}';
});

final reminderPermissionProvider = FutureProvider<bool>((ref) async {
  return ref.watch(reminderServiceProvider).notificationsEnabled();
});

final preferencesAvoidProvider = Provider<Set<String>>((ref) {
  final settings = ref.watch(settingsProvider).value ?? const {};
  final raw = settings[SettingsKeys.preferencesAvoid] ?? '';
  return raw
      .split(RegExp(r'[,，、\s]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet();
});

class FoodSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String query) => state = query;
}

final foodSearchQueryProvider =
    NotifierProvider<FoodSearchQueryNotifier, String>(
      FoodSearchQueryNotifier.new,
    );

final foodSearchResultsProvider = StreamProvider<List<Food>>((ref) {
  final db = ref.watch(databaseProvider);
  final query = ref.watch(foodSearchQueryProvider);
  // Alias/keyword hits such as "猪排饭" or "番茄蛋饭" should surface the
  // canonical whole-meal row, not only rows whose name contains the text.
  final comboNames = MealComboLibrary.searchNames(query);
  return db.watchFoods(query: query, alsoNames: comboNames);
});

final foodsProvider = FutureProvider<List<Food>>((ref) async {
  final db = ref.watch(databaseProvider);
  return db.getAllFoods();
});

/// Foods managed from 「我的食物」: user-created rows and AI-recognized rows.
final manageableFoodsProvider = StreamProvider<List<Food>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchManageableFoods();
});

class RecommendationSeedNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void shuffle() => state++;
}

final recommendationSeedProvider =
    NotifierProvider<RecommendationSeedNotifier, int>(
      RecommendationSeedNotifier.new,
    );

final aiRecommendationServiceProvider = Provider<AiRecommendationService>((
  ref,
) {
  return AiRecommendationService(ref.watch(aiServiceProvider));
});

final targetPlanServiceProvider = Provider<TargetPlanService>((ref) {
  return TargetPlanService(
    cache: SettingsTargetCache(ref.watch(databaseProvider)),
    ai: ref.watch(aiServiceProvider),
    clock: ref.watch(clockProvider),
  );
});

final recommendationsProvider = FutureProvider<RecommendationResult>((
  ref,
) async {
  final targets = ref.watch(macroTargetsProvider);
  if (targets == null) return RecommendationResult.empty;
  final budget = ref.watch(dailyEnergyBudgetProvider);
  final effectiveTargets = budget == null
      ? targets
      : MacroTargets(
          calories: budget.calorieBudget.round(),
          proteinG: targets.proteinG,
          fatG: targets.fatG,
          carbsG: targets.carbsG,
          sodiumMg: targets.sodiumMg,
        );
  final foods = await ref.watch(foodsProvider.future);
  final totals = ref.watch(dayTotalsProvider);
  final entries = ref.watch(todayEntriesProvider).value ?? const <MealEntry>[];
  final loggedMeals = {for (final entry in entries) entry.mealType};
  final seed = ref.watch(recommendationSeedProvider);
  final avoid = ref.watch(preferencesAvoidProvider);
  // Rebuild only when the meal bucket changes, never on every clock tick.
  ref.watch(mealTypeProvider);
  final now = ref.watch(clockProvider)();

  List<MealRecommendation> buildLocal() => const RecommendationEngine().build(
    foods: foods,
    totals: totals,
    targets: effectiveTargets,
    now: now,
    seed: seed,
    avoid: avoid,
    loggedMeals: loggedMeals,
  );

  final config = ref.watch(aiConfigProvider).value;
  if (config == null || !config.isChatReady) {
    return RecommendationResult(recommendations: buildLocal());
  }

  final outcome = await ref
      .watch(aiRecommendationServiceProvider)
      .recommend(
        config: config,
        foods: foods,
        totals: totals,
        targets: effectiveTargets,
        now: now,
        seed: seed,
        avoid: avoid,
        loggedMeals: loggedMeals,
      );
  final aiRecommendations = outcome.recommendations;
  if (aiRecommendations != null && aiRecommendations.isNotEmpty) {
    return RecommendationResult(
      recommendations: aiRecommendations,
      fromAi: true,
    );
  }
  return RecommendationResult(
    recommendations: buildLocal(),
    aiError: outcome.error,
  );
});

final weightLogsProvider = StreamProvider<List<WeightLog>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchWeightLogs();
});

final weightLogServiceProvider = Provider<WeightLogService>((ref) {
  return WeightLogService(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

final milestoneServiceProvider = Provider<MilestoneService>((ref) {
  return MilestoneService(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

final goalMilestonesProvider = StreamProvider<List<GoalMilestone>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchGoalMilestones();
});

final allMealEntriesProvider = StreamProvider<List<MealEntry>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllMealEntries();
});

/// Goal progress and unlocked weight milestones for the trends page.
final weightGoalProgressProvider = Provider<WeightGoalProgress>((ref) {
  final profile = ref.watch(profileProvider).value;
  final plan = ref.watch(activePlanProvider).value;
  final allLogs = ref.watch(weightLogsProvider).value ?? const <WeightLog>[];
  final logs = plan == null
      ? allLogs
      : allLogs
            .where((log) => !log.loggedAt.isBefore(startOfDay(plan.startAt)))
            .toList();
  final stored =
      ref.watch(goalMilestonesProvider).value ?? const <GoalMilestone>[];
  return buildWeightGoalProgress(
    logs: logs,
    goalWeightKg: plan?.goalWeightKg ?? profile?.goalWeightKg,
    fallbackWeightKg: profile?.weightKg,
    startWeightKg: plan?.startWeightKg,
    stored: stored,
    now: ref.watch(clockProvider)(),
  );
});

/// Consecutive days with at least one meal entry or weight log.
final logStreakProvider = Provider<LogStreak>((ref) {
  final entries =
      ref.watch(allMealEntriesProvider).value ?? const <MealEntry>[];
  final weights = ref.watch(weightLogsProvider).value ?? const <WeightLog>[];
  return computeLogStreak(
    times: [
      for (final entry in entries) entry.eatenAt,
      for (final weight in weights) weight.loggedAt,
    ],
    now: ref.watch(clockProvider)(),
  );
});

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

final trainingExportServiceProvider = Provider<TrainingExportService>((ref) {
  return TrainingExportService(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  );
});

final webDavConfigStoreProvider = Provider<WebDavConfigStore>((ref) {
  return WebDavConfigStore(db: ref.watch(databaseProvider));
});

final webDavConfigProvider = FutureProvider<WebDavConfig>((ref) async {
  return ref.watch(webDavConfigStoreProvider).load();
});

final webDavClientProvider = Provider<WebDavClient>((ref) => WebDavClient());

final syncBaseStoreProvider = Provider<SyncBaseStore>((ref) {
  return FileSyncBaseStore();
});

final webDavSyncServiceProvider = Provider<WebDavSyncService>((ref) {
  final db = ref.watch(databaseProvider);
  final clock = ref.watch(clockProvider);
  return WebDavSyncService(
    db: db,
    backup: BackupService(db, clock: clock),
    client: ref.watch(webDavClientProvider),
    baseStore: ref.watch(syncBaseStoreProvider),
    clock: clock,
  );
});

class WebDavSyncState {
  const WebDavSyncState({this.syncing = false, this.lastOutcome, this.error});

  final bool syncing;
  final SyncOutcome? lastOutcome;
  final String? error;
}

class WebDavSyncNotifier extends Notifier<WebDavSyncState> {
  @override
  WebDavSyncState build() => const WebDavSyncState();

  Future<SyncOutcome?> syncNow({bool manual = true}) async {
    if (state.syncing) return null;
    WebDavConfig config;
    try {
      config = await ref.read(webDavConfigProvider.future);
    } catch (e) {
      if (manual) {
        state = WebDavSyncState(
          lastOutcome: state.lastOutcome,
          error: '读取同步配置失败：$e',
        );
      }
      return null;
    }
    if (!config.isConfigured) {
      if (manual) {
        state = WebDavSyncState(
          lastOutcome: state.lastOutcome,
          error: '请先填写并保存 WebDAV 配置',
        );
      }
      return null;
    }
    if (!manual && !config.enabled) return null;

    state = WebDavSyncState(syncing: true, lastOutcome: state.lastOutcome);
    try {
      final outcome = await ref.read(webDavSyncServiceProvider).sync(config);
      if (outcome.changedLocal) _invalidateSyncedData();
      ref.invalidate(settingsProvider);
      state = WebDavSyncState(lastOutcome: outcome);
      return outcome;
    } on WebDavException catch (e) {
      state = WebDavSyncState(lastOutcome: state.lastOutcome, error: e.message);
      return null;
    } catch (e) {
      state = WebDavSyncState(lastOutcome: state.lastOutcome, error: '同步失败：$e');
      return null;
    }
  }

  void _invalidateSyncedData() {
    ref.invalidate(profileProvider);
    ref.invalidate(targetsProvider);
    ref.invalidate(weightPlansProvider);
    ref.invalidate(activePlanProvider);
    ref.invalidate(foodsProvider);
    ref.invalidate(foodSearchResultsProvider);
    ref.invalidate(manageableFoodsProvider);
    ref.invalidate(weightLogsProvider);
    ref.invalidate(goalMilestonesProvider);
    ref.invalidate(allMealEntriesProvider);
    ref.invalidate(todayEntriesProvider);
    ref.invalidate(previousDayEntriesProvider);
    ref.invalidate(todayHealthProvider);
    ref.invalidate(selectedDayHealthSampleProvider);
    ref.invalidate(sevenDayAverageProvider);
    ref.invalidate(daySummariesProvider);
    ref.invalidate(aiConfigProvider);
  }
}

final webDavSyncProvider =
    NotifierProvider<WebDavSyncNotifier, WebDavSyncState>(
      WebDavSyncNotifier.new,
    );

final aiConfigProvider = FutureProvider<AiConfig>((ref) async {
  final db = ref.watch(databaseProvider);
  final service = ref.watch(aiServiceProvider);
  return service.loadConfig(db);
});

final dailyCopyServiceProvider = Provider<DailyCopyService>((ref) {
  return DailyCopyService(ref.watch(aiServiceProvider));
});

/// Daily greeting/tip. [build] always returns immediately with cached AI copy
/// or deterministic fallback copy; AI generation happens in the background so
/// the first home frame never waits on the network.
class DailyCopyNotifier extends Notifier<DailyCopy> {
  bool _generating = false;
  String? _lastKey;
  DailyCopy? _lastCopy;
  String? _attemptedSignature;

  @override
  DailyCopy build() {
    final now = ref.watch(clockHourProvider);
    final today = dateKey(now);
    final settingsState = ref.watch(settingsProvider);
    final settings = settingsState.value ?? const {};
    // Depend on the same aggregates the fallback and AI context summarise so
    // the fallback tip follows the day without waiting for a network round.
    ref.watch(dayTotalsProvider);
    ref.watch(macroTargetsProvider);
    ref.watch(dailyEnergyBudgetProvider);
    ref.watch(profileProvider);
    ref.watch(fastingPlanProvider);
    ref.watch(todayEntriesProvider);
    ref.watch(weightLogsProvider);

    final context = _context(now);
    final signature = DailyCopyService.signature(context);
    final cachedGreeting = settings[SettingsKeys.aiCopyGreeting]?.trim() ?? '';
    final cachedTip = settings[SettingsKeys.aiCopyTip]?.trim() ?? '';
    if (settings[SettingsKeys.aiCopyDate] == today &&
        settings[SettingsKeys.aiCopySignature] == signature &&
        cachedGreeting.isNotEmpty &&
        cachedTip.isNotEmpty) {
      final copy = DailyCopy(
        greeting: cachedGreeting,
        tip: cachedTip,
        fromAi: true,
      );
      _lastKey = signature;
      _lastCopy = copy;
      return copy;
    }
    // Keep the freshly generated copy while the settings writes land, so the
    // home header does not flash back to fallback copy.
    if (_lastKey == signature && _lastCopy != null) return _lastCopy!;

    final fallback = DailyCopyService.fallback(context);
    if (settingsState.hasValue &&
        _attemptedSignature != signature &&
        settings[SettingsKeys.aiCopyAttemptSignature] != signature) {
      Future<void>.microtask(_generate);
    }
    return fallback;
  }

  DailyCopyContext _context(DateTime now) {
    final targets = ref.read(macroTargetsProvider);
    final totals = ref.read(dayTotalsProvider);
    final budget = ref.read(dailyEnergyBudgetProvider);
    final profile = ref.read(profileProvider).value;
    final plan = ref.read(fastingPlanProvider);
    final entries = ref.read(todayEntriesProvider).value ?? const <MealEntry>[];
    final weights = ref.read(weightLogsProvider).value ?? const <WeightLog>[];
    final weekAgo = now.subtract(const Duration(days: 7));
    final recent = weights.where((w) => !w.loggedAt.isBefore(weekAgo));
    final weightChange = recent.length > 1
        ? recent.last.weightKg - recent.first.weightKg
        : null;
    return DailyCopyContext(
      now: now,
      usageDays: profile == null
          ? 1
          : now.difference(profile.createdAt).inDays + 1,
      remainingCalories:
          budget?.remainingCalories ??
          (targets?.calories ?? 0) - totals.calories,
      remainingProteinG: (targets?.proteinG ?? 0) - totals.proteinG,
      fastingLabel: plan.status(now).label,
      weightChange7d: weightChange,
      entryCount: entries.length,
    );
  }

  Future<void> _generate() async {
    if (_generating) return;
    _generating = true;
    final now = ref.read(clockProvider)();
    final today = dateKey(now);
    final context = _context(now);
    final signature = DailyCopyService.signature(context);
    try {
      final settings = ref.read(settingsProvider).value ?? const {};
      if (_lastKey == signature ||
          _attemptedSignature == signature ||
          settings[SettingsKeys.aiCopyAttemptSignature] == signature ||
          (settings[SettingsKeys.aiCopyDate] == today &&
              settings[SettingsKeys.aiCopySignature] == signature)) {
        return;
      }
      final config = await ref.read(aiConfigProvider.future);
      if (!config.isChatReady) return;
      final db = ref.read(databaseProvider);

      // Mark the attempt before the request so rebuilds during the call cannot
      // fire a second one; a failed day still falls back without retries until
      // the day's data or time period changes.
      _attemptedSignature = signature;
      await db.setSetting(SettingsKeys.aiCopyAttemptSignature, signature);
      final copy = await ref
          .read(dailyCopyServiceProvider)
          .generate(config: config, context: context);
      if (copy == null) return;

      // A meal may have been logged while the request was in flight. Drop the
      // stale result and let the newer signature request a fresh copy.
      final currentSignature = DailyCopyService.signature(
        _context(ref.read(clockProvider)()),
      );
      if (currentSignature != signature) {
        unawaited(Future<void>.microtask(_generate));
        return;
      }

      await db.setSetting(SettingsKeys.aiCopyDate, today);
      await db.setSetting(SettingsKeys.aiCopySignature, signature);
      await db.setSetting(SettingsKeys.aiCopyGreeting, copy.greeting);
      await db.setSetting(SettingsKeys.aiCopyTip, copy.tip);
      final dailyCopy = DailyCopy(
        greeting: copy.greeting,
        tip: copy.tip,
        fromAi: true,
      );
      _lastKey = signature;
      _lastCopy = dailyCopy;
      state = dailyCopy;
    } catch (e) {
      debugPrint('daily copy unavailable: $e');
    } finally {
      _generating = false;
    }
  }
}

final dailyCopyProvider = NotifierProvider<DailyCopyNotifier, DailyCopy>(
  DailyCopyNotifier.new,
);

final daySummariesProvider = FutureProvider<List<DaySummary>>((ref) async {
  final db = ref.watch(databaseProvider);
  // 饮食记录变化时重新汇总，避免趋势页一直显示旧的平均值。
  ref.watch(todayEntriesProvider);
  // Today's burn must match the home card. TodayHealthProvider supplies the
  // measured BMR when available; active calories share the home budget's
  // planned-activity rule, while past days use their stored samples.
  final todayHealth = ref.watch(todayHealthProvider).value;
  final sevenDayAverage = ref.watch(sevenDayAverageProvider).value ?? 0;
  final now = ref.watch(clockProvider)();
  final profile = await db.getProfile();
  if (profile == null) return const [];

  final today = startOfDay(now);
  final end = today.add(const Duration(days: 1));
  // 31 days so the trends page can switch between 7 / 14 / 30 and the monthly
  // report still covers a full 31-day month. UI slices the tail; other
  // consumers keep their own windows.
  final start = end.subtract(const Duration(days: 31));
  final entries = await db.getEntriesBetween(start, end);
  final samples = (await db.getHealthSamplesBetween(
    start,
    end,
  )).where((sample) => sample.source != HealthSampleSource.demo).toList();

  final formulaBmr = NutritionMath.bmr(
    sex: profile.sex,
    weightKg: profile.weightKg,
    heightCm: profile.heightCm,
    age: NutritionMath.ageFromBirthYear(profile.birthYear, now: now),
  );
  // Today's burn must match the home card. Use the Health Connect BMR when
  // available; historical days keep the profile-based estimate because the
  // app does not store past BMR samples.
  final todayBmr = todayHealth?.hasBasalCalories == true
      ? todayHealth!.basalCalories!
      : formulaBmr;

  // Past days without a stored sample use the same complete-day average as
  // the plan. Averaging every stored row here would include today's partial
  // sample and understate historical expenditure.
  final plannedActive = _plannedActiveCalories(
    profile: profile,
    sevenDayAverage: sevenDayAverage,
  );
  final fallbackActive = plannedActive;
  // Today's trend must use the same forward-looking activity target as the
  // home budget rather than the current partial-day Health Connect total.
  final todayActive = plannedActive;

  final result = <DaySummary>[];
  final entriesByDay = <DateTime, List<MealEntry>>{};
  for (final entry in entries) {
    entriesByDay.putIfAbsent(startOfDay(entry.eatenAt), () => []).add(entry);
  }
  final samplesByDay = <DateTime, HealthSample>{
    for (final sample in samples) startOfDay(sample.day): sample,
  };
  for (var i = 0; i < 31; i++) {
    final day = start.add(Duration(days: i));
    var intake = 0.0;
    var protein = 0.0;
    var fat = 0.0;
    var carbs = 0.0;
    var entryCount = 0;
    final caloriesByMeal = <String, double>{};
    for (final entry in entriesByDay[day] ?? const <MealEntry>[]) {
      intake += entry.calories;
      protein += entry.proteinG;
      fat += entry.fatG;
      carbs += entry.carbsG;
      entryCount++;
      caloriesByMeal.update(
        entry.mealType,
        (value) => value + entry.calories,
        ifAbsent: () => entry.calories,
      );
    }
    var active = fallbackActive;
    if (isSameDay(day, today)) {
      active = todayActive;
    } else {
      active = samplesByDay[day]?.activeCalories ?? active;
    }
    final burn = (isSameDay(day, today) ? todayBmr : formulaBmr) + active;
    result.add(
      DaySummary(
        day: day,
        intake: intake,
        burn: burn,
        deficit: burn - intake,
        activeCalories: active,
        proteinG: protein,
        fatG: fat,
        carbsG: carbs,
        entryCount: entryCount,
        caloriesByMeal: caloriesByMeal,
      ),
    );
  }
  return result;
});

/// Weekly / monthly summary computed from the same day summaries as the
/// trends charts, plus the latest macro target and full weight history.
final periodReportProvider = Provider.family<PeriodReport, ReportPeriod>((
  ref,
  period,
) {
  final summaries =
      ref.watch(daySummariesProvider).value ?? const <DaySummary>[];
  final weights = ref.watch(weightLogsProvider).value ?? const <WeightLog>[];
  final targets = ref.watch(macroTargetsProvider);
  final plannedDeficit = ref.watch(plannedDeficitProvider);
  final profile = ref.watch(profileProvider).value;
  final safeMin = profile == null
      ? NutritionMath.calorieFloor('female')
      : NutritionMath.calorieFloor(profile.sex);
  return PeriodReport.fromData(
    period: period,
    now: ref.watch(clockProvider)(),
    summaries: summaries,
    weights: weights,
    calorieTarget: targets?.calories.toDouble(),
    proteinTargetG: targets?.proteinG,
    plannedDeficit: plannedDeficit,
    safeMinCalories: safeMin,
  );
});

final trendAdviceServiceProvider = Provider<TrendAdviceService>((ref) {
  return TrendAdviceService(ref.watch(aiServiceProvider));
});

/// Trends-page advice with a local fallback and an optional AI rewrite.
///
/// [build] never waits on the network: it returns cached AI copy or the
/// deterministic fallback immediately, then generates in a microtask when the
/// selected range has enough data and no same-day attempt exists. Manual
/// refresh bypasses both the cache and the attempt marker.
class TrendAdviceNotifier extends Notifier<TrendAdviceState> {
  TrendAdviceNotifier(this.rangeDays);

  final int rangeDays;

  TrendSummary? _summary;
  TrendAdvice? _lastAdvice;
  String? _lastKey;
  String? _error;
  bool _generating = false;

  @override
  TrendAdviceState build() {
    final now = ref.watch(clockProvider)();
    final today = dateKey(now);
    final summaries =
        ref.watch(daySummariesProvider).value ?? const <DaySummary>[];
    final weights = ref.watch(weightLogsProvider).value ?? const <WeightLog>[];
    final profile = ref.watch(profileProvider).value;
    final plannedDeficit = ref.watch(plannedDeficitProvider);
    final settingsState = ref.watch(settingsProvider);
    final settings = settingsState.value ?? const <String, String>{};
    final config = ref.watch(aiConfigProvider).value;

    final selected = summaries.length > rangeDays
        ? summaries.sublist(summaries.length - rangeDays)
        : summaries;
    final cutoff = startOfDay(now).subtract(Duration(days: rangeDays - 1));
    final selectedWeights = weights
        .where((weight) => !weight.loggedAt.isBefore(cutoff))
        .toList();
    final summary = TrendSummary.fromData(
      rangeDays: rangeDays,
      summaries: selected,
      weights: selectedWeights,
      profile: profile,
      plannedDeficit: plannedDeficit,
      now: now,
    );
    _summary = summary;

    final key = '$today|${summary.dataKey}';
    final service = ref.read(trendAdviceServiceProvider);
    final fallback = service.fallback(summary);
    final cached = TrendAdviceService.decodeCache(
      raw: settings[TrendAdviceService.cacheKey(rangeDays)],
      dateKey: today,
      dataKey: summary.dataKey,
      summary: summary,
    );
    if (cached != null) {
      _lastAdvice = cached;
      _lastKey = key;
      _error = null;
      return TrendAdviceState(advice: cached);
    }
    if (_lastKey == key && _lastAdvice != null) {
      return TrendAdviceState(advice: _lastAdvice!, error: _error);
    }

    final attempt = settings[TrendAdviceService.attemptKey(rangeDays)];
    final canAuto =
        summary.hasEnoughData &&
        settingsState.hasValue &&
        config?.isChatReady == true &&
        attempt != key;
    if (canAuto) {
      Future<void>.microtask(() => _generate(summary, today));
    }
    return TrendAdviceState(
      advice: fallback,
      loading: _generating,
      error: _error,
    );
  }

  Future<void> refresh() async {
    if (_generating || !ref.mounted) return;
    final summary = _summary;
    if (summary == null) return;
    _error = null;
    state = TrendAdviceState(advice: state.advice, loading: true);
    await _generate(summary, dateKey(ref.read(clockProvider)()));
  }

  Future<void> _generate(TrendSummary summary, String today) async {
    if (_generating || !ref.mounted) return;
    if (!summary.hasEnoughData) {
      _error = null;
      state = TrendAdviceState(
        advice: ref.read(trendAdviceServiceProvider).fallback(summary),
      );
      return;
    }
    _generating = true;
    _error = null;
    state = TrendAdviceState(advice: state.advice, loading: true);
    final key = '$today|${summary.dataKey}';
    try {
      final config = await ref.read(aiConfigProvider.future);
      if (!config.isChatReady) {
        _error = 'AI 未配置，当前显示本地建议';
        if (ref.mounted) {
          state = TrendAdviceState(advice: state.advice, error: _error);
        }
        return;
      }

      final db = ref.read(databaseProvider);
      // Mark the attempt before the request so rebuilds cannot fire a second
      // one. A failed request still keeps the fallback instead of retrying on
      // every widget rebuild; manual refresh is the explicit retry path.
      await db.setSetting(TrendAdviceService.attemptKey(rangeDays), key);
      final advice = await ref
          .read(trendAdviceServiceProvider)
          .generate(config: config, summary: summary);
      if (advice == null) {
        _error = 'AI 建议暂时不可用，已显示本地建议';
        if (ref.mounted) {
          state = TrendAdviceState(advice: state.advice, error: _error);
        }
        return;
      }

      await db.setSetting(
        TrendAdviceService.cacheKey(rangeDays),
        TrendAdviceService.encodeCache(
          advice: advice,
          dateKey: today,
          dataKey: summary.dataKey,
        ),
      );
      _lastAdvice = advice;
      _lastKey = key;
      _error = null;
      if (ref.mounted) state = TrendAdviceState(advice: advice);
    } catch (e) {
      debugPrint('trend advice unavailable: $e');
      _error = 'AI 建议暂时不可用，已显示本地建议';
      if (ref.mounted) {
        state = TrendAdviceState(advice: state.advice, error: _error);
      }
    } finally {
      _generating = false;
      if (ref.mounted && state.loading) {
        state = TrendAdviceState(advice: state.advice, error: _error);
      }
    }
  }
}

final trendAdviceProvider =
    NotifierProvider.family<TrendAdviceNotifier, TrendAdviceState, int>(
      TrendAdviceNotifier.new,
    );
