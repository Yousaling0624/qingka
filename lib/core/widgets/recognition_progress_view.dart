import 'dart:async';

import 'package:flutter/material.dart';

import '../models/recognition_progress.dart';
import '../theme/app_tokens.dart';

/// Staged recognition progress checklist with live elapsed timer and token
/// progress during streaming generation.
class RecognitionProgressView extends StatefulWidget {
  const RecognitionProgressView({
    super.key,
    this.progress,
    required this.isPhoto,
    required this.isLocal,
    this.compact = false,
  });

  final RecognitionProgress? progress;
  final bool isPhoto;
  final bool isLocal;
  final bool compact;

  @override
  State<RecognitionProgressView> createState() =>
      _RecognitionProgressViewState();
}

class _RecognitionProgressViewState extends State<RecognitionProgressView> {
  Timer? _timer;
  late final DateTime _startedAt = DateTime.now();
  int _elapsedSeconds = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _elapsedSeconds = DateTime.now().difference(_startedAt).inSeconds;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<RecognitionStage> get _plan {
    final base = List<RecognitionStage>.from(
      RecognitionStepPlan.planFor(
        isPhoto: widget.isPhoto,
        isLocal: widget.isLocal,
      ),
    );
    final current = widget.progress?.stage;
    if (current != null &&
        current == RecognitionStage.loadingLora &&
        !base.contains(current)) {
      final idx = base.indexOf(RecognitionStage.loadingModel);
      base.insert(idx >= 0 ? idx + 1 : 0, current);
    }
    if (current != null &&
        current == RecognitionStage.searchingOnline &&
        !base.contains(current)) {
      final idx = base.indexOf(RecognitionStage.matchingLibrary);
      base.insert(idx >= 0 ? idx : base.length, current);
    }
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final progress = widget.progress;
    final plan = _plan;
    final active = progress == null
        ? 0
        : RecognitionStepPlan.activeIndex(progress, plan);
    final isDone = progress?.stage == RecognitionStage.done;
    final mins = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    final generating = progress?.stage == RecognitionStage.generating;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                progress?.effectiveMessage ??
                    (widget.isPhoto ? '正在准备识别照片…' : '正在理解你的描述…'),
                style: widget.compact
                    ? t.text.bodyStrong
                    : t.text.section.copyWith(color: t.textPrimary),
              ),
            ),
            Text('已耗时 $mins:$secs', style: t.text.caption),
          ],
        ),
        SizedBox(height: widget.compact ? t.space.sm : t.space.lg),
        for (var i = 0; i < plan.length; i++) ...[
          if (i > 0) SizedBox(height: t.space.xs),
          _StepRow(
            label: plan[i].label,
            detail: i == active && !isDone ? progress?.effectiveMessage : null,
            state: isDone || i < active
                ? _StepState.done
                : i == active
                ? _StepState.active
                : _StepState.pending,
          ),
        ],
        if (generating) ...[
          SizedBox(height: t.space.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(t.radii.pill),
            child: LinearProgressIndicator(
              value: progress?.fraction,
              minHeight: 4,
              backgroundColor: t.cardMuted,
              valueColor: AlwaysStoppedAnimation<Color>(t.accentStrong),
            ),
          ),
          SizedBox(height: t.space.xs),
          Text(
            progress != null && progress.generatedTokens > 0
                ? '已生成 ${progress.generatedTokens} tokens'
                      '${progress.maxTokens > 0 ? ' / 上限 ${progress.maxTokens}' : ''}'
                : '模型输出中…',
            style: t.text.caption,
          ),
        ],
      ],
    );
  }
}

enum _StepState { done, active, pending }

class _StepRow extends StatelessWidget {
  const _StepRow({required this.label, required this.state, this.detail});

  final String label;
  final _StepState state;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final Color color = switch (state) {
      _StepState.done => t.accentStrong,
      _StepState.active => t.textPrimary,
      _StepState.pending => t.textTertiary,
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (state == _StepState.done)
          Icon(Icons.check_circle_rounded, size: 16, color: t.accentStrong)
        else if (state == _StepState.active)
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: t.accentStrong,
            ),
          )
        else
          Container(
            width: 16,
            height: 16,
            alignment: Alignment.center,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: t.textTertiary,
                shape: BoxShape.circle,
              ),
            ),
          ),
        SizedBox(width: t.space.sm),
        Expanded(
          child: Text(
            label,
            style: t.text.captionStrong.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
