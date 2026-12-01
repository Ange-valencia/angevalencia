import '../../models.dart';

/// Résultat d'une synchronisation des notifications admin.
class AdminNotificationBatch {
  const AdminNotificationBatch({
    required this.newOrders,
    required this.newPinResets,
    required this.lastOrderId,
    required this.lastPinResetId,
  });

  final List<OrderInfo> newOrders;
  final List<PinResetRequest> newPinResets;
  final int? lastOrderId;
  final int? lastPinResetId;
}

int? _maxId(Iterable<int> ids) {
  int? max;
  for (final id in ids) {
    if (max == null || id > max) max = id;
  }
  return max;
}

/// Sélectionne les nouvelles commandes et demandes de code oublié.
///
/// Au premier passage, l'historique est mémorisé sans notification pour éviter
/// une rafale. Ensuite, seuls les identifiants supérieurs au dernier vu sont
/// retenus ; pour les codes oubliés, seules les demandes encore en attente.
AdminNotificationBatch selectAdminNotifications({
  required List<OrderInfo> orders,
  required List<PinResetRequest> pinResets,
  required int? lastOrderId,
  required int? lastPinResetId,
}) {
  final maxOrderId = _maxId(orders.map((order) => order.id));
  final maxPinResetId = _maxId(pinResets.map((request) => request.id));

  final newOrders =
      lastOrderId == null
          ? const <OrderInfo>[]
          : (orders.where((order) => order.id > lastOrderId).toList()
            ..sort((a, b) => a.id.compareTo(b.id)));

  final newPinResets =
      lastPinResetId == null
          ? const <PinResetRequest>[]
          : (pinResets
              .where(
                (request) =>
                    request.id > lastPinResetId && request.status == 'pending',
              )
              .toList()
            ..sort((a, b) => a.id.compareTo(b.id)));

  final nextOrderId =
      maxOrderId == null || (lastOrderId != null && maxOrderId < lastOrderId)
          ? lastOrderId
          : maxOrderId;
  final nextPinResetId =
      maxPinResetId == null ||
              (lastPinResetId != null && maxPinResetId < lastPinResetId)
          ? lastPinResetId
          : maxPinResetId;

  return AdminNotificationBatch(
    newOrders: newOrders,
    newPinResets: newPinResets,
    lastOrderId: lastOrderId == null ? (maxOrderId ?? 0) : nextOrderId,
    lastPinResetId:
        lastPinResetId == null ? (maxPinResetId ?? 0) : nextPinResetId,
  );
}
