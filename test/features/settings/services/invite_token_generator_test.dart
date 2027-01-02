import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kohera/features/settings/services/invite_token_generator.dart';

void main() {
  test('default length is 16', () {
    expect(generateTokenString(), hasLength(inviteTokenLength));
    expect(inviteTokenLength, 16);
  });

  test('respects a custom length', () {
    expect(generateTokenString(24), hasLength(24));
  });

  test('uses only alphanumeric characters', () {
    final token = generateTokenString(256);
    expect(token, matches(RegExp(r'^[A-Za-z0-9]+$')));
  });

  test('successive values differ', () {
    expect(generateTokenString(), isNot(generateTokenString()));
  });

  test('accepts an injected random source', () {
    final a = generateTokenString(16, Random(42));
    final b = generateTokenString(16, Random(42));
    expect(a, b);
  });
}
