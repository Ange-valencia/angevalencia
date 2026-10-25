"""Avis clients sur les produits.

Seuls les clients qui ont réellement acheté le produit (commande au statut
terminal « recuperee » = colis récupéré/livré) peuvent déposer un avis.
La condition est vérifiée côté serveur à chaque soumission.
"""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ..core.dependencies import require_client
from ..database import get_db
from ..models import Order, OrderItem, Product, Review, User
from ..schemas import ReviewIn, ReviewOut

router = APIRouter()

# Statuts de commande considérés comme « livrée » pour autoriser un avis.
ELIGIBLE_STATUSES = ("recuperee",)


def _has_bought(db: Session, user_id: int, product_id: int) -> bool:
    return (db.query(OrderItem.id)
            .join(Order, Order.id == OrderItem.order_id)
            .filter(OrderItem.product_id == product_id,
                    Order.user_id == user_id,
                    Order.status.in_(ELIGIBLE_STATUSES))
            .first() is not None)


def _review_out(review: Review) -> ReviewOut:
    return ReviewOut(
        id=review.id,
        product_id=review.product_id,
        rating=review.rating,
        comment=review.comment,
        user_name=review.user.full_name if review.user else "Client AngeValencia",
        created_at=review.created_at,
    )


@router.get("/reviews/products/{product_id}", response_model=list[ReviewOut])
def list_reviews(product_id: int, user: User = Depends(require_client),
                 db: Session = Depends(get_db)):
    if db.get(Product, product_id) is None:
        raise HTTPException(404, "Produit introuvable")
    reviews = (db.query(Review)
               .filter(Review.product_id == product_id)
               .order_by(Review.id.desc())
               .all())
    return [_review_out(r) for r in reviews]


@router.get("/reviews/my/{product_id}")
def my_review(product_id: int, user: User = Depends(require_client),
              db: Session = Depends(get_db)):
    """Éligibilité + éventuel avis déjà déposé par l'utilisateur connecté."""
    if db.get(Product, product_id) is None:
        raise HTTPException(404, "Produit introuvable")
    review = (db.query(Review)
              .filter(Review.product_id == product_id, Review.user_id == user.id)
              .first())
    return {
        "eligible": _has_bought(db, user.id, product_id),
        "review": _review_out(review) if review else None,
    }


@router.post("/reviews", response_model=ReviewOut)
def create_review(data: ReviewIn, user: User = Depends(require_client),
                  db: Session = Depends(get_db)):
    product = db.get(Product, data.product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    if not _has_bought(db, user.id, data.product_id):
        raise HTTPException(403, "Achat non confirmé : vous devez avoir acheté et récupéré ce produit pour laisser un avis.")
    review = (db.query(Review)
              .filter(Review.product_id == data.product_id, Review.user_id == user.id)
              .first())
    if review is None:
        review = Review(product_id=data.product_id, user_id=user.id,
                        rating=data.rating, comment=data.comment)
        db.add(review)
    else:
        review.rating = data.rating
        review.comment = data.comment
    db.commit()
    db.refresh(review)
    if review.user is None:
        review.user = db.get(User, review.user_id)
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