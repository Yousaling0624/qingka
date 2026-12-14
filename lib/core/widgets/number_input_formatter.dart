import 'package:flutter/services.dart';

/// Keeps numeric fields to a sane shape before parsing.
///
/// The goal is not to validate the range (a 3000g cap is checked in Dart) but
/// to stop pasted/held keys from producing "1000000000" and a live preview of
/// absurd values. Invalid edits are rejected wholesale, leaving the previous
/// text in place.
class DecimalTextInputFormatter extends TextInputFormatter {
  const DecimalTextInputFormatter({
    this.maxIntegerDigits = 4,
    this.maxDecimalDigits = 4,
  });

  final int maxIntegerDigits;
  final int maxDecimalDigits;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;
    final pattern = RegExp(
      '^\\d{0,$maxIntegerDigits}(?:\\.\\d{0,$maxDecimalDigits})?\$',
    );
    return pattern.hasMatch(newValue.text) ? newValue : oldValue;
  }
}
