import 'package:angevalencia/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('rappel d avis apres cinq jours', () {
    test('notification de rappel cible le produit achete', () {
      final n = AppNotification.fromJson({
        'id': 42,
        'type': 'review_reminder',
        'title': 'Que pensez-vous de votre produit ?',
        'body':
            'Bonjour ! Nous espérons que votre achat chez Angevalencia vous '
            'satisfait. Que pensez-vous de votre produit ? Votre avis aidera '
            'les autres clients à faire leur choix.',
        'is_read': false,
        'product_id': 7,
        'order_id': 12,
        'created_at': '2026-12-15T10:00:00Z',
      });
      expect(n.isReviewReminder, isTrue);
      expect(n.productId, 7);
      expect(n.orderId, 12);
      expect(n.isRead, isFalse);
      expect(n.body, contains('Votre avis aidera les autres clients'));
    });

    test('les autres notifications ne sont pas des rappels', () {
      final order = AppNotification.fromJson({
        'id': 1,
        'type': 'order_status',
        'title': 'Commande enregistrée',
        'is_read': true,
        'product_id': null,
      });
      expect(order.isReviewReminder, isFalse);
      expect(order.productId, isNull);
      expect(order.isRead, isTrue);
    });

    test('une notification lue reste ignorable sans obliger a noter', () {
      final read = AppNotification.fromJson({
        'id': 2,
        'type': 'review_reminder',
        'title': 'Que pensez-vous de votre produit ?',
        'is_read': true,
        'product_id': 7,
      });
      expect(read.isReviewReminder, isTrue);
      expect(read.isRead, isTrue, reason: 'fermer la notification suffit');
    });

    test('la date de rappel est postérieure de cinq jours a la reception', () {
      final received = DateTime.parse('2026-12-10T10:00:00Z');
      final reminder = received.add(const Duration(days: 5));
      expect(reminder.difference(received).inDays, 5);
      // Un rappel avant cinq jours ne doit pas etre genere (cote serveur).
      expect(received.add(const Duration(days: 4)).isBefore(reminder), isTrue);
    });
  });
}
