import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/widgets/common.dart';

void main() {
  testWidgets('progress bar paints a full-height fraction of its track', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              height: 8,
              child: ProgressBar(value: 0.5, color: Color(0xFF0000FF)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final boxes = find.descendant(
      of: find.byType(ProgressBar),
      matching: find.byType(ColoredBox),
    );
    expect(boxes, findsNWidgets(2));
    expect(tester.getSize(boxes.at(0)), const Size(200, 8));
    expect(tester.getSize(boxes.at(1)), const Size(100, 8));
  });

  testWidgets('progress bar clamps values above one', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              height: 8,
              child: ProgressBar(value: 1.4, color: Color(0xFF0000FF)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final fill = find
        .descendant(
          of: find.byType(ProgressBar),
          matching: find.byType(ColoredBox),
        )
        .at(1);
    expect(tester.getSize(fill), const Size(200, 8));
  });
}
