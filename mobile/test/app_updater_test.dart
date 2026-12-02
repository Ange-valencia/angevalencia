import 'package:flutter_test/flutter_test.dart';
import 'package:angevalencia/core/app_updater_io.dart';

void main() {
  test('mise à jour 100% automatique : message haut court, AUCUN bouton', () {
    expect(kUpdateInProgressMessage, 'Mise à jour en cours...');
    expect(kAppUpToDateMessage, 'App à jour');
    // pas de bouton "Plus tard" / "Télécharger et installer" / "Installer" exposé
    final all = '$kUpdateInProgressMessage $kAppUpToDateMessage'.toLowerCase();
    expect(all.contains('plus tard'), isFalse);
    expect(all.contains('télécharger et installer'), isFalse);
    expect(all.contains('administrateur'), isFalse);
    expect(all.contains('serveur'), isFalse);
  });
}
