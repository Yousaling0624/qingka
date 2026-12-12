import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../core/models/models.dart';
import '../../core/providers.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/nutrition.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/trend_chart_card.dart';

part 'widgets/trends_widgets.dart';

class TrendsScreen extends ConsumerStatefulWidget {
  const TrendsScreen({super.key});

  @override
  ConsumerState<TrendsScreen> createState() => _TrendsScreenState();
}

class _TrendsScreenState extends ConsumerState<TrendsScreen> {
  static const _ranges = [7, 14, 30];
  int _range = 14;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final profile = ref.watch(profileProvider).value;
    final summariesAsync = ref.watch(daySummariesProvider);
    final weightAsync = ref.watch(weightLogsProvider);
    final summaries = summariesAsync.value ?? const <DaySummary>[];
    final weights = weightAsync.value ?? const <WeightLog>[];

    final selectedSummaries = summaries.length > _range
        ? summaries.sublist(summaries.length - _range)
        : summaries;
    final cutoff = startOfDay(DateTime.now())
        .subtract(Duration(days: _range - 1));
    final selectedWeights = weights
        .where((weight) => !weight.loggedAt.isBefore(cutoff))
        .toList();

    final logged = selectedSummaries
        .where((summary) => summary.intake > 0)
        .toList();
    final avgIntake = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.intake));
    final avgBurn = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.burn));
    final avgDeficit = logged.isEmpty
        ? null
        : NutritionMath.average(logged.map((summary) => summary.deficit));

    return RefreshIndicator(
      color: t.accentStrong,
      backgroundColor: t.card,
      onRefresh: () async {
        ref.invalidate(daySummariesProvider);
        await ref.read(daySummariesProvider.future);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: pagePaddingFor(context),
        children: [
          Text('趋势', style: t.text.pageTitle),
          SizedBox(height: t.space.xxs),
          Text('近 $_range 天 · 缺口为正表示在减脂区间', style: t.text.caption),
          SizedBox(height: t.space.md),
          _RangeSwitcher(
            ranges: _ranges,
            selected: _range,
            onSelect: (value) => setState(() => _range = value),
          ),
          SizedBox(height: t.space.md),
          AppCard(
            child: Row(
              children: [
                Expanded(
                  child: StatColumn(
                    label: '平均摄入',
                    value: avgIntake == null ? '暂无' : '${avgIntake.round()}',
                    unit: avgIntake == null ? null : 'kcal',
                    color: avgIntake == null ? t.textSecondary : null,
                  ),
                ),
                _StatDivider(color: t.divider),
                Expanded(
                  child: StatColumn(
                    label: '平均消耗',
                    value: avgBurn == null ? '暂无' : '${avgBurn.round()}',
                    unit: avgBurn == null ? null : 'kcal',
                    color: avgBurn == null ? t.textSecondary : null,
                  ),
                ),
                _StatDivider(color: t.divider),
                Expanded(
                  child: StatColumn(
                    label: '平均缺口',
                    value: avgDeficit == null ? '暂无' : '${avgDeficit.round()}',
                    unit: avgDeficit == null ? null : 'kcal',
                    color: avgDeficit == null
                        ? t.textSecondary
                        : avgDeficit >= 0
                        ? t.accentStrong
                        : t.warningStrong,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: t.space.gap),
          WeightTrendCard(
            weights: selectedWeights,
            goalWeight: profile?.goalWeightKg,
            onAddWeight: () => _addWeight(context, profile, weights),
          ),
          SizedBox(height: t.space.gap),
          DeficitTrendCard(summaries: selectedSummaries),
        ],
      ),
    );
  }

  Future<void> _addWeight(
    BuildContext context,
    Profile? profile,
    List<WeightLog> weights,
  ) async {
    final initial = weights.isNotEmpty
        ? weights.last.weightKg
        : (profile?.weightKg ?? 70);
    final value = await showDialog<double>(
      context: context,
      builder: (_) => _WeightDialog(initial: initial),
    );
    if (value == null) return;
    if (value < 20 || value > 300) {
      if (!context.mounted) return;
      showAppSnack(context, '体重请在 20–300 kg 之间', error: true);
      return;
    }
    final db = ref.read(databaseProvider);
    try {
      await db.addWeightLog(
        WeightLogsCompanion.insert(
          id: const Uuid().v4(),
          weightKg: value,
          loggedAt: DateTime.now(),
        ),
      );
      if (profile != null) {
        await db.updateProfileWeight(value);
      }
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, '记录失败：$e', error: true);
      return;
    }
    if (!context.mounted) return;
    showAppSnack(context, '体重已记录 · ${value.toStringAsFixed(1)} kg');
  }
}
