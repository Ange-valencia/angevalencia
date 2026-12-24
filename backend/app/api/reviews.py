"""Avis clients sur les produits AngeValencia.

Règles fortes, vérifiées côté serveur à chaque écriture :
- un avis public ne peut venir que d'un achat réellement payé ET récupéré ;
- une commande en attente de paiement ne donne aucun droit de note ;
- un seul avis par client et par produit (contrainte DB + upsert) ;
- l'identité affichée est un prénom/nom public, jamais une coordonnée ;
- la modération masque avec motif, elle ne supprime pas un avis négatif.
"""
from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import func
from sqlalchemy.orm import Session

from ..core.dependencies import require_admin, require_client
from ..database import get_db
from ..models import Order, OrderItem, Product, Review, User
from ..schemas import (ReviewEligibilityOut, ReviewIn, ReviewModerationIn,
                       ReviewOut, ReviewSummaryOut)

router = APIRouter()

# Statuts « colis récupéré » : historique logistique et suivi client.
ELIGIBLE_ORDER_STATUSES = ("recuperee", "retiree")
RATING_LABELS = {
    1: "Très déçu", 2: "Déçu", 3: "Correct", 4: "Très bien", 5: "Excellent",
}
REVIEW_REMINDER_DAYS = 5


def _public_name(candidate: str | None, user: User) -> str:
    """Identité publique uniquement : ni e-mail, ni téléphone."""
    value = (candidate or "").strip()
    if "@" in value or sum(ch.isdigit() for ch in value) >= 6:
        value = ""
    if not value:
        value = (user.full_name or "").strip().split()[0] if user.full_name else ""
    return value[:80] or "Client AngeValencia"


def _is_paid(order: Order) -> bool:
    """Seule la confirmation officielle fait foi (Payment.status='success').

    `paid_at` est la copie horodatée écrite par l'administrateur lors de cette
    confirmation. Aucun code de transaction saisi par le client ne suffit.
    """
    if order.paid_at is not None:
        return True
    return any(p.type == "product" and p.status == "success" for p in order.payments)


def _delivered_at(order: Order) -> datetime | None:
    statuses = set(ELIGIBLE_ORDER_STATUSES)
    candidates: list[datetime] = []
    for event in order.status_history:
        if event.status in statuses and event.changed_at is not None:
            candidates.append(event.changed_at)
    if order.tracking is not None and order.tracking.status == "retiree":
        for event in order.tracking.events:
            if event.status == "retiree" and event.changed_at is not None:
                candidates.append(event.changed_at)
    if candidates:
        return max(candidates)
    # Anciennes commandes « récupérées » sans historique détaillé.
    if order.status in statuses and order.paid_at is not None:
        return order.paid_at
    return None


def _verified_purchase(db: Session, user_id: int, product_id: int):
    """Dernier achat payé et récupéré de ce produit par ce client."""
    items = (db.query(OrderItem)
             .join(Order, Order.id == OrderItem.order_id)
             .filter(OrderItem.product_id == product_id, Order.user_id == user_id,
                     Order.status.in_(ELIGIBLE_ORDER_STATUSES))
             .order_by(Order.id.desc())
             .all())
    for item in items:
        order = db.get(Order, item.order_id)
        if order is not None and _is_paid(order) and _delivered_at(order) is not None:
            return order, item, _delivered_at(order)
    return None, None, None


def _review_out(review: Review) -> ReviewOut:
    return ReviewOut(
        id=review.id,
        product_id=review.product_id,
        rating=review.rating,
        comment=review.comment,
        user_name=review.public_name or "Client AngeValencia",
        verified_purchase=bool(review.verified_purchase),
        created_at=review.created_at,
    )


def _distribution(db: Session, product_ids: list[int], include_hidden: bool = False) -> dict[int, dict[str, int]]:
    query = db.query(Review.product_id, Review.rating, func.count(Review.id))
    if not include_hidden:
        query = query.filter(Review.is_hidden == False)  # noqa: E712
    rows = (query.filter(Review.product_id.in_(product_ids))
            .group_by(Review.product_id, Review.rating).all())
    result: dict[int, dict[str, int]] = {}
    for pid, rating, count in rows:
        result.setdefault(pid, {})[str(rating)] = int(count)
    return result


@router.get("/reviews/products/{product_id}/summary", response_model=ReviewSummaryOut)
def review_summary(product_id: int, db: Session = Depends(get_db)):
    """Moyenne, nombre et répartition des notes visibles sur la fiche produit."""
    if db.get(Product, product_id) is None:
        raise HTTPException(404, "Produit introuvable")
    count, average = (db.query(func.count(Review.id), func.avg(Review.rating))
                      .filter(Review.product_id == product_id,
                              Review.is_hidden == False)  # noqa: E712
                      .one())
    bucket = _distribution(db, [product_id]).get(product_id, {})
    return ReviewSummaryOut(
        product_id=product_id,
        count=int(count),
        average=round(float(average), 2) if average is not None else None,
        distribution={str(n): bucket.get(str(n), 0) for n in range(1, 6)},
    )


@router.get("/reviews/products/{product_id}", response_model=list[ReviewOut])
def list_reviews(product_id: int,
                 sort: str = Query("recent", pattern="^(recent|highest|lowest)$"),
                 db: Session = Depends(get_db)):
    if db.get(Product, product_id) is None:
        raise HTTPException(404, "Produit introuvable")
    reviews = (db.query(Review)
               .filter(Review.product_id == product_id,
                       Review.is_hidden == False)  # noqa: E712
               .order_by(*{
                   "recent": (Review.id.desc(),),
                   "highest": (Review.rating.desc(), Review.id.desc()),
                   "lowest": (Review.rating.asc(), Review.id.desc()),
               }[sort]).all())
    return [_review_out(r) for r in reviews]


@router.get("/reviews/my/{product_id}", response_model=ReviewEligibilityOut)
def my_review(product_id: int, user: User = Depends(require_client),
              db: Session = Depends(get_db)):
    """Éligibilité + éventuel avis du client connecté (sans coordonnées)."""
    if db.get(Product, product_id) is None:
        raise HTTPException(404, "Produit introuvable")
    review = (db.query(Review)
              .filter(Review.product_id == product_id, Review.user_id == user.id)
              .first())
    order, _item, purchased_at = _verified_purchase(db, user.id, product_id)
    if review is not None and review.is_hidden:
        eligible, reason = False, "Avis masqué par la modération"
    elif review is not None:
        eligible, reason = True, "Vous avez déjà donné votre avis sur ce produit"
    elif order is None:
        eligible, reason = False, "Achat payé et récupéré requis pour noter ce produit"
    else:
        eligible, reason = True, ""
    return ReviewEligibilityOut(
        product_id=product_id,
        eligible=eligible,
        reason=reason,
        order_id=order.id if order is not None else None,
        purchased_at=purchased_at,
        review=_review_out(review) if review is not None else None,
    )


@router.post("/reviews", response_model=ReviewOut)
def create_review(data: ReviewIn, user: User = Depends(require_client),
                  db: Session = Depends(get_db)):
    if db.get(Product, data.product_id) is None:
        raise HTTPException(404, "Produit introuvable")
    order, _item, _purchased_at = _verified_purchase(db, user.id, data.product_id)
    if order is None:
        raise HTTPException(
            403,
            "Achat non confirmé : vous devez avoir payé et récupéré ce produit pour laisser un avis.",
        )

    review = (db.query(Review)
              .filter(Review.product_id == data.product_id, Review.user_id == user.id)
              .first())
    if review is not None and review.is_hidden:
        # Un client ne peut pas contourner une modération en republiant.
        raise HTTPException(403, "Cet avis a été masqué par la modération")
    name = _public_name(data.public_name, user)
    if review is None:
        review = Review(product_id=data.product_id, user_id=user.id,
                        rating=data.rating, comment=data.comment,
                        public_name=name, verified_purchase=True)
        db.add(review)
    else:
        review.rating = data.rating
        review.comment = data.comment
        review.public_name = name
        review.verified_purchase = True
    db.commit()
    db.refresh(review)
    return _review_out(review)


@router.delete("/reviews/{review_id}", status_code=204)
def delete_review(review_id: int, user: User = Depends(require_client),
                  db: Session = Depends(get_db)):
    review = db.get(Review, review_id)
    if review is None or review.user_id != user.id:
        raise HTTPException(404, "Avis introuvable")
    db.delete(review)
    db.commit()
    return None


@router.get("/admin/reviews")
def admin_reviews(product_id: int | None = None,
                  rating: int | None = Query(None, ge=1, le=5),
                  hidden: bool | None = None,
                  verified: bool | None = None,
                  q: str | None = None,
                  db: Session = Depends(get_db),
                  _: User = Depends(require_admin)):
    """Tous les avis + statistiques (masqués inclus, jamais supprimés)."""
    query = db.query(Review)
    if product_id is not None:
        query = query.filter(Review.product_id == product_id)
    if rating is not None:
        query = query.filter(Review.rating == rating)
    if hidden is not None:
        query = query.filter(Review.is_hidden == hidden)
    if verified is not None:
        query = query.filter(Review.verified_purchase == verified)
    rows = query.order_by(Review.id.desc()).all()
    if q:
        needle = q.strip().lower()
        rows = [r for r in rows
                if needle in (r.comment or "").lower()
                or needle in (r.public_name or "").lower()]

    products = {p.id: p.name for p in db.query(Product).all()}
    visible = (Review.is_hidden == False)  # noqa: E712
    aggregate = (db.query(Review.product_id, func.count(Review.id), func.avg(Review.rating))
                 .filter(visible).group_by(Review.product_id).all())
    all_ids = list(products.keys())
    distribution = _distribution(db, all_ids)
    stats = []
    for pid, count, avg in aggregate:
        bucket = distribution.get(pid, {})
        stats.append({
            "product_id": pid,
            "product_name": products.get(pid, "Produit"),
            "count": int(count),
            "average": round(float(avg), 2) if avg is not None else None,
            "distribution": {str(n): bucket.get(str(n), 0) for n in range(1, 6)},
        })
    stats.sort(key=lambda s: s["count"], reverse=True)
    return {
        "reviews": [{
            "id": r.id,
            "product_id": r.product_id,
            "product_name": products.get(r.product_id, "Produit"),
            "rating": r.rating,
            "rating_label": RATING_LABELS.get(r.rating, ""),
            "comment": r.comment,
            "user_name": r.public_name or "Client AngeValencia",
            "verified_purchase": bool(r.verified_purchase),
            "is_hidden": bool(r.is_hidden),
            "hidden_reason": r.hidden_reason,
            "created_at": r.created_at,
        } for r in rows],
        "stats": stats,
        "total": len(rows),
        "hidden_count": sum(1 for r in db.query(Review).filter(
            Review.is_hidden == True).all()),  # noqa: E712
        "average_all": round(float(db.query(func.avg(Review.rating))
                                    .filter(visible).scalar() or 0), 2),
    }


@router.put("/admin/reviews/{review_id}/moderation")
def moderate_review(review_id: int, data: ReviewModerationIn,
                    db: Session = Depends(get_db),
                    _: User = Depends(require_admin)):
    review = db.get(Review, review_id)
    if review is None:
        raise HTTPException(404, "Avis introuvable")
    reason = (data.reason or "").strip()
    if data.is_hidden and not reason:
        raise HTTPException(400, "Un motif est requis pour masquer un avis")
    review.is_hidden = data.is_hidden
    review.hidden_reason = reason if data.is_hidden else None
    db.commit()
    db.refresh(review)
    return {"id": review.id, "is_hidden": bool(review.is_hidden),
            "hidden_reason": review.hidden_reason}
