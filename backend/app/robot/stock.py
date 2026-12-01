"""Moteur de stock transactionnel du robot intelligent AngeValencia.

Principes :
- Tout mouvement est écrit dans le journal **append-only** `stock_movements`.
- Gestion transactionnelle : verrouillage des lignes (`SELECT ... FOR UPDATE`),
  tout-ou-rien, jamais deux déductions pour un même événement.
- **Idempotence** : chaque mouvement porte une `idempotency_key` unique ;
  rejouer un événement ne produit aucun effet supplémentaire.
- Stock par **variante** (produit + taille + couleur) : disponible = on_hand - reserved.
- Une vente ne peut être créée que si le stock disponible suffit.
- Les produits non suivis (`stock_tracking=False`) ne sont jamais bloqués :
  comportement historique préservé.
- Réintégration des retours **uniquement après validation de l'état**.
- Correction par **contre-mouvement**, jamais par édition du journal.

Ce module ne committe pas : l'appelant contrôle la transaction (`db.commit()`).
"""
from __future__ import annotations

import math
import threading
from datetime import datetime, timedelta, timezone

from sqlalchemy import func
from sqlalchemy.orm import Session

from ..models import (Order, OrderItem, OrderStatusHistory, Product,
                      ProductVariant, StockMovement, StockReservation,
                      StockReturn, User)

# Types de mouvements
STOCK_IN = "stock_in"
STOCK_OUT = "stock_out"
RESERVATION = "reservation"
RESERVATION_RELEASE = "reservation_release"
SALE = "sale"
ORDER_CANCEL = "order_cancel"
RETURN_IN = "return_in"
RETURN_REJECT = "return_reject"
ADJUSTMENT = "adjustment"
INVENTORY_ADJUST = "inventory_adjust"
DAMAGE = "damage"
LOSS = "loss"
CORRECTION = "correction"

# Champs de validation d'état pour les retours
RETURN_GOOD = "good"
RETURN_DAMAGED = "damaged"
RETURN_DEFECTIVE = "defective"
RETURN_MISSING = "missing"

# Verrou applicatif supplémentaire (SQLite sérialise déjà ; défense en profondeur).
_APP_LOCK = threading.RLock()


class InsufficientStock(Exception):
    """Levée quand le stock disponible est insuffisant pour une vente/réservation."""

    def __init__(self, product_name: str, requested: int, available: int,
                 variant_label: str | None = None):
        self.product_name = product_name
        self.requested = requested
        self.available = available
        self.variant_label = variant_label
        suffix = f" ({variant_label})" if variant_label else ""
        super().__init__(
            f"Stock insuffisant pour '{product_name}'{suffix} : "
            f"{requested} demandé(s), {available} disponible(s)"
        )


class StockError(Exception):
    """Erreur de gestion de stock (transition invalide, etc.)."""


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _aware(dt: datetime | None) -> datetime | None:
    if dt is None:
        return None
    return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)


def norm(s: str | None) -> str:
    return (s or "").strip()


def norm_key(s: str | None) -> str:
    return norm(s).lower()


def variant_label_for(size_label: str | None, color_label: str | None) -> str:
    parts = [norm(size_label), norm(color_label)]
    parts = [p for p in parts if p]
    return " / ".join(parts)


def product_tracked(product: Product | None) -> bool:
    return bool(product is not None and getattr(product, "stock_tracking", False))


def find_variant(db: Session, product_id: int, size_label: str | None,
                 color_label: str | None, for_update: bool = False) -> ProductVariant | None:
    size = norm(size_label)
    color = norm(color_label)
    q = db.query(ProductVariant).filter(
        ProductVariant.product_id == product_id,
        func.lower(ProductVariant.size_label) == norm_key(size),
        func.lower(ProductVariant.color_label) == norm_key(color),
    )
    if for_update:
        q = q.with_for_update()
    return q.first()


def get_or_create_variant(db: Session, product_id: int, size_label: str | None,
                          color_label: str | None, name: str | None = None) -> ProductVariant:
    variant = find_variant(db, product_id, size_label, color_label, for_update=True)
    if variant is not None:
        return variant
    product = db.get(Product, product_id)
    size = norm(size_label)
    color = norm(color_label)
    variant = ProductVariant(
        product_id=product_id,
        size_label=size,
        color_label=color,
        variant_label=variant_label_for(size, color),
        name=name or None,
        on_hand=0,
        reserved=0,
    )
    db.add(variant)
    db.flush()
    return variant


def _lock_variant(db: Session, variant_id: int) -> ProductVariant:
    variant = (db.query(ProductVariant)
               .filter(ProductVariant.id == variant_id)
               .with_for_update()
               .first())
    if variant is None:
        raise StockError(f"Variante {variant_id} introuvable")
    return variant


def available_for(db: Session, product_id: int, size_label: str | None,
                  color_label: str | None) -> int:
    variant = find_variant(db, product_id, size_label, color_label)
    if variant is None:
        return 0
    return variant.on_hand - variant.reserved


# ----------------------------------------------------------------- journal
def append_movement(
    db: Session,
    *,
    product: Product,
    variant: ProductVariant | None,
    movement_type: str,
    quantity: int,
    on_hand_delta: int,
    reserved_delta: int,
    origin: str,
    justification: str | None = None,
    reference_type: str | None = None,
    reference_id: int | None = None,
    reference: str | None = None,
    actor: User | None = None,
    actor_name: str | None = None,
    idempotency_key: str | None = None,
    batch_id: str | None = None,
    reversal_of_id: int | None = None,
    on_hand_before: int | None = None,
    on_hand_after: int | None = None,
    reserved_before: int | None = None,
    reserved_after: int | None = None,
    created_at: datetime | None = None,
    supplier_id: int | None = None,
    supplier_name: str | None = None,
) -> StockMovement | None:
    """Ajoute une entrée append-only. Si `idempotency_key` déjà vue -> no-op."""
    if idempotency_key is not None:
        existing = (db.query(StockMovement)
                    .filter(StockMovement.idempotency_key == idempotency_key)
                    .first())
        if existing is not None:
            return None  # déjà traité : jamais de double effet

    movement = StockMovement(
        created_at=created_at or utcnow(),
        product_id=product.id,
        variant_id=variant.id if variant is not None else None,
        product_name=product.name,
        size_label=variant.size_label if variant is not None else None,
        color_label=variant.color_label if variant is not None else None,
        variant_label=variant.variant_label if variant is not None else None,
        movement_type=movement_type,
        quantity=quantity,
        on_hand_delta=on_hand_delta,
        reserved_delta=reserved_delta,
        on_hand_before=on_hand_before if on_hand_before is not None else 0,
        on_hand_after=on_hand_after if on_hand_after is not None else 0,
        reserved_before=reserved_before if reserved_before is not None else 0,
        reserved_after=reserved_after if reserved_after is not None else 0,
        origin=origin,
        reference_type=reference_type,
        reference_id=reference_id,
        reference=reference,
        justification=justification,
        actor_id=actor.id if actor is not None else None,
        actor_name=(actor_name or (actor.full_name if actor is not None else None)),
        idempotency_key=idempotency_key,
        batch_id=batch_id,
        reversal_of_id=reversal_of_id,
        supplier_id=supplier_id,
        supplier_name=supplier_name,
    )
    db.add(movement)
    db.flush()
    return movement


def _apply(db: Session, variant: ProductVariant, on_hand_delta: int,
           reserved_delta: int) -> tuple[int, int, int, int]:
    """Applique les deltas ; retourne (on_hand_before, on_hand_after, reserved_before, reserved_after).

    Aucun clamping silencieux : les invariants sont garantis par les gardes
    appelantes pour que le journal append-only reconstruise exactement le cache.
    """
    before_on_hand = variant.on_hand
    before_reserved = variant.reserved
    variant.on_hand = before_on_hand + on_hand_delta
    variant.reserved = before_reserved + reserved_delta
    if variant.on_hand < 0:
        raise StockError(f"Stock physique négatif refusé ({variant.on_hand})")
    if variant.reserved < 0:
        raise StockError(f"Stock réservé négatif refusé ({variant.reserved})")
    if variant.reserved > variant.on_hand:
        raise StockError(
            f"Réservé ({variant.reserved}) > stock physique ({variant.on_hand}) refusé")
    db.flush()
    return before_on_hand, variant.on_hand, before_reserved, variant.reserved


# ----------------------------------------------------------------- entrées de marchandises
def receive_stock(
    db: Session,
    *,
    product_id: int,
    quantity: int,
    size_label: str | None = None,
    color_label: str | None = None,
    origin: str = "admin",
    justification: str | None = None,
    actor: User | None = None,
    reference: str | None = None,
    reference_type: str | None = "stock_receipt",
    reference_id: int | None = None,
    idempotency_key: str | None = None,
    batch_id: str | None = None,
    movement_type: str = STOCK_IN,
    supplier_id: int | None = None,
    purchase_price_xof: int | None = None,
    create_receipt: bool = True,
    receipt_reference: str | None = None,
    lead_time_days_actual: int | None = None,
) -> StockMovement | None:
    """Enregistre une entrée de marchandises (stock += quantity)."""
    if quantity <= 0:
        raise StockError("La quantité d'entrée doit être positive")
    product = db.get(Product, product_id)
    if product is None:
        raise StockError(f"Produit {product_id} introuvable")
    with _APP_LOCK:
        variant = get_or_create_variant(db, product.id, size_label, color_label)
        variant = _lock_variant(db, variant.id)
        before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
            db, variant, on_hand_delta=quantity, reserved_delta=0)
        from ..models import Supplier
        supplier = db.get(Supplier, supplier_id) if supplier_id else None
        supplier_name = supplier.name if supplier else None
        movement = append_movement(
            db, product=product, variant=variant, movement_type=movement_type,
            quantity=quantity, on_hand_delta=quantity, reserved_delta=0,
            origin=origin, justification=justification or "Entrée de marchandises",
            reference_type=reference_type, reference_id=reference_id, reference=reference,
            actor=actor, idempotency_key=idempotency_key, batch_id=batch_id,
            on_hand_before=before_on_hand, on_hand_after=after_on_hand,
            reserved_before=before_reserved, reserved_after=after_reserved,
            supplier_id=supplier_id, supplier_name=supplier_name,
        )
        # historique d'approvisionnement fournisseur (append-only), si fournisseur connu
        if create_receipt and movement is not None:
            from ..models import SupplierReceipt
            unit_cost = purchase_price_xof
            receipt = SupplierReceipt(
                supplier_id=supplier_id, product_id=product.id, variant_id=variant.id,
                supplier_name=supplier_name, product_name=product.name,
                size_label=variant.size_label, color_label=variant.color_label,
                quantity=quantity, purchase_price_xof=unit_cost,
                total_xof=(unit_cost * quantity) if unit_cost is not None else None,
                reference=receipt_reference or reference, note=justification,
                lead_time_days_actual=lead_time_days_actual, stock_movement_id=movement.id,
            )
            db.add(receipt)
            db.flush()
        return movement


# ----------------------------------------------------------------- ajustements
def adjust_stock(
    db: Session,
    *,
    product_id: int,
    quantity_delta: int,
    size_label: str | None = None,
    color_label: str | None = None,
    justification: str | None = None,
    origin: str = "admin",
    actor: User | None = None,
    movement_type: str = ADJUSTMENT,
    reference: str | None = None,
    idempotency_key: str | None = None,
    reversal_of_id: int | None = None,
) -> StockMovement | None:
    """Ajustement de stock physique (peut être +/-). Justification requise."""
    if not justification:
        raise StockError("Une justification est requise pour tout ajustement de stock")
    product = db.get(Product, product_id)
    if product is None:
        raise StockError(f"Produit {product_id} introuvable")
    with _APP_LOCK:
        variant = get_or_create_variant(db, product.id, size_label, color_label)
        variant = _lock_variant(db, variant.id)
        # ne pas autoriser de faire passer le disponible sous zéro par un ajustement négatif
        if quantity_delta < 0 and (variant.on_hand + quantity_delta) < variant.reserved:
            raise StockError(
                "Ajustement refusé : le stock disponible deviendrait négatif "
                f"(on_hand={variant.on_hand}, reserved={variant.reserved}, delta={quantity_delta})"
            )
        before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
            db, variant, on_hand_delta=quantity_delta, reserved_delta=0)
        return append_movement(
            db, product=product, variant=variant, movement_type=movement_type,
            quantity=abs(quantity_delta), on_hand_delta=quantity_delta, reserved_delta=0,
            origin=origin, justification=justification, reference=reference,
            actor=actor, idempotency_key=idempotency_key, reversal_of_id=reversal_of_id,
            on_hand_before=before_on_hand, on_hand_after=after_on_hand,
            reserved_before=before_reserved, reserved_after=after_reserved,
        )


def reverse_movement(db: Session, movement_id: int, justification: str,
                     actor: User | None = None) -> StockMovement | None:
    """Corrige un mouvement par un contre-mouvement (jamais d'édition du journal)."""
    original = db.get(StockMovement, movement_id)
    if original is None:
        raise StockError(f"Mouvement {movement_id} introuvable")
    product = db.get(Product, original.product_id)
    if product is None:
        raise StockError("Produit introuvable pour correction")
    with _APP_LOCK:
        variant = _lock_variant(db, original.variant_id) if original.variant_id else None
        on_hand_delta = -original.on_hand_delta
        reserved_delta = -original.reserved_delta
        if variant is not None:
            if reserved_delta < 0 and variant.reserved + reserved_delta < 0:
                reserved_delta = -variant.reserved
            if on_hand_delta < 0 and variant.on_hand + on_hand_delta < 0:
                raise StockError("Correction refusée : stock physique négatif")
            before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
                db, variant, on_hand_delta=on_hand_delta, reserved_delta=reserved_delta)
        else:
            before_on_hand = after_on_hand = before_reserved = after_reserved = 0
        return append_movement(
            db, product=product, variant=variant, movement_type=CORRECTION,
            quantity=abs(original.quantity), on_hand_delta=on_hand_delta,
            reserved_delta=reserved_delta, origin="correction",
            justification=justification, reference_type="stock_movement",
            reference_id=original.id, actor=actor,
            idempotency_key=f"correction:{original.id}",
            reversal_of_id=original.id,
            on_hand_before=before_on_hand, on_hand_after=after_on_hand,
            reserved_before=before_reserved, reserved_after=after_reserved,
        )


# ----------------------------------------------------------------- réservations
def reserve_order(db: Session, order: Order, *, ttl_minutes: int = 60 * 24 * 7,
                  actor: User | None = None) -> None:
    """Réserve les quantités pour une commande non confirmée (idempotent).

    Bloque la vente si le stock disponible est insuffisant pour un produit suivi.
    """
    if order.stock_reserved:
        return
    with _APP_LOCK:
        db.flush()
        if order.stock_reserved:
            return
        # Ne pas réserver pour une commande déjà annulée.
        if order.status == "annulee":
            return

        # Agréger les besoins par variante pour un contrôle global correct.
        needs: dict[tuple[int, str, str], int] = {}
        items = list(order.items)
        for item in items:
            product = db.get(Product, item.product_id)
            if not product_tracked(product):
                continue
            key = (item.product_id, norm_key(item.size_label), norm_key(item.color_label))
            needs[key] = needs.get(key, 0) + item.quantity

        # Verrouillage + vérification de disponibilité (somme agrégée par variante).
        locked: dict[tuple[int, str, str], ProductVariant] = {}
        for (product_id, size_key, color_key) in needs:
            # retrouver le libellé original
            sample = next(i for i in items
                          if i.product_id == product_id
                          and norm_key(i.size_label) == size_key
                          and norm_key(i.color_label) == color_key)
            variant = find_variant(db, product_id, sample.size_label, sample.color_label, for_update=True)
            product = db.get(Product, product_id)
            pname = product.name if product else f"#{product_id}"
            if variant is None:
                raise InsufficientStock(pname, needs[(product_id, size_key, color_key)], 0,
                                        variant_label_for(sample.size_label, sample.color_label))
            available = variant.on_hand - variant.reserved
            need = needs[(product_id, size_key, color_key)]
            if available < need:
                raise InsufficientStock(pname, need, max(available, 0), variant.variant_label)
            locked[(product_id, size_key, color_key)] = variant

        expires_at = utcnow() + timedelta(minutes=ttl_minutes)
        for item in items:
            product = db.get(Product, item.product_id)
            if not product_tracked(product):
                continue
            key = (item.product_id, norm_key(item.size_label), norm_key(item.color_label))
            variant = locked[key]
            before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
                db, variant, on_hand_delta=0, reserved_delta=item.quantity)
            idem = f"order:{order.id}:item:{item.id}:reserve"
            append_movement(
                db, product=product, variant=variant, movement_type=RESERVATION,
                quantity=item.quantity, on_hand_delta=0, reserved_delta=item.quantity,
                origin="order", justification=f"Réservation commande {order.code}",
                reference_type="order", reference_id=order.id, reference=order.code,
                actor=actor, idempotency_key=idem,
                on_hand_before=before_on_hand, on_hand_after=after_on_hand,
                reserved_before=before_reserved, reserved_after=after_reserved,
            )
            reservation = StockReservation(
                order_id=order.id, order_item_id=item.id, product_id=item.product_id,
                variant_id=variant.id, quantity=item.quantity, status="active",
                expires_at=expires_at, idempotency_key=idem + ":resv",
            )
            db.add(reservation)
            item.variant_id = variant.id

        order.stock_reserved = True
        db.flush()


def _active_reservation(db: Session, order_item_id: int) -> StockReservation | None:
    return (db.query(StockReservation)
            .filter(StockReservation.order_item_id == order_item_id,
                    StockReservation.status == "active")
            .with_for_update()
            .first())


def release_reservation(db: Session, reservation: StockReservation, *,
                        origin: str = "order", reason: str = "annulation",
                        status: str = "released", actor: User | None = None,
                        order: Order | None = None) -> None:
    """Libère une réservation active (reserved -= quantity)."""
    if reservation.status != "active":
        return
    product = db.get(Product, reservation.product_id)
    variant = _lock_variant(db, reservation.variant_id)
    before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
        db, variant, on_hand_delta=0, reserved_delta=-reservation.quantity)
    reservation.status = status
    reservation.released_at = utcnow()
    append_movement(
        db, product=product, variant=variant, movement_type=RESERVATION_RELEASE,
        quantity=reservation.quantity, on_hand_delta=0, reserved_delta=-reservation.quantity,
        origin=origin, justification=reason, reference_type="order",
        reference_id=reservation.order_id,
        reference=order.code if order is not None else None,
        actor=actor, idempotency_key=f"resv:{reservation.id}:release",
        on_hand_before=before_on_hand, on_hand_after=after_on_hand,
        reserved_before=before_reserved, reserved_after=after_reserved,
    )
    db.flush()


def release_order_reservations(db: Session, order: Order, *, origin: str = "order",
                               reason: str = "annulation", actor: User | None = None,
                               status: str = "released") -> int:
    """Libère toutes les réservations actives d'une commande."""
    released = 0
    with _APP_LOCK:
        reservations = (db.query(StockReservation)
                        .filter(StockReservation.order_id == order.id,
                                StockReservation.status == "active")
                        .with_for_update().all())
        for reservation in reservations:
            release_reservation(db, reservation, origin=origin, reason=reason,
                                status=status, actor=actor, order=order)
            released += 1
    return released


def release_expired_reservations(db: Session, *, now: datetime | None = None,
                                 actor: User | None = None) -> int:
    """Salve du robot : libère les réservations expirées sur commandes non confirmées."""
    now = _aware(now) or utcnow()
    released = 0
    with _APP_LOCK:
        expired = (db.query(StockReservation)
                   .filter(StockReservation.status == "active",
                           StockReservation.expires_at.isnot(None),
                           StockReservation.expires_at < now)
                   .with_for_update().all())
        for reservation in expired:
            order = db.get(Order, reservation.order_id)
            # Ne pas libérer une réservation d'une commande déjà confirmée.
            if order is not None and order.stock_confirmed:
                continue
            # Ne pas libérer si la commande est annulée (déjà géré) -> idempotent.
            if order is not None and order.status == "annulee":
                continue
            release_reservation(db, reservation, origin="robot",
                                reason="expiration de la réservation", status="expired",
                                actor=actor, order=order)
            if order is not None and not order.stock_confirmed:
                order.stock_reserved = False
            released += 1
    return released


# ----------------------------------------------------------------- vente confirmée
def confirm_sale(db: Session, order: Order, *, actor: User | None = None,
                 reason: str | None = None) -> None:
    """Commande confirmée : convertit la réservation en vente définitive.

    on_hand -= q ; reserved -= q (si réservation active) sinon on_hand -= q
    avec re-vérification du stock disponible. Idempotent (`order.stock_confirmed`).
    """
    if order.stock_confirmed:
        return
    if order.status == "annulee":
        return
    with _APP_LOCK:
        db.flush()
        if order.stock_confirmed:
            return
        for item in order.items:
            product = db.get(Product, item.product_id)
            if not product_tracked(product):
                continue
            key_idem = f"order:{order.id}:item:{item.id}:sale"
            already = (db.query(StockMovement)
                       .filter(StockMovement.idempotency_key == key_idem).first())
            if already is not None:
                continue

            variant = find_variant(db, item.product_id, item.size_label, item.color_label, for_update=True)
            pname = product.name if product else f"#{item.product_id}"
            if variant is None:
                raise InsufficientStock(pname, item.quantity, 0,
                                        variant_label_for(item.size_label, item.color_label))
            variant = _lock_variant(db, variant.id)

            reservation = _active_reservation(db, item.id)
            if reservation is not None and reservation.variant_id == variant.id:
                # conversion réservation -> vente
                applied_reserved = reservation.quantity
                applied_on_hand = reservation.quantity
                reservation.status = "converted"
                reservation.released_at = utcnow()
                rqty = reservation.quantity
            else:
                # réservation absente/expirée : re-vérifier le disponible
                applied_reserved = 0
                applied_on_hand = item.quantity
                available = variant.on_hand - variant.reserved
                if available < item.quantity:
                    raise InsufficientStock(pname, item.quantity, max(available, 0), variant.variant_label)
                rqty = item.quantity

            # La réservation et la vente sont liées ; on enregistre une vente nette.
            reserved_delta = -applied_reserved
            on_hand_delta = -applied_on_hand
            before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
                db, variant, on_hand_delta=on_hand_delta, reserved_delta=reserved_delta)
            append_movement(
                db, product=product, variant=variant, movement_type=SALE,
                quantity=item.quantity, on_hand_delta=on_hand_delta, reserved_delta=reserved_delta,
                origin="order", justification=reason or f"Commande confirmée {order.code}",
                reference_type="order", reference_id=order.id, reference=order.code,
                actor=actor, idempotency_key=key_idem,
                on_hand_before=before_on_hand, on_hand_after=after_on_hand,
                reserved_before=before_reserved, reserved_after=after_reserved,
            )
        order.stock_confirmed = True
        order.stock_released = False
        db.flush()


def cancel_order(db: Session, order: Order, *, actor: User | None = None,
                 reason: str | None = None, reintegrate: bool = True,
                 prior_status: str | None = None) -> None:
    """Annulation : libère les réservations + réintègre une vente si les biens ne sont pas partis."""
    with _APP_LOCK:
        # 1) libérer toute réservation active
        release_order_reservations(db, order, origin="order",
                                   reason=reason or "commande annulée", actor=actor)
        # 2) réintégrer une vente déjà enregistrée si le produit n'est pas parti chez le client
        if reintegrate and order.stock_confirmed and not order.stock_released:
            blocking = ("recuperee", "retour_entrepot")
            ref_status = prior_status if prior_status is not None else order.status
            if ref_status not in blocking:
                _reintegrate_order_sale(db, order, actor=actor, reason=reason)
        order.stock_released = True
        db.flush()


def _reintegrate_order_sale(db: Session, order: Order, *, actor: User | None = None,
                            reason: str | None = None) -> None:
    """Contre-mouvement d'une vente annulée (on_hand += q)."""
    for item in order.items:
        product = db.get(Product, item.product_id)
        if not product_tracked(product):
            continue
        idem = f"order:{order.id}:item:{item.id}:cancel-reintegrate"
        already = db.query(StockMovement).filter(StockMovement.idempotency_key == idem).first()
        if already is not None:
            continue
        variant = find_variant(db, item.product_id, item.size_label, item.color_label, for_update=True)
        if variant is None:
            continue
        variant = _lock_variant(db, variant.id)
        before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
            db, variant, on_hand_delta=item.quantity, reserved_delta=0)
        append_movement(
            db, product=product, variant=variant, movement_type=ORDER_CANCEL,
            quantity=item.quantity, on_hand_delta=item.quantity, reserved_delta=0,
            origin="order", justification=reason or f"Commande annulée {order.code}",
            reference_type="order", reference_id=order.id, reference=order.code,
            actor=actor, idempotency_key=idem,
            on_hand_before=before_on_hand, on_hand_after=after_on_hand,
            reserved_before=before_reserved, reserved_after=after_reserved,
        )
    db.flush()


# ----------------------------------------------------------------- retours
def register_return(db: Session, order: Order, *, actor: User | None = None,
                    note: str | None = None) -> list[StockReturn]:
    """Crée des retours à valider (pending_validation) pour une commande retournée.

    Aucune réintégration de stock à ce stade : seulement après validation d'état.
    """
    created: list[StockReturn] = []
    with _APP_LOCK:
        for item in order.items:
            product = db.get(Product, item.product_id)
            if not product_tracked(product):
                continue
            # un seul retour par ligne de commande
            existing = (db.query(StockReturn)
                        .filter(StockReturn.order_item_id == item.id).first())
            if existing is not None:
                continue
            variant = find_variant(db, item.product_id, item.size_label, item.color_label)
            ret = StockReturn(
                order_id=order.id, order_item_id=item.id, product_id=item.product_id,
                variant_id=variant.id if variant else None, product_name=item.product_name,
                size_label=item.size_label, color_label=item.color_label,
                quantity=item.quantity, reintegrated_quantity=0, condition="pending",
                status="pending_validation", note=note,
            )
            db.add(ret)
            created.append(ret)
        db.flush()
    return created



def _record_return_reject(db: Session, ret: "StockReturn", product, *, actor: User | None = None,
                          note: str | None = None) -> None:
    """Conserve la trace d'un retour non réintégré (sans variation de stock)."""
    idem = f"return:{ret.id}:reject"
    if db.query(StockMovement).filter(StockMovement.idempotency_key == idem).first() is not None:
        return
    variant = _lock_variant(db, ret.variant_id) if ret.variant_id else None
    on_hand = variant.on_hand if variant is not None else 0
    reserved = variant.reserved if variant is not None else 0
    append_movement(
        db, product=product, variant=variant, movement_type=RETURN_REJECT,
        quantity=ret.quantity, on_hand_delta=0, reserved_delta=0, origin="return",
        justification=note or f"Retour non réintégré (état {ret.condition})",
        reference_type="stock_return", reference_id=ret.id, actor=actor, idempotency_key=idem,
        on_hand_before=on_hand, on_hand_after=on_hand, reserved_before=reserved, reserved_after=reserved,
    )

def validate_return(db: Session, return_id: int, *, condition: str,
                    reintegrate_quantity: int | None = None, note: str | None = None,
                    actor: User | None = None) -> StockReturn:
    """Valide l'état d'un produit retourné et réintègre le stock si 'good'.

    Réintégration **uniquement après validation** : condition `good`.
    `damaged`/`defective`/`missing` -> pas de réintégration vendable.
    """
    ret = db.get(StockReturn, return_id)
    if ret is None:
        raise StockError(f"Retour {return_id} introuvable")
    if ret.status != "pending_validation":
        raise StockError("Ce retour a déjà été validé")
    condition = norm(condition).lower()
    if condition not in (RETURN_GOOD, RETURN_DAMAGED, RETURN_DEFECTIVE, RETURN_MISSING):
        raise StockError(f"État invalide : {condition} (good|damaged|defective|missing)")

    product = db.get(Product, ret.product_id)
    ret.condition = condition
    ret.validated_by_id = actor.id if actor is not None else None
    ret.validated_at = utcnow()
    if note is not None:
        ret.note = note

    with _APP_LOCK:
        if condition == RETURN_GOOD and product_tracked(product):
            qty = ret.quantity if reintegrate_quantity is None else reintegrate_quantity
            if qty < 0 or qty > ret.quantity:
                raise StockError("Quantité réintégrée invalide")
            idem = f"return:{ret.id}:reintegrate"
            already = db.query(StockMovement).filter(StockMovement.idempotency_key == idem).first()
            if already is None and qty > 0:
                variant = (_lock_variant(db, ret.variant_id) if ret.variant_id
                           else get_or_create_variant(db, ret.product_id, ret.size_label, ret.color_label))
                before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
                    db, variant, on_hand_delta=qty, reserved_delta=0)
                append_movement(
                    db, product=product, variant=variant, movement_type=RETURN_IN,
                    quantity=qty, on_hand_delta=qty, reserved_delta=0, origin="return",
                    justification=note or "Retour produit validé (état correct)",
                    reference_type="stock_return", reference_id=ret.id, actor=actor,
                    idempotency_key=idem,
                    on_hand_before=before_on_hand, on_hand_after=after_on_hand,
                    reserved_before=before_reserved, reserved_after=after_reserved,
                )
            ret.reintegrated_quantity = qty
            ret.status = "validated_good"
        elif condition in (RETURN_DAMAGED, RETURN_DEFECTIVE):
            ret.status = "validated_damaged"
            ret.reintegrated_quantity = 0
            _record_return_reject(db, ret, product, actor=actor, note=note)
        else:
            ret.status = "rejected"
            ret.reintegrated_quantity = 0
            _record_return_reject(db, ret, product, actor=actor, note=note)
        db.flush()
    return ret


# ----------------------------------------------------------------- reconstruction / réconciliation
def recompute_variant_totals(db: Session, variant_id: int) -> tuple[int, int]:
    """Reconstruit on_hand/reserved du cache depuis le journal append-only.

    on_hand = somme(on_hand_delta) ; reserved = somme(reserved_delta) ;
    reserved est plafonné à [0, on_hand]. Retourne (on_hand, reserved).
    """
    variant = db.get(ProductVariant, variant_id)
    if variant is None:
        raise StockError(f"Variante {variant_id} introuvable")
    on_hand = (db.query(func.coalesce(func.sum(StockMovement.on_hand_delta), 0))
               .filter(StockMovement.variant_id == variant_id).scalar()) or 0
    reserved = (db.query(func.coalesce(func.sum(StockMovement.reserved_delta), 0))
                .filter(StockMovement.variant_id == variant_id).scalar()) or 0
    reserved = max(0, min(reserved, on_hand))
    variant.on_hand = int(on_hand)
    variant.reserved = int(reserved)
    db.flush()
    return int(on_hand), int(reserved)


# ----------------------------------------------------------------- inventaire physique
def apply_inventory_session(db: Session, session_id: int, *, actor: User | None = None) -> "InventorySession":  # noqa: F821
    """Applique les comptages physiques : ajuste le stock pour les écarts (append-only).

    Le stock de chaque variante comptée est remis à la quantité réellement
    comptée via un mouvement `inventory_adjust` (justification + traçabilité).
    """
    from ..models import InventoryCount, InventorySession

    session = db.get(InventorySession, session_id)
    if session is None:
        raise StockError(f"Inventaire {session_id} introuvable")
    if session.status != "open":
        raise StockError("Cet inventaire n'est plus ouvert")

    counts = (db.query(InventoryCount)
              .filter(InventoryCount.session_id == session_id).all())
    total_discrepancies = 0
    total_adjustment_units = 0

    with _APP_LOCK:
        for count in counts:
            product = db.get(Product, count.product_id)
            if product is None:
                continue
            variant = (_lock_variant(db, count.variant_id) if count.variant_id
                       else get_or_create_variant(db, count.product_id, count.size_label, count.color_label))
            current = variant.on_hand
            discrepancy_recorded = count.counted_quantity - count.system_quantity
            count.discrepancy = discrepancy_recorded
            if discrepancy_recorded != 0:
                total_discrepancies += 1
            # ajuster le stock réel vers le compté
            delta = count.counted_quantity - current
            if delta != 0:
                # ne pas descendre sous le réservé
                if count.counted_quantity < variant.reserved:
                    raise StockError(
                        f"Comptage {count.counted_quantity} < réservé {variant.reserved} "
                        f"pour {variant.variant_label or product.name}")
                idem = f"inventory:{session_id}:count:{count.id}"
                already = db.query(StockMovement).filter(StockMovement.idempotency_key == idem).first()
                if already is None:
                    before_on_hand, after_on_hand, before_reserved, after_reserved = _apply(
                        db, variant, on_hand_delta=delta, reserved_delta=0)
                    append_movement(
                        db, product=product, variant=variant, movement_type=INVENTORY_ADJUST,
                        quantity=abs(delta), on_hand_delta=delta, reserved_delta=0, origin="inventory",
                        justification=(count.note or f"Inventaire physique #{session_id} : "
                                       f"compté {count.counted_quantity}, théorique {count.system_quantity}"),
                        reference_type="inventory_session", reference_id=session_id, actor=actor,
                        idempotency_key=idem,
                        on_hand_before=before_on_hand, on_hand_after=after_on_hand,
                        reserved_before=before_reserved, reserved_after=after_reserved,
                    )
                    total_adjustment_units += abs(delta)

        session.status = "applied"
        session.applied_at = utcnow()
        session.applied_by_id = actor.id if actor is not None else None
        session.total_discrepancies = total_discrepancies
        session.total_adjustment_units = total_adjustment_units
        db.flush()
    return session
