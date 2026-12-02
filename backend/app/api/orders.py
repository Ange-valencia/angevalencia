"""Commandes : création (paiement 1), historique, suivi, paiement transport (paiement 2)."""
from datetime import datetime, timezone
import secrets

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func
from sqlalchemy.orm import Session

from ..config import settings
from ..core.dependencies import require_client
from ..database import get_db
from ..models import (City, CompanyServesCity, Notification, Order,
                       OrderItem, OrderStatusHistory, Payment, Product,
                       ProductColor, ProductSize, TransportCompany, User)
from ..pricing import effective_price_xof
from ..schemas import (OrderCreateIn, OrderOut, PayShippingOut,
                       ShippingPaymentIn)
from ..tracking import set_tracking_status
from ..robot import stock as stock_engine
from ..robot.stock import InsufficientStock, StockError

router = APIRouter()

_PAYMENT_METHOD_LABELS = {"orange_money": "Orange Money", "wave": "Wave"}


def _next_order_code(db: Session) -> str:
    """Numéro de commande unique (AV-AAAA-SEQ), séquence basée sur l'id max."""
    last_id = db.query(func.max(Order.id)).scalar() or 0
    return f"AV-{datetime.now().year}-{last_id + 1:04d}"


def _next_unique_order_code(db: Session) -> str:
    """Code unique de commande CMD-XXXX, auto-généré, JAMAIS réutilisé.

    Si le code existe déjà, on génère un autre code différent.
    """
    while True:
        candidate = f"CMD-{secrets.randbelow(10000):04d}"
        exists = db.query(Order).filter(Order.unique_code == candidate).first()
        if exists is None:
            return candidate


def _companies_for_city(db: Session, city_id: int) -> list[TransportCompany]:
    return (db.query(TransportCompany)
            .join(CompanyServesCity, CompanyServesCity.company_id == TransportCompany.id)
            .filter(CompanyServesCity.city_id == city_id,
                    TransportCompany.is_active == True)  # noqa: E712
            .order_by(TransportCompany.priority, TransportCompany.name)
            .all())


def _resolve_company(db: Session, city_id: int,
                     requested_company_id: int | None, user: User) -> TransportCompany:
    """Règle D1 : compagnie la plus proche/prioritaire, choix possible du client."""
    city = db.get(City, city_id)
    if city is None:
        raise HTTPException(400, "Ville inconnue")

    available = _companies_for_city(db, city_id)
    if not available:
        raise HTTPException(400, f"Aucune compagnie de transport ne dessert {city.name}")

    if requested_company_id is not None:
        for company in available:
            if company.id == requested_company_id:
                return company
        raise HTTPException(400, "Cette compagnie ne dessert pas votre ville")

    # Pré-sélection : compagnie préférée du client si elle dessert la ville, sinon priorité UTB→CTE→SBTA
    if user.preferred_company_id:
        for company in available:
            if company.id == user.preferred_company_id:
                return company
    return available[0]


def _validate_size(db: Session, product: Product, size_label: str | None) -> None:
    product_sizes = db.query(ProductSize).filter(ProductSize.product_id == product.id).all()
    labels = [s.size_label for s in product_sizes]
    if product.stock_tracking:
        from ..models import ProductVariant
        for v in db.query(ProductVariant).filter(ProductVariant.product_id == product.id).all():
            if v.size_label and v.size_label not in labels:
                labels.append(v.size_label)
    if labels:
        if size_label not in labels:
            raise HTTPException(400, f"Taille indisponible pour '{product.name}' "
                                     f"(choisir : {', '.join(labels)})")
    elif size_label:
        raise HTTPException(400, "Ce produit ne propose pas de tailles")


def _validate_color(db: Session, product: Product, color_label: str | None) -> None:
    product_colors = db.query(ProductColor).filter(ProductColor.product_id == product.id).all()
    labels = [c.color_label for c in product_colors]
    if product.stock_tracking:
        from ..models import ProductVariant
        for v in db.query(ProductVariant).filter(ProductVariant.product_id == product.id).all():
            if v.color_label and v.color_label not in labels:
                labels.append(v.color_label)
    if labels:
        if color_label not in labels:
            raise HTTPException(400, f"Couleur indisponible pour '{product.name}' "
                                     f"(choisir : {', '.join(labels)})")
    elif color_label:
        raise HTTPException(400, "Ce produit ne propose pas de couleurs")


def _create_notification(db: Session, user_id: int, order_id: int,
                         title: str, body: str | None = None,
                         ntype: str = "order_status") -> None:
    db.add(Notification(user_id=user_id, order_id=order_id,
                        title=title, body=body, type=ntype))


@router.post("", response_model=OrderOut)
def create_order(data: OrderCreateIn, user: User = Depends(require_client),
                 db: Session = Depends(get_db)):
    products: list[Product] = []
    total = 0
    for item in data.items:
        product = db.get(Product, item.product_id)
        if product is None or not product.is_active:
            raise HTTPException(400, "Produit introuvable")
        _validate_size(db, product, item.size_label)
        _validate_color(db, product, item.color_label)
        if item.quantity < 1:
            raise HTTPException(400, "Quantité invalide")
        products.append(product)

    company = _resolve_company(db, data.city_id, data.company_id, user)

    order = Order(
        code=_next_order_code(db),
        unique_code=_next_unique_order_code(db),
        user_id=user.id,
        status="commande_recue",
        total_product_xof=total,
        shipping_fee_status="pending",
        city_id=data.city_id,
        company_id=company.id,
    )
    db.add(order)
    db.flush()

    try:
        for item, product in zip(data.items, products):
            unit_price_xof = effective_price_xof(product)
            line_total = unit_price_xof * item.quantity
            total += line_total
            db.add(OrderItem(
                order_id=order.id,
                product_id=product.id,
                product_name=product.name,
                size_label=item.size_label,
                color_label=item.color_label,
                unit_price_xof=unit_price_xof,
                quantity=item.quantity,
                line_total_xof=line_total,
            ))

        order.total_product_xof = total
        db.add(OrderStatusHistory(order_id=order.id, status="commande_recue",
                                  note="Commande reçue, en attente de confirmation du paiement"))
        db.flush()  # order_items persistés avant la réservation de stock

        # Suivi client : la commande est confirmée dès sa création, indépendamment
        # du statut logistique historique et du paiement.
        set_tracking_status(db, order, "confirmee", note="Commande confirmée",
                            notify=False)

        # ------------------------- robot intelligent de stock -----------------
        # Réservation transactionnelle (blocage si stock disponible insuffisant).
        stock_engine.reserve_order(
            db, order, actor=user,
            ttl_minutes=_robot_ttl(db),
        )

        # Paiement 1 (produit) — confirmé automatiquement dès le code de transaction
        # saisi par le client (pas de validation manuelle côté admin).
        payment = Payment(order_id=order.id, type="product", method=data.payment_method,
                          amount_xof=total, status="pending",
                          operator_transaction_id=data.operator_transaction_id,
                          payer_number=(data.payer_number or user.phone),
                          amount_received_xof=(data.amount_received_xof if data.amount_received_xof is not None else total))
        db.add(payment)

        # Paiement produit laissé 'pending' : l'administrateur valide (Confirmer/Refuser)
        # après vérification du montant reçu et du code de transaction. Plus de confirmation auto.
        method_label = _PAYMENT_METHOD_LABELS.get(data.payment_method, data.payment_method)
        _create_notification(
            db, user.id, order.id, "Paiement en cours de vérification",
            f"Votre paiement de {total:,} FCFA via {method_label} est en cours de vérification. "
            f"Code de commande {order.unique_code}.",
            ntype="payment",
        )

        _create_notification(
            db, user.id, order.id,
            "Votre code commande",
            f"Votre code unique : {order.unique_code}. "
            f"Il est unique et ne peut pas être réutilisé.",
            ntype="unique_code",
        )
        _create_notification(
            db, user.id, order.id,
            "Commande confirmée",
            f"Votre commande {order.code} de {total:,} FCFA est confirmée. "
            f"Délai de livraison estimé : {settings.default_delivery_delay}. "
            f"Récupération prévue à la compagnie {company.name}.",
            ntype="tracking_confirmee",
        )
        db.commit()
    except InsufficientStock as exc:
        db.rollback()
        raise HTTPException(409, str(exc)) from exc
    except StockError as exc:
        db.rollback()
        raise HTTPException(400, str(exc)) from exc
    except Exception:
        db.rollback()
        raise

    db.refresh(order)
    return OrderOut.model_validate(order)


def _robot_ttl(db: Session) -> int:
    """TTL de réservation (minutes) lu dans la config du robot."""
    try:
        from ..robot.robot import robot_config
        return int(robot_config(db).get("reservation_ttl_minutes", 60 * 24 * 7))
    except Exception:
        return 60 * 24 * 7


def _confirm_product_payment(db: Session, order: Order, payment: Payment) -> None:
    """Confirme le paiement produit sans modifier le statut logistique de la commande."""
    payment.status = "success"
    payment.confirmed_at = datetime.now(timezone.utc)
    order.paid_at = payment.confirmed_at
    db.add(OrderStatusHistory(
        order_id=order.id, status="payee",
        note=f"Paiement confirmé automatiquement (code {payment.operator_transaction_id})",
    ))
    # commande confirmée -> convertir la réservation en vente définitive (idempotent)
    stock_engine.confirm_sale(db, order, reason="Paiement produit confirmé")


@router.get("", response_model=list[OrderOut])
def list_orders(user: User = Depends(require_client), db: Session = Depends(get_db)):
    orders = (db.query(Order)
              .filter(Order.user_id == user.id)
              .order_by(Order.id.desc()).all())
    return [OrderOut.model_validate(o) for o in orders]


@router.get("/{order_id}", response_model=OrderOut)
def order_detail(order_id: int, user: User = Depends(require_client),
                 db: Session = Depends(get_db)):
    order = db.get(Order, order_id)
    if order is None or order.user_id != user.id:
        raise HTTPException(404, "Commande introuvable")
    return OrderOut.model_validate(order)


@router.post("/{order_id}/pay-shipping", response_model=PayShippingOut)
def pay_shipping(order_id: int, data: ShippingPaymentIn,
                 user: User = Depends(require_client), db: Session = Depends(get_db)):
    """Paiement 2 : frais de transport, possible dès 'arrivee_ci' (D4)."""
    order = db.get(Order, order_id)
    if order is None or order.user_id != user.id:
        raise HTTPException(404, "Commande introuvable")
    if order.shipping_fee_xof is None:
        raise HTTPException(400, "Les frais de transport ne sont pas encore définis")
    if order.shipping_fee_status == "paid":
        raise HTTPException(400, "Les frais de transport sont déjà payés")

    db.add(Payment(order_id=order.id, type="shipping", method=data.payment_method,
                   amount_xof=order.shipping_fee_xof, status="pending",
                   operator_transaction_id=data.operator_transaction_id))
    _create_notification(
        db, user.id, order.id, "Paiement des frais de transport initié",
        f"Paiement de {order.shipping_fee_xof:,} FCFA via {data.payment_method} en attente.")
    db.commit()
    return PayShippingOut(payment_status="pending", shipping_fee_status="pending")

@router.post("/check-unique-code")
def check_unique_code(data: dict, user: User = Depends(require_client), db: Session = Depends(get_db)):
    """Vérifie qu'un code unique CMD-XXXX n'est pas déjà utilisé.

    Un code ne peut JAMAIS être réutilisé. Si le code existe déjà,
    renvoie 400 « Ce code a déjà été utilisé ».
    """
    code = (data.get("code") or "").strip()
    if not code:
        raise HTTPException(400, "Code requis")
    exists = db.query(Order).filter(Order.unique_code == code).first()
    if exists is not None:
        raise HTTPException(400, "Ce code a déjà été utilisé")
    return {"code": code, "used": False}
