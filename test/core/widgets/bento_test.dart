import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/theme/app_theme.dart';
import 'package:qingka/core/widgets/animated_number.dart';
import 'package:qingka/core/widgets/bento.dart';

Widget _host(Widget child) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  testWidgets('BentoCard uses the 24dp radius and 20dp padding tokens', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const BentoCard(child: Text('内容'))));

    final container = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(BentoCard),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(container.padding, const EdgeInsets.all(20));
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(24));
    expect(decoration.color, const Color(0xFFFFFFFF));
  });

  testWidgets('PillButton reports taps for both styles', (tester) async {
    var primary = 0;
    var secondary = 0;
    await tester.pumpWidget(
      _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PillButton(
              label: '记录',
              style: PillButtonStyle.primary,
              onPressed: () => primary++,
            ),
            PillButton(label: '换一换', onPressed: () => secondary++),
          ],
        ),
      ),
    );

    await tester.tap(find.text('记录'));
    await tester.tap(find.text('换一换'));

    expect(primary, 1);
    expect(secondary, 1);
  });

  testWidgets('PillButton can show a spinner while keeping its label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const PillButton(
          label: '保存',
          style: PillButtonStyle.primary,
          loading: true,
        ),
      ),
    );

    expect(find.text('保存'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('segmented control reports the new value', (tester) async {
    var value = 7;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => AppSegmentedControl<int>(
            values: const [7, 14, 30],
            selected: value,
            labelOf: (item) => '$item 天',
            onChanged: (next) => setState(() => value = next),
          ),
        ),
      ),
    );

    await tester.tap(find.text('14 天'));
    await tester.pumpAndSettle();

    expect(value, 14);
  });

  testWidgets('ring group renders every datum label', (tester) async {
    final t = AppTheme.light().extension<AppTokens>()!;
    await tester.pumpWidget(
      _host(
        RingGroup(
          rings: [
            RingDatum(label: '热量', value: 1200, target: 1699, color: t.accent),
            RingDatum(
              label: '蛋白质',
              value: 60,
              target: 90,
              unit: 'g',
              color: t.protein,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('热量'), findsOneWidget);
    expect(find.text('蛋白质'), findsOneWidget);
    expect(find.text('1200'), findsOneWidget);
  });

  testWidgets('ring group annotates targets and reddens excess intake', (
    tester,
  ) async {
    final t = AppTheme.light().extension<AppTokens>()!;
    await tester.pumpWidget(
      _host(
        RingGroup(
          rings: [
            RingDatum(
              label: '碳水',
              value: 163,
              target: 160,
              unit: 'g',
              color: t.carbs,
              showTarget: true,
            ),
            RingDatum(
              label: '蛋白质',
              value: 60,
              target: 90,
              unit: 'g',
              color: t.protein,
              showTarget: true,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('/160g'), findsOneWidget);
    expect(find.text('/90g'), findsOneWidget);
    final overValue = tester.widget<Text>(find.text('163'));
    expect(overValue.style!.color, t.excess);
    final normalValue = tester.widget<Text>(find.text('60'));
    expect(normalValue.style!.color, t.textPrimary);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mini bar chart accepts labels', (tester) async {
    await tester.pumpWidget(
      _host(
        const SizedBox(
          width: 160,
          child: MiniBarChart(
            values: [120, -40, 0, 80],
            labels: ['一', '二', '三', '四'],
            semanticsLabel: '近四天缺口',
          ),
        ),
      ),
    );

    expect(find.text('一'), findsOneWidget);
    expect(find.text('四'), findsOneWidget);
  });

  testWidgets('empty hint shows title and action', (tester) async {
    await tester.pumpWidget(
      _host(
        EmptyHint(
          icon: Icons.restaurant_rounded,
          title: '还没记录',
          message: '把这一餐补上吧',
          action: PillButton(label: '＋记录', onPressed: () {}),
        ),
      ),
    );

    expect(find.text('还没记录'), findsOneWidget);
    expect(find.text('把这一餐补上吧'), findsOneWidget);
    expect(find.text('＋记录'), findsOneWidget);
  });

  testWidgets('AnimatedNumber rolls from zero to its value', (tester) async {
    final style = AppTheme.light().extension<AppTokens>()!.text.numberHero;
    await tester.pumpWidget(_host(AnimatedNumber(value: 1699, style: style)));

    expect(find.text('0'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('1699'), findsOneWidget);
  });
}
