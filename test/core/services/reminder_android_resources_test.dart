import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('release resource shrinking keeps the notification icon', () {
    final icon = File('android/app/src/main/res/drawable/ic_stat_qingka.xml');
    final keep = File('android/app/src/main/res/raw/keep.xml');

    expect(icon.existsSync(), isTrue);
    expect(keep.existsSync(), isTrue);
    expect(keep.readAsStringSync(), contains('@drawable/ic_stat_qingka'));
  });

  test('manifest declares the notification runtime permission', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml');
    expect(
      manifest.readAsStringSync(),
      contains('android.permission.POST_NOTIFICATIONS'),
    );
  });
}
