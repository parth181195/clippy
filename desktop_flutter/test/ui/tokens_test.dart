import 'package:clippy_desktop/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('meta text clears WCAG AA on black', () {
    expect(contrastOnBlack(bone(Bone.meta)), greaterThanOrEqualTo(4.5));
  });

  test('the selected outline clears the 3:1 non-text minimum', () {
    expect(contrastOnBlack(bone(Bone.selectedOutline)), greaterThanOrEqualTo(3.0));
  });

  test('theme is opaque black with no splash', () {
    final t = clippyTheme();
    expect(t.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(t.splashFactory, NoSplash.splashFactory);
  });
}
