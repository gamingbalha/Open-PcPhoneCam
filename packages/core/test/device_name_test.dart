import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('keeps a normal name', () {
    expect(sanitizeDeviceName('GAMING-PC-Ben'), 'GAMING-PC-Ben');
    expect(sanitizeDeviceName("Ben's Galaxy S24"), "Ben's Galaxy S24");
  });

  test('strips control and bidi characters, collapses whitespace', () {
    expect(sanitizeDeviceName('  evil\u202Egpj.exe\n\tPC\u0000 '), 'evilgpj.exe PC');
  });

  test('caps at 63 UTF-8 bytes without splitting a character', () {
    final s = sanitizeDeviceName('ä' * 40); // 2 bytes each
    expect(utf8.encode(s).length, lessThanOrEqualTo(63));
    expect(s, 'ä' * 31);
    expect(sanitizeDeviceName('😀' * 20), '😀' * 15);
  });

  test('empty when nothing is left', () {
    expect(sanitizeDeviceName(' \u200B\u202E '), '');
  });

  test('remember_request carries the PC name and accepts the old form', () {
    final m = decodeMessage(encodeMessage(const RememberRequest('GAMING-PC-Ben')));
    expect((m as RememberRequest).name, 'GAMING-PC-Ben');
    expect((decodeMessage('{"t":"remember_request"}') as RememberRequest).name, '');
  });
}
