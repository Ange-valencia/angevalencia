import '../../models.dart';

/// Résultat d'une synchronisation des notifications admin.
class AdminNotificationBatch {
  const AdminNotificationBatch({
    required this.newOrders,
    required this.lastOrderId,
  });

  final List<OrderInfo> newOrders;
  final int? lastOrderId;
}

int? _maxId(Iterable<int> ids) {
  int? max;
  for (final id in ids) {
    if (max == null || id > max) max = id;
  }
  return max;
}

/// Sélectionne les nouvelles commandes.
///
/// Au premier passage, l'historique est mémorisé sans notification pour éviter
/// une rafale. Ensuite, seuls les identifiants supérieurs au dernier vu sont
/// retenus.
AdminNotificationBatch selectAdminNotifications({
  required List<OrderInfo> orders,
  required int? lastOrderId,
}) {
  final maxOrderId = _maxId(orders.map((order) => order.id));

  final newOrders =
      lastOrderId == null
          ? const <OrderInfo>[]
          : (orders.where((order) => order.id > lastOrderId).toList()
            ..sort((a, b) => a.id.compareTo(b.id)));

  final nextOrderId =
      maxOrderId == null || (lastOrderId != null && maxOrderId < lastOrderId)
          ? lastOrderId
          : maxOrderId;

  return AdminNotificationBatch(
    newOrders: newOrders,
    lastOrderId: lastOrderId == null ? (maxOrderId ?? 0) : nextOrderId,
  );
}
