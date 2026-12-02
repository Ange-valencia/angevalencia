import 'package:flutter_test/flutter_test.dart';
import 'package:angevalencia_admin/core/app_updater_io.dart';

void main() {
  test('mise à jour 100% automatique : message haut court, AUCUN bouton', () {
    expect(kUpdateInProgressMessage, 'Mise à jour en cours...');
    expect(kAppUpToDateMessage, 'App à jour');
    final all = '$kUpdateInProgressMessage $kAppUpToDateMessage'.toLowerCase();
    expect(all.contains('plus tard'), isFalse);
    expect(all.contains('télécharger et installer'), isFalse);
    expect(all.contains('client'), isFalse);
  });
}
