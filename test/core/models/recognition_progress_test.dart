import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/recognition_progress.dart';

void main() {
  test(
    'RecognitionStage covers all required stages with labels and messages',
    () {
      expect(RecognitionStage.values, hasLength(11));
      for (final stage in RecognitionStage.values) {
        expect(stage.label, isNotEmpty);
        expect(stage.defaultMessage, isNotEmpty);
      }
    },
  );

  test('scanningText follows preparingImage in photo step plans', () {
    const p = RecognitionProgress(stage: RecognitionStage.scanningText);
    expect(RecognitionStage.scanningText.label, '识别包装文字');
    expect(p.effectiveMessage, '正在离线扫描包装与标签文字');

    final localPlan = RecognitionStepPlan.planFor(isPhoto: true, isLocal: true);
    final cloudPlan = RecognitionStepPlan.planFor(
      isPhoto: true,
      isLocal: false,
    );
    for (final plan in [localPlan, cloudPlan]) {
      final scanIdx = plan.indexOf(RecognitionStage.scanningText);
      final prepIdx = plan.indexOf(RecognitionStage.preparingImage);
      expect(scanIdx, prepIdx + 1);
      expect(RecognitionStepPlan.activeIndex(p, plan), scanIdx);
    }
    // Text-only plans do not contain scanningText: it maps after step 0
    // without crashing (and is skipped in normal text flow).
    final textPlan = RecognitionStepPlan.planFor(isPhoto: false, isLocal: true);
    expect(
      RecognitionStepPlan.activeIndex(p, textPlan),
      inInclusiveRange(0, textPlan.length - 1),
    );
  });

  test('fraction and copyWith behave predictably', () {
    const p = RecognitionProgress(
      stage: RecognitionStage.generating,
      generatedTokens: 45,
      maxTokens: 900,
    );
    expect(p.fraction, closeTo(0.05, 1e-9));
    expect(p.effectiveMessage, RecognitionStage.generating.defaultMessage);

    final q = p.copyWith(generatedTokens: 900);
    expect(q.stage, RecognitionStage.generating);
    expect(q.fraction, 1);
    expect(q.generatedTokens, 900);
    expect(q.maxTokens, 900);

    const noCap = RecognitionProgress(
      stage: RecognitionStage.generating,
      generatedTokens: 12,
    );
    expect(noCap.fraction, isNull);
  });

  test('RecognitionStepPlan maps stages onto checklist indices', () {
    final plan = RecognitionStepPlan.planFor(isPhoto: true, isLocal: true);
    expect(plan.first, RecognitionStage.preparingImage);
    expect(plan[1], RecognitionStage.scanningText);
    expect(plan.last, RecognitionStage.matchingLibrary);
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.loadingModel),
        plan,
      ),
      2,
    );
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.encodingVision),
        plan,
      ),
      3,
    );
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.generating),
        plan,
      ),
      4,
    );
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.done),
        plan,
      ),
      plan.length,
    );
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.fallbackToLocal),
        plan,
      ),
      0,
    );
  });
}
