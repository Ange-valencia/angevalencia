import 'package:angevalencia/core/order_filters.dart';
import 'package:angevalencia/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Commande minimale realiste (champs lus par Order.fromJson).
Order buildOrder(
  int id, {
  required String status,
  String? trackingStatus,
  String? paidAt,
  List<Map<String, dynamic>>? payments,
  String? shippingFeeStatus,
}) {
  return Order.fromJson({
    'id': id,
    'code': 'AV-2026-000$id',
    'unique_code': 'CMD-000$id',
    'status': status,
    'tracking_status': trackingStatus,
    'paid_at': paidAt,
    'total_product_xof': 50000,
    'shipping_fee_xof': 2500,
    'shipping_fee_status': shippingFeeStatus ?? 'pending',
    'created_at': '2026-12-10T09:30:00Z',
    'company': {'id': 1, 'name': 'UTB', 'priority': 1},
    'items': [
      {
        'id': id * 10,
        'product_id': 7,
        'product_name': 'Téléphone Test',
        'size_label': '128 Go',
        'color_label': 'Noir',
        'unit_price_xof': 25000,
        'quantity': 2,
        'line_total_xof': 50000,
      },
    ],
    'payments': payments ?? [],
  });
}

Map<String, dynamic> pendingPayment() => {
  'id': 1,
  'type': 'product',
  'method': 'wave',
  'amount_xof': 50000,
  'status': 'pending',
  'operator_transaction_id': 'CMD-CODE',
};

Map<String, dynamic> successPayment() => {
  ...pendingPayment(),
  'status': 'success',
};

void main() {
  group('rubrique Mes achats', () {
    test('les huit filtres demandes sont present', () {
      expect(orderFilters.length, 8);
      expect(orderFilters.map((f) => f.label).toList(), [
        'Toutes',
        'En attente de paiement',
        'Payées',
        'En préparation',
        'Remises au transporteur',
        "Disponibles à l'agence",
        'Retirées',
        'Annulées',
      ]);
    });

    test('une commande creee mais non payee est en attente', () {
      final order = buildOrder(1, status: 'commande_recue');
      expect(order.trackingStatus, 'attente_paiement');
      expect(isPendingPayment(order), isTrue);
      expect(matchesOrderFilter(order, 'pending'), isTrue);
      expect(matchesOrderFilter(order, 'paid'), isFalse);
    });

    test('un code de transaction saisi ne prouve pas le paiement', () {
      final order = buildOrder(
        2,
        status: 'commande_recue',
        payments: [pendingPayment()],
      );
      expect(
        isPendingPayment(order),
        isTrue,
        reason: 'Payment.status=pending ne doit jamais etre considere paye',
      );
    });

    test('une commande payee n est plus en attente', () {
      final order = buildOrder(
        3,
        status: 'payee',
        trackingStatus: 'payee',
        paidAt: '2026-12-11T08:00:00Z',
        payments: [successPayment()],
      );
      expect(order.isPaid, isTrue);
      expect(isPendingPayment(order), isFalse);
      expect(matchesOrderFilter(order, 'paid'), isTrue);
      expect(matchesOrderFilter(order, 'pending'), isFalse);
    });

    test('chaque filtre ne retient que son statut', () {
      final orders = <Order>[
        buildOrder(1, status: 'commande_recue'),
        buildOrder(
          2,
          status: 'payee',
          trackingStatus: 'payee',
          paidAt: '2026-12-11T08:00:00Z',
        ),
        buildOrder(3, status: 'en_preparation', trackingStatus: 'preparee'),
        buildOrder(
          4,
          status: 'remise_transporteur',
          trackingStatus: 'remise_transporteur',
          paidAt: '2026-12-11T08:00:00Z',
        ),
        buildOrder(
          5,
          status: 'disponible_agence',
          trackingStatus: 'disponible_agence',
          paidAt: '2026-12-11T08:00:00Z',
        ),
        buildOrder(
          6,
          status: 'recuperee',
          trackingStatus: 'retiree',
          paidAt: '2026-12-11T08:00:00Z',
        ),
        buildOrder(7, status: 'annulee', trackingStatus: 'annulee'),
      ];

      final expected = {
        'all': 7,
        'pending': 1,
        'paid': 4,
        'preparing': 1,
        'carrier': 1,
        'agency': 1,
        'retrieved': 1,
        'cancelled': 1,
      };
      for (final filter in orderFilters) {
        final matches =
            orders.where((o) => matchesOrderFilter(o, filter.key)).length;
        expect(matches, expected[filter.key], reason: 'filtre ${filter.key}');
      }
    });

    test('la fiche detaille conserve date quantite prix et transporteur', () {
      final order = buildOrder(
        8,
        status: 'payee',
        trackingStatus: 'payee',
        paidAt: '2026-12-11T08:00:00Z',
      );
      expect(order.createdAt, DateTime.parse('2026-12-10T09:30:00Z'));
      expect(order.items.single.quantity, 2);
      expect(order.items.single.unitPriceXof, 25000);
      expect(order.items.single.lineTotalXof, 50000);
      expect(order.company?.name, 'UTB');
      expect(order.shippingFeeXof, 2500);
      expect(trackingLabel(order.trackingStatus), 'Payée');
    });
  });
}
