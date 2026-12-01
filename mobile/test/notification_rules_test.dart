import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia/core/notifications/notification_rules.dart';
import 'package:angevalencia/models.dart';

AppNotification _notification(int id, {bool isRead = false}) => AppNotification(
  id: id,
  type: 'order_status',
  title: 'Notification $id',
  isRead: isRead,
);

void main() {
  test('le premier passage mémorise l historique sans notifier', () {
    final batch = selectClientNotifications(
      items: [_notification(3), _notification(1, isRead: true)],
      lastSeen: null,
    );

    expect(batch.fresh, isEmpty);
    expect(batch.lastSeen, 3);
  });

  test('seules les nouvelles notifications non lues sont retenues', () {
    final batch = selectClientNotifications(
      items: [
        _notification(5, isRead: true),
        _notification(7),
        _notification(2),
        _notification(6),
      ],
      lastSeen: 4,
    );

    expect(batch.fresh.map((item) => item.id), [6, 7]);
    expect(batch.lastSeen, 7);
  });

  test('le dernier identifiant vu ne recule pas', () {
    final batch = selectClientNotifications(
      items: [_notification(2)],
      lastSeen: 9,
    );

    expect(batch.fresh, isEmpty);
    expect(batch.lastSeen, 9);
  });

  test('un premier passage sans notification initialise à zéro', () {
    final batch = selectClientNotifications(items: const [], lastSeen: null);

    expect(batch.fresh, isEmpty);
    expect(batch.lastSeen, 0);
  });
}
