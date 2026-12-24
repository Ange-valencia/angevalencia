"""Catalogue public (consultable par les clients connectés).

Listes en lots (limit/offset) : l'application défile en continu.

Le paramètre `seed` permet de mélanger l'ordre du catalogue général de façon
déterministe : le client envoie une graine aléatoire générée à chaque ouverture
de l'application. Même `seed` → même ordre (défilement/pagination cohérents) ;
graine différente → ordre différent. Les listes Offres Flash et Produits
populaires (flash_only / popular_only) gardent leur ordre actuel (id décroissant).
"""
from datetime import datetime, timezone
from random import Random

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import func
from sqlalchemy.orm import Session

from ..core.dependencies import require_client
from ..database import get_db
from ..models import Category, Product, Review
from ..schemas import CategoryOut, ProductOut
from ..subcategories import subcategories_of
from .uploads import product_out_with_media

router = APIRouter()

_active = require_client


def _attach_review_stats(db: Session, products: list[Product]) -> None:
    """Attache note moyenne, nombre d'avis et répartition (avis publics only).

    Les avis masqués par la modération sont exclus des trois indicateurs pour
    rester cohérents avec la liste publique `/api/reviews/products/{id}`.
    """
    if not products:
        return
    visible = (Review.is_hidden == False)  # noqa: E712
    ids = [p.id for p in products]
    rows = (db.query(Review.product_id, func.count(Review.id), func.avg(Review.rating))
            .filter(Review.product_id.in_(ids), visible)
            .group_by(Review.product_id)
            .all())
    stats = {pid: (int(count), round(float(avg), 2) if avg is not None else None)
             for pid, count, avg in rows}
    buckets = (db.query(Review.product_id, Review.rating, func.count(Review.id))
               .filter(Review.product_id.in_(ids), visible)
               .group_by(Review.product_id, Review.rating)
               .all())
    distribution: dict[int, dict[str, int]] = {}
    for pid, rating, count in buckets:
        distribution.setdefault(pid, {})[str(rating)] = int(count)
    for p in products:
        count, avg = stats.get(p.id, (0, None))
        p.review_count = count
        p.average_rating = avg
        p.rating_distribution = {str(n): distribution.get(p.id, {}).get(str(n), 0)
                                 for n in range(1, 6)}


def _shuffled_page(db: Session, query, seed: int, limit: int, offset: int) -> list[Product]:
    """Page de produits dans un ordre aléatoire déterministe basé sur `seed`.

    La permutation est reproduite à chaque appel (Random(seed).shuffle) : la
    pagination par limit/offset reste donc cohérente pour une graine donnée,
    même si le client défile en continu en plusieurs requêtes.
    """
    ids = [row[0] for row in query.with_entities(Product.id)
           .order_by(Product.id).all()]
    Random(seed).shuffle(ids)
    page = ids[offset:offset + limit]
    if not page:
        return []
    products = {p.id: p for p in db.query(Product).filter(Product.id.in_(page)).all()}
    # Remet dans l'ordre mélangé de la page (filter/IN ne garantit pas l'ordre).
    result: list[Product] = []
    for pid in page:
        product = products.get(pid)
        if product is not None:
            result.append(product)
    return result


@router.get("/categories", response_model=list[CategoryOut])
def list_categories(db: Session = Depends(get_db)):
    categories = (db.query(Category)
                  .filter(Category.is_active == True)  # noqa: E712
                  .order_by(Category.sort_order, Category.name).all())
    for c in categories:
        c.subcategories = subcategories_of(c.name)
    return categories


@router.get("/products", response_model=list[ProductOut])
def list_products(request: Request, category_id: int | None = None,
                  subcategory: str | None = None,
                  q: str | None = None,
                  min_price: int | None = None, max_price: int | None = None,
                  flash_only: bool = False, popular_only: bool = False,
                  seed: int | None = None,
                  limit: int = 50, offset: int = 0,
                  user=Depends(_active), db: Session = Depends(get_db)):
    query = db.query(Product).filter(Product.is_active == True)  # noqa: E712
    if category_id:
        query = query.filter(Product.category_id == category_id)
    if subcategory:
        query = query.filter(Product.subcategory == subcategory)
    if q:
        query = query.filter(Product.name.ilike(f"%{q}%"))
    if min_price is not None:
        query = query.filter(Product.price_xof >= min_price)
    if max_price is not None:
        query = query.filter(Product.price_xof <= max_price)
    if flash_only:
        query = query.filter(Product.is_flash_offer == True)  # noqa: E712
    if popular_only:
        query = query.filter(Product.is_popular == True)  # noqa: E712
    # Ordre aléatoire déterministe du catalogue général (catégories, recherche).
    # Offres Flash et Produits populaires gardent l'ordre actuel (id décroissant).
    if seed is not None and not flash_only and not popular_only:
        products = _shuffled_page(db, query, seed, limit, offset)
    else:
        products = query.order_by(Product.id.desc()).limit(limit).offset(offset).all()
    _attach_review_stats(db, products)
    return [product_out_with_media(p, request) for p in products]


@router.get("/products/{product_id}", response_model=ProductOut)
def product_detail(product_id: int, request: Request, user=Depends(_active),
                   db: Session = Depends(get_db)):
    product = db.get(Product, product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    _attach_review_stats(db, [product])
    return product_out_with_media(product, request)