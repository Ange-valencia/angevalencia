import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia_admin/core/notifications/notification_rules.dart';
import 'package:angevalencia_admin/models.dart';

OrderInfo _order(int id) => OrderInfo(
  id: id,
  code: 'CMD-$id',
  status: 'commande_recue',
  totalProductXof: 1000,
);

void main() {
  test('le premier passage mémorise l’historique sans notifier', () {
    final batch = selectAdminNotifications(
      orders: [_order(4), _order(2)],
      lastOrderId: null,
    );

    expect(batch.newOrders, isEmpty);
    expect(batch.lastOrderId, 4);
  });

  test('les nouvelles commandes sont retenues', () {
    final batch = selectAdminNotifications(
      orders: [_order(7), _order(3), _order(5)],
      lastOrderId: 4,
    );

    expect(batch.newOrders.map((order) => order.id), [5, 7]);
    expect(batch.lastOrderId, 7);
  });

  test('les identifiants vus ne reculent pas', () {
    final batch = selectAdminNotifications(
      orders: [_order(2)],
      lastOrderId: 10,
    );

    expect(batch.newOrders, isEmpty);
    expect(batch.lastOrderId, 10);
  });

  test('un premier passage vide initialise à zéro', () {
    final batch = selectAdminNotifications(
      orders: const [],
      lastOrderId: null,
    );

    expect(batch.newOrders, isEmpty);
    expect(batch.lastOrderId, 0);
  });
}
