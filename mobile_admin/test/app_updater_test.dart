import 'package:flutter_test/flutter_test.dart';
import 'package:angevalencia_admin/core/app_updater_io.dart';

void main() {
  test('popup mise à jour prête : texte très court, 1 bouton, sans client', () {
    expect(kUpdateReadyTitle, 'Mise à jour prête');
    expect(kUpdateReadyBody, 'Appuyez pour installer');
    expect(kUpdateReadyButton, 'Installer');
    final all = '$kUpdateReadyTitle $kUpdateReadyBody $kUpdateReadyButton'.toLowerCase();
    expect(all.contains('client'), isFalse);
    expect(all.contains('serveur'), isFalse);
    expect(all.contains('ndk'), isFalse);
    expect(kUpdateReadyBody.split('\n').length, lessThanOrEqualTo(2));
    expect(kUpdateReadyBody.length, lessThanOrEqualTo(80));
  });
}
