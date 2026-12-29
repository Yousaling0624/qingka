import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/models/recognition_progress.dart';

void main() {
  test(
    'RecognitionStage covers all required stages with labels and messages',
    () {
      expect(RecognitionStage.values, hasLength(10));
      for (final stage in RecognitionStage.values) {
        expect(stage.label, isNotEmpty);
        expect(stage.defaultMessage, isNotEmpty);
      }
    },
  );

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
    expect(plan.first, RecognitionStage.loadingModel);
    expect(plan.last, RecognitionStage.matchingLibrary);
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.loadingModel),
        plan,
      ),
      0,
    );
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.encodingVision),
        plan,
      ),
      1,
    );
    expect(
      RecognitionStepPlan.activeIndex(
        const RecognitionProgress(stage: RecognitionStage.generating),
        plan,
      ),
      2,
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
