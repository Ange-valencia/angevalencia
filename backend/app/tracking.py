"""Suivi client des commandes AngeValencia (6 étapes, sans GPS).

Ce module centralise les statuts, les libellés et la création des
notifications internes. Il ne touche ni aux paiements ni au statut logistique
historique (`orders.status`).
"""
from sqlalchemy.orm import Session

from .models import (Notification, Order, OrderTracking, OrderTrackingEvent,
                     User)

TRACKING_STEPS = (
    "attente_paiement",
    "payee",
    "preparee",
    "remise_transporteur",
    "disponible_agence",
    "retiree",
)

TRACKING_EXCEPTIONS = ("annulee", "retour_entrepot")

VALID_TRACKING_STATUSES = set(TRACKING_STEPS) | set(TRACKING_EXCEPTIONS)

TRACKING_LABELS = {
    "attente_paiement": "En attente de paiement",
    "payee": "Payée",
    "preparee": "En préparation",
    "remise_transporteur": "Remise au transporteur",
    "disponible_agence": "Disponible à l'agence",
    "retiree": "Retirée",
    "annulee": "Commande annulée",
    "retour_entrepot": "Colis retourné à l'entrepôt",
}

# Notifications envoyées pour les changements importants (évite le bruit
# inutile pour « Colis préparé »).
IMPORTANT_TRACKING_STATUSES = {
    "payee",
    "remise_transporteur",
    "disponible_agence",
    "retiree",
}

# Reprise des commandes existantes, sans progression inventée.
LEGACY_TRACKING_MAP = {
    "commande_recue": "attente_paiement",
    "achat_chine": "preparee",
    "expedition": "remise_transporteur",
    "en_transit": "remise_transporteur",
    "arrivee_ci": "remise_transporteur",
    "disponible_compagnie": "disponible_agence",
    "recuperee": "retiree",
    "confirmee": "attente_paiement",
    "remise_livreur": "remise_transporteur",
    "en_livraison": "remise_transporteur",
    "arrivee_destination": "disponible_agence",
    "retour_entrepot": "retour_entrepot",
    "annulee": "annulee",
}


def tracking_label(status: str | None) -> str:
    value = LEGACY_TRACKING_MAP.get(status or "", status or "")
    return TRACKING_LABELS.get(value, value)


def next_tracking_status(status: str | None) -> str | None:
    """Étape suivante des six étapes, ou None à la fin / pour une exception."""
    status = LEGACY_TRACKING_MAP.get(status or "", status)
    if status not in TRACKING_STEPS:
        return TRACKING_STEPS[0]
    index = TRACKING_STEPS.index(status)
    return TRACKING_STEPS[index + 1] if index + 1 < len(TRACKING_STEPS) else None


def _tracking_notification_title(status: str) -> str:
    return {
        "payee": "Paiement confirmé",
        "remise_transporteur": "Colis remis au transporteur",
        "disponible_agence": "Colis disponible à l'agence",
        "retiree": "Colis retiré",
    }.get(status, tracking_label(status))


def _tracking_notification_body(order: Order, status: str) -> str:
    code = order.code
    if status == "payee":
        return (f"Le paiement des produits de la commande {code} est confirmé. "
                "AngeValencia prépare votre colis.")
    if status == "remise_transporteur":
        return (f"Le colis de la commande {code} a été remis à la compagnie "
                "de transport choisie.")
    if status == "disponible_agence":
        company = order.company.name if order.company is not None else "l'agence"
        city = order.city.name if order.city is not None else "votre ville"
        return (f"Le colis de la commande {code} est disponible à l'agence "
                f"{company} de {city}. Les frais de transport se règlent "
                "directement auprès de la compagnie au retrait.")
    if status == "retiree":
        return f"Le colis de la commande {code} a été retiré à l'agence."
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
