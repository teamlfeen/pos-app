import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabeel_staff/theme.dart';

void main() {
  // طلب حسن 21/12: «ايكون الريال مش رس» — رمز الريال الرسمي كما في الموقع، بخط احتياطي يحويه
  test('amounts show the official riyal symbol, not «ر.س», and every text falls back to the riyal font', () {
    expect(money(1234.5), '1,234.50 ⃁');
    expect(money(7), isNot(contains('ر.س')));
    expect(kFontFallback, contains('SaudiRiyal'));
    expect(buildTheme(Brightness.light).textTheme.bodyMedium!.fontFamilyFallback, contains('SaudiRiyal'));
  });
}
