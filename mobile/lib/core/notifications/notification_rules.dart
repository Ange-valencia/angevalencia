import '../../models.dart';

/// Résultat d'une synchronisation des notifications client.
class ClientNotificationBatch {
  const ClientNotificationBatch({required this.fresh, required this.lastSeen});

  /// Notifications non lues jamais encore traitées, dans l'ordre d'arrivée.
  final List<AppNotification> fresh;

  /// Identifiant maximum à mémoriser pour le prochain passage.
  final int? lastSeen;
}

/// Sélectionne les notifications à afficher.
///
/// Au premier passage ([lastSeen] null), on mémorise simplement l'historique
/// existant sans afficher de rafale de notifications. Ensuite, seules les
/// notifications non lues dont l'identifiant est supérieur au dernier vu sont
/// retenues.
ClientNotificationBatch selectClientNotifications({
  required List<AppNotification> items,
  required int? lastSeen,
}) {
  final maxId =
      items.isEmpty
          ? null
          : items
              .map((item) => item.id)
              .reduce((current, id) => id > current ? id : current);

  if (lastSeen == null) {
    return ClientNotificationBatch(fresh: const [], lastSeen: maxId ?? 0);
  }

  final fresh =
      items.where((item) => item.id > lastSeen && !item.isRead).toList()
        ..sort((a, b) => a.id.compareTo(b.id));

  final nextLastSeen = maxId == null || maxId < lastSeen ? lastSeen : maxId;

  return ClientNotificationBatch(fresh: fresh, lastSeen: nextLastSeen);
}
