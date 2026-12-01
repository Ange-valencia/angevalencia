import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia_admin/core/notifications/notification_rules.dart';
import 'package:angevalencia_admin/models.dart';

OrderInfo _order(int id) => OrderInfo(
  id: id,
  code: 'CMD-$id',
  status: 'commande_recue',
  totalProductXof: 1000,
);

PinResetRequest _pin(int id, {String status = 'pending'}) => PinResetRequest(
  id: id,
  fullName: 'Client $id',
  whatsapp: '+2250102030405',
  code: '1234',
  status: status,
);

void main() {
  test('le premier passage mémorise les historiques sans notifier', () {
    final batch = selectAdminNotifications(
      orders: [_order(4), _order(2)],
      pinResets: [_pin(8), _pin(6, status: 'resolved')],
      lastOrderId: null,
      lastPinResetId: null,
    );

    expect(batch.newOrders, isEmpty);
    expect(batch.newPinResets, isEmpty);
    expect(batch.lastOrderId, 4);
    expect(batch.lastPinResetId, 8);
  });

  test('les nouvelles commandes et demandes en attente sont retenues', () {
    final batch = selectAdminNotifications(
      orders: [_order(7), _order(3), _order(5)],
      pinResets: [_pin(9), _pin(7, status: 'resolved'), _pin(8)],
      lastOrderId: 4,
      lastPinResetId: 7,
    );

    expect(batch.newOrders.map((order) => order.id), [5, 7]);
    expect(batch.newPinResets.map((request) => request.id), [8, 9]);
    expect(batch.lastOrderId, 7);
    expect(batch.lastPinResetId, 9);
  });

  test('les identifiants vus ne reculent pas', () {
    final batch = selectAdminNotifications(
      orders: [_order(2)],
      pinResets: [_pin(1)],
      lastOrderId: 10,
      lastPinResetId: 20,
    );

    expect(batch.newOrders, isEmpty);
    expect(batch.newPinResets, isEmpty);
    expect(batch.lastOrderId, 10);
    expect(batch.lastPinResetId, 20);
  });

  test('un premier passage vide initialise à zéro', () {
    final batch = selectAdminNotifications(
      orders: const [],
      pinResets: const [],
      lastOrderId: null,
      lastPinResetId: null,
    );

    expect(batch.newOrders, isEmpty);
    expect(batch.newPinResets, isEmpty);
    expect(batch.lastOrderId, 0);
    expect(batch.lastPinResetId, 0);
  });
}
