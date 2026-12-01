"""Intelligence du robot : analyse des ventes réelles, prévisions, réappro, anomalies.

Règle absolue : **jamais de prévision sur des données inventées**. Si l'historique
est insuffisant, `data_sufficient=False`, `predicted_stockout_date=None`, quantité
de réapprovisionnement 0. Le robot s'améliore progressivement à mesure que des
ventes réelles s'accumulent dans le journal `stock_movements`.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

from sqlalchemy import func
from sqlalchemy.orm import Session

from ..models import Product, ProductVariant, StockMovement, StockReservation
from .stock import (ORDER_CANCEL, RETURN_IN, SALE, _aware, utcnow)

SALE_TYPES = (SALE,)
REVERSAL_TYPES = (ORDER_CANCEL, RETURN_IN)

# Réglages par défaut du robot (surchargés via robot_state.config).
DEFAULT_CONFIG: dict = {
    "tick_interval_seconds": 60,
    "reservation_ttl_minutes": 60 * 24 * 7,     # 7 jours
    "collection_grace_days": 14,                # D2 : retour entrepôt après 14 j
    "velocity_window_days": 30,                 # fenêtre vitesse de vente principale
    "fast_window_days": 7,                      # fenêtre produits qui se vendent vite
    "critical_threshold": 3,                    # stock critique (disponible <= N)
    "soon_out_days": 7,                         # bientôt épuisé (rupture prévue <= N j)
    "stagnant_days": 21,                        # ventes qui stagnent (aucune vente N j)
    "dormant_days": 45,                         # stock dormant (aucune vente N j)
    "fast_seller_velocity": 1.0,                # vend vite si vitesse >= N unités/jour
    "safety_days": 7,                           # stock de sécurité (jours)
    "lead_time_days": 14,                       # délai d'approvisionnement (jours)
    "review_period_days": 7,                    # période de revue entre commandes
    "anomaly_spike_factor": 3.0,                # pic si ventes 24h >= N × baseline
    "anomaly_min_units": 5,                     # seuil mini pour signaler un pic
    "min_history_days": 3,                      # historique mini pour une prévision
}


def merged_config(config: dict | None) -> dict:
    merged = dict(DEFAULT_CONFIG)
    if config:
        for key, value in config.items():
            if key in merged and value is not None:
                merged[key] = value
    return merged


@dataclass
class VariantMetric:
    product_id: int
    variant_id: int | None
    product_name: str
    variant_label: str | None
    on_hand: int
    reserved: int
    available: int
    units_sold_7d: int = 0
    units_sold_30d: int = 0
    units_sold_90d: int = 0
    units_sold_24h: int = 0
    velocity_per_day: float = 0.0
    velocity_window_days: int = 30
    days_of_stock: float | None = None
    predicted_stockout_date: datetime | None = None
    reorder_point: int = 0
    safety_stock: int = 0
    lead_time_days: int = 14
    recommended_reorder_qty: int = 0
    dormant: bool = False
    stagnant: bool = False
    fast_moving: bool = False
    critical: bool = False
    soon_out: bool = False
    data_sufficient: bool = False
    first_sale_at: datetime | None = None
    last_sale_at: datetime | None = None
    sales_count_total: int = 0
    anomalies: list[dict] = field(default_factory=list)
    purchase_price_xof: int | None = None
    supplier_id: int | None = None
    supplier_name: str | None = None


def _start_of(days_ago: int, now: datetime) -> datetime:
    return now - timedelta(days=days_ago)


def _net_units(db: Session, variant_id: int | None, product_id: int,
               since: datetime, until: datetime | None = None) -> int:
    """Unités vendues NETTES (ventes - annulations - retours réintégrés) sur la fenêtre."""
    base = [StockMovement.product_id == product_id, StockMovement.created_at >= since]
    if variant_id is None:
        base.append(StockMovement.variant_id.is_(None))
    else:
        base.append(StockMovement.variant_id == variant_id)
    if until is not None:
        base.append(StockMovement.created_at < until)

    sold = (db.query(func.coalesce(func.sum(StockMovement.quantity), 0))
            .filter(*base, StockMovement.movement_type.in_(SALE_TYPES)).scalar()) or 0
    reversed_ = (db.query(func.coalesce(func.sum(StockMovement.quantity), 0))
                 .filter(*base, StockMovement.movement_type.in_(REVERSAL_TYPES)).scalar()) or 0
    return max(0, int(sold) - int(reversed_))


def _sales_bounds(db: Session, variant_id: int | None, product_id: int) -> tuple[datetime | None, datetime | None, int]:
    base = [StockMovement.product_id == product_id, StockMovement.movement_type.in_(SALE_TYPES)]
    if variant_id is None:
        base.append(StockMovement.variant_id.is_(None))
    else:
        base.append(StockMovement.variant_id == variant_id)
    first = db.query(func.min(StockMovement.created_at)).filter(*base).scalar()
    last = db.query(func.max(StockMovement.created_at)).filter(*base).scalar()
    count = (db.query(func.count(StockMovement.id)).filter(*base).scalar()) or 0
    return _aware(first), _aware(last), int(count)


def compute_variant_metric(db: Session, product: Product, variant: ProductVariant | None,
                           config: dict, now: datetime | None = None) -> VariantMetric:
    now = _aware(now) or utcnow()
    cfg = merged_config(config)
    variant_id = variant.id if variant is not None else None
    product_id = product.id

    on_hand = variant.on_hand if variant is not None else 0
    reserved = variant.reserved if variant is not None else 0
    available = on_hand - reserved
    product_name = product.name
    variant_label = variant.variant_label if variant is not None else None

    window = int(cfg["velocity_window_days"])
    fast_window = int(cfg["fast_window_days"])
    units_24h = _net_units(db, variant_id, product_id, _start_of(1, now))
    units_7d = _net_units(db, variant_id, product_id, _start_of(min(fast_window, window), now))
    units_30d = _net_units(db, variant_id, product_id, _start_of(min(30, window), now))
    units_90d = _net_units(db, variant_id, product_id, _start_of(90, now))
    # fenêtre principale = `window`
    units_window = _net_units(db, variant_id, product_id, _start_of(window, now))

    first_sale_at, last_sale_at, sales_count_total = _sales_bounds(db, variant_id, product_id)

    # historique disponible réellement
    if first_sale_at is not None:
        history_days = max(1, (now - first_sale_at).days + 1)
    else:
        history_days = 0

    data_sufficient = (
        sales_count_total > 0
        and units_window > 0
        and history_days >= int(cfg["min_history_days"])
    )

    # vitesse de vente réelle : unités / jours effectifs (borné par l'historique)
    effective_days = max(1, min(window, history_days)) if history_days else window
    velocity = (units_window / effective_days) if units_window > 0 else 0.0

    # couverture & rupture (uniquement si données suffisantes & vitesse > 0)
    if velocity > 0 and available > 0:
        days_of_stock = available / velocity
        predicted = now + timedelta(days=days_of_stock)
    elif velocity > 0 and available <= 0:
        days_of_stock = 0.0
        predicted = now
    else:
        days_of_stock = None
        predicted = None
    if not data_sufficient:
        # pas d'historique suffisant -> pas de prévision inventée
        days_of_stock = None
        predicted = None

    lead_time = int(cfg["lead_time_days"])
    _supplier = getattr(product, "supplier", None)
    if _supplier is not None and getattr(_supplier, "lead_time_days_observed", None):
        lead_time = int(round(float(_supplier.lead_time_days_observed)))
    if getattr(product, "lead_time_days", None):
        lead_time = int(product.lead_time_days)

    # stock de sécurité
    explicit_safety = (variant.safety_stock if variant is not None and variant.safety_stock is not None
                       else getattr(product, "safety_stock", None))
    if explicit_safety is not None:
        safety_stock = int(explicit_safety)
    else:
        safety_stock = int(math.ceil(velocity * int(cfg["safety_days"]))) if velocity > 0 else 0

    # point de réapprovisionnement
    explicit_rp = (variant.reorder_point if variant is not None and variant.reorder_point is not None
                   else getattr(product, "reorder_point", None))
    if explicit_rp is not None:
        reorder_point = int(explicit_rp)
    else:
        reorder_point = int(math.ceil(velocity * lead_time + safety_stock))

    # quantité optimale de réapprovisionnement (couverture + sécurité - disponible)
    if data_sufficient and velocity > 0:
        target = velocity * (lead_time + int(cfg["review_period_days"]) + int(cfg["safety_days"]))
        recommended = int(math.ceil(target + safety_stock - available))
        recommended = max(0, recommended)
    else:
        recommended = 0

    critical_threshold = int(cfg["critical_threshold"])
    soon_out_days = int(cfg["soon_out_days"])
    stagnant_days = int(cfg["stagnant_days"])
    dormant_days = int(cfg["dormant_days"])

    critical = available <= critical_threshold
    if data_sufficient and reorder_point > 0 and available <= reorder_point and velocity > 0:
        critical = True
    soon_out = critical or (days_of_stock is not None and days_of_stock <= soon_out_days)

    days_since_sale = (now - last_sale_at).days if last_sale_at is not None else None
    stagnant = on_hand > 0 and (days_since_sale is None or days_since_sale >= stagnant_days)
    dormant = on_hand > 0 and (days_since_sale is None or days_since_sale >= dormant_days)
    fast_moving = velocity >= float(cfg["fast_seller_velocity"]) and units_window > 0

    # anomalies
    anomalies: list[dict] = []
    if available < 0:
        anomalies.append({"type": "negative_stock", "severity": "critical",
                          "message": f"Stock disponible négatif ({available})"})
    if on_hand < reserved:
        anomalies.append({"type": "over_reserved", "severity": "critical",
                          "message": f"Réservé ({reserved}) supérieur au stock physique ({on_hand})"})
    # pic de vente inhabituel : ventes 24h >> baseline journalière
    baseline = velocity if velocity > 0 else (units_90d / 90.0 if units_90d > 0 else 0.0)
    if (units_24h >= int(cfg["anomaly_min_units"])
            and baseline > 0
            and units_24h >= baseline * float(cfg["anomaly_spike_factor"])):
        anomalies.append({"type": "sales_spike", "severity": "warning",
                          "message": f"Pic de ventes inhabituel : {units_24h} en 24h "
                                     f"(baseline ~{baseline:.2f}/j)",
                          "units_24h": units_24h, "baseline_per_day": round(baseline, 3)})

    return VariantMetric(
        product_id=product_id, variant_id=variant_id, product_name=product_name,
        variant_label=variant_label, on_hand=on_hand, reserved=reserved, available=available,
        units_sold_7d=units_7d, units_sold_30d=units_30d, units_sold_90d=units_90d,
        units_sold_24h=units_24h, velocity_per_day=round(velocity, 4),
        velocity_window_days=window, days_of_stock=round(days_of_stock, 2) if days_of_stock is not None else None,
        predicted_stockout_date=predicted, reorder_point=reorder_point, safety_stock=safety_stock,
        lead_time_days=lead_time, recommended_reorder_qty=recommended, dormant=dormant,
        stagnant=stagnant, fast_moving=fast_moving, critical=critical, soon_out=soon_out,
        data_sufficient=data_sufficient, first_sale_at=first_sale_at, last_sale_at=last_sale_at,
        sales_count_total=sales_count_total, anomalies=anomalies,
        purchase_price_xof=getattr(product, "purchase_price_xof", None),
        supplier_id=getattr(product, "supplier_id", None),
        supplier_name=(getattr(getattr(product, "supplier", None), "name", None)),
    )


def all_variants(db: Session, tracked_only: bool = True) -> list[tuple[Product, ProductVariant | None]]:
    """Toutes les variantes à surveiller. Produit sans variante -> (product, None)."""
    products = db.query(Product).filter(Product.is_active == True).all()  # noqa: E712
    result: list[tuple[Product, ProductVariant | None]] = []
    for product in products:
        if tracked_only and not product.stock_tracking:
            continue
        variants = (db.query(ProductVariant)
                    .filter(ProductVariant.product_id == product.id).all())
        if not variants:
            result.append((product, None))
        else:
            for variant in variants:
                result.append((product, variant))
    return result


def reconstruct_on_hand(db: Session, variant_id: int) -> int:
    """Stock physique reconstruit depuis le journal append-only."""
    total = (db.query(func.coalesce(func.sum(StockMovement.on_hand_delta), 0))
             .filter(StockMovement.variant_id == variant_id).scalar()) or 0
    return int(total)
