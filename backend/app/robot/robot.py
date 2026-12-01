"""Robot intelligent de gestion de stock AngeValencia.

Robot autonome en arrière-plan : surveille, analyse, optimise, alerte, propose.
Tourne côté serveur sans que l'administrateur ouvre l'application.

Garanties :
- **État persistant** (`robot_state`) -> reprise correcte après redémarrage.
- **Ticks idempotents** -> pas de double traitement.
- **Jamais de dépense** : le robot ne paie rien, ne commande rien chez un
  fournisseur. Les propositions de réapprovisionnement attendent la validation
  explicite de l'administrateur. L'administrateur conserve le contrôle des
  achats et des dépenses.
- **Données réelles uniquement** : aucune prévision inventée.
"""
from __future__ import annotations

import asyncio
import logging
import threading
import time
from datetime import datetime, timedelta

from sqlalchemy.orm import Session

from ..database import SessionLocal
from ..models import (Notification, Order, OrderStatusHistory, ProductVariant,
                      ReorderProposal, RobotAuditEvent, RobotState, StockAlert,
                      StockMetric, StockReservation)
from ..tracking import set_tracking_status
from .analytics import (VariantMetric, all_variants, compute_variant_metric,
                        merged_config, reconstruct_on_hand)
from .stock import (_aware, register_return, release_expired_reservations,
                    utcnow)

log = logging.getLogger("angevalencia.stock_robot")

ROBOT_STATE_ID = 1

# Types d'alertes gérées automatiquement (réconciliées à chaque tick).
AUTO_ALERT_TYPES = (
    "low_stock", "stockout", "stagnant", "dormant", "anomaly", "discrepancy", "reorder",
)

ACTIVE_PROPOSAL_STATUSES = ("pending_approval",)


def audit(db: Session, event_type: str, *, actor_name: str | None = None,
          actor_id: int | None = None, message: str | None = None,
          data: dict | None = None) -> None:
    db.add(RobotAuditEvent(event_type=event_type, actor_name=actor_name,
                           actor_id=actor_id, message=message, data=data))


def get_robot_state(db: Session) -> RobotState:
    state = db.get(RobotState, ROBOT_STATE_ID)
    if state is None:
        state = RobotState(id=ROBOT_STATE_ID, status="active", config={})
        db.add(state)
        db.flush()
    return state


def robot_config(db: Session) -> dict:
    state = get_robot_state(db)
    return merged_config(state.config or {})


def _upsert_alert(db: Session, *, dedup_key: str, type: str, severity: str,
                  title: str, message: str | None = None, data: dict | None = None,
                  product_id: int | None = None, variant_id: int | None = None,
                  product_name: str | None = None, variant_label: str | None = None,
                  current_keys: set[str]) -> None:
    current_keys.add(dedup_key)
    existing = (db.query(StockAlert)
                .filter(StockAlert.dedup_key == dedup_key,
                        StockAlert.status != "resolved")
                .first())
    if existing is not None:
        existing.severity = severity
        existing.title = title
        existing.message = message
        existing.data = data
        existing.product_name = product_name
        existing.variant_label = variant_label
        if existing.status == "open":
            pass
        # une alerte déjà acquittée reste acquittée
        return
    db.add(StockAlert(
        dedup_key=dedup_key, type=type, severity=severity, title=title, message=message,
        data=data, product_id=product_id, variant_id=variant_id,
        product_name=product_name, variant_label=variant_label, status="open",
    ))


def _resolve_stale_alerts(db: Session, current_keys: set[str]) -> None:
    open_auto = (db.query(StockAlert)
                 .filter(StockAlert.status != "resolved", StockAlert.type.in_(AUTO_ALERT_TYPES))
                 .all())
    for alert in open_auto:
        if alert.dedup_key is not None and alert.dedup_key not in current_keys:
            alert.status = "resolved"
            alert.resolved_at = utcnow()


def _persist_metric(db: Session, m: VariantMetric) -> None:
    db.add(StockMetric(
        product_id=m.product_id, variant_id=m.variant_id, product_name=m.product_name,
        variant_label=m.variant_label, on_hand=m.on_hand, reserved=m.reserved, available=m.available,
        units_sold_7d=m.units_sold_7d, units_sold_30d=m.units_sold_30d, units_sold_90d=m.units_sold_90d,
        velocity_per_day=m.velocity_per_day, velocity_window_days=m.velocity_window_days,
        days_of_stock=m.days_of_stock, predicted_stockout_date=m.predicted_stockout_date,
        reorder_point=m.reorder_point, safety_stock=m.safety_stock, recommended_reorder_qty=m.recommended_reorder_qty,
        dormant=m.dormant, stagnant=m.stagnant, fast_moving=m.fast_moving, critical=m.critical,
        data_sufficient=m.data_sufficient, first_sale_at=m.first_sale_at, last_sale_at=m.last_sale_at,
        sales_count_total=m.sales_count_total,
    ))


def _ensure_reorder_proposal(db: Session, m: VariantMetric, cfg: dict) -> None:
    if not m.data_sufficient:
        return
    if m.recommended_reorder_qty <= 0:
        return
    if not (m.soon_out or m.critical or m.available <= m.reorder_point):
        return
    variant_id = m.variant_id
    q = db.query(ReorderProposal).filter(ReorderProposal.status.in_(ACTIVE_PROPOSAL_STATUSES))
    if variant_id is None:
        q = q.filter(ReorderProposal.product_id == m.product_id, ReorderProposal.variant_id.is_(None))
    else:
        q = q.filter(ReorderProposal.variant_id == variant_id)
    existing = q.first()
    reason = _reorder_reason(m)
    if existing is not None:
        existing.current_available = m.available
        existing.reserved = m.reserved
        existing.velocity_per_day = m.velocity_per_day
        existing.days_of_stock = m.days_of_stock
        existing.predicted_stockout_date = m.predicted_stockout_date
        existing.lead_time_days = m.lead_time_days
        existing.safety_stock = m.safety_stock
        existing.reorder_point = m.reorder_point
        existing.recommended_quantity = m.recommended_reorder_qty
        existing.reorder_unit_cost_xof = m.purchase_price_xof
        existing.supplier_id = m.supplier_id
        existing.supplier_name = m.supplier_name
        existing.reason = reason
        existing.data_sufficient = m.data_sufficient
        return
    db.add(ReorderProposal(
        product_id=m.product_id, variant_id=variant_id, product_name=m.product_name,
        variant_label=m.variant_label, current_available=m.available, reserved=m.reserved,
        velocity_per_day=m.velocity_per_day, days_of_stock=m.days_of_stock,
        predicted_stockout_date=m.predicted_stockout_date, lead_time_days=m.lead_time_days,
        safety_stock=m.safety_stock, reorder_point=m.reorder_point,
        recommended_quantity=m.recommended_reorder_qty, reorder_unit_cost_xof=m.purchase_price_xof,
        supplier_id=m.supplier_id, supplier_name=m.supplier_name, reason=reason,
        data_sufficient=m.data_sufficient, status="pending_approval",
    ))
    audit(db, "reorder_proposed", message=reason,
          data={"product_id": m.product_id, "variant_id": variant_id,
                "recommended_quantity": m.recommended_reorder_qty})


def _reorder_reason(m: VariantMetric) -> str:
    bits = []
    if m.available <= 0:
        bits.append("rupture")
    elif m.available <= m.reorder_point:
        bits.append(f"sous le point de réappro ({m.reorder_point})")
    if m.days_of_stock is not None and m.days_of_stock <= m.lead_time_days:
        bits.append(f"rupture prévue en ~{m.days_of_stock:.1f} j (délai {m.lead_time_days} j)")
    bits.append(f"vitesse {m.velocity_per_day:.2f}/j")
    return "Réapprovisionnement suggéré : " + ", ".join(bits)


def _detect_discrepancies(db: Session, tracked_only: bool = True) -> list[dict]:
    """Écart entre stock théorique (cache) et stock reconstruit du journal append-only."""
    found: list[dict] = []
    variants = db.query(ProductVariant).all()
    for variant in variants:
        reconstructed = reconstruct_on_hand(db, variant.id)
        if reconstructed != variant.on_hand:
            found.append({
                "variant_id": variant.id, "product_id": variant.product_id,
                "cached_on_hand": variant.on_hand, "ledger_on_hand": reconstructed,
                "discrepancy": variant.on_hand - reconstructed,
            })
    return found


def sweep_uncollected_returns(db: Session, *, grace_days: int, actor_name: str = "robot") -> int:
    """D2 : commande disponible en compagnie depuis > grace_days -> retour_entrepot."""
    now = utcnow()
    cutoff = now - timedelta(days=grace_days)
    changed = 0
    orders = (db.query(Order).filter(Order.status == "disponible_compagnie").all())
    for order in orders:
        entered = _order_entered_at(db, order.id, "disponible_compagnie")
        if entered is None or entered > cutoff:
            continue
        order.status = "retour_entrepot"
        db.add(OrderStatusHistory(
            order_id=order.id, status="retour_entrepot",
            note=f"Colis non récupéré après {grace_days} jours — retour entrepôt (robot)"))
        try:
            set_tracking_status(db, order, "retour_entrepot", note="Retour automatique (non récupéré)")
        except ValueError:
            pass
        db.add(Notification(user_id=order.user_id, order_id=order.id, type="order_status",
                            title="Colis retourné à l'entrepôt",
                            body=f"Votre colis {order.code} n'a pas été récupéré ; "
                                 "il est retourné à l'entrepôt."))
        register_return(db, order, note="Retour automatique : colis non récupéré")
        audit(db, "auto_retour_entrepot", actor_name=actor_name,
              message=f"Commande {order.code} -> retour_entrepot après {grace_days} j",
              data={"order_id": order.id})
        changed += 1
    return changed


def _order_entered_at(db: Session, order_id: int, status: str) -> datetime | None:
    row = (db.query(OrderStatusHistory.changed_at)
           .filter(OrderStatusHistory.order_id == order_id,
                   OrderStatusHistory.status == status)
           .order_by(OrderStatusHistory.changed_at.asc())
           .first())
    if row is None or row[0] is None:
        return None
    return _aware(row[0])


def run_tick(db: Session) -> dict:
    """Un cycle complet du robot. Idempotent. Retourne un résumé."""
    state = get_robot_state(db)
    cfg = merged_config(state.config or {})
    started = time.monotonic()
    now = utcnow()

    # 1) libérer les réservations expirées
    released = release_expired_reservations(db, now=now)

    # 2) D2 : retour entrepôt automatique des colis non récupérés
    returned = sweep_uncollected_returns(db, grace_days=int(cfg["collection_grace_days"]))

    # 3) recalcul des métriques + alertes + propositions
    current_alert_keys: set[str] = set()
    metrics: list[VariantMetric] = []
    tracked_pairs = all_variants(db, tracked_only=True)
    for product, variant in tracked_pairs:
        m = compute_variant_metric(db, product, variant, cfg, now=now)
        metrics.append(m)
        _persist_metric(db, m)
        variant_label = m.variant_label
        pname = m.product_name

        if m.critical and m.available <= 0:
            _upsert_alert(db, dedup_key=f"stockout:{m.variant_id}", type="stockout", severity="critical",
                          title=f"Rupture de stock : {pname}", message=f"Disponible : {m.available}",
                          data={"available": m.available}, product_id=m.product_id, variant_id=m.variant_id,
                          product_name=pname, variant_label=variant_label, current_keys=current_alert_keys)
        elif m.critical:
            _upsert_alert(db, dedup_key=f"low_stock:{m.variant_id}", type="low_stock", severity="warning",
                          title=f"Stock critique : {pname}", message=f"Disponible : {m.available}",
                          data={"available": m.available, "reorder_point": m.reorder_point},
                          product_id=m.product_id, variant_id=m.variant_id, product_name=pname,
                          variant_label=variant_label, current_keys=current_alert_keys)

        if m.soon_out and not m.critical and m.predicted_stockout_date is not None:
            _upsert_alert(db, dedup_key=f"soon_out:{m.variant_id}", type="low_stock", severity="info",
                          title=f"Bientôt épuisé : {pname}",
                          message=f"Rupture prévue ~{m.days_of_stock:.1f} j" if m.days_of_stock is not None else "Rupture imminente",
                          data={"days_of_stock": m.days_of_stock,
                                "predicted_stockout_date": m.predicted_stockout_date.isoformat()},
                          product_id=m.product_id, variant_id=m.variant_id, product_name=pname,
                          variant_label=variant_label, current_keys=current_alert_keys)

        if m.stagnant:
            _upsert_alert(db, dedup_key=f"stagnant:{m.variant_id}", type="stagnant", severity="info",
                          title=f"Ventes qui stagnent : {pname}", message="Aucune vente récente",
                          product_id=m.product_id, variant_id=m.variant_id, product_name=pname,
                          variant_label=variant_label, current_keys=current_alert_keys)
        if m.dormant:
            _upsert_alert(db, dedup_key=f"dormant:{m.variant_id}", type="dormant", severity="warning",
                          title=f"Stock dormant : {pname}",
                          message=f"Stock {m.on_hand}, aucune vente", data={"on_hand": m.on_hand},
                          product_id=m.product_id, variant_id=m.variant_id, product_name=pname,
                          variant_label=variant_label, current_keys=current_alert_keys)

        for anomaly in m.anomalies:
            key = f"anomaly:{m.variant_id}:{anomaly['type']}"
            _upsert_alert(db, dedup_key=key, type="anomaly", severity=anomaly["severity"],
                          title=f"Anomalie : {pname}", message=anomaly["message"], data=anomaly,
                          product_id=m.product_id, variant_id=m.variant_id, product_name=pname,
                          variant_label=variant_label, current_keys=current_alert_keys)

        _ensure_reorder_proposal(db, m, cfg)

    # 4) détection d'écarts intégrité (cache vs journal append-only)
    for disc in _detect_discrepancies(db):
        key = f"discrepancy:{disc['variant_id']}"
        _upsert_alert(db, dedup_key=key, type="discrepancy", severity="critical",
                      title="Écart stock théorique / journal", message=str(disc), data=disc,
                      product_id=disc["product_id"], variant_id=disc["variant_id"],
                      current_keys=current_alert_keys)
        audit(db, "discrepancy_detected", message=str(disc), data=disc)

    # 5) propositions de réappro sans variante suivie... (déjà géré) ; résoudre les alertes obsolètes
    _resolve_stale_alerts(db, current_alert_keys)

    duration_ms = int((time.monotonic() - started) * 1000)
    state.last_tick_at = now
    state.last_tick_duration_ms = duration_ms
    state.ticks_count = (state.ticks_count or 0) + 1
    state.last_error = None
    if state.status == "error":
        state.status = "active"
    db.flush()

    summary = {
        "released_reservations": released,
        "auto_returns": returned,
        "tracked_variants": len(metrics),
        "critical": sum(1 for m in metrics if m.critical),
        "soon_out": sum(1 for m in metrics if m.soon_out),
        "fast_moving": sum(1 for m in metrics if m.fast_moving),
        "stagnant": sum(1 for m in metrics if m.stagnant),
        "dormant": sum(1 for m in metrics if m.dormant),
        "duration_ms": duration_ms,
    }
    audit(db, "tick", message="cycle robot terminé", data=summary)
    return summary


def _safe_tick() -> dict:
    """Exécute un tick dans sa propre session/transaction ; capture les erreurs."""
    db = SessionLocal()
    try:
        summary = run_tick(db)
        db.commit()
        return summary
    except Exception as exc:  # noqa: BLE001
        db.rollback()
        log.exception("Erreur tick robot stock")
        # marquer l'état d'erreur (transaction séparée)
        try:
            db2 = SessionLocal()
            state = get_robot_state(db2)
            state.status = "error"
            state.last_error = str(exc)[:2000]
            state.last_error_at = utcnow()
            db2.commit()
            db2.close()
        except Exception:  # noqa: BLE001
            pass
        return {"error": str(exc)}
    finally:
        db.close()


class StockRobot:
    """Gestionnaire du robot en arrière-plan (asyncio)."""

    def __init__(self) -> None:
        self._task: asyncio.Task | None = None
        self._stop = asyncio.Event()
        self._lock = threading.RLock()

    def is_running(self) -> bool:
        return self._task is not None and not self._task.done()

    def interval(self) -> int:
        db = SessionLocal()
        try:
            return int(robot_config(db).get("tick_interval_seconds", 60))
        except Exception:  # noqa: BLE001
            return 60
        finally:
            db.close()

    async def _loop(self) -> None:
        # salve immédiate au démarrage (reprise)
        await asyncio.to_thread(_safe_tick)
        while not self._stop.is_set():
            interval = max(1, self.interval())
            try:
                await asyncio.wait_for(self._stop.wait(), timeout=interval)
            except asyncio.TimeoutError:
                pass
            if self._stop.is_set():
                break
            await asyncio.to_thread(_safe_tick)

    def start_background(self) -> None:
        """Démarre la boucle en arrière-plan si le robot est actif (reprise)."""
        with self._lock:
            if self.is_running():
                return
            db = SessionLocal()
            try:
                state = get_robot_state(db)
                if state.status != "active":
                    db.commit()
                    return
                state.started_at = utcnow()
                state.restarts_count = (state.restarts_count or 0) + 1
                db.commit()
            finally:
                db.close()
            self._stop = asyncio.Event()
            try:
                loop = asyncio.get_running_loop()
            except RuntimeError:
                return
            self._task = loop.create_task(self._loop())

    async def stop_background(self) -> None:
        with self._lock:
            self._stop.set()
            task = self._task
            self._task = None
        if task is not None:
            try:
                await task
            except Exception:  # noqa: BLE001
                pass

    # ---- contrôles admin (persistés) ----
    def activate(self, db: Session, *, actor_name: str | None = None, actor_id: int | None = None) -> RobotState:
        state = get_robot_state(db)
        was = state.status
        state.status = "active"
        state.started_at = utcnow()
        state.last_error = None
        audit(db, "robot_activated", actor_name=actor_name, actor_id=actor_id,
              message=f"Robot activé (était {was})")
        db.flush()
        return state

    def suspend(self, db: Session, *, actor_name: str | None = None, actor_id: int | None = None) -> RobotState:
        state = get_robot_state(db)
        state.status = "stopped"
        state.stopped_at = utcnow()
        audit(db, "robot_suspended", actor_name=actor_name, actor_id=actor_id, message="Robot suspendu")
        db.flush()
        return state


# Singleton
stock_robot = StockRobot()
