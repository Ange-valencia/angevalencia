"""Suivi client des commandes AngeValencia (5 étapes, sans GPS).

Ce module centralise les statuts, les libellés et la création des
notifications internes. Il ne touche ni aux paiements ni au statut logistique
historique (`orders.status`).
"""
from sqlalchemy.orm import Session

from .models import (Notification, Order, OrderTracking, OrderTrackingEvent,
                     User)

TRACKING_STEPS = (
    "confirmee",
    "preparee",
    "remise_livreur",
    "en_livraison",
    "arrivee_destination",
)

TRACKING_EXCEPTIONS = ("annulee", "retour_entrepot")

VALID_TRACKING_STATUSES = set(TRACKING_STEPS) | set(TRACKING_EXCEPTIONS)

TRACKING_LABELS = {
    "confirmee": "Commande confirmée",
    "preparee": "Colis préparé",
    "remise_livreur": "Remis au livreur",
    "en_livraison": "En cours de livraison",
    "arrivee_destination": "Colis arrivé à destination",
    "annulee": "Commande annulée",
    "retour_entrepot": "Colis retourné à l'entrepôt",
}

# Notifications envoyées pour les changements importants (évite le bruit
# inutile pour « Colis préparé »).
IMPORTANT_TRACKING_STATUSES = {
    "confirmee",
    "remise_livreur",
    "en_livraison",
    "arrivee_destination",
}

# Reprise des commandes existantes, sans progression inventée.
LEGACY_TRACKING_MAP = {
    "commande_recue": "confirmee",
    "achat_chine": "preparee",
    "expedition": "remise_livreur",
    "en_transit": "en_livraison",
    "arrivee_ci": "en_livraison",
    "disponible_compagnie": "arrivee_destination",
    "recuperee": "arrivee_destination",
    "retour_entrepot": "retour_entrepot",
    "annulee": "annulee",
}


def tracking_label(status: str | None) -> str:
    return TRACKING_LABELS.get(status or "", status or "")


def next_tracking_status(status: str | None) -> str | None:
    """Étape suivante des 5 étapes, ou None à la fin / pour une exception."""
    if status not in TRACKING_STEPS:
        return TRACKING_STEPS[0]
    index = TRACKING_STEPS.index(status)
    return TRACKING_STEPS[index + 1] if index + 1 < len(TRACKING_STEPS) else None


def _tracking_notification_title(status: str) -> str:
    return {
        "confirmee": "Commande confirmée",
        "remise_livreur": "Colis remis au livreur",
        "en_livraison": "Livraison en cours",
        "arrivee_destination": "Colis arrivé à destination",
    }.get(status, tracking_label(status))


def _tracking_notification_body(order: Order, status: str) -> str:
    code = order.code
    if status == "confirmee":
        return (f"Votre commande {code} est confirmée. "
                "Vous pouvez suivre son avancement dans l'application.")
    if status == "remise_livreur":
        return (f"Votre colis de la commande {code} a été remis à notre livreur.")
    if status == "en_livraison":
        return (f"Votre colis de la commande {code} est en cours de livraison.")
    if status == "arrivee_destination":
        return (f"Votre colis de la commande {code} est arrivé à destination ! "
                "Vous pouvez suivre les modalités de réception prévues pour "
                "votre commande.")
    return f"Le suivi de la commande {code} a été mis à jour : {tracking_label(status)}."


def _notification_type(status: str) -> str:
    return f"tracking_{status}"


def set_tracking_status(
    db: Session,
    order: Order,
    status: str,
    actor: User | None = None,
    note: str | None = None,
    notify: bool = True,
) -> tuple[OrderTracking, bool]:
    """Met à jour le suivi et son historique.

    Retourne (suivi, notification_créée). Un statut identique est idempotent :
    aucun doublon d'historique ni de notification n'est créé.
    """
    if status not in VALID_TRACKING_STATUSES:
        raise ValueError("Statut de suivi invalide")

    tracking = order.tracking
    if tracking is None:
        tracking = OrderTracking(order_id=order.id, status=status)
        db.add(tracking)
        order.tracking = tracking
        old_status = None
    else:
        old_status = tracking.status

    if old_status == status:
        return tracking, False

    tracking.status = status
    tracking.updated_by_id = actor.id if actor is not None else None
    db.add(OrderTrackingEvent(
        order_id=order.id,
        status=status,
        note=note,
        changed_by_id=actor.id if actor is not None else None,
    ))

    notified = False
    if notify and status in IMPORTANT_TRACKING_STATUSES:
        ntype = _notification_type(status)
        exists = (db.query(Notification)
                  .filter(Notification.order_id == order.id,
                          Notification.type == ntype)
                  .first())
        if exists is None:
            db.add(Notification(
                user_id=order.user_id,
                order_id=order.id,
                type=ntype,
                title=_tracking_notification_title(status),
                body=_tracking_notification_body(order, status),
            ))
            notified = True

    return tracking, notified
