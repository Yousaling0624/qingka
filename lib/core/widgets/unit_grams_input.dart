import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import 'number_input_formatter.dart';

/// Editable `1碗 ≈ [300] g` row shared by the edit-entry sheet and the
/// add-food portion sheet.
///
/// Only edits the current record's unit weight; library defaults are left
/// untouched by callers.
class UnitGramsInput extends StatelessWidget {
  const UnitGramsInput({
    super.key,
    required this.unitLabel,
    required this.controller,
    required this.onChanged,
    this.errorText,
    this.enabled = true,
  });

  final String unitLabel;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String? errorText;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('1$unitLabel ≈', style: t.text.body),
            SizedBox(width: t.space.xs),
            SizedBox(
              width: 112,
              child: TextField(
                key: const Key('unit-grams-input'),
                controller: controller,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: const [
                  DecimalTextInputFormatter(
                    maxIntegerDigits: 4,
                    maxDecimalDigits: 2,
                  ),
                ],
                decoration: InputDecoration(
                  isDense: true,
                  suffixText: 'g',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: t.space.sm,
                    vertical: t.space.xs,
                  ),
                ),
                onChanged: onChanged,
              ),
            ),
          ],
        ),
        if (errorText != null) ...[
          SizedBox(height: t.space.xxs),
          Text(
            errorText!,
            style: t.text.caption.copyWith(color: t.warningStrong),
          ),
        ],
      ],
    );
  }
}
