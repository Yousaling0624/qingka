import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/models.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/features/home/widgets/recommendation_card.dart';

import '../../support/fixtures.dart';

void main() {
  testWidgets('换一换 spins the refresh icon and fades in new results', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 1, 15, 12);
    final chicken = makeFood(
      id: 'chicken',
      name: '鸡胸肉',
      category: '肉蛋',
      caloriesPer100g: 133,
      proteinPer100g: 24,
      fatPer100g: 5,
      carbsPer100g: 0,
      sodiumPer100g: 60,
    );
    final rice = makeFood(
      id: 'rice',
      name: '米饭',
      category: '主食',
      caloriesPer100g: 116,
      proteinPer100g: 2.6,
      fatPer100g: 0.3,
      carbsPer100g: 25.9,
      sodiumPer100g: 2,
    );
    MealRecommendation build(String title) => MealRecommendation(
      title: title,
      reason: title == '主推荐' ? '优先补蛋白' : '换一组搭配',
      items: [
        RecommendedItem(
          food: chicken,
          grams: 150,
          calories: 200,
          proteinG: 36,
          fatG: 7.5,
          carbsG: 0,
          sodiumMg: 90,
        ),
        RecommendedItem(
          food: rice,
          grams: 150,
          calories: 174,
          proteinG: 3.9,
          fatG: 0.45,
          carbsG: 38.85,
          sodiumMg: 3,
        ),
      ],
      calories: 374,
      proteinG: 39.9,
      fatG: 7.95,
      carbsG: 38.85,
      sodiumMg: 93,
      tag: '即食',
      fromAi: true,
    );

    final pending = Completer<RecommendationResult>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          nowProvider.overrideWith((ref) => Stream.value(now)),
          recommendationsProvider.overrideWith((ref) {
            final seed = ref.watch(recommendationSeedProvider);
            if (seed == 0) {
              return Future.value(
                RecommendationResult(recommendations: [build('主推荐')]),
              );
            }
            return pending.future;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(child: RecommendationCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('优先补蛋白'), findsOneWidget);
    final rotation = find
        .ancestor(
          of: find.byIcon(Icons.refresh_rounded),
          matching: find.byType(RotationTransition),
        )
        .first;
    expect(rotation, findsOneWidget);
    final turnsBefore = tester.widget<RotationTransition>(rotation).turns.value;

    await tester.tap(find.text('换一换'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final turnsDuring = tester.widget<RotationTransition>(rotation).turns.value;
    expect(turnsDuring, isNot(turnsBefore));

    pending.complete(RecommendationResult(recommendations: [build('替换 2')]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(find.text('换一组搭配'), findsOneWidget);
    final turnsAfter = tester.widget<RotationTransition>(rotation).turns.value;
    expect(turnsAfter, 0);
  });
}
