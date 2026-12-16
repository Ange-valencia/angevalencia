"""Espace administrateur (équipe AngeValencia) — accès totalement séparé.

Protégé par require_admin : aucun client ne peut y accéder.
"""
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import and_, or_
from sqlalchemy.orm import Session

from ..core.dependencies import require_admin
from ..core.security import create_access_token, hash_password, verify_password
from ..database import get_db
from ..models import (Category, City, CompanyServesCity, Notification, Order,
                      OrderItem, OrderStatusHistory, OrderTracking, Payment,
                      PaymentConfig, PinResetRequest, Product, ProductColor,
                      ProductImage, ProductSize, TransportCompany, User)
from ..schemas import (AdminLoginIn, AdminOrderOut, AdminPasswordChangeIn,
                       AdminProfileUpdateIn, AuthOut, CategoryIn, CategoryOut,
                       OrderOut, OrderStatusUpdateIn, OrderTrackingUpdateIn,
                       PaymentConfigOut, PaymentConfigUpdateIn, PinResetRequestOut,
                       ProductIn, ProductOut, ShipmentIn, TransportNetworkUpdateIn,
                       UserOut)
from ..shipping import PARTNER_COMPANY_NAMES, normalize_pickup_code
from ..subcategories import subcategories_of
from ..tracking import TRACKING_STEPS, set_tracking_status
from .uploads import normalize_stored_image_url, product_out_with_media
from ..robot import stock as stock_engine
from ..robot.stock import InsufficientStock, StockError

router = APIRouter()

VALID_LIVRAISON_STATUSES = {
    "commande_recue", "achat_chine", "expedition", "en_transit",
    "arrivee_ci", "disponible_compagnie", "recuperee", "retour_entrepot", "annulee",
    "payee", "en_preparation", "remise_transporteur", "disponible_agence", "retiree",
}


def _identifier_candidates(identifier: str) -> list[str]:
    """Suppose qu'un numéro local (ex. 0102030405) cache un +225…"""
    candidates = [identifier]
    if identifier.startswith("0") and len(identifier) <= 12:
        candidates += ["+225" + identifier, "225" + identifier]
    return candidates


# ---------------------------------------------------------------- authentification admin
@router.post("/auth/login", response_model=AuthOut)
def admin_login(data: AdminLoginIn, db: Session = Depends(get_db)):
    user = None
    for candidate in _identifier_candidates(data.identifier):
        user = db.query(User).filter(
            (User.email == data.identifier) | (User.phone == candidate)
        ).first()
        if user is not None:
            break
    if user is None or user.role != "admin":
        raise HTTPException(404, "Compte administrateur introuvable")
    if not verify_password(data.password, user.password_hash):
        raise HTTPException(401, "Mot de passe incorrect")
    token = create_access_token(user.id, user.email or user.phone or "", user.role)
    return AuthOut(token=token, user=UserOut.model_validate(user))


@router.get("/auth/me", response_model=UserOut)
def admin_me(user: User = Depends(require_admin)):
    return UserOut.model_validate(user)


@router.put("/auth/password", response_model=UserOut)
def admin_change_password(data: AdminPasswordChangeIn, db: Session = Depends(get_db),
                          user: User = Depends(require_admin)):
    """Crée ou remplace son propre code de connexion (mot de passe admin)."""
    if not verify_password(data.current_password, user.password_hash):
        raise HTTPException(401, "Mot de passe actuel incorrect")
    user.password_hash = hash_password(data.new_password)
    db.commit()
    db.refresh(user)
    return UserOut.model_validate(user)


@router.put("/auth/profile", response_model=UserOut)
def admin_update_profile(data: AdminProfileUpdateIn, db: Session = Depends(get_db),
                         user: User = Depends(require_admin)):
    """Change son propre identifiant de connexion (email et/ou téléphone)."""
    if not verify_password(data.current_password, user.password_hash):
        raise HTTPException(401, "Mot de passe actuel incorrect")
    if data.full_name is not None:
        user.full_name = data.full_name
    if data.email is not None:
        normalized = data.email.lower()
        exists = db.query(User).filter(
            User.email == normalized, User.id != user.id).first()
        if exists:
            raise HTTPException(400, "Cet email est déjà utilisé par un autre compte")
        user.email = normalized
    if data.phone is not None:
        exists = db.query(User).filter(
            User.phone == data.phone, User.id != user.id).first()
        if exists:
            raise HTTPException(400, "Ce numéro est déjà utilisé par un autre compte")
        user.phone = data.phone
    if user.email is None and user.phone is None:
        raise HTTPException(400, "Conservez au moins un identifiant (email ou téléphone)")
    db.commit()
    db.refresh(user)
    return UserOut.model_validate(user)


@router.get("/users", response_model=list[UserOut])
def list_users(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    """Liste des clients inscrits (espace admin)."""
    return db.query(User).filter(User.role == "client").order_by(User.id.desc()).all()


def _transport_network_data(db: Session) -> dict:
    cities = db.query(City).order_by(City.name).all()
    companies = (db.query(TransportCompany)
                 .filter(TransportCompany.name.in_(PARTNER_COMPANY_NAMES))
                 .order_by(TransportCompany.priority, TransportCompany.name)
                 .all())
    return {
        "cities": [{"id": city.id, "name": city.name} for city in cities],
        "companies": [
            {
                "id": company.id,
                "name": company.name,
                "priority": company.priority,
                "city_names": sorted(city.name for city in company.cities),
            }
            for company in companies
        ],
    }


@router.get("/transport/network")
def get_transport_network(db: Session = Depends(get_db),
                          _: User = Depends(require_admin)):
    """Réseau de destinations géré par l'administration, sans supprimer les villes historiques."""
    return _transport_network_data(db)


@router.put("/transport/network")
def update_transport_network(
    data: TransportNetworkUpdateIn,
    db: Session = Depends(get_db),
    _: User = Depends(require_admin),
):
    """Ajoute/retire des dessertes des compagnies partenaires. Les villes ne sont jamais effacées."""
    seen_company_ids: set[int] = set()
    city_by_name = {city.name.casefold(): city for city in db.query(City).all()}
    for entry in data.companies:
        if entry.company_id in seen_company_ids:
            raise HTTPException(400, "Une compagnie apparaît plusieurs fois")
        seen_company_ids.add(entry.company_id)
        company = db.get(TransportCompany, entry.company_id)
        if company is None or company.name not in PARTNER_COMPANY_NAMES:
            raise HTTPException(400, "Seules UTB, CTE et SBTA peuvent être configurées")
        if not company.is_active:
            raise HTTPException(400, f"La compagnie {company.name} est inactive")

        names: list[str] = []
        for raw_name in entry.city_names:
            name = " ".join(raw_name.split())
            if not name or len(name) > 100:
                raise HTTPException(400, "Chaque ville doit avoir un nom de 1 à 100 caractères")
            if name.casefold() not in {value.casefold() for value in names}:
                names.append(name)

        desired_cities = []
        for name in names:
            city = city_by_name.get(name.casefold())
            if city is None:
                city = City(name=name)
                db.add(city)
                db.flush()
                city_by_name[name.casefold()] = city
            desired_cities.append(city)

        company.cities = desired_cities

    db.commit()
    return _transport_network_data(db)


# ---------------------------------------------------------------- codes oubliés (PIN)
@router.get("/pin-resets", response_model=list[PinResetRequestOut])
def list_pin_resets(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    """Demandes « code oublié » — l'admin copie le code et l'envoie via WhatsApp."""
    return db.query(PinResetRequest).order_by(PinResetRequest.id.desc()).all()


@router.post("/pin-resets/{request_id}/resolve", response_model=PinResetRequestOut)
def resolve_pin_reset(request_id: int, db: Session = Depends(get_db),
                      _: User = Depends(require_admin)):
    """À appeler une fois le code transmis au client (ou le client l'a utilisé)."""
    request = db.get(PinResetRequest, request_id)
    if request is None:
        raise HTTPException(404, "Demande introuvable")
    if request.status != "pending":
        raise HTTPException(400, "Demande déjà traitée")
    request.status = "resolved"
    db.commit()
    db.refresh(request)
    return PinResetRequestOut.model_validate(request)


@router.post("/pin-resets/{request_id}/cancel", response_model=PinResetRequestOut)
def cancel_pin_reset(request_id: int, db: Session = Depends(get_db),
                     _: User = Depends(require_admin)):
    """Clôture une demande sans l'honorer (client injoignable, doublon…)."""
    request = db.get(PinResetRequest, request_id)
    if request is None:
        raise HTTPException(404, "Demande introuvable")
    if request.status != "pending":
        raise HTTPException(400, "Demande déjà traitée")
    request.status = "cancelled"
    db.commit()
    db.refresh(request)
    return PinResetRequestOut.model_validate(request)


# ---------------------------------------------------------------- catégories
@router.get("/categories", response_model=list[CategoryOut])
def list_categories(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    categories = db.query(Category).order_by(Category.sort_order, Category.name).all()
    for c in categories:
        c.subcategories = subcategories_of(c.name)
    return categories


@router.post("/categories", response_model=CategoryOut)
def create_category(data: CategoryIn, db: Session = Depends(get_db),
                    _: User = Depends(require_admin)):
    if db.query(Category).filter(Category.name == data.name).first():
        raise HTTPException(400, "Cette catégorie existe déjà")
    category = Category(**data.model_dump())
    db.add(category)
    db.commit()
    db.refresh(category)
    return CategoryOut.model_validate(category)


@router.put("/categories/{category_id}", response_model=CategoryOut)
def update_category(category_id: int, data: CategoryIn, db: Session = Depends(get_db),
                    _: User = Depends(require_admin)):
    category = db.get(Category, category_id)
    if category is None:
        raise HTTPException(404, "Catégorie introuvable")
    for key, value in data.model_dump().items():
        setattr(category, key, value)
    db.commit()
    db.refresh(category)
    return CategoryOut.model_validate(category)


@router.delete("/categories/{category_id}", status_code=204)
def delete_category(category_id: int, db: Session = Depends(get_db),
                    _: User = Depends(require_admin)):
    category = db.get(Category, category_id)
    if category is None:
        raise HTTPException(404, "Catégorie introuvable")
    if db.query(Product).filter(Product.category_id == category_id).first():
        raise HTTPException(400, "Impossible de supprimer : des produits y sont rattachés")
    db.delete(category)
    db.commit()


def _normalized_images(images: list[str]) -> list[str]:
    """URLs canoniques à stocker : relatives `/api/media/{id}` pour nos médias
    (quel que soit le scheme/host reçu), dédupliquées dans l'ordre."""
    seen: set[str] = set()
    result: list[str] = []
    for url in images or []:
        normalized = normalize_stored_image_url(url)
        if normalized and normalized not in seen:
            seen.add(normalized)
            result.append(normalized)
    return result


# ---------------------------------------------------------------- produits
@router.get("/products", response_model=list[ProductOut])
def list_products(request: Request, category_id: int | None = None,
                  subcategory: str | None = None,
                  db: Session = Depends(get_db), _: User = Depends(require_admin)):
    query = db.query(Product).filter(Product.is_active == True)  # noqa: E712
    if category_id:
        query = query.filter(Product.category_id == category_id)
    if subcategory:
        query = query.filter(Product.subcategory == subcategory)
    return [product_out_with_media(p, request)
            for p in query.order_by(Product.id.desc()).all()]


@router.post("/products", response_model=ProductOut)
def create_product(data: ProductIn, request: Request,
                   db: Session = Depends(get_db),
                   admin: User = Depends(require_admin)):
    if data.category_id and db.get(Category, data.category_id) is None:
        raise HTTPException(400, "Catégorie inconnue")

    product = Product(
        category_id=data.category_id,
        subcategory=data.subcategory,
        name=data.name,
        description=data.description,
        price_xof=data.price_xof,
        delivery_delay_text=data.delivery_delay_text or "À confirmer",
        is_flash_offer=data.is_flash_offer,
        flash_discount_pct=data.flash_discount_pct,
        flash_ends_at=data.flash_ends_at,
        is_popular=data.is_popular,
        is_active=data.is_active,
        stock_tracking=data.stock_tracking,
        reorder_point=data.reorder_point,
        safety_stock=data.safety_stock,
        lead_time_days=data.lead_time_days,
        purchase_price_xof=data.purchase_price_xof,
        supplier_id=data.supplier_id,
    )
    db.add(product)
    db.flush()

    for position, url in enumerate(_normalized_images(data.images)):
        db.add(ProductImage(product_id=product.id, url=url, position=position))
    for position, label in enumerate(data.sizes):
        db.add(ProductSize(product_id=product.id, size_label=label, position=position))
    for position, label in enumerate(data.colors):
        db.add(ProductColor(product_id=product.id, color_label=label, position=position))
    db.flush()

    _record_reception(db, product, data, actor=admin)

    db.commit()
    db.refresh(product)
    return product_out_with_media(product, request)


@router.put("/products/{product_id}", response_model=ProductOut)
def update_product(product_id: int, data: ProductIn, request: Request,
                   db: Session = Depends(get_db),
                   _: User = Depends(require_admin)):
    product = db.get(Product, product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    if data.category_id and db.get(Category, data.category_id) is None:
        raise HTTPException(400, "Catégorie inconnue")

    for key, value in data.model_dump(exclude={"images", "sizes", "colors", "stock_tracking", "reorder_point", "safety_stock", "lead_time_days", "purchase_price_xof", "supplier_id", "initial_stock", "variants", "delivery_delay_text"}).items():
        setattr(product, key, value)
    # `delivery_delay_text` est nullable dans le schéma mais NOT NULL en base :
    # un PUT qui l'omet ne doit pas provoquer une erreur 500.
    product.delivery_delay_text = data.delivery_delay_text or "À confirmer"
    # prix d'achat + fournisseur : mis à jour uniquement si explicitement fournis
    _fields_set = data.model_fields_set
    if "purchase_price_xof" in _fields_set:
        product.purchase_price_xof = data.purchase_price_xof
    if "supplier_id" in _fields_set:
        product.supplier_id = data.supplier_id

    old_images = db.query(ProductImage).filter(ProductImage.product_id == product.id).all()
    for image in old_images:
        db.delete(image)
    old_sizes = db.query(ProductSize).filter(ProductSize.product_id == product.id).all()
    for size in old_sizes:
        db.delete(size)
    old_colors = db.query(ProductColor).filter(ProductColor.product_id == product.id).all()
    for color in old_colors:
        db.delete(color)
    # Supprime avant de réinsérer : la contrainte UNIQUE sur
    # (product_id, size_label) échouerait si l'insertion partait avant la
    # suppression dans la même transaction.
    db.flush()
    for position, url in enumerate(_normalized_images(data.images)):
        db.add(ProductImage(product_id=product.id, url=url, position=position))
    for position, label in enumerate(data.sizes):
        db.add(ProductSize(product_id=product.id, size_label=label, position=position))
    for position, label in enumerate(data.colors):
        db.add(ProductColor(product_id=product.id, color_label=label, position=position))

    db.commit()
    db.refresh(product)
    return product_out_with_media(product, request)


@router.delete("/products/{product_id}", status_code=204)
def delete_product(product_id: int, db: Session = Depends(get_db),
                   _: User = Depends(require_admin)):
    product = db.get(Product, product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    from ..models import StockMovement, ProductVariant
    if db.query(OrderItem).filter(OrderItem.product_id == product_id).first():
        product.is_active = False  # soft delete si déjà commandé
        db.commit()
        return
    # protéger le journal append-only & l'intégrité stock : soft delete si historique
    if db.query(StockMovement).filter(StockMovement.product_id == product_id).first():
        product.is_active = False
        db.commit()
        return
    if db.query(ProductVariant).filter(ProductVariant.product_id == product_id).first():
        product.is_active = False
        db.commit()
        return
    db.delete(product)
    db.commit()



def _record_reception(db: Session, product: Product, data, actor=None) -> None:
    """Admin a réceptionné des marchandises : le robot enregistre les entrées de stock
    automatiquement et actualise les quantités disponibles. Le produit suivi est activé."""
    from ..robot import stock as stock_engine
    received_any = False
    product_id = product.id
    supplier_id = getattr(product, "supplier_id", None)
    purchase_default = getattr(product, "purchase_price_xof", None)

    # variantes individuelles avec quantités réceptionnées
    for v in getattr(data, "variants", []) or []:
        qty = int(getattr(v, "quantity", 0) or 0)
        if qty <= 0:
            # créer quand même la variante (stock 0) pour la gestion individuelle
            stock_engine.get_or_create_variant(db, product_id, v.size_label, v.color_label, name=v.name)
            if v.sku or v.reorder_point is not None or v.safety_stock is not None:
                variant = stock_engine.find_variant(db, product_id, v.size_label, v.color_label)
                if variant is not None:
                    if v.sku: variant.sku = v.sku
                    if v.reorder_point is not None: variant.reorder_point = v.reorder_point
                    if v.safety_stock is not None: variant.safety_stock = v.safety_stock
            continue
        stock_engine.receive_stock(
            db, product_id=product_id, quantity=qty, size_label=v.size_label, color_label=v.color_label,
            origin="admin", justification="Réception marchandises / ajout produit", reference=product.name,
            reference_type="product_reception", actor=actor, supplier_id=supplier_id,
            purchase_price_xof=(v.purchase_price_xof if v.purchase_price_xof is not None else purchase_default),
        )
        variant = stock_engine.find_variant(db, product_id, v.size_label, v.color_label)
        if variant is not None:
            if v.sku: variant.sku = v.sku
            if v.name: variant.name = v.name
            if v.reorder_point is not None: variant.reorder_point = v.reorder_point
            if v.safety_stock is not None: variant.safety_stock = v.safety_stock
        received_any = True

    # quantité réellement réceptionnée au niveau produit (sans variante explicite)
    initial = getattr(data, "initial_stock", None)
    has_variation = bool((getattr(data, "sizes", []) or []) or (getattr(data, "colors", []) or []))
    if initial and initial > 0 and not (getattr(data, "variants", []) or []) and not has_variation:
        # quantité produit-level (produit sans taille/couleur)
        stock_engine.receive_stock(
            db, product_id=product_id, quantity=int(initial), origin="admin",
            justification="Réception marchandises / ajout produit", reference=product.name,
            reference_type="product_reception", actor=actor, supplier_id=supplier_id, purchase_price_xof=purchase_default,
        )
        received_any = True

    if received_any or getattr(data, "stock_tracking", False) or getattr(data, "initial_stock", None) or (getattr(data, "variants", []) or []):
        product.stock_tracking = True

# ---------------------------------------------------------------- commandes & suivi
@router.get("/orders", response_model=list[OrderOut])
def list_orders(status: str | None = None, tracking_status: str | None = None,
                db: Session = Depends(get_db),
                _: User = Depends(require_admin)):
    query = db.query(Order)
    if status:
        query = query.filter(Order.status == status)
    if tracking_status:
        legacy_tracking = {
            "attente_paiement": and_(OrderTracking.status == "confirmee",
                                      Order.paid_at.is_(None)),
            "payee": and_(OrderTracking.status == "confirmee",
                          Order.paid_at.is_not(None)),
            "en_preparation": OrderTracking.status == "preparee",
            "remise_transporteur": OrderTracking.status.in_(
                ("remise_livreur", "en_livraison")),
            "disponible_agence": OrderTracking.status == "arrivee_destination",
            "retiree": and_(OrderTracking.status == "arrivee_destination",
                            Order.status == "recuperee"),
        }
        query = query.join(OrderTracking, OrderTracking.order_id == Order.id)
        legacy = legacy_tracking.get(tracking_status)
        if legacy is not None:
            query = query.filter(or_(OrderTracking.status == tracking_status, legacy))
        else:
            query = query.filter(OrderTracking.status == tracking_status)
    return [OrderOut.model_validate(o) for o in query.order_by(Order.id.desc()).all()]


@router.get("/orders/{order_id}", response_model=AdminOrderOut)
def get_order(order_id: int, db: Session = Depends(get_db),
              _: User = Depends(require_admin)):
    order = db.get(Order, order_id)
    if order is None:
        raise HTTPException(404, "Commande introuvable")
    return AdminOrderOut.model_validate(order)


@router.put("/orders/{order_id}/shipment", response_model=AdminOrderOut)
def record_shipment(order_id: int, data: ShipmentIn,
                    db: Session = Depends(get_db),
                    admin: User = Depends(require_admin)):
    """Enregistre l'expédition : une compagnie partenaire + son code réel.

    Le code de récupération est communiqué par la compagnie. Aucun code n'est
    généré ni complété par AngeValencia.
    """
    order = db.get(Order, order_id)
    if order is None:
        raise HTTPException(404, "Commande introuvable")

    company = db.get(TransportCompany, data.company_id)
    if company is None or not company.is_active:
        raise HTTPException(400, "Compagnie de transport inconnue ou inactive")
    if company.name not in PARTNER_COMPANY_NAMES:
        raise HTTPException(400, "Compagnie non partenaire (UTB, CTE ou SBTA attendue)")

    if order.city_id is not None:
        serves_city = (db.query(CompanyServesCity)
                       .filter(CompanyServesCity.company_id == company.id,
                               CompanyServesCity.city_id == order.city_id)
                       .first())
        if serves_city is None:
            raise HTTPException(
                400, "Cette compagnie ne dessert pas la ville de récupération")

    pickup_code = normalize_pickup_code(data.pickup_code)
    if not pickup_code:
        raise HTTPException(
            400, "Saisissez le code de récupération exact fourni par la compagnie "
                 "(AngeValencia n'en génère aucun)")

    changed = order.company_id != company.id or order.pickup_code != pickup_code
    previous_status = order.status
    legacy_already_handed_over = previous_status in (
        "expedition", "en_transit", "arrivee_ci", "disponible_compagnie", "recuperee",
    )
    if order.paid_at is None and not legacy_already_handed_over:
        raise HTTPException(409, "Confirmez d'abord le paiement des produits")
    order.company_id = company.id
    order.pickup_code = pickup_code

    # Une nouvelle remise au transporteur n'arrive qu'après paiement confirmé.
    _was_pre_shipping = previous_status in (
        "commande_recue", "achat_chine", "payee", "en_preparation",
    )
    if previous_status not in ("disponible_compagnie", "recuperee"):
        order.status = "remise_transporteur"
        set_tracking_status(
            db, order, "remise_transporteur", actor=admin,
            note="Colis remis à la compagnie de transport choisie",
        )

    note = data.note or (
        f"Expédition enregistrée — compagnie {company.name}, "
        f"code de récupération fourni par la compagnie.")
    db.add(OrderStatusHistory(order_id=order.id, status=order.status, note=note))

    # commande confirmée -> convertir la réservation en vente définitive (idempotent)
    if _was_pre_shipping:
        try:
            stock_engine.confirm_sale(db, order, actor=admin, reason="Expédition enregistrée")
        except (InsufficientStock, StockError) as exc:
            db.rollback()
            raise HTTPException(409, str(exc)) from exc

    if changed:
        db.add(Notification(
            user_id=order.user_id,
            order_id=order.id,
            type="transport_receipt",
            title="Reçu de transport disponible",
            body=(f"Votre colis est confié à la compagnie {company.name}. "
                  f"Code de récupération : {pickup_code}. "
                  f"Présentez ce reçu ou ce code au guichet de la compagnie."),
        ))

    db.commit()
    db.refresh(order)
    return AdminOrderOut.model_validate(order)


@router.put("/orders/{order_id}/tracking", response_model=AdminOrderOut)
def update_order_tracking(order_id: int, data: OrderTrackingUpdateIn,
                          db: Session = Depends(get_db),
                          admin: User = Depends(require_admin)):
    order = db.get(Order, order_id)
    if order is None:
        raise HTTPException(404, "Commande introuvable")
    if data.status not in TRACKING_STEPS:
        raise HTTPException(400, "Statut de suivi invalide")
    if data.status in ("payee", "preparee") and order.paid_at is None:
        raise HTTPException(409, "Le suivi avance après confirmation du paiement produit")
    if data.status in ("remise_transporteur", "disponible_agence"):
        if not order.company_id or not normalize_pickup_code(order.pickup_code):
            raise HTTPException(409, "Enregistrez d'abord la remise à la compagnie et son code")
    if data.status == "retiree" and order.status not in (
        "disponible_compagnie", "recuperee",
    ):
        raise HTTPException(409, "Le colis doit d'abord être disponible à l'agence")

    try:
        set_tracking_status(db, order, data.status, actor=admin, note=data.note)
    except ValueError as exc:
        raise HTTPException(400, str(exc)) from exc

    db.commit()
    db.refresh(order)
    return AdminOrderOut.model_validate(order)


@router.put("/orders/{order_id}/status", response_model=OrderOut)
def update_order_status(order_id: int, data: OrderStatusUpdateIn,
                        db: Session = Depends(get_db), admin: User = Depends(require_admin)):
    order = db.get(Order, order_id)
    if order is None:
        raise HTTPException(404, "Commande introuvable")

    if data.status not in VALID_LIVRAISON_STATUSES:
        raise HTTPException(400, "Statut de livraison invalide")

    if data.status == "payee" and order.paid_at is None:
        raise HTTPException(409, "Confirmez le paiement du produit dans la section Paiements")
    if data.status == "en_preparation" and order.paid_at is None:
        raise HTTPException(409, "La préparation commence après confirmation du paiement produit")

    # La disponibilité à l'agence ne déclenche aucun paiement dans l'application.
    if data.status in (
        "remise_transporteur", "expedition", "disponible_compagnie", "disponible_agence",
    ):
        if not order.company_id or not normalize_pickup_code(order.pickup_code):
            raise HTTPException(
                400, "Enregistrez d'abord l'expédition avec la compagnie et le "
                     "code de récupération fourni par elle (section Expédition).")
    if data.status in ("retiree", "recuperee") and order.status not in (
        "disponible_compagnie", "recuperee", "retiree",
    ):
        raise HTTPException(409, "Le colis doit d'abord être disponible à l'agence")

    old_status = order.status
    saved_status = {
        "disponible_agence": "disponible_compagnie",
        "retiree": "recuperee",
    }.get(data.status, data.status)
    order.status = saved_status

    db.add(OrderStatusHistory(order_id=order.id, status=saved_status, note=data.note))

    new_tracking_status = {
        "commande_recue": "attente_paiement",
        "achat_chine": "preparee",
        "payee": "payee",
        "en_preparation": "preparee",
        "remise_transporteur": "remise_transporteur",
        "expedition": "remise_transporteur",
        "en_transit": "remise_transporteur",
        "arrivee_ci": "remise_transporteur",
        "disponible_compagnie": "disponible_agence",
        "disponible_agence": "disponible_agence",
        "recuperee": "retiree",
        "retiree": "retiree",
    }.get(data.status)
    if new_tracking_status is not None:
        set_tracking_status(db, order, new_tracking_status, actor=admin, note=data.note)

    # Les exceptions logistiques sont aussi visibles dans le suivi client.
    # Les autres statuts historiques restent indépendants de la progression.
    if saved_status in ("annulee", "retour_entrepot"):
        set_tracking_status(db, order, saved_status, actor=admin, note=data.note)

    # ------------------------- robot intelligent de stock -----------------
    try:
        if saved_status in ("achat_chine", "payee") and old_status != saved_status:
            # commande confirmée -> déduction automatique (idempotent)
            stock_engine.confirm_sale(db, order, actor=admin, reason="Paiement produit confirmé")
        elif data.status == "annulee" and old_status != "annulee":
            # annulation -> libération des réservations + réintégration si les biens ne sont pas partis
            stock_engine.cancel_order(db, order, actor=admin, reason=data.note or "Commande annulée",
                                      prior_status=old_status)
        elif data.status == "retour_entrepot" and old_status != "retour_entrepot":
            # produit retourné -> réintégration seulement après validation d'état (robot/admin)
            stock_engine.register_return(db, order, actor=admin, note=data.note)
    except (InsufficientStock, StockError) as exc:
        db.rollback()
        raise HTTPException(409, str(exc)) from exc

    _notify_order_status(db, order, admin)

    try:
        db.commit()
    except (InsufficientStock, StockError) as exc:
        db.rollback()
        raise HTTPException(409, str(exc)) from exc
    db.refresh(order)
    return OrderOut.model_validate(order)


def _confirm_payment(db: Session, payment: Payment, operator_transaction_id: str,
                     amount_received_xof: int | None = None) -> None:
    from datetime import datetime
    if not payment.operator_transaction_id:
        payment.operator_transaction_id = operator_transaction_id
    if amount_received_xof is not None:
        payment.amount_received_xof = amount_received_xof
    payment.status = "success"
    payment.confirmed_at = datetime.now(timezone.utc)


def _notify_order_status(db: Session, order: Order, admin: User) -> None:
    labels = {
        "commande_recue": "En attente de paiement",
        "payee": "Payée",
        "achat_chine": "En préparation",
        "en_preparation": "En préparation",
        "remise_transporteur": "Remise au transporteur",
        "expedition": "Remise au transporteur",
        "en_transit": "Remise au transporteur",
        "arrivee_ci": "Remise au transporteur",
        "disponible_compagnie": "Disponible à l'agence",
        "recuperee": "Retirée",
        "retour_entrepot": "Colis retourné à l'entrepôt",
        "annulee": "Commande annulée",
    }
    title = labels.get(order.status, order.status)
    body = None
    if order.status == "disponible_compagnie":
        parts = []
        if order.company is not None:
            parts.append(f"Compagnie : {order.company.name}.")
        if normalize_pickup_code(order.pickup_code):
            parts.append(f"Code de récupération : {order.pickup_code}.")
        parts.append(
            "Les frais de transport sont à régler directement auprès de la compagnie au retrait.")
        body = " ".join(parts) or None
    db.add(Notification(user_id=order.user_id, order_id=order.id,
                        title=title, body=body, type="order_status"))


# ---------------------------------------------------------------- paiements (validation manuelle MVP)
@router.get("/payments/config", response_model=PaymentConfigOut)
def get_payment_config(db: Session = Depends(get_db),
                       _: User = Depends(require_admin)):
    config = db.get(PaymentConfig, 1)
    if config is None:
        config = PaymentConfig(id=1)
        db.add(config)
        db.commit()
        db.refresh(config)
    return PaymentConfigOut.model_validate(config)


@router.put("/payments/config", response_model=PaymentConfigOut)
def update_payment_config(data: PaymentConfigUpdateIn, db: Session = Depends(get_db),
                          _: User = Depends(require_admin)):
    config = db.get(PaymentConfig, 1)
    if config is None:
        config = PaymentConfig(id=1)
        db.add(config)
    for key, value in data.model_dump().items():
        setattr(config, key, value)
    db.commit()
    db.refresh(config)
    return PaymentConfigOut.model_validate(config)


@router.post("/payments/{payment_id}/confirm", response_model=OrderOut)
def confirm_payment(payment_id: int, db: Session = Depends(get_db),
                    _: User = Depends(require_admin)):
    """Validation manuelle d'un paiement en attendant les webhooks OM/Wave."""
    payment = db.get(Payment, payment_id)
    if payment is None:
        raise HTTPException(404, "Paiement introuvable")
    if payment.status == "success":
        raise HTTPException(400, "Paiement déjà confirmé")

    if payment.type == "shipping":
        raise HTTPException(
            410,
            "Les frais de transport sont réglés directement à UTB, CTE ou SBTA. "
            "Aucun paiement transport n'est collecté dans AngeValencia.",
        )

    _confirm_payment(db, payment, f"manual-{payment_id}")

    order = db.get(Order, payment.order_id)
    if payment.type == "product":
        if order.paid_at is None:
            order.paid_at = payment.confirmed_at
        order.status = "payee"
        db.add(OrderStatusHistory(order_id=order.id, status="payee",
                                  note="Paiement du produit confirmé manuellement"))
        set_tracking_status(db, order, "payee", actor=_,
                            note="Paiement des produits confirmé")
        # commande confirmée -> convertir la réservation en vente définitive (idempotent)
        try:
            stock_engine.confirm_sale(db, order, reason="Paiement produit confirmé")
        except (InsufficientStock, StockError) as exc:
            db.rollback()
            raise HTTPException(409, str(exc)) from exc
    db.commit()
    db.refresh(order)
    return OrderOut.model_validate(order)


@router.post("/payments/{payment_id}/reject", response_model=OrderOut)
def reject_payment(payment_id: int, db: Session = Depends(get_db),
                   _: User = Depends(require_admin)):
    """Refuse un paiement (statut failed)."""
    payment = db.get(Payment, payment_id)
    if payment is None:
        raise HTTPException(404, "Paiement introuvable")
    if payment.status == "success":
        raise HTTPException(400, "Paiement déjà confirmé")

    payment.status = "failed"
    order = db.get(Order, payment.order_id)
    db.add(OrderStatusHistory(order_id=order.id, status=order.status,
                              note="Paiement refusé"))
    db.commit()
    db.refresh(order)
    return OrderOut.model_validate(order)
