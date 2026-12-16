"""Espace administrateur — ROBOT INTELLIGENT DE STOCK.

Toutes les routes sont protégées par `require_admin`.
Le robot agit en arrière-plan ; l'administrateur conserve le contrôle des achats
et des dépenses : aucune proposition de réapprovisionnement ne déclenche un
achat, un paiement ou une dépense. Approuver = autoriser l'admin à racheter.
"""
from __future__ import annotations

from datetime import datetime, time, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import func
from sqlalchemy.orm import Session

from ..core.dependencies import require_admin
from ..database import get_db
from ..models import (InventoryCount, InventorySession, Product,
                      ProductVariant, ReorderProposal, RobotAuditEvent,
                      StockAlert, StockMovement, StockReservation, StockReturn,
                      User)
from ..robot import stock as stock_engine
from ..robot.analytics import (all_variants, compute_variant_metric,
                               merged_config, utcnow, _aware)
from ..robot.robot import (audit, get_robot_state, robot_config, run_tick,
                           stock_robot, _safe_tick)
from ..robot.schemas import (InventoryCountIn, InventorySessionIn,
                             ProductStockTrackingIn, ProposalDecisionIn,
                             ReverseMovementIn, RobotConfigIn, ReturnValidateIn,
                             StockAdjustIn, StockIn, VariantStockIn)
from ..robot.stock import InsufficientStock, StockError

router = APIRouter()


# ------------------------------------------------------------------ sérialisation
def _movement_out(m: StockMovement) -> dict:
    return {
        "id": m.id, "created_at": _iso(m.created_at), "product_id": m.product_id,
        "variant_id": m.variant_id, "product_name": m.product_name,
        "size_label": m.size_label, "color_label": m.color_label, "variant_label": m.variant_label,
        "movement_type": m.movement_type, "quantity": m.quantity,
        "on_hand_delta": m.on_hand_delta, "reserved_delta": m.reserved_delta,
        "on_hand_before": m.on_hand_before, "on_hand_after": m.on_hand_after,
        "reserved_before": m.reserved_before, "reserved_after": m.reserved_after,
        "origin": m.origin, "reference_type": m.reference_type, "reference_id": m.reference_id,
        "reference": m.reference, "justification": m.justification,
        "actor_id": m.actor_id, "actor_name": m.actor_name, "idempotency_key": m.idempotency_key,
        "batch_id": m.batch_id, "reversal_of_id": m.reversal_of_id,
        "supplier_id": m.supplier_id, "supplier_name": m.supplier_name,
    }


def _alert_out(a: StockAlert) -> dict:
    return {
        "id": a.id, "created_at": _iso(a.created_at), "updated_at": _iso(a.updated_at),
        "product_id": a.product_id, "variant_id": a.variant_id, "product_name": a.product_name,
        "variant_label": a.variant_label, "type": a.type, "severity": a.severity,
        "title": a.title, "message": a.message, "data": a.data, "status": a.status,
        "acknowledged_at": _iso(a.acknowledged_at), "resolved_at": _iso(a.resolved_at),
    }


def _proposal_out(p: ReorderProposal) -> dict:
    return {
        "id": p.id, "created_at": _iso(p.created_at), "updated_at": _iso(p.updated_at),
        "product_id": p.product_id, "variant_id": p.variant_id, "product_name": p.product_name,
        "variant_label": p.variant_label, "current_available": p.current_available, "reserved": p.reserved,
        "velocity_per_day": p.velocity_per_day, "days_of_stock": p.days_of_stock,
        "predicted_stockout_date": _iso(p.predicted_stockout_date), "lead_time_days": p.lead_time_days,
        "safety_stock": p.safety_stock, "reorder_point": p.reorder_point,
        "recommended_quantity": p.recommended_quantity, "reorder_unit_cost_xof": p.reorder_unit_cost_xof,
        "supplier_id": p.supplier_id, "supplier_name": p.supplier_name,
        "reason": p.reason, "data_sufficient": p.data_sufficient, "status": p.status,
        "decided_at": _iso(p.decided_at), "decision_note": p.decision_note,
    }


def _metric_out(m) -> dict:
    return {
        "product_id": m.product_id, "variant_id": m.variant_id, "product_name": m.product_name,
        "variant_label": m.variant_label, "on_hand": m.on_hand, "reserved": m.reserved,
        "available": m.available, "units_sold_7d": m.units_sold_7d, "units_sold_30d": m.units_sold_30d,
        "units_sold_90d": m.units_sold_90d, "units_sold_24h": m.units_sold_24h,
        "velocity_per_day": m.velocity_per_day, "days_of_stock": m.days_of_stock,
        "predicted_stockout_date": _iso(m.predicted_stockout_date), "reorder_point": m.reorder_point,
        "safety_stock": m.safety_stock, "lead_time_days": m.lead_time_days,
        "recommended_reorder_qty": m.recommended_reorder_qty, "dormant": m.dormant,
        "stagnant": m.stagnant, "fast_moving": m.fast_moving, "critical": m.critical,
        "soon_out": m.soon_out, "data_sufficient": m.data_sufficient,
        "first_sale_at": _iso(m.first_sale_at), "last_sale_at": _iso(m.last_sale_at),
        "sales_count_total": m.sales_count_total, "anomalies": m.anomalies,
    }


def _iso(dt: datetime | None) -> str | None:
    dt = _aware(dt)
    return dt.isoformat() if dt is not None else None


def _metrics_for_tracked(db: Session) -> list:
    cfg = robot_config(db)
    now = utcnow()
    return [compute_variant_metric(db, product, variant, cfg, now=now)
            for product, variant in all_variants(db, tracked_only=True)]


# ------------------------------------------------------------------ statut du robot
@router.get("/status")
def robot_status(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    state = get_robot_state(db)
    cfg = merged_config(state.config or {})
    metrics = _metrics_for_tracked(db)

    tracked_products = db.query(Product).filter(Product.stock_tracking == True).count()  # noqa: E712
    total_variants = db.query(ProductVariant).count()
    total_on_hand = db.query(func.coalesce(func.sum(ProductVariant.on_hand), 0)).scalar() or 0
    total_reserved = db.query(func.coalesce(func.sum(ProductVariant.reserved), 0)).scalar() or 0
    total_available = int(total_on_hand) - int(total_reserved)

    open_alerts = db.query(StockAlert).filter(StockAlert.status != "resolved").count()
    critical_alerts = (db.query(StockAlert)
                       .filter(StockAlert.status != "resolved", StockAlert.severity == "critical").count())
    pending_proposals = (db.query(ReorderProposal)
                         .filter(ReorderProposal.status == "pending_approval").count())
    pending_returns = db.query(StockReturn).filter(StockReturn.status == "pending_validation").count()
    active_reservations = db.query(StockReservation).filter(StockReservation.status == "active").count()
    total_movements = db.query(StockMovement).count()

    db.commit()
    return {
        "robot_status": state.status,                       # active|stopped|error
        "is_running": stock_robot.is_running(),
        "started_at": _iso(state.started_at), "stopped_at": _iso(state.stopped_at),
        "last_tick_at": _iso(state.last_tick_at), "last_tick_duration_ms": state.last_tick_duration_ms,
        "ticks_count": state.ticks_count, "restarts_count": state.restarts_count,
        "last_error": state.last_error, "last_error_at": _iso(state.last_error_at),
        "tick_interval_seconds": cfg["tick_interval_seconds"],
        # inventaire / synchronisation
        "total_products_monitored": tracked_products,
        "total_variants_monitored": len(metrics),
        "total_variants": total_variants,
        "total_on_hand": int(total_on_hand), "total_reserved": int(total_reserved),
        "total_available": total_available,
        "total_movements": total_movements,
        "active_reservations": active_reservations,
        # alertes & décisions
        "critical_count": sum(1 for m in metrics if m.critical),
        "soon_out_count": sum(1 for m in metrics if m.soon_out),
        "fast_moving_count": sum(1 for m in metrics if m.fast_moving),
        "stagnant_count": sum(1 for m in metrics if m.stagnant),
        "dormant_count": sum(1 for m in metrics if m.dormant),
        "open_alerts": open_alerts, "critical_alerts": critical_alerts,
        "pending_proposals": pending_proposals, "pending_returns": pending_returns,
        "config": cfg,
    }


@router.post("/start")
def robot_start(db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    state = stock_robot.activate(db, actor_name=admin.full_name, actor_id=admin.id)
    db.commit()
    stock_robot.start_background()
    return {"robot_status": state.status, "message": "Robot activé"}


@router.post("/suspend")
def robot_suspend(db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    state = stock_robot.suspend(db, actor_name=admin.full_name, actor_id=admin.id)
    db.commit()
    return {"robot_status": state.status, "message": "Robot suspendu"}


@router.post("/stop")
def robot_stop(db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    state = stock_robot.suspend(db, actor_name=admin.full_name, actor_id=admin.id)
    db.commit()
    return {"robot_status": state.status, "message": "Robot arrêté"}


@router.post("/tick")
def robot_tick(db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Force un cycle immédiat."""
    summary = _safe_tick()
    return {"ok": "error" not in summary, "summary": summary}


@router.get("/config")
def robot_get_config(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    return robot_config(db)


@router.put("/config")
def robot_put_config(data: RobotConfigIn, db: Session = Depends(get_db),
                     admin: User = Depends(require_admin)):
    state = get_robot_state(db)
    current = merged_config(state.config or {})
    updates = data.model_dump(exclude_none=True)
    current.update(updates)
    state.config = current
    audit(db, "config_updated", actor_name=admin.full_name, actor_id=admin.id,
          message="Réglages robot mis à jour", data=updates)
    db.commit()
    return current


# ------------------------------------------------------------------ produits surveillés
@router.get("/products")
def robot_products(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    return [_metric_out(m) for m in _metrics_for_tracked(db)]


@router.get("/variants")
def robot_variants(product_id: int | None = None, db: Session = Depends(get_db),
                   _: User = Depends(require_admin)):
    q = db.query(ProductVariant)
    if product_id is not None:
        q = q.filter(ProductVariant.product_id == product_id)
    out = []
    for v in q.order_by(ProductVariant.product_id, ProductVariant.position).all():
        product = db.get(Product, v.product_id)
        out.append({
            "id": v.id, "product_id": v.product_id, "product_name": product.name if product else None,
            "size_label": v.size_label, "color_label": v.color_label, "variant_label": v.variant_label,
            "sku": v.sku, "name": v.name, "is_active": v.is_active,
            "on_hand": v.on_hand, "reserved": v.reserved, "available": v.available,
            "damaged": v.damaged, "reorder_point": v.reorder_point, "safety_stock": v.safety_stock,
            "stock_tracking": bool(product.stock_tracking) if product else False,
        })
    return out


def _tracked_list(db: Session, predicate, sort_key=None, limit: int = 200) -> list[dict]:
    metrics = [_metric_out(m) for m in _metrics_for_tracked(db) if predicate(m)]
    if sort_key:
        metrics.sort(key=sort_key, reverse=True)
    return metrics[:limit]


@router.get("/critical")
def robot_critical(db: Session = Depends(get_db), _: User = Depends(require_admin),
                   limit: int = 200):
    return _tracked_list(db, lambda m: m.critical, sort_key=lambda x: x["available"], limit=limit)


@router.get("/soon-out")
def robot_soon_out(db: Session = Depends(get_db), _: User = Depends(require_admin),
                   limit: int = 200):
    return _tracked_list(db, lambda m: m.soon_out,
                         sort_key=lambda x: (x["days_of_stock"] if x["days_of_stock"] is not None else -1),
                         limit=limit)


@router.get("/best-sellers")
def robot_best_sellers(db: Session = Depends(get_db), _: User = Depends(require_admin),
                       limit: int = 50):
    return _tracked_list(db, lambda m: m.units_sold_30d > 0 or m.velocity_per_day > 0,
                         sort_key=lambda x: x["units_sold_30d"], limit=limit)


@router.get("/fast-moving")
def robot_fast_moving(db: Session = Depends(get_db), _: User = Depends(require_admin),
                      limit: int = 50):
    return _tracked_list(db, lambda m: m.fast_moving, sort_key=lambda x: x["velocity_per_day"], limit=limit)


@router.get("/stagnant")
def robot_stagnant(db: Session = Depends(get_db), _: User = Depends(require_admin),
                   limit: int = 200):
    return _tracked_list(db, lambda m: m.stagnant, limit=limit)


@router.get("/dormant")
def robot_dormant(db: Session = Depends(get_db), _: User = Depends(require_admin),
                  limit: int = 200):
    return _tracked_list(db, lambda m: m.dormant, sort_key=lambda x: x["on_hand"], limit=limit)


@router.get("/stockout-predictions")
def robot_stockout_predictions(db: Session = Depends(get_db), _: User = Depends(require_admin),
                               limit: int = 200):
    return _tracked_list(db, lambda m: m.predicted_stockout_date is not None,
                         sort_key=lambda x: x["days_of_stock"] if x["days_of_stock"] is not None else 1e9,
                         limit=limit)


@router.get("/anomalies")
def robot_anomalies(db: Session = Depends(get_db), _: User = Depends(require_admin),
                    limit: int = 200):
    out = []
    for m in _metrics_for_tracked(db):
        for anomaly in m.anomalies:
            out.append({**_metric_out(m), "anomaly": anomaly})
    return out[:limit]


# ------------------------------------------------------------------ alertes
@router.get("/alerts")
def robot_alerts(status: str | None = None, type: str | None = None,
                 severity: str | None = None, db: Session = Depends(get_db),
                 _: User = Depends(require_admin), limit: int = 300):
    q = db.query(StockAlert)
    if status:
        q = q.filter(StockAlert.status == status)
    if type:
        q = q.filter(StockAlert.type == type)
    if severity:
        q = q.filter(StockAlert.severity == severity)
    return [_alert_out(a) for a in q.order_by(StockAlert.id.desc()).limit(limit).all()]


@router.post("/alerts/{alert_id}/acknowledge")
def robot_ack_alert(alert_id: int, db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    alert = db.get(StockAlert, alert_id)
    if alert is None:
        raise HTTPException(404, "Alerte introuvable")
    alert.status = "acknowledged"
    alert.acknowledged_by_id = admin.id
    alert.acknowledged_at = utcnow()
    db.commit()
    return _alert_out(alert)


@router.post("/alerts/{alert_id}/resolve")
def robot_resolve_alert(alert_id: int, db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    alert = db.get(StockAlert, alert_id)
    if alert is None:
        raise HTTPException(404, "Alerte introuvable")
    alert.status = "resolved"
    alert.resolved_at = utcnow()
    db.commit()
    return _alert_out(alert)


# ------------------------------------------------------------------ réapprovisionnement
@router.get("/proposals")
def robot_proposals(status: str | None = None, db: Session = Depends(get_db),
                    _: User = Depends(require_admin), limit: int = 300):
    q = db.query(ReorderProposal)
    if status:
        q = q.filter(ReorderProposal.status == status)
    return [_proposal_out(p) for p in q.order_by(ReorderProposal.id.desc()).limit(limit).all()]


@router.get("/recommendations")
def robot_recommendations(db: Session = Depends(get_db), _: User = Depends(require_admin), limit: int = 300):
    return robot_proposals(status="pending_approval", db=db, _=_, limit=limit)


@router.post("/proposals/{proposal_id}/approve")
def robot_approve_proposal(proposal_id: int, data: ProposalDecisionIn | None = None,
                           db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Approuve la proposition. AUCUN achat/paiement automatique : l'administrateur
    reste seul responsable de la commande fournisseur et des dépenses."""
    proposal = db.get(ReorderProposal, proposal_id)
    if proposal is None:
        raise HTTPException(404, "Proposition introuvable")
    if proposal.status != "pending_approval":
        raise HTTPException(400, f"Proposition déjà traitée ({proposal.status})")
    proposal.status = "approved"
    proposal.decided_by_id = admin.id
    proposal.decided_at = utcnow()
    proposal.decision_note = (data.note if data else None)
    audit(db, "proposal_approved", actor_name=admin.full_name, actor_id=admin.id,
          message=f"Proposition #{proposal.id} approuvée (aucun achat automatique)",
          data={"proposal_id": proposal.id, "recommended_quantity": proposal.recommended_quantity})
    db.commit()
    return _proposal_out(proposal)


@router.post("/proposals/{proposal_id}/reject")
def robot_reject_proposal(proposal_id: int, data: ProposalDecisionIn | None = None,
                          db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    proposal = db.get(ReorderProposal, proposal_id)
    if proposal is None:
        raise HTTPException(404, "Proposition introuvable")
    if proposal.status != "pending_approval":
        raise HTTPException(400, f"Proposition déjà traitée ({proposal.status})")
    proposal.status = "rejected"
    proposal.decided_by_id = admin.id
    proposal.decided_at = utcnow()
    proposal.decision_note = (data.note if data else None)
    audit(db, "proposal_rejected", actor_name=admin.full_name, actor_id=admin.id,
          message=f"Proposition #{proposal.id} rejetée", data={"proposal_id": proposal.id})
    db.commit()
    return _proposal_out(proposal)


# ------------------------------------------------------------------ entrées / ajustements (journal append-only)
@router.post("/stock-in")
def robot_stock_in(data: StockIn, db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Enregistre une entrée de marchandises."""
    try:
        movement = stock_engine.receive_stock(
            db, product_id=data.product_id, quantity=data.quantity, size_label=data.size_label,
            color_label=data.color_label, origin=data.origin or "admin",
            justification=data.justification, actor=admin, reference=data.reference,
            reference_type="stock_in", reference_id=None,
            supplier_id=data.supplier_id, purchase_price_xof=data.purchase_price_xof,
            lead_time_days_actual=data.lead_time_days_actual,
            idempotency_key=f"api-stock-in:{admin.id}:{data.product_id}:{data.size_label}:{data.color_label}:{data.quantity}:{datetime.now(timezone.utc).timestamp()}",
        )
    except StockError as exc:
        db.rollback()
        raise HTTPException(400, str(exc)) from exc
    audit(db, "stock_in", actor_name=admin.full_name, actor_id=admin.id,
          message=data.justification, data={"product_id": data.product_id, "quantity": data.quantity})
    db.commit()
    return _movement_out(movement) if movement else {"ok": True}


@router.post("/adjust")
def robot_adjust(data: StockAdjustIn, db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Ajustement de stock (justification obligatoire ; contre-mouvement append-only)."""
    try:
        movement = stock_engine.adjust_stock(
            db, product_id=data.product_id, quantity_delta=data.quantity_delta,
            size_label=data.size_label, color_label=data.color_label, justification=data.justification,
            origin=data.origin or "admin", actor=admin, movement_type=data.movement_type,
        )
    except StockError as exc:
        db.rollback()
        raise HTTPException(400, str(exc)) from exc
    audit(db, "stock_adjust", actor_name=admin.full_name, actor_id=admin.id,
          message=data.justification, data={"product_id": data.product_id, "delta": data.quantity_delta})
    db.commit()
    return _movement_out(movement) if movement else {"ok": True}


@router.post("/movements/{movement_id}/reverse")
def robot_reverse_movement(movement_id: int, data: ReverseMovementIn,
                           db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Corrige un mouvement par contre-mouvement (journal jamais édité)."""
    try:
        movement = stock_engine.reverse_movement(db, movement_id, data.justification, actor=admin)
    except StockError as exc:
        db.rollback()
        raise HTTPException(400, str(exc)) from exc
    db.commit()
    return _movement_out(movement) if movement else {"ok": True}


@router.post("/variant")
def robot_set_variant(data: VariantStockIn, db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Crée/met à jour une variante (taille/couleur) et son stock."""
    product = db.get(Product, data.product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    variant = stock_engine.get_or_create_variant(db, data.product_id, data.size_label, data.color_label, name=data.name)
    if data.sku is not None:
        variant.sku = data.sku
    if data.reorder_point is not None:
        variant.reorder_point = data.reorder_point
    if data.safety_stock is not None:
        variant.safety_stock = data.safety_stock
    if data.on_hand is not None:
        delta = data.on_hand - variant.on_hand
        if delta != 0:
            stock_engine.adjust_stock(
                db, product_id=data.product_id, quantity_delta=delta, size_label=data.size_label,
                color_label=data.color_label, justification=f"Définition stock = {data.on_hand}",
                origin="admin", actor=admin, movement_type="adjustment",
            )
    db.commit()
    return {"id": variant.id, "product_id": variant.product_id, "size_label": variant.size_label,
            "color_label": variant.color_label, "on_hand": variant.on_hand, "reserved": variant.reserved,
            "available": variant.available}


@router.put("/products/{product_id}/tracking")
def robot_set_tracking(product_id: int, data: ProductStockTrackingIn,
                       db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Active/désactive le suivi de stock d'un produit."""
    product = db.get(Product, product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    product.stock_tracking = data.stock_tracking
    if data.reorder_point is not None:
        product.reorder_point = data.reorder_point
    if data.safety_stock is not None:
        product.safety_stock = data.safety_stock
    if data.lead_time_days is not None:
        product.lead_time_days = data.lead_time_days
    audit(db, "tracking_toggled", actor_name=admin.full_name, actor_id=admin.id,
          message=f"Suivi stock {'activé' if data.stock_tracking else 'désactivé'} produit {product.name}",
          data={"product_id": product_id, "stock_tracking": data.stock_tracking})
    db.commit()
    return {"product_id": product_id, "stock_tracking": product.stock_tracking}


# ------------------------------------------------------------------ historique append-only
@router.get("/movements")
def robot_movements(product_id: int | None = None, variant_id: int | None = None,
                    movement_type: str | None = None, origin: str | None = None,
                    order_id: int | None = None, limit: int = Query(default=200, le=1000),
                    offset: int = 0, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    q = db.query(StockMovement)
    if product_id is not None:
        q = q.filter(StockMovement.product_id == product_id)
    if variant_id is not None:
        q = q.filter(StockMovement.variant_id == variant_id)
    if movement_type is not None:
        q = q.filter(StockMovement.movement_type == movement_type)
    if origin is not None:
        q = q.filter(StockMovement.origin == origin)
    if order_id is not None:
        q = q.filter(StockMovement.reference_type == "order", StockMovement.reference_id == order_id)
    total = q.count()
    rows = q.order_by(StockMovement.id.desc()).offset(offset).limit(limit).all()
    return {"total": total, "items": [_movement_out(m) for m in rows]}


@router.get("/history")
def robot_history(product_id: int | None = None, variant_id: int | None = None,
                  movement_type: str | None = None, origin: str | None = None,
                  order_id: int | None = None, limit: int = Query(default=200, le=1000),
                  offset: int = 0, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    return robot_movements(product_id=product_id, variant_id=variant_id, movement_type=movement_type,
                           origin=origin, order_id=order_id, limit=limit, offset=offset, db=db, _=_)


@router.get("/audit")
def robot_audit_events(limit: int = 300, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    rows = db.query(RobotAuditEvent).order_by(RobotAuditEvent.id.desc()).limit(limit).all()
    return [{"id": r.id, "created_at": _iso(r.created_at), "event_type": r.event_type,
             "actor_id": r.actor_id, "actor_name": r.actor_name, "message": r.message, "data": r.data}
            for r in rows]


# ------------------------------------------------------------------ retours (réintégration après validation)
@router.get("/returns")
def robot_returns(status: str | None = None, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    q = db.query(StockReturn)
    if status:
        q = q.filter(StockReturn.status == status)
    return [{"id": r.id, "order_id": r.order_id, "order_item_id": r.order_item_id, "product_id": r.product_id,
             "variant_id": r.variant_id, "product_name": r.product_name, "size_label": r.size_label,
             "color_label": r.color_label, "quantity": r.quantity, "reintegrated_quantity": r.reintegrated_quantity,
             "condition": r.condition, "status": r.status, "note": r.note,
             "created_at": _iso(r.created_at), "validated_at": _iso(r.validated_at)}
            for r in q.order_by(StockReturn.id.desc()).all()]


@router.post("/returns/{return_id}/validate")
def robot_validate_return(return_id: int, data: ReturnValidateIn,
                          db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Valide l'état d'un produit retourné. Réintégration seulement si 'good'."""
    try:
        ret = stock_engine.validate_return(db, return_id, condition=data.condition,
                                           reintegrate_quantity=data.reintegrate_quantity,
                                           note=data.note, actor=admin)
    except StockError as exc:
        db.rollback()
        raise HTTPException(400, str(exc)) from exc
    audit(db, "return_validated", actor_name=admin.full_name, actor_id=admin.id,
          message=f"Retour #{return_id} -> {ret.status}", data={"condition": data.condition})
    db.commit()
    return {"id": ret.id, "status": ret.status, "condition": ret.condition,
            "reintegrated_quantity": ret.reintegrated_quantity}


# ------------------------------------------------------------------ inventaire physique
@router.get("/inventory/sessions")
def robot_inventory_sessions(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    rows = db.query(InventorySession).order_by(InventorySession.id.desc()).all()
    return [_session_out(s) for s in rows]


@router.post("/inventory/sessions")
def robot_inventory_create(data: InventorySessionIn, db: Session = Depends(get_db),
                           admin: User = Depends(require_admin)):
    session = InventorySession(note=data.note, scope_product_id=data.scope_product_id,
                               created_by_id=admin.id, status="open")
    db.add(session)
    db.flush()
    # pré-remplir les comptages avec le stock théorique pour les variantes concernées
    q = db.query(ProductVariant)
    if data.scope_product_id is not None:
        q = q.filter(ProductVariant.product_id == data.scope_product_id)
    for variant in q.all():
        product = db.get(Product, variant.product_id)
        db.add(InventoryCount(session_id=session.id, product_id=variant.product_id, variant_id=variant.id,
                              product_name=product.name if product else "", size_label=variant.size_label,
                              color_label=variant.color_label, variant_label=variant.variant_label,
                              system_quantity=variant.on_hand, counted_quantity=variant.on_hand,
                              discrepancy=0, counted_by_id=admin.id))
    db.commit()
    db.refresh(session)
    return _session_out(session)


def _session_out(s: InventorySession) -> dict:
    return {"id": s.id, "status": s.status, "note": s.note, "scope_product_id": s.scope_product_id,
            "created_by_id": s.created_by_id, "applied_by_id": s.applied_by_id,
            "applied_at": _iso(s.applied_at), "total_discrepancies": s.total_discrepancies,
            "total_adjustment_units": s.total_adjustment_units, "created_at": _iso(s.created_at)}


@router.get("/inventory/sessions/{session_id}")
def robot_inventory_get(session_id: int, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    session = db.get(InventorySession, session_id)
    if session is None:
        raise HTTPException(404, "Inventaire introuvable")
    counts = db.query(InventoryCount).filter(InventoryCount.session_id == session_id).all()
    return {**_session_out(session),
            "counts": [{"id": c.id, "product_id": c.product_id, "variant_id": c.variant_id,
                        "product_name": c.product_name, "size_label": c.size_label, "color_label": c.color_label,
                        "variant_label": c.variant_label, "system_quantity": c.system_quantity,
                        "counted_quantity": c.counted_quantity, "discrepancy": c.discrepancy, "note": c.note}
                       for c in counts]}


@router.post("/inventory/sessions/{session_id}/counts")
def robot_inventory_count(session_id: int, data: InventoryCountIn, db: Session = Depends(get_db),
                          admin: User = Depends(require_admin)):
    session = db.get(InventorySession, session_id)
    if session is None:
        raise HTTPException(404, "Inventaire introuvable")
    if session.status != "open":
        raise HTTPException(400, "Inventaire non ouvert")
    product = db.get(Product, data.product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    variant = stock_engine.find_variant(db, data.product_id, data.size_label, data.color_label)
    variant_id = variant.id if variant else None
    system_qty = variant.on_hand if variant else 0
    # mettre à jour un comptage existant pour la même variante si présent
    existing = (db.query(InventoryCount)
                .filter(InventoryCount.session_id == session_id,
                        InventoryCount.product_id == data.product_id)
                .all())
    target = None
    for c in existing:
        if (c.size_label or "") == (data.size_label or "") and (c.color_label or "") == (data.color_label or ""):
            target = c
            break
    if target is None:
        target = InventoryCount(session_id=session_id, product_id=data.product_id, variant_id=variant_id,
                                product_name=product.name, size_label=data.size_label, color_label=data.color_label,
                                system_quantity=system_qty, counted_quantity=data.counted_quantity,
                                counted_by_id=admin.id)
        db.add(target)
    else:
        target.counted_quantity = data.counted_quantity
        target.variant_id = variant_id or target.variant_id
    target.note = data.note
    target.discrepancy = data.counted_quantity - target.system_quantity
    db.commit()
    return {"id": target.id, "session_id": session_id, "product_id": target.product_id,
            "counted_quantity": target.counted_quantity, "system_quantity": target.system_quantity,
            "discrepancy": target.discrepancy}


@router.post("/inventory/sessions/{session_id}/apply")
def robot_inventory_apply(session_id: int, db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    """Applique l'inventaire physique : ajuste les écarts (append-only)."""
    try:
        session = stock_engine.apply_inventory_session(db, session_id, actor=admin)
    except StockError as exc:
        db.rollback()
        raise HTTPException(400, str(exc)) from exc
    audit(db, "inventory_applied", actor_name=admin.full_name, actor_id=admin.id,
          message=f"Inventaire #{session_id} appliqué", data={"session_id": session_id})
    db.commit()
    return _session_out(session)


# ------------------------------------------------------------------ rapports périodiques
def _report(db: Session, start: datetime, end: datetime, label: str) -> dict:
    base = [StockMovement.created_at >= start, StockMovement.created_at < end]
    total = db.query(func.count(StockMovement.id)).filter(*base).scalar() or 0

    def _sum_type(types, col=StockMovement.quantity):
        return int(db.query(func.coalesce(func.sum(col), 0))
                   .filter(*base, StockMovement.movement_type.in_(types)).scalar() or 0)

    on_hand_in = _sum_type(["stock_in", "return_in", "order_cancel", "correction", "transfer_in"],
                           StockMovement.on_hand_delta)
    stock_in = _sum_type(["stock_in"])
    sales = _sum_type(["sale"])
    cancellations = _sum_type(["order_cancel"])
    returns = _sum_type(["return_in"])
    adjustments_in = int(db.query(func.coalesce(func.sum(StockMovement.on_hand_delta), 0))
                         .filter(*base, StockMovement.movement_type.in_(["adjustment", "inventory_adjust", "correction"])).scalar() or 0)
    reserved_delta = int(db.query(func.coalesce(func.sum(StockMovement.reserved_delta), 0)).filter(*base).scalar() or 0)
    on_hand_delta = int(db.query(func.coalesce(func.sum(StockMovement.on_hand_delta), 0)).filter(*base).scalar() or 0)

    total_on_hand = db.query(func.coalesce(func.sum(ProductVariant.on_hand), 0)).scalar() or 0
    total_reserved = db.query(func.coalesce(func.sum(ProductVariant.reserved), 0)).scalar() or 0
    open_alerts = db.query(StockAlert).filter(StockAlert.status != "resolved").count()

    return {
        "period": label, "start": _iso(start), "end": _iso(end),
        "movements_count": int(total),
        "stock_in_units": stock_in,
        "sales_units": sales, "cancellations_units": cancellations, "returns_units": returns,
        "adjustments_units": adjustments_in,
        "net_on_hand_change": on_hand_delta, "net_reserved_change": reserved_delta,
        "inflow_units": on_hand_in,
        "current_on_hand": int(total_on_hand), "current_reserved": int(total_reserved),
        "current_available": int(total_on_hand) - int(total_reserved),
        "open_alerts": open_alerts,
    }


@router.get("/reports/daily")
def robot_report_daily(date: str | None = None, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    now = utcnow()
    if date:
        day = datetime.strptime(date, "%Y-%m-%d").replace(tzinfo=timezone.utc)
    else:
        day = now
    start = datetime.combine(day.date(), time.min, tzinfo=timezone.utc)
    end = start + timedelta(days=1)
    return _report(db, start, end, start.date().isoformat())


@router.get("/reports/monthly")
def robot_report_monthly(month: str | None = None, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    now = utcnow()
    if month:
        year, mon = month.split("-")
        start = datetime(int(year), int(mon), 1, tzinfo=timezone.utc)
    else:
        start = datetime(now.year, now.month, 1, tzinfo=timezone.utc)
    if start.month == 12:
        end = datetime(start.year + 1, 1, 1, tzinfo=timezone.utc)
    else:
        end = datetime(start.year, start.month + 1, 1, tzinfo=timezone.utc)
    return _report(db, start, end, f"{start.year}-{start.month:02d}")


@router.get("/reports/weekly")
def robot_report_weekly(date: str | None = None, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    """Rapport de la semaine ISO contenant la date demandée (ou aujourd'hui)."""
    day = (datetime.strptime(date, "%Y-%m-%d").replace(tzinfo=timezone.utc)
           if date else utcnow())
    monday = day.date() - timedelta(days=day.weekday())
    start = datetime.combine(monday, time.min, tzinfo=timezone.utc)
    end = start + timedelta(days=7)
    return _report(db, start, end, f"{start.date().isoformat()} → {(end - timedelta(days=1)).date().isoformat()}")
