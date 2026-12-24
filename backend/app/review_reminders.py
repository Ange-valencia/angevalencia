"""Rappel d'avis : une seule notification, cinq jours après la réception.

Le rappel est créé paresseusement quand le client consulte ses notifications :
aucun worker, aucun envoi répétitif. Il est purement facultatif (aucun impact
sur paiement, commande ou avantage) et peut être ignoré comme n'importe quelle
notification (`POST /api/notifications/{id}/read`).

La date de référence est la réception confirmée du colis (statut `recuperee` /
`retiree`) : le client a réellement le produit en main avant d'être invité à
donner son avis. Les anciennes commandes sans historique utilisent `paid_at`.
"""
from datetime import datetime, timedelta, timezone

from sqlalchemy.orm import Session

from .models import Notification, Order, Review

REVIEW_REMINDER_TYPE = "review_reminder"
REVIEW_REMINDER_DAYS = 5
REVIEW_REMINDER_TITLE = "Que pensez-vous de votre produit ?"
REVIEW_REMINDER_BODY = (
    "Bonjour ! Nous espérons que votre achat chez Angevalencia vous satisfait. "
    "Que pensez-vous de votre produit ? Votre avis aidera les autres clients à faire leur choix."
)

_DELIVERED_STATUSES = ("recuperee", "retiree")


def _aware(value: datetime) -> datetime:
    return value if value.tzinfo is not None else value.replace(tzinfo=timezone.utc)


def _paid(order: Order) -> bool:
    if order.paid_at is not None:
        return True
    return any(p.type == "product" and p.status == "success" for p in order.payments)


def _reception_date(order: Order) -> datetime | None:
    dates: list[datetime] = []
    for event in order.status_history:
        if event.status in _DELIVERED_STATUSES and event.changed_at is not None:
            dates.append(_aware(event.changed_at))
    if order.tracking is not None and order.tracking.status == "retiree":
        for event in order.tracking.events:
            if event.status == "retiree" and event.changed_at is not None:
                dates.append(_aware(event.changed_at))
    if dates:
        return max(dates)
    # Anciennes commandes « récupérées » sans horodatage de réception.
    if order.status in _DELIVERED_STATUSES and order.paid_at is not None:
        return _aware(order.paid_at)
    return None


def ensure_review_reminders(db: Session, user_id: int, now: datetime | None = None) -> list[Notification]:
    """Crée au plus un rappel par (commande, produit), uniquement après 5 jours."""
    now = _aware(now or datetime.now(timezone.utc))
    threshold = now - timedelta(days=REVIEW_REMINDER_DAYS)
    orders = (db.query(Order)
              .filter(Order.user_id == user_id,
                      Order.status.in_(_DELIVERED_STATUSES))
              .all())
    created: list[Notification] = []
    for order in orders:
        if not _paid(order):
            continue
        received_at = _reception_date(order)
        if received_at is None or received_at > threshold:
            continue
        reviewed = {r.product_id for r in db.query(Review).filter(
            Review.user_id == user_id).all()}
        for item in order.items:
            if item.product_id in reviewed:
                continue
            exists = (db.query(Notification.id)
                      .filter(Notification.user_id == user_id,
                              Notification.order_id == order.id,
                              Notification.product_id == item.product_id,
                              Notification.type == REVIEW_REMINDER_TYPE)
                      .first())
            if exists is not None:
                continue
            notification = Notification(
                user_id=user_id,
                order_id=order.id,
                product_id=item.product_id,
                type=REVIEW_REMINDER_TYPE,
                title=REVIEW_REMINDER_TITLE,
                body=REVIEW_REMINDER_BODY,
            )
            db.add(notification)
            created.append(notification)
    if created:
        db.commit()
    return created
