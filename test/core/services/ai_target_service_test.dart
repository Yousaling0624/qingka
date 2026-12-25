import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/db/app_database.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/services/ai_service.dart';
import 'package:qingka/core/services/ai_target_service.dart';

const _validResponse =
    '{"calories":2504,"protein_g":176,"fat_g":88,"carbs_g":252,'
    '"sodium_mg":2000,"deficit_kcal":450,'
    '"reason":"按 Health Connect 基础代谢和近 14 天记录保持稳定"}';

const _config = AiConfig(
  baseUrl: 'https://api.deepseek.com/v1',
  model: 'deepseek-chat',
  apiKey: 'test',
  enabled: true,
);

class _FakeAiService extends AiService {
  _FakeAiService({this.response, this.error});

  final String? response;
  final Object? error;
  int calls = 0;
  List<Map<String, dynamic>>? lastMessages;

  @override
  Future<String> chatCompletion({
    required AiConfig config,
    required List<Map<String, dynamic>> messages,
    double? temperature = 0.2,
    int maxTokens = 700,
    bool jsonMode = false,
    bool visionRequest = false,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls++;
    lastMessages = messages;
    if (error != null) throw error!;
    return response!;
  }
}

class _MemoryCache implements TargetCache {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

Profile _profile({double weight = 110}) => Profile(
  id: 1,
  sex: 'male',
  birthYear: DateTime.now().year - 30,
  heightCm: 175,
  weightKg: weight,
  goalWeightKg: 90,
  activityLevel: 'moderate',
  weeklyRateKg: -0.5,
  onboardingDone: true,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Target _target() => Target(
  id: 1,
  calories: 2704,
  proteinG: 176,
  fatG: 88,
  carbsG: 302,
  sodiumMg: 2000,
  manual: false,
  effectiveFrom: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Target _belowBmrTarget() => Target(
  id: 3,
  calories: 2404,
  proteinG: 176,
  fatG: 88,
  carbsG: 227,
  sodiumMg: 2000,
  manual: false,
  effectiveFrom: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Target _pathologicalTarget() => Target(
  id: 2,
  calories: 1500,
  proteinG: 176,
  fatG: 88,
  carbsG: 1,
  sodiumMg: 2000,
  manual: false,
  effectiveFrom: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

const _health = HealthSummary(
  activeCalories: 450,
  steps: 8000,
  source: 'Health Connect',
  access: HealthAccessState.authorized,
  basalGranted: true,
  basalCalories: 2504,
);

List<DaySummary> _history(DateTime now) => [
  DaySummary(
    day: now.subtract(const Duration(days: 1)),
    intake: 1900,
    burn: 2950,
    deficit: 1050,
    activeCalories: 450,
    proteinG: 150,
    fatG: 70,
    carbsG: 200,
    entryCount: 4,
  ),
];

List<WeightLog> _weights(DateTime now) => [
  WeightLog(
    id: 'w1',
    weightKg: 110.2,
    loggedAt: now.subtract(const Duration(days: 7)),
    note: '',
    createdAt: now,
  ),
  WeightLog(
    id: 'w2',
    weightKg: 109.8,
    loggedAt: now.subtract(const Duration(days: 1)),
    note: '',
    createdAt: now,
  ),
];

Future<TargetPlan> _plan(
  TargetPlanService service, {
  DateTime? now,
  bool forceAi = false,
  AiConfig config = _config,
  Profile? profile,
  double sevenDayActiveCalories = 450,
  double currentDeficit = 550,
  double? weeklyRateKg,
}) {
  final at = now ?? DateTime(2026, 12, 14, 10);
  return service.plan(
    profile: profile ?? _profile(),
    health: _health,
    sevenDayActiveCalories: sevenDayActiveCalories,
    history: _history(at),
    weights: _weights(at),
    currentTarget: _target(),
    currentDeficit: currentDeficit,
    weeklyRateKg: weeklyRateKg,
    config: config,
    forceAi: forceAi,
    now: at,
  );
}

void main() {
  group('AiTargetSuggestion.parse', () {
    test('accepts a consistent plan and fenced JSON', () {
      final parsed = AiTargetSuggestion.parse(
        '```json\n$_validResponse\n```',
        sex: 'male',
        weightKg: 110,
        tdee: 2954,
      );
      expect(parsed.calories, 2504);
      expect(parsed.proteinG, 176);
      expect(parsed.fatG, 88);
      expect(parsed.carbsG, 252);
      expect(parsed.sodiumMg, 2000);
      expect(parsed.deficit, 450);
      expect(parsed.reason, contains('Health Connect'));
    });

    test('accepts calories below BMR when above the absolute floor', () {
      final parsed = AiTargetSuggestion.parse(
        '{"calories":2404,"protein_g":176,"fat_g":88,"carbs_g":227,'
        '"sodium_mg":2000,"deficit_kcal":550,"reason":"x"}',
        sex: 'male',
        weightKg: 110,
      );
      expect(parsed.calories, 2404);
      expect(parsed.deficit, 550);
    });

    test('rejects the one-gram-carb split', () {
      expect(
        () => AiTargetSuggestion.parse(
          '{"calories":1500,"protein_g":176,"fat_g":88,"carbs_g":1,'
          '"sodium_mg":2000,"deficit_kcal":550,"reason":"x"}',
          sex: 'male',
          weightKg: 110,
        ),
        throwsA(isA<AiException>()),
      );
    });

    test('rejects calories below the sex floor', () {
      expect(
        () => AiTargetSuggestion.parse(
          '{"calories":1200,"protein_g":90,"fat_g":40,"carbs_g":120,'
          '"sodium_mg":2000,"deficit_kcal":550,"reason":"x"}',
          sex: 'male',
          weightKg: 110,
        ),
        throwsA(isA<AiException>()),
      );
    });

    test('rejects macros that do not add up to calories', () {
      expect(
        () => AiTargetSuggestion.parse(
          '{"calories":2400,"protein_g":100,"fat_g":50,"carbs_g":100,'
          '"sodium_mg":2000,"deficit_kcal":550,"reason":"x"}',
          sex: 'male',
          weightKg: 110,
        ),
        throwsA(isA<AiException>()),
      );
    });

    test('rejects a deficit that contradicts the calorie target', () {
      expect(
        () => AiTargetSuggestion.parse(
          '{"calories":2504,"protein_g":176,"fat_g":88,"carbs_g":252,'
          '"sodium_mg":2000,"deficit_kcal":800,"reason":"x"}',
          sex: 'male',
          weightKg: 110,
          tdee: 2954,
        ),
        throwsA(isA<AiException>()),
      );
    });

    test('invalid cached JSON returns null', () {
      expect(
        AiTargetSuggestion.fromJson(
          const {'calories': 1500, 'protein_g': 176, 'fat_g': 88, 'carbs_g': 1},
          sex: 'male',
          weightKg: 110,
        ),
        isNull,
      );
    });
  });

  group('AiTargetContext prompt', () {
    test('includes measured BMR, current targets and recent history', () {
      final now = DateTime(2026, 12, 14, 10);
      final prompt = AiTargetContext(
        profile: _profile(),
        bmr: 2504,
        bmrFromHealth: true,
        activeCalories: 450,
        activeFromHealth: true,
        currentTarget: _target(),
        currentDeficit: 550,
        history: _history(now),
        weights: _weights(now),
        now: now,
      ).toPrompt();

      expect(prompt, contains('Health Connect'));
      expect(prompt, contains('2504'));
      expect(prompt, contains('Health Connect 完整日均'));
      expect(prompt, contains('每周目标对应缺口：550'));
      expect(prompt, contains('用户设定每日缺口：550'));
      expect(prompt, contains('本次目标摄入：2404'));
      expect(prompt, contains('计划缺口：550'));
      expect(prompt, contains('可执行缺口上限：1454'));
      expect(prompt, contains('最低摄入：1500'));
      expect(prompt, contains('可以低于 BMR'));
      expect(prompt, contains('当前目标：2704'));
      expect(prompt, contains('2026-12-13'));
      expect(prompt, contains('体重变化'));
    });

    test('uses the targets-page weekly rate and user deficit over profile', () {
      final now = DateTime(2026, 12, 14, 10);
      final prompt = AiTargetContext(
        profile: _profile(),
        bmr: 2504,
        bmrFromHealth: true,
        activeCalories: 450,
        activeFromHealth: true,
        currentTarget: _target(),
        currentDeficit: 400,
        weeklyRateKg: -0.75,
        history: _history(now),
        weights: _weights(now),
        now: now,
      ).toPrompt();

      expect(prompt, contains('每周减重目标：0.75 kg/周'));
      expect(prompt, contains('每周目标对应缺口：825'));
      expect(prompt, contains('用户设定每日缺口：400'));
      expect(prompt, contains('本次目标摄入：2554'));
      expect(prompt, contains('计划缺口：400'));
    });

    test('labels the activity estimate when Health Connect is thin', () {
      final now = DateTime(2026, 12, 14, 10);
      final prompt = AiTargetContext(
        profile: _profile(),
        bmr: 2504,
        bmrFromHealth: true,
        activeCalories: 450,
        activeFromHealth: false,
        currentTarget: _target(),
        currentDeficit: 550,
        history: _history(now),
        weights: _weights(now),
        now: now,
      ).toPrompt();

      expect(prompt, contains('按活动水平估算'));
      expect(prompt, isNot(contains('Health Connect 完整日均')));
    });

    test('accepts a current target below BMR', () {
      final now = DateTime(2026, 12, 14, 10);
      final prompt = AiTargetContext(
        profile: _profile(),
        bmr: 2504,
        bmrFromHealth: true,
        activeCalories: 450,
        activeFromHealth: true,
        currentTarget: _belowBmrTarget(),
        currentDeficit: 550,
        history: _history(now),
        weights: _weights(now),
        now: now,
      ).toPrompt();

      expect(prompt, contains('当前目标：2404'));
      expect(prompt, isNot(contains('当前目标数值异常')));
    });

    test('does not anchor the AI to a pathological current target', () {
      final now = DateTime(2026, 12, 14, 10);
      final prompt = AiTargetContext(
        profile: _profile(),
        bmr: 2504,
        bmrFromHealth: true,
        activeCalories: 450,
        activeFromHealth: true,
        currentTarget: _pathologicalTarget(),
        currentDeficit: 550,
        history: _history(now),
        weights: _weights(now),
        now: now,
      ).toPrompt();

      expect(prompt, contains('当前目标数值异常'));
      expect(prompt, isNot(contains('当前目标：1500')));
    });
  });

  group('TargetPlanService', () {
    test(
      'uses AI, caches it for the day and supports a forced refresh',
      () async {
        final ai = _FakeAiService(response: _validResponse);
        final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

        final first = await _plan(service);
        expect(first.source, TargetPlanSource.ai);
        // The model answered 2504 kcal / 450 deficit, but the user asked for
        // a 550 deficit, so the plan is aligned to 2954 - 550 = 2404 kcal.
        expect(first.calories, 2404);
        expect(first.deficit, 550);
        expect(first.requestedDeficit, 550);
        expect(first.bmrFromHealth, isTrue);
        expect(first.activeFromHealth, isTrue);
        expect(first.deficitAdjusted, isFalse);
        expect(first.reason, contains('Health Connect'));
        expect(ai.calls, 1);

        final second = await _plan(service);
        expect(second.source, TargetPlanSource.aiCache);
        expect(second.calories, 2404);
        expect(second.deficit, 550);
        expect(ai.calls, 1);

        final forced = await _plan(service, forceAi: true);
        expect(forced.source, TargetPlanSource.ai);
        expect(ai.calls, 2);
      },
    );

    test('local fallback uses measured BMR and keeps carbs usable', () async {
      final ai = _FakeAiService(response: _validResponse);
      final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

      final plan = await _plan(service, config: _config.copyWith(apiKey: ''));

      expect(plan.source, TargetPlanSource.local);
      expect(ai.calls, 0);
      expect(plan.bmr, 2504);
      expect(plan.bmrFromHealth, isTrue);
      expect(plan.activeFromHealth, isTrue);
      expect(plan.calories, 2404);
      expect(plan.calories, lessThan(plan.bmr));
      expect(plan.deficit, 550);
      expect(plan.requestedDeficit, 550);
      expect(plan.deficitAdjusted, isFalse);
      expect(plan.proteinG, closeTo(176, 0.01));
      expect(plan.fatG, closeTo(88, 0.01));
      expect(plan.carbsG, closeTo(227, 0.01));
      expect(plan.carbsG, greaterThanOrEqualTo(80));
    });

    test('a thin activity sample falls back to the activity level', () async {
      final ai = _FakeAiService(response: _validResponse);
      final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

      final plan = await _plan(
        service,
        config: _config.copyWith(apiKey: ''),
        sevenDayActiveCalories: 0,
        currentDeficit: 300,
      );

      expect(plan.source, TargetPlanSource.local);
      expect(plan.activeFromHealth, isFalse);
      // _profile() is moderately active, so the fallback is 450 kcal.
      expect(plan.activeCalories, 450);
      expect(plan.calories, 2654);
      expect(plan.deficit, 300);
      expect(plan.deficitAdjusted, isFalse);
    });

    test(
      'keeps a consistent AI plan when it matches the user deficit',
      () async {
        final ai = _FakeAiService(
          response:
              '{"calories":2554,"protein_g":176,"fat_g":88,"carbs_g":264,'
              '"sodium_mg":2000,"deficit_kcal":400,"reason":"x"}',
        );
        final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

        final plan = await _plan(service, currentDeficit: 400);

        expect(plan.source, TargetPlanSource.ai);
        expect(plan.calories, 2554);
        // TDEE (2954) - calories (2554) = 400, matching the user's deficit.
        expect(plan.deficit, 400);
        expect(plan.requestedDeficit, 400);
        expect(plan.deficitAdjusted, isFalse);
        expect(plan.reason, 'x');
      },
    );

    test(
      'aligns AI output to the user deficit instead of the weekly rate',
      () async {
        final ai = _FakeAiService(
          response:
              '{"calories":2404,"protein_g":176,"fat_g":88,"carbs_g":227,'
              '"sodium_mg":2000,"deficit_kcal":550,"reason":"按每周目标"}',
        );
        final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

        final plan = await _plan(
          service,
          currentDeficit: 700,
          weeklyRateKg: -0.75,
        );

        expect(plan.source, TargetPlanSource.ai);
        expect(plan.calories, 2254);
        expect(plan.deficit, 700);
        expect(plan.requestedDeficit, 700);
        expect(plan.deficitAdjusted, isFalse);
        expect(plan.reason, contains('按每周目标'));
        expect(plan.reason, contains('已按你设定的每日缺口 700 kcal 校正'));
        final prompt = ai.lastMessages!.last['content'] as String;
        expect(prompt, contains('每周减重目标：0.75 kg/周'));
        expect(prompt, contains('用户设定每日缺口：700'));
        expect(prompt, contains('本次目标摄入：2254'));
        expect(prompt, contains('计划缺口：700'));
      },
    );

    test('zero requested deficit keeps maintenance calories', () async {
      final ai = _FakeAiService(response: _validResponse);
      final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

      final plan = await _plan(service, currentDeficit: 0);

      expect(plan.source, TargetPlanSource.ai);
      expect(plan.calories, 2954);
      expect(plan.deficit, 0);
      expect(plan.requestedDeficit, 0);
      expect(plan.deficitAdjusted, isFalse);
    });

    test('falls back when the AI deficit contradicts the target', () async {
      final ai = _FakeAiService(
        response:
            '{"calories":2504,"protein_g":176,"fat_g":88,"carbs_g":252,'
            '"sodium_mg":2000,"deficit_kcal":800,"reason":"x"}',
      );
      final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

      final plan = await _plan(service);

      expect(plan.source, TargetPlanSource.local);
      expect(plan.error, contains('缺口'));
      expect(plan.calories, 2404);
      expect(plan.deficit, 550);
    });

    test('AI failure falls back to local with a readable error', () async {
      final ai = _FakeAiService(error: AiException('network down'));
      final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

      final plan = await _plan(service);

      expect(plan.source, TargetPlanSource.local);
      expect(plan.error, contains('network down'));
      expect(plan.carbsG, greaterThanOrEqualTo(80));
    });

    test('an unsafe AI split is rejected and falls back to local', () async {
      final ai = _FakeAiService(
        response:
            '{"calories":2504,"protein_g":176,"fat_g":88,"carbs_g":1,'
            '"sodium_mg":2000,"deficit_kcal":450,"reason":"x"}',
      );
      final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

      final plan = await _plan(service);

      expect(plan.source, TargetPlanSource.local);
      expect(plan.error, contains('碳水'));
      expect(plan.carbsG, greaterThanOrEqualTo(80));
    });

    test('a new day or a changed profile misses the cache', () async {
      final ai = _FakeAiService(response: _validResponse);
      final service = TargetPlanService(cache: _MemoryCache(), ai: ai);

      await _plan(service);
      expect(ai.calls, 1);

      final nextDay = await _plan(service, now: DateTime(2026, 12, 15, 10));
      expect(nextDay.source, TargetPlanSource.ai);
      expect(ai.calls, 2);

      final changedProfile = await _plan(
        service,
        profile: _profile(weight: 109.9),
      );
      expect(changedProfile.source, TargetPlanSource.ai);
      expect(ai.calls, 3);
    });
  });
}
