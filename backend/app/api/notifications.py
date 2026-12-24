"""Notifications consultables dans l'app (badge non-lus)."""
from fastapi import APIRouter, Depends
from fastapi import HTTPException
from sqlalchemy.orm import Session

from ..core.dependencies import require_client
from ..database import get_db
from ..models import Notification, User
from ..review_reminders import ensure_review_reminders
from ..schemas import NotificationOut

router = APIRouter()


@router.get("", response_model=list[NotificationOut])
def list_notifications(user: User = Depends(require_client),
                       db: Session = Depends(get_db)):
    # Rappel d'avis créé au plus une fois par produit acheté et récupéré.
    ensure_review_reminders(db, user.id)
    return (db.query(Notification)
            .filter(Notification.user_id == user.id)
            .order_by(Notification.id.desc())
            .limit(50).all())


@router.post("/review-reminders", response_model=list[NotificationOut])
def refresh_review_reminders(user: User = Depends(require_client),
                             db: Session = Depends(get_db)):
    """Vérification idempotente : aucun doublon, aucune relance après 5 jours."""
    created = ensure_review_reminders(db, user.id)
    return [NotificationOut.model_validate(n) for n in created]


@router.post("/{notification_id}/read", response_model=NotificationOut)
def mark_read(notification_id: int, user: User = Depends(require_client),
              db: Session = Depends(get_db)):
    notification = db.get(Notification, notification_id)
    if notification is None or notification.user_id != user.id:
        raise HTTPException(404, "Notification introuvable")
    notification.is_read = True
    db.commit()
    db.refresh(notification)
    return NotificationOut.model_validate(notification)
