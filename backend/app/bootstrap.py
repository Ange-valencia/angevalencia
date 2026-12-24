"""Amorçage automatique de la base au démarrage (hébergement permanent).

Idempotent : ne crée que les lignes absentes (catégories, utilisateurs,
transport, configuration des paiements).

Usage : appelé depuis app/main.py au lancement.

Note : aucun produit n'est créé ici. Les produits de démonstration ont été
retirés (ils réapparaissaient après suppression à chaque redémarrage).
"""
from sqlalchemy import text
from sqlalchemy.orm import Session

from .database import SessionLocal
from .models import (Category, City, CompanyServesCity, PaymentConfig,
                     PaymentProviderConfig, TransportCompany, User)

COMPANIES = {
    "UTB": {
        "priority": 1,
        "cities": [
            "Abidjan", "Bouaké", "Yamoussoukro", "Daloa", "Gagnoa", "San-Pédro",
            "Soubré", "Sassandra", "Man", "Korhogo", "Ferkessédougou", "Dimbokro",
            "Tiébissou", "Béoumi", "Bouaflé", "Bonon", "Gonaté", "Duékoué",
            "Divo", "Méagui", "Yabayo",
        ],
    },
    "CTE": {
        "priority": 2,
        "cities": [
            "Abidjan", "Abengourou", "Bondoukou", "Bouna", "Bouaflé", "Bouaké",
            "Daoukro", "Mankono", "Séguéla", "Tanda", "Tiébissou", "Yamoussoukro",
        ],
    },
    "SBTA": {
        "priority": 3,
        "cities": [
            "Abidjan", "Agboville", "Daloa", "Diégonéfla", "Divo", "Gagnoa",
            "Issia", "Méagui", "Oumé", "San-Pédro", "Soubré", "Abengourou",
            "Bondoukou", "Vavoua", "Tiassalé",
        ],
    },
}

CATEGORIES = [
    {"name": "Téléphones", "icon": "smartphone", "is_clothing": False, "sort_order": 1},
    {"name": "Informatique", "icon": "laptop", "is_clothing": False, "sort_order": 2},
    {"name": "Mode", "icon": "checkroom", "is_clothing": True, "sort_order": 3},
    {"name": "Maison", "icon": "home", "is_clothing": False, "sort_order": 4},
    {"name": "Électronique", "icon": "devices", "is_clothing": False, "sort_order": 5},
    {"name": "Autres", "icon": "category", "is_clothing": False, "sort_order": 6},
]


def seed_transport(db: Session) -> None:
    city_names = sorted({
        city for data in COMPANIES.values() for city in data["cities"]
    })
    for name in city_names:
        if not db.query(City).filter(City.name == name).first():
            db.add(City(name=name))
    db.flush()

    for name, data in COMPANIES.items():
        company = db.query(TransportCompany).filter(TransportCompany.name == name).first()
        if company is None:
            company = TransportCompany(name=name, priority=data["priority"])
            db.add(company)
        else:
            company.priority = data["priority"]
            company.is_active = True
        db.flush()

        for city_name in data["cities"]:
            city = db.query(City).filter(City.name == city_name).first()
            if city is None:
                continue
            link = db.query(CompanyServesCity).filter(
                CompanyServesCity.company_id == company.id,
                CompanyServesCity.city_id == city.id,
            ).first()
            if link is None:
                db.add(CompanyServesCity(company_id=company.id, city_id=city.id))


def seed_categories(db: Session) -> None:
    for cat in CATEGORIES:
        existing = db.query(Category).filter(Category.name == cat["name"]).first()
        if existing is None:
            db.add(Category(**cat))
        else:
            existing.icon = cat["icon"]
            existing.is_clothing = cat["is_clothing"]
            existing.sort_order = cat["sort_order"]
    db.flush()


USERS = [
    dict(role="admin", email=None, phone="+2250102030405",
         full_name="AngeValencia",
         password_hash="$2b$12$nXtzeaqUlzgqMUn1sNaMs.edNtYhhXG15VYuqTgX4NnnpFfJMCjHW"),
]


def seed_users(db: Session) -> None:
    for data in USERS:
        if db.query(User).filter(User.phone == data["phone"]).first():
            continue
        db.add(User(
            full_name=data["full_name"],
            phone=data["phone"],
            email=data["email"],
            password_hash=data["password_hash"],
            role=data["role"],
            status="validated",
        ))


def seed_payment_config(db: Session) -> None:
    config = db.get(PaymentConfig, 1)
    if config is None:
        db.add(PaymentConfig(
            id=1,
            orange_money_number="0711129225",
            wave_number="0769381947",
            instructions="Envoyez le montant exact puis saisissez le code SMS reçu.",
        ))


def _migrate(db: Session) -> None:
    """Ajoute les colonnes manquantes aux tables déjà existantes en base
    (create_all ne modifie pas les tables existantes)."""
    from sqlalchemy import inspect, text
    existing = {c["name"] for c in inspect(db.get_bind()).get_columns("products")}
    if "subcategory" not in existing:
        try:
            db.execute(text("ALTER TABLE products ADD COLUMN subcategory VARCHAR(80)"))
            db.commit()
        except Exception:
            db.rollback()
    if "promo_price_xof" not in existing:
        try:
            db.execute(text("ALTER TABLE products ADD COLUMN promo_price_xof INTEGER"))
            db.commit()
        except Exception:
            db.rollback()
    try:
        db.execute(text(
            "CREATE INDEX IF NOT EXISTS ix_products_subcategory "
            "ON products (subcategory)"))
        db.commit()
    except Exception:
        db.rollback()
    try:
        db.execute(text("ALTER TABLE users ADD COLUMN whatsapp_number VARCHAR(20)"))
        db.commit()
    except Exception:
        db.rollback()  # colonne déjà présente (base récente ou re-démarrage)
    db.execute(text(
        "CREATE UNIQUE INDEX IF NOT EXISTS ix_users_whatsapp_number "
        "ON users (whatsapp_number)"))
    db.commit()
    existing_oi = {c["name"] for c in inspect(db.get_bind()).get_columns("order_items")}
    if "color_label" not in existing_oi:
        try:
            db.execute(text("ALTER TABLE order_items ADD COLUMN color_label VARCHAR(20)"))
            db.commit()
        except Exception:
            db.rollback()  # colonne déjà présente (base récente ou re-démarrage)
    if "variant_id" not in existing_oi:
        # Drift constaté en production (2026-12-07) : order_items créé avant
        # le robot de stock, sans variant_id -> toute lecture/creation de
        # ligne de commande échouait. Ajout additif, aucune donnée touchée.
        try:
            db.execute(text("ALTER TABLE order_items ADD COLUMN variant_id INTEGER"))
            db.commit()
        except Exception:
            db.rollback()
    existing_o = {c["name"] for c in inspect(db.get_bind()).get_columns("orders")}
    if "pickup_code" not in existing_o:
        try:
            db.execute(text("ALTER TABLE orders ADD COLUMN pickup_code VARCHAR(50)"))
            db.commit()
        except Exception:
            db.rollback()  # colonne déjà présente (base récente ou re-démarrage)
    # Médias : stockage fichier persistant (storage_path) ajouté aux anciens
    # blobs en base — les anciennes lignes gardent leurs octets en base.
    try:
        media_cols = {c["name"] for c in inspect(db.get_bind()).get_columns("media")}
        if "storage_path" not in media_cols:
            _add_column(db, "media", "storage_path", "VARCHAR(255)")
        if "original_mimetype" not in media_cols:
            _add_column(db, "media", "original_mimetype", "VARCHAR(100)")
        if "original_storage_path" not in media_cols:
            _add_column(db, "media", "original_storage_path", "VARCHAR(255)")
        if "original_data" not in media_cols:
            blob_type = "BYTEA" if db.get_bind().dialect.name == "postgresql" else "BLOB"
            _add_column(db, "media", "original_data", blob_type)
    except Exception:
        db.rollback()

    # Avis clients (2026-12-21) : colonnes publiques/modération. Additif,
    # sans suppression ni réécriture d'avis existants.
    review_cols = {c["name"] for c in inspect(db.get_bind()).get_columns("reviews")}
    if "public_name" not in review_cols:
        _add_column(db, "reviews", "public_name", "VARCHAR(80)")
    if "verified_purchase" not in review_cols:
        _add_column(db, "reviews", "verified_purchase", "BOOLEAN NOT NULL DEFAULT TRUE")
    if "is_hidden" not in review_cols:
        _add_column(db, "reviews", "is_hidden", "BOOLEAN NOT NULL DEFAULT FALSE")
    if "hidden_reason" not in review_cols:
        _add_column(db, "reviews", "hidden_reason", "TEXT")
    # Rappel d'avis : le produit ciblé rend la notification actionnable.
    notification_cols = {c["name"] for c in inspect(db.get_bind()).get_columns("notifications")}
    if "product_id" not in notification_cols:
        _add_column(db, "notifications", "product_id", "INTEGER REFERENCES products(id)")
    try:
        from .models import Review, User
        for review in db.query(Review).filter(Review.public_name.is_(None)).all():
            author = db.get(User, review.user_id)
            if author is not None and author.full_name:
                review.public_name = author.full_name.strip().split()[0][:80]
        db.commit()
    except Exception:
        db.rollback()  # table reviews absente sur une installation très ancienne

    _migrate_stock(db, inspect(db.get_bind()))


def _normalize_stored_media_urls(db: Session) -> None:
    """Canonise les anciennes URLs d'images produits figées en base absolue
    (http://host/api/media/{id}) en chemins relatifs `/api/media/{id}`.
    Idempotent ; les URLs externes sont inchangées."""
    import re
    from .models import ProductImage
    pattern = re.compile(r"/api/media/(\d+)")
    for image in db.query(ProductImage).all():
        if not image.url:
            continue
        m = pattern.search(image.url)
        if m:
            canonical = f"/api/media/{m.group(1)}"
            if image.url != canonical:
                image.url = canonical
    db.flush()



def _add_column(db: Session, table: str, column: str, ddl: str) -> None:
    try:
        db.execute(text(f"ALTER TABLE {table} ADD COLUMN {column} {ddl}"))
        db.commit()
    except Exception:
        db.rollback()  # colonne déjà présente


def _migrate_stock(db: Session, inspector) -> None:
    """Migration additive du robot intelligent de stock (jamais destructive)."""
    product_cols = {c["name"] for c in inspector.get_columns("products")}
    order_cols = {c["name"] for c in inspector.get_columns("orders")}
    sm_cols = {c["name"] for c in inspector.get_columns("stock_movements")}

    if "stock_tracking" not in product_cols:
        _add_column(db, "products", "stock_tracking", "BOOLEAN NOT NULL DEFAULT 0")
    if "reorder_point" not in product_cols:
        _add_column(db, "products", "reorder_point", "INTEGER")
    if "safety_stock" not in product_cols:
        _add_column(db, "products", "safety_stock", "INTEGER")
    if "lead_time_days" not in product_cols:
        _add_column(db, "products", "lead_time_days", "INTEGER")
    if "purchase_price_xof" not in product_cols:
        _add_column(db, "products", "purchase_price_xof", "INTEGER")
    if "supplier_id" not in product_cols:
        _add_column(db, "products", "supplier_id", "INTEGER")
    if "supplier_id" not in sm_cols:
        _add_column(db, "stock_movements", "supplier_id", "INTEGER")
    if "supplier_name" not in sm_cols:
        _add_column(db, "stock_movements", "supplier_name", "VARCHAR(200)")
    # reorder_proposals fournisseur (robot analyse, ne commande pas)
    try:
        rp_cols = {c["name"] for c in inspector.get_columns("reorder_proposals")}
    except Exception:
        rp_cols = set()
    if "supplier_id" not in rp_cols:
        _add_column(db, "reorder_proposals", "supplier_id", "INTEGER")
    if "supplier_name" not in rp_cols:
        _add_column(db, "reorder_proposals", "supplier_name", "VARCHAR(200)")

    for col in ("stock_reserved", "stock_confirmed", "stock_released"):
        if col not in order_cols:
            _add_column(db, "orders", col, "BOOLEAN NOT NULL DEFAULT 0")

    _ensure_append_only(db)


def _ensure_append_only(db: Session) -> None:
    """Protège les journaux append-only contre UPDATE/DELETE au niveau base."""
    dialect = db.get_bind().dialect.name
    append_only_tables = ("stock_movements", "robot_audit_events", "supplier_receipts")
    for table in append_only_tables:
        try:
            if dialect == "sqlite":
                db.execute(text(
                    f"CREATE TRIGGER IF NOT EXISTS trg_{table}_no_update "
                    f"BEFORE UPDATE ON {table} BEGIN "
                    f"SELECT RAISE(ABORT, '{table} est append-only'); END"))
                db.execute(text(
                    f"CREATE TRIGGER IF NOT EXISTS trg_{table}_no_delete "
                    f"BEFORE DELETE ON {table} BEGIN "
                    f"SELECT RAISE(ABORT, '{table} est append-only'); END"))
            elif dialect == "postgresql":
                fn = f"trg_{table}_append_only"
                db.execute(text(
                    f"CREATE OR REPLACE FUNCTION {fn}() RETURNS trigger AS $$ "
                    f"BEGIN RAISE EXCEPTION '{table} est append-only'; END; $$ LANGUAGE plpgsql"))
                db.execute(text(f"DROP TRIGGER IF EXISTS trg_{table}_no_update ON {table}"))
                db.execute(text(f"DROP TRIGGER IF EXISTS trg_{table}_no_delete ON {table}"))
                db.execute(text(
                    f"CREATE TRIGGER trg_{table}_no_update BEFORE UPDATE ON {table} "
                    f"FOR EACH ROW EXECUTE FUNCTION {fn}()"))
                db.execute(text(
                    f"CREATE TRIGGER trg_{table}_no_delete BEFORE DELETE ON {table} "
                    f"FOR EACH ROW EXECUTE FUNCTION {fn}()"))
            db.commit()
        except Exception:
            db.rollback()  # déjà présent ou dialecte non supporté

def backfill_order_tracking(db: Session) -> None:
    """Initialise le suivi client des commandes existantes, sans progression
    inventée : reprise du statut logistique déjà enregistré."""
    from .models import Order, OrderTracking, OrderTrackingEvent
    from .tracking import LEGACY_TRACKING_MAP

    orders = (db.query(Order)
              .outerjoin(OrderTracking, OrderTracking.order_id == Order.id)
              .filter(OrderTracking.id.is_(None))
              .all())
    for order in orders:
        status = LEGACY_TRACKING_MAP.get(order.status, "confirmee")
        db.add(OrderTracking(order_id=order.id, status=status))
        db.add(OrderTrackingEvent(
            order_id=order.id,
            status=status,
            note="Suivi initialisé à partir du statut existant",
        ))
    if orders:
        db.commit()


def backfill_subcategories(db: Session) -> None:
    """Reclasse les produits créés avant l'ajout des sous-catégories
    (best-effort par mots-clés du nom). Les sans correspondance restent
    visibles sous leur catégorie et sont à étiqueter depuis l'admin."""
    from .models import Product
    from .subcategories import guess_subcategory
    unset = db.query(Product).filter(Product.subcategory.is_(None)).all()
    changed = False
    for p in unset:
        category_name = p.category.name if p.category else None
        guessed = guess_subcategory(category_name, p.name)
        if guessed:
            p.subcategory = guessed
            changed = True
    if changed:
        db.commit()


def seed_robot_state(db: Session) -> None:
    from .models import RobotState
    if db.get(RobotState, 1) is None:
        db.add(RobotState(id=1, status="active", config={}))


def seed_chat_robot_config(db: Session) -> None:
    from .models import ChatRobotConfig
    if db.get(ChatRobotConfig, 1) is None:
        db.add(ChatRobotConfig(id=1, enabled=True, default_mode="robot"))


def seed_payment_provider_configs(db: Session) -> None:
    """Prépare les 4 opérateurs Mobile Money (désactivés, non opérationnels).

    Aucune clé, aucun appel API, aucun paiement simulé. Activation possible
    uniquement plus tard depuis l'administration, quand la config serveur
    et les tests officiels seront validés.
    """
    defaults = [
        ("wave", "Wave Money"),
        ("orange_money", "Orange Money"),
        ("moov_money", "Moov Money"),
        ("mtn_mobile_money", "MTN Mobile Money"),
    ]
    for provider, display_name in defaults:
        row = db.query(PaymentProviderConfig).filter(PaymentProviderConfig.provider == provider).first()
        if row is None:
            db.add(PaymentProviderConfig(
                provider=provider,
                display_name=display_name,
                enabled=False,
                mode="disabled",
                is_configured=False,
                note="Non opérationnel : configuration serveur et tests officiels requis.",
            ))


def bootstrap() -> None:
    db = SessionLocal()
    try:
        _migrate(db)
        seed_transport(db)
        seed_categories(db)
        seed_users(db)
        seed_payment_config(db)
        seed_robot_state(db)
        seed_chat_robot_config(db)
        seed_payment_provider_configs(db)
        _normalize_stored_media_urls(db)
        backfill_order_tracking(db)
        backfill_subcategories(db)
        db.commit()
    finally:
        db.close()
