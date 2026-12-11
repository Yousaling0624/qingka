import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingka/core/providers.dart';
import 'package:qingka/core/utils/dates.dart';

void main() {
  test('select normalizes the selected day', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container
        .read(selectedDayProvider.notifier)
        .select(DateTime(2026, 1, 2, 23, 59));

    expect(container.read(selectedDayProvider), DateTime(2026, 1, 2));
  });

  test('rollOver moves today to the next day', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(selectedDayProvider.notifier);
    notifier.today();
    final today = container.read(selectedDayProvider);
    final tomorrow = today.add(const Duration(days: 1));

    notifier.rollOver(tomorrow);

    expect(container.read(selectedDayProvider), tomorrow);
  });

  test('rollOver keeps a manually selected past day', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(selectedDayProvider.notifier);
    notifier.today();
    final today = container.read(selectedDayProvider);
    final past = today.subtract(const Duration(days: 3));
    notifier.select(past);

    notifier.rollOver(today.add(const Duration(days: 1)));

    expect(container.read(selectedDayProvider), startOfDay(past));
  });
}
