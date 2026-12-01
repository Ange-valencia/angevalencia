import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia_admin/core/remote_config.dart';

RemoteUiSettings settings({
  bool enabled = true,
  String url = 'https://2-29-14-242.sslip.io/web/admin/r1/',
  int minShell = 9,
}) =>
    RemoteUiSettings(
      enabled: enabled,
      url: url,
      version: 'r1',
      minShellVersionCode: minShell,
      fallbackToNative: true,
    );

void main() {
  test('accepte HTTPS sur un hôte de production', () {
    expect(settings().isUsableFor(9), isTrue);
    expect(
      settings(url: 'https://2-29-14-242.sslip.io/web/admin/r1/')
          .isUsableFor(9),
      isTrue,
    );
  });

  test('refuse HTTP, hôte inconnu, désactivation et shell trop ancien', () {
    expect(
      settings(url: 'http://2-29-14-242.sslip.io/web/admin/r1/')
          .isUsableFor(9),
      isFalse,
    );
    expect(
      settings(url: 'https://evil.example/web/admin/r1/').isUsableFor(9),
      isFalse,
    );
    expect(settings(enabled: false).isUsableFor(9), isFalse);
    expect(settings(minShell: 10).isUsableFor(9), isFalse);
  });
}
