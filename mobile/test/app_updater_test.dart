import 'package:flutter_test/flutter_test.dart';
import 'package:angevalencia/core/app_updater_io.dart';

void main() {
  test('popup mise à jour prête : texte très court, 1 bouton, sans admin', () {
    expect(kUpdateReadyTitle, 'Mise à jour prête');
    expect(kUpdateReadyBody, 'Appuyez pour installer');
    expect(kUpdateReadyButton, 'Installer');
    final all = '$kUpdateReadyTitle $kUpdateReadyBody $kUpdateReadyButton'.toLowerCase();
    expect(all.contains('administrateur'), isFalse);
    expect(all.contains('admin'), isFalse);
    expect(all.contains('serveur'), isFalse);
    expect(all.contains('ndk'), isFalse);
    // max 2 lignes : texte court
    expect(kUpdateReadyBody.split('\n').length, lessThanOrEqualTo(2));
    expect(kUpdateReadyBody.length, lessThanOrEqualTo(80));
  });
}
