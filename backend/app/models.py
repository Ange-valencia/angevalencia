# AngeValencia — modèle de données.

# Rôles     : client, admin (accès totalement séparés)
# Statut    : validé par défaut pour les clients
# Commande  : commande_recue → payee → en_preparation →
#             remise_transporteur → disponible_agence → retiree
# Exceptions: retour_entrepot, annulee
#
# Paiement en 2 temps : payments.type = product (à la commande)
#                       payments.type = shipping (à l'arrivée).
from datetime import datetime

from sqlalchemy import (Boolean, DateTime, ForeignKey, Integer, JSON,
                        LargeBinary, String, Text, UniqueConstraint, func)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .database import Base


class TimestampMixin:
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now())


# ---------------------------------------------------------------- utilisateurs
class User(Base, TimestampMixin):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(primary_key=True)
    email: Mapped[str | None] = mapped_column(String(255), unique=True, nullable=True)
    phone: Mapped[str | None] = mapped_column(String(20), unique=True, nullable=True)
    whatsapp_number: Mapped[str | None] = mapped_column(String(20), unique=True, nullable=True)
    full_name: Mapped[str] = mapped_column(String(150))
    password_hash: Mapped[str] = mapped_column(String(255))

    role: Mapped[str] = mapped_column(String(20), default="client")  # client|admin
    status: Mapped[str] = mapped_column(String(20), default="validated")

    # Récupération du colis : ville + compagnie préférée (D1)
    city_id: Mapped[int | None] = mapped_column(ForeignKey("cities.id"), nullable=True)
    preferred_company_id: Mapped[int | None] = mapped_column(
        ForeignKey("transport_companies.id"), nullable=True)

    notifications: Mapped[list["Notification"]] = relationship(
        back_populates="user", order_by="Notification.id.desc()")
    conversations: Mapped[list["Conversation"]] = relationship(
        back_populates="client", foreign_keys="Conversation.client_id",
        order_by="Conversation.id.desc()")


# ---------------------------------------------------------------- transport
class TransportCompany(Base):
    """Compagnie de transport partenaire (UTB, CTE, SBTA)."""
    __tablename__ = "transport_companies"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(80), unique=True)
    priority: Mapped[int] = mapped_column(Integer, default=99)  # pré-sélection par défaut (D1)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)

    cities: Mapped[list["City"]] = relationship(secondary="company_serves_city")


class City(Base):
    __tablename__ = "cities"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(100), unique=True)


class CompanyServesCity(Base):
    """Une compagnie dessert une ville (priorité par ville si besoin)."""
    __tablename__ = "company_serves_city"
    __table_args__ = (UniqueConstraint("company_id", "city_id"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    company_id: Mapped[int] = mapped_column(ForeignKey("transport_companies.id"), index=True)
    city_id: Mapped[int] = mapped_column(ForeignKey("cities.id"), index=True)
    priority: Mapped[int | None] = mapped_column(Integer, nullable=True)


# ---------------------------------------------------------------- catalogue
class Category(Base):
    __tablename__ = "categories"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(80), unique=True)
    icon: Mapped[str | None] = mapped_column(String(50), nullable=True)
    is_clothing: Mapped[bool] = mapped_column(Boolean, default=False)  # True = tailles
    sort_order: Mapped[int] = mapped_column(Integer, default=0)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)

    products: Mapped[list["Product"]] = relationship(back_populates="category")


class Product(Base, TimestampMixin):
    __tablename__ = "products"

    id: Mapped[int] = mapped_column(primary_key=True)
    category_id: Mapped[int | None] = mapped_column(ForeignKey("categories.id"), index=True)
    subcategory: Mapped[str | None] = mapped_column(String(80), nullable=True, index=True)
    name: Mapped[str] = mapped_column(String(200))
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    price_xof: Mapped[int] = mapped_column(Integer)  # prix en FCFA
    delivery_delay_text: Mapped[str] = mapped_column(String(50), default="À confirmer")

    # Offre flash / mise en avant
    is_flash_offer: Mapped[bool] = mapped_column(Boolean, default=False)
    flash_discount_pct: Mapped[int | None] = mapped_column(Integer, nullable=True)
    flash_ends_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    promo_price_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)  # prix réduit permanent (promo)
    is_popular: Mapped[bool] = mapped_column(Boolean, default=False)

    is_active: Mapped[bool] = mapped_column(Boolean, default=True)

    # ------------------------------ gestion de stock (robot intelligent) ----
    # `stock_tracking` = False -> produit non suivi (comportement historique,
    # aucun blocage). = True -> stock par variante appliqué & robot surveillé.
    stock_tracking: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    reorder_point: Mapped[int | None] = mapped_column(Integer, nullable=True)   # seuil de réappro (override)
    safety_stock: Mapped[int | None] = mapped_column(Integer, nullable=True)    # stock de sécurité (override)
    lead_time_days: Mapped[int | None] = mapped_column(Integer, nullable=True)  # délai d'approvisionnement (jours)
    # prix d'achat (coût fournisseur) — distinct du prix de vente price_xof
    purchase_price_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # fournisseur principal (module fournisseurs ; robot analyse, ne commande jamais)
    supplier_id: Mapped[int | None] = mapped_column(ForeignKey("suppliers.id"), nullable=True, index=True)
    supplier: Mapped["Supplier | None"] = relationship(foreign_keys=[supplier_id])

    @property
    def stock_on_hand(self) -> int:
        return sum(v.on_hand for v in self.variants)

    @property
    def stock_reserved(self) -> int:
        return sum(v.reserved for v in self.variants)

    @property
    def stock_available(self) -> int:
        return self.stock_on_hand - self.stock_reserved

    @property
    def in_stock(self) -> bool:
        if not self.stock_tracking:
            return True
        return self.stock_available > 0

    category: Mapped["Category | None"] = relationship(back_populates="products")
    variants: Mapped[list["ProductVariant"]] = relationship(
        back_populates="product", cascade="all, delete-orphan")
    images: Mapped[list["ProductImage"]] = relationship(
        back_populates="product", order_by="ProductImage.position",
        cascade="all, delete-orphan")
    sizes: Mapped[list["ProductSize"]] = relationship(
        back_populates="product", order_by="ProductSize.position",
        cascade="all, delete-orphan")
    colors: Mapped[list["ProductColor"]] = relationship(
        back_populates="product", order_by="ProductColor.position",
        cascade="all, delete-orphan")


class ProductImage(Base):
    __tablename__ = "product_images"

    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    url: Mapped[str] = mapped_column(Text)
    position: Mapped[int] = mapped_column(Integer, default=0)

    product: Mapped[Product] = relationship(back_populates="images")


class ProductSize(Base):
    """Tailles disponibles (vêtements & chaussures) — pas de stock par taille."""
    __tablename__ = "product_sizes"
    __table_args__ = (UniqueConstraint("product_id", "size_label"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    size_label: Mapped[str] = mapped_column(String(20))  # S, M, L, 40, 41, 42...
    position: Mapped[int] = mapped_column(Integer, default=0)

    product: Mapped[Product] = relationship(back_populates="sizes")


class ProductColor(Base):
    """Couleurs disponibles — pas de stock par couleur."""
    __tablename__ = "product_colors"
    __table_args__ = (UniqueConstraint("product_id", "color_label"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    color_label: Mapped[str] = mapped_column(String(20))  # Noir, Rouge, Bleu, Vert...
    position: Mapped[int] = mapped_column(Integer, default=0)

    product: Mapped[Product] = relationship(back_populates="colors")


class Review(Base, TimestampMixin):
    """Avis client (1 à 5 étoiles + commentaire) — réservé aux acheteurs réels."""
    __tablename__ = "reviews"
    __table_args__ = (UniqueConstraint("product_id", "user_id"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    rating: Mapped[int] = mapped_column(Integer)  # 1..5
    comment: Mapped[str | None] = mapped_column(Text, nullable=True)
    # Snapshot public choisi par le client (ne jamais exposer les coordonnées).
    public_name: Mapped[str | None] = mapped_column(String(80), nullable=True)
    verified_purchase: Mapped[bool] = mapped_column(Boolean, default=True, server_default="1")
    is_hidden: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    hidden_reason: Mapped[str | None] = mapped_column(Text, nullable=True)

    product: Mapped[Product] = relationship()
    user: Mapped[User] = relationship()


# ---------------------------------------------------------------- commandes
class Order(Base, TimestampMixin):
    __tablename__ = "orders"

    id: Mapped[int] = mapped_column(primary_key=True)
    code: Mapped[str] = mapped_column(String(30), unique=True, index=True)  # AV-2026-0001
    # Code unique de commande, auto-généré, JAMAIS réutilisé : CMD-XXXX (ex : CMD-8421)
    unique_code: Mapped[str | None] = mapped_column(String(20), unique=True, index=True, nullable=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)

    status: Mapped[str] = mapped_column(String(30), default="commande_recue", index=True)
    # commande_recue|achat_chine|expedition|en_transit|arrivee_ci|
    # disponible_compagnie|recuperee|retour_entrepot|annulee

    # Montants (FCFA)
    total_product_xof: Mapped[int] = mapped_column(Integer)   # paiement 1
    shipping_fee_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)
    shipping_fee_status: Mapped[str] = mapped_column(String(20), default="pending")  # pending|paid

    # Récupération en compagnie de transport
    city_id: Mapped[int | None] = mapped_column(ForeignKey("cities.id"), nullable=True)
    company_id: Mapped[int | None] = mapped_column(ForeignKey("transport_companies.id"), nullable=True)

    # Code de récupération généré par la compagnie et saisi par l'administrateur.
    # AngeValencia ne le génère jamais et ne doit pas le modifier.
    pickup_code: Mapped[str | None] = mapped_column(String(50), nullable=True)

    paid_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    user: Mapped[User] = relationship()
    city: Mapped["City | None"] = relationship(foreign_keys=[city_id])
    company: Mapped["TransportCompany | None"] = relationship(foreign_keys=[company_id])
    items: Mapped[list["OrderItem"]] = relationship(
        back_populates="order", cascade="all, delete-orphan")
    status_history: Mapped[list["OrderStatusHistory"]] = relationship(
        back_populates="order", order_by="OrderStatusHistory.changed_at",
        cascade="all, delete-orphan")
    payments: Mapped[list["Payment"]] = relationship(
        back_populates="order", cascade="all, delete-orphan")
    notifications: Mapped[list["Notification"]] = relationship(back_populates="order")
    tracking: Mapped["OrderTracking | None"] = relationship(
        back_populates="order", uselist=False, cascade="all, delete-orphan")

    # ------------------------------ robot intelligent de stock --------------
    stock_reserved: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    stock_confirmed: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    stock_released: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")

    @property
    def tracking_status(self) -> str:
        """Statut client normalisé sans réécrire les anciens historiques."""
        if self.tracking is not None:
            old = self.tracking.status
            if old == "confirmee":
                return "payee" if self.paid_at is not None else "attente_paiement"
            return {
                "remise_livreur": "remise_transporteur",
                "en_livraison": "remise_transporteur",
                "arrivee_destination": "disponible_agence",
            }.get(old, old)
        # Repli pour les bases pas encore migrées / objets non rechargés.
        return {
            "commande_recue": "attente_paiement",
            "achat_chine": "preparee",
            "expedition": "remise_transporteur",
            "en_transit": "remise_transporteur",
            "arrivee_ci": "remise_transporteur",
            "disponible_compagnie": "disponible_agence",
            "recuperee": "retiree",
            "payee": "payee",
            "en_preparation": "preparee",
            "remise_transporteur": "remise_transporteur",
            "disponible_agence": "disponible_agence",
            "retiree": "retiree",
            "retour_entrepot": "retour_entrepot",
            "annulee": "annulee",
        }.get(self.status, "attente_paiement")

    @property
    def tracking_history(self) -> list["OrderTrackingEvent"]:
        return self.tracking.events if self.tracking is not None else []


class OrderItem(Base):
    __tablename__ = "order_items"

    id: Mapped[int] = mapped_column(primary_key=True)
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id"), index=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"))
    product_name: Mapped[str] = mapped_column(String(200))      # copie (prix figé)
    size_label: Mapped[str | None] = mapped_column(String(20), nullable=True)
    color_label: Mapped[str | None] = mapped_column(String(20), nullable=True)
    unit_price_xof: Mapped[int] = mapped_column(Integer)
    quantity: Mapped[int] = mapped_column(Integer)
    line_total_xof: Mapped[int] = mapped_column(Integer)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), nullable=True)

    order: Mapped[Order] = relationship(back_populates="items")


class OrderStatusHistory(Base):
    __tablename__ = "order_status_history"

    id: Mapped[int] = mapped_column(primary_key=True)
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id"), index=True)
    status: Mapped[str] = mapped_column(String(30))
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    changed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())

    order: Mapped[Order] = relationship(back_populates="status_history")


class OrderTracking(Base, TimestampMixin):
    """Suivi client en 5 étapes, séparé du statut logistique historique."""
    __tablename__ = "order_tracking"

    id: Mapped[int] = mapped_column(primary_key=True)
    order_id: Mapped[int] = mapped_column(
        ForeignKey("orders.id"), unique=True, index=True)
    status: Mapped[str] = mapped_column(String(30), default="confirmee")
    updated_by_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id"), nullable=True)

    order: Mapped[Order] = relationship(back_populates="tracking")
    updated_by: Mapped[User | None] = relationship()
    events: Mapped[list["OrderTrackingEvent"]] = relationship(
        back_populates="tracking",
        primaryjoin="OrderTracking.order_id == OrderTrackingEvent.order_id",
        foreign_keys="OrderTrackingEvent.order_id",
        order_by="OrderTrackingEvent.id",
        cascade="all, delete-orphan")


class OrderTrackingEvent(Base):
    """Historique interne du suivi (dates visibles uniquement côté Admin)."""
    __tablename__ = "order_tracking_events"

    id: Mapped[int] = mapped_column(primary_key=True)
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id"), index=True)
    status: Mapped[str] = mapped_column(String(30))
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    changed_by_id: Mapped[int | None] = mapped_column(
        ForeignKey("users.id"), nullable=True)
    changed_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now())

    tracking: Mapped[OrderTracking] = relationship(
        back_populates="events",
        primaryjoin="OrderTrackingEvent.order_id == OrderTracking.order_id",
        foreign_keys="OrderTrackingEvent.order_id")
    changed_by: Mapped[User | None] = relationship()

    @property
    def changed_by_name(self) -> str | None:
        return self.changed_by.full_name if self.changed_by is not None else None


# ---------------------------------------------------------------- paiements
class Payment(Base, TimestampMixin):
    __tablename__ = "payments"

    id: Mapped[int] = mapped_column(primary_key=True)
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id"), index=True)
    type: Mapped[str] = mapped_column(String(20), default="product")  # product|shipping
    method: Mapped[str] = mapped_column(String(30))  # orange_money|wave
    amount_xof: Mapped[int] = mapped_column(Integer)
    status: Mapped[str] = mapped_column(String(20), default="pending")
    # pending|success|failed|refunded
    operator_transaction_id: Mapped[str | None] = mapped_column(String(100), nullable=True)
    # Numéro qui a payé (payeur) — affiché à l'admin.
    payer_number: Mapped[str | None] = mapped_column(String(50), nullable=True)
    # Montant réellement reçu (FCFA) — si différent du total, alerte rouge.
    amount_received_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)
    confirmed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    order: Mapped[Order] = relationship(back_populates="payments")


class Notification(Base, TimestampMixin):
    __tablename__ = "notifications"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    order_id: Mapped[int | None] = mapped_column(ForeignKey("orders.id"), nullable=True)
    # Produit concerné pour les rappels d'avis (nullable : notifications générales).
    product_id: Mapped[int | None] = mapped_column(ForeignKey("products.id"), nullable=True)
    type: Mapped[str] = mapped_column(String(40))  # order_status|payment|review_reminder|...
    title: Mapped[str] = mapped_column(String(200))
    body: Mapped[str | None] = mapped_column(Text, nullable=True)
    is_read: Mapped[bool] = mapped_column(Boolean, default=False)

    user: Mapped[User] = relationship(back_populates="notifications")
    order: Mapped[Order | None] = relationship(back_populates="notifications")


# ---------------------------------------------------------------- médias
class Media(Base, TimestampMixin):
    """Image uploadée (produit ou chat).

    Stockage principal : fichier persistant sous `media_storage_dir`
    (`storage_path` relatif, ex. « 42/original.jpg ») — les octets ne sont
    PAS gardés en base pour les nouveaux médias (`data = b""`).
    Anciennes lignes héritées : `storage_path` NULL et octets encore en
    base (`data`) — elles restent servies telles quelles (compatibilité).
    """
    __tablename__ = "media"

    id: Mapped[int] = mapped_column(primary_key=True)
    mimetype: Mapped[str] = mapped_column(String(60), default="image/jpeg")
    data: Mapped[bytes] = mapped_column(LargeBinary, default=b"")
    storage_path: Mapped[str | None] = mapped_column(String(255), nullable=True)
    # Source image retained unchanged for reprocessing/download. The optimized
    # JPEG above remains the default URL used by product cards and clients.
    original_mimetype: Mapped[str | None] = mapped_column(String(100), nullable=True)
    original_storage_path: Mapped[str | None] = mapped_column(String(255), nullable=True)
    original_data: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)


# ---------------------------------------------------------------- chat / assistance
CONVERSATION_MODES = ("human", "robot", "assistance")
CONVERSATION_STATUSES = ("open", "closed")
MESSAGE_SENDER_TYPES = ("client", "admin", "robot", "system")
MESSAGE_STATUSES = ("sent", "draft", "discarded")


class Conversation(Base, TimestampMixin):
    """Conversation écrite entre un client et AngeValencia (application).

    Une conversation = un sujet (question produit, commande, problème...).
    Le client peut en créer plusieurs et reprendre chacune où il l'a laissée.

    `mode` (par conversation) :
    - human      : seul l'administrateur répond (robot muet) ;
    - robot      : le robot répond seul, dans les limites de ses données réelles ;
    - assistance : le robot prépare des réponses (brouillons), l'admin valide l'envoi.
    `needs_human` : transfert demandé/détecté (client, problème, photo...) —
    tant qu'il est vrai, le robot ne répond plus automatiquement.
    """
    __tablename__ = "conversations"

    id: Mapped[int] = mapped_column(primary_key=True)
    client_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    subject: Mapped[str | None] = mapped_column(String(200), nullable=True)
    status: Mapped[str] = mapped_column(String(20), default="open", server_default="open", index=True)
    # open|closed
    mode: Mapped[str] = mapped_column(String(20), default="robot", server_default="robot", index=True)
    # human|robot|assistance (voir CONVERSATION_MODES)
    needs_human: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0", index=True)
    handoff_requested_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    # Contexte du robot : dernier produit / commande explicitement évoqués.
    context_product_id: Mapped[int | None] = mapped_column(
        ForeignKey("products.id"), nullable=True)
    context_order_id: Mapped[int | None] = mapped_column(
        ForeignKey("orders.id"), nullable=True)
    robot_context: Mapped[dict | None] = mapped_column(JSON, nullable=True)

    last_message_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True, index=True)
    closed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    client: Mapped["User"] = relationship(
        back_populates="conversations", foreign_keys=[client_id])
    messages: Mapped[list["ChatMessage"]] = relationship(
        back_populates="conversation", order_by="ChatMessage.id",
        cascade="all, delete-orphan")
    context_product: Mapped["Product | None"] = relationship(foreign_keys=[context_product_id])
    context_order: Mapped["Order | None"] = relationship(foreign_keys=[context_order_id])


class ChatMessage(Base, TimestampMixin):
    """Message écrit d'une conversation. Aucun appel vocal/vidéo : que de l'écrit.

    Réception client (« envoyé / reçu / lu ») :
    - envoyé  : la ligne existe (accusé du serveur) ;
    - reçu    : `delivered_at` renseigné quand l'application du destinataire
                récupère le message (GET messages) ;
    - lu      : `read_at` renseigné via l'action explicite « lu ».

    En mode assistance, le brouillon du robot a `status="draft"` : il n'est
    jamais visible du client tant que l'admin ne l'a pas validé (`sent`).
    """
    __tablename__ = "chat_messages"

    id: Mapped[int] = mapped_column(primary_key=True)
    conversation_id: Mapped[int] = mapped_column(
        ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    sender_type: Mapped[str] = mapped_column(String(20), index=True)
    # client|admin|robot|system
    sender_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    body: Mapped[str] = mapped_column(Text, default="")
    media_id: Mapped[int | None] = mapped_column(ForeignKey("media.id"), nullable=True)
    kind: Mapped[str] = mapped_column(String(30), default="chat", server_default="chat")
    # chat|photo|system|handoff|mode
    intent: Mapped[str | None] = mapped_column(String(40), nullable=True)
    status: Mapped[str] = mapped_column(String(20), default="sent", server_default="sent", index=True)
    # sent|draft|discarded
    delivered_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    read_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    conversation: Mapped["Conversation"] = relationship(back_populates="messages")
    sender: Mapped["User | None"] = relationship(foreign_keys=[sender_id])
    media: Mapped["Media | None"] = relationship(foreign_keys=[media_id])


class ChatRobotConfig(Base, TimestampMixin):
    """Réglages globaux du robot de communication (ligne unique id=1).

    L'administrateur active/désactive le robot pour toute la boutique ici ;
    le mode par conversation (Conversation.mode) affine ensuite au cas par cas.
    """
    __tablename__ = "chat_robot_config"

    id: Mapped[int] = mapped_column(primary_key=True)  # toujours 1
    enabled: Mapped[bool] = mapped_column(Boolean, default=True, server_default="1")
    default_mode: Mapped[str] = mapped_column(String(20), default="robot", server_default="robot")
    # human|robot|assistance — appliqué aux NOUVELLES conversations
    greeting: Mapped[str | None] = mapped_column(Text, nullable=True)
    updated_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)


# ---------------------------------------------------------------- code oublié
class PinResetRequest(Base, TimestampMixin):
    """Demande « code oublié » (mot de passe PIN à 4 chiffres).

    Le code de réinitialisation (6 chiffres) est généré côté serveur puis
    transmis manuellement au client via WhatsApp par l'équipe AngeValencia.
    L'envoi se fait hors de l'app ; l'admin le voit dans l'espace admin.
    """
    __tablename__ = "pin_reset_requests"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"),
                                                index=True, nullable=True)
    full_name: Mapped[str] = mapped_column(String(150))  # nom du client (copie)
    whatsapp: Mapped[str] = mapped_column(String(20), index=True)
    code: Mapped[str] = mapped_column(String(10))  # code temporaire à envoyer
    status: Mapped[str] = mapped_column(String(20), default="pending")
    # pending|resolved|cancelled
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))

    user: Mapped[User | None] = relationship()


class OtpCode(Base, TimestampMixin):
    """Code OTP à 4 chiffres pour l'inscription ou la connexion client.

    Le code n'est jamais stocké en clair : on conserve un HMAC-SHA256 lié à
    l'adresse e-mail et à l'usage, avec expiration et essais limités.
    """
    __tablename__ = "otp_codes"

    id: Mapped[int] = mapped_column(primary_key=True)
    purpose: Mapped[str] = mapped_column(String(20), default="register")
    email: Mapped[str] = mapped_column(String(255), index=True)
    phone: Mapped[str] = mapped_column(String(20))
    full_name: Mapped[str] = mapped_column(String(150))
    code_hash: Mapped[str] = mapped_column(String(64))
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    used: Mapped[bool] = mapped_column(Boolean, default=False)


class HandoffCode(Base, TimestampMixin):
    """Code éphémère pour transférer une session native vers l'UI web.

    Le shell Android échange son JWT contre un code à usage unique, transmis
    dans le fragment d'URL (jamais journalisé par le proxy). L'UI web échange
    ensuite ce code contre un JWT. Le code n'est stocké que haché.
    """
    __tablename__ = "handoff_codes"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    code_hash: Mapped[str] = mapped_column(String(64), index=True)
    role: Mapped[str] = mapped_column(String(20), default="client")
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    used: Mapped[bool] = mapped_column(Boolean, default=False)


# ---------------------------------------------------------------- configuration
class PaymentConfig(Base):
    """Comptes de réception du mobile money (paiement manuel) — ligne unique id=1."""
    __tablename__ = "payment_config"

    id: Mapped[int] = mapped_column(primary_key=True)  # toujours 1
    orange_money_number: Mapped[str | None] = mapped_column(String(20), nullable=True)
    wave_number: Mapped[str | None] = mapped_column(String(20), nullable=True)
    instructions: Mapped[str | None] = mapped_column(Text, nullable=True)

# ====================================================================
#  ROBOT INTELLIGENT DE STOCK — modèle de données
# ====================================================================
# Gestion de stock automatisée, traçable, transactionnelle.
#
# - `ProductVariant`   : unité de stock individuelle (produit + taille + couleur).
# - `StockMovement`    : journal APPEND-ONLY de tous les mouvements (entrées,
#                        sorties, réservations, libérations, ventes, retours,
#                        ajustements, inventaires, corrections). Une correction
#                        = un nouveau contre-mouvement, jamais une édition.
# - `StockReservation` : réservation transactionnelle liée à une ligne de commande.
# - `StockReturn`      : produit retourné, réintégré seulement après validation d'état.
# - `ReorderProposal`  : proposition de réapprovisionnement -> validation admin obligatoire.
# - `StockAlert`       : alertes & anomalies du robot.
# - `StockMetric`      : snapshots d'analyse (vitesse de vente, prévision rupture…).
# - `InventorySession`/`InventoryCount` : inventaire physique & détection d'écarts.
# - `RobotState`       : état persistant du robot (reprise après redémarrage).
# - `RobotAuditEvent`  : journal append-only des actions du robot & de l'admin.
# ---------------------------------------------------------------------------

# Vocabulaire des mouvements de stock (append-only).
MOVEMENT_TYPES = (
    "stock_in",             # entrée de marchandises
    "stock_out",            # sortie manuelle
    "reservation",          # réservation (commande non confirmée)
    "reservation_release",  # libération de réservation (annulation/expiration)
    "sale",                 # vente / commande confirmée (déduction définitive)
    "order_cancel",         # annulation d'une commande confirmée -> réintégration
    "return_in",            # retour produit réintégré après validation d'état
    "return_reject",        # retour produit refusé (non réintégrable)
    "adjustment",           # ajustement manuel (justification requise)
    "inventory_adjust",     # ajustement d'inventaire physique (écart)
    "damage",               # produit endommagé / perte
    "loss",                 # perte
    "correction",           # contre-mouvement de correction
    "transfer_in",          # transfert entrant (futur multi-emplacement)
    "transfer_out",         # transfert sortant
)

ORIGINS = (
    "order", "admin", "robot", "inventory", "return",
    "system", "api", "import", "manual", "correction",
)


class ProductVariant(Base, TimestampMixin):
    """Unité de stock individuelle : produit + taille + couleur (+ autres variantes).

    Stock physique `on_hand`, stock `reserved`, disponible = on_hand - reserved.
    Pour un produit sans taille/couleur, une variante « produit seul » existe
    (`size_label=''`, `color_label=''`).
    """
    __tablename__ = "product_variants"
    __table_args__ = (UniqueConstraint("product_id", "size_label", "color_label",
                                       name="uq_variant_product_size_color"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    size_label: Mapped[str] = mapped_column(String(40), default="", server_default="")
    color_label: Mapped[str] = mapped_column(String(40), default="", server_default="")
    variant_label: Mapped[str] = mapped_column(String(120), default="", server_default="")  # libellé dérivé
    sku: Mapped[str | None] = mapped_column(String(80), nullable=True, index=True)
    name: Mapped[str | None] = mapped_column(String(200), nullable=True)                    # libellé variante libre
    position: Mapped[int] = mapped_column(Integer, default=0)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, server_default="1")

    on_hand: Mapped[int] = mapped_column(Integer, default=0, server_default="0")   # stock physique
    reserved: Mapped[int] = mapped_column(Integer, default=0, server_default="0")  # réservé
    damaged: Mapped[int] = mapped_column(Integer, default=0, server_default="0")   # endommagé (non vendable)

    reorder_point: Mapped[int | None] = mapped_column(Integer, nullable=True)
    safety_stock: Mapped[int | None] = mapped_column(Integer, nullable=True)

    product: Mapped[Product] = relationship(back_populates="variants")

    @property
    def available(self) -> int:
        return self.on_hand - self.reserved

    @property
    def variant_key(self) -> str:
        parts = [p for p in (self.size_label, self.color_label) if p]
        return " / ".join(parts)


class StockMovement(Base):
    """Journal append-only des mouvements de stock (aucune édition/suppression)."""
    __tablename__ = "stock_movements"

    id: Mapped[int] = mapped_column(primary_key=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), index=True)

    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), index=True, nullable=True)

    # snapshots (immuables au moment du mouvement)
    product_name: Mapped[str] = mapped_column(String(200), default="")
    size_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    color_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    variant_label: Mapped[str | None] = mapped_column(String(120), nullable=True)

    movement_type: Mapped[str] = mapped_column(String(30), index=True)
    quantity: Mapped[int] = mapped_column(Integer, default=0)          # quantité concernée (positive)
    on_hand_delta: Mapped[int] = mapped_column(Integer, default=0)     # variation de stock physique
    reserved_delta: Mapped[int] = mapped_column(Integer, default=0)    # variation de stock réservé

    on_hand_before: Mapped[int] = mapped_column(Integer, default=0)
    on_hand_after: Mapped[int] = mapped_column(Integer, default=0)
    reserved_before: Mapped[int] = mapped_column(Integer, default=0)
    reserved_after: Mapped[int] = mapped_column(Integer, default=0)

    origin: Mapped[str] = mapped_column(String(30), default="system", index=True)  # order|admin|robot|inventory|return|...
    reference_type: Mapped[str | None] = mapped_column(String(40), nullable=True)
    reference_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    reference: Mapped[str | None] = mapped_column(String(120), nullable=True)      # ex. code commande
    justification: Mapped[str | None] = mapped_column(Text, nullable=True)

    actor_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    actor_name: Mapped[str | None] = mapped_column(String(150), nullable=True)

    idempotency_key: Mapped[str | None] = mapped_column(String(200), unique=True, nullable=True, index=True)
    batch_id: Mapped[str | None] = mapped_column(String(80), nullable=True, index=True)
    reversal_of_id: Mapped[int | None] = mapped_column(ForeignKey("stock_movements.id"), nullable=True)
    # fournisseur (approvisionnement) — informatif, robot ne commande jamais
    supplier_id: Mapped[int | None] = mapped_column(ForeignKey("suppliers.id"), nullable=True, index=True)
    supplier_name: Mapped[str | None] = mapped_column(String(200), nullable=True)


class StockReservation(Base, TimestampMixin):
    """Réservation transactionnelle liée à une ligne de commande."""
    __tablename__ = "stock_reservations"

    id: Mapped[int] = mapped_column(primary_key=True)
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id"), index=True)
    order_item_id: Mapped[int] = mapped_column(ForeignKey("order_items.id"), index=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    variant_id: Mapped[int] = mapped_column(ForeignKey("product_variants.id"), index=True)
    quantity: Mapped[int] = mapped_column(Integer)
    status: Mapped[str] = mapped_column(String(20), default="active", index=True)  # active|converted|released|expired
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True, index=True)
    released_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    idempotency_key: Mapped[str | None] = mapped_column(String(200), unique=True, nullable=True)


class StockReturn(Base, TimestampMixin):
    """Produit retourné — réintégration seulement après validation de l'état."""
    __tablename__ = "stock_returns"

    id: Mapped[int] = mapped_column(primary_key=True)
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id"), index=True)
    order_item_id: Mapped[int | None] = mapped_column(ForeignKey("order_items.id"), nullable=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), nullable=True)
    product_name: Mapped[str] = mapped_column(String(200), default="")
    size_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    color_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    quantity: Mapped[int] = mapped_column(Integer, default=1)          # quantité retournée
    reintegrated_quantity: Mapped[int] = mapped_column(Integer, default=0)
    condition: Mapped[str] = mapped_column(String(30), default="pending")  # pending|good|damaged|defective|missing
    status: Mapped[str] = mapped_column(String(30), default="pending_validation", index=True)
    # pending_validation|validated_good|validated_damaged|rejected
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    validated_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    validated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class ReorderProposal(Base, TimestampMixin):
    """Proposition de réapprovisionnement — validation explicite de l'admin requise.

    Le robot ne passe JAMAIS commande fournisseur, ne paie rien, n'engage aucune
    dépense. L'approbation ne déclenche aucun achat automatique.
    """
    __tablename__ = "reorder_proposals"

    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), nullable=True, index=True)
    product_name: Mapped[str] = mapped_column(String(200), default="")
    variant_label: Mapped[str | None] = mapped_column(String(120), nullable=True)

    current_available: Mapped[int] = mapped_column(Integer, default=0)
    reserved: Mapped[int] = mapped_column(Integer, default=0)
    velocity_per_day: Mapped[float] = mapped_column(default=0.0)       # vitesse de vente réelle
    days_of_stock: Mapped[float | None] = mapped_column(nullable=True) # couverture restante
    predicted_stockout_date: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    lead_time_days: Mapped[int] = mapped_column(Integer, default=3)
    safety_stock: Mapped[int] = mapped_column(Integer, default=0)
    reorder_point: Mapped[int] = mapped_column(Integer, default=0)
    recommended_quantity: Mapped[int] = mapped_column(Integer, default=0)
    reorder_unit_cost_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)  # prix d'achat indicatif
    supplier_id: Mapped[int | None] = mapped_column(ForeignKey("suppliers.id"), nullable=True)
    supplier_name: Mapped[str | None] = mapped_column(String(200), nullable=True)  # robot analyse, ne commande pas
    reason: Mapped[str | None] = mapped_column(Text, nullable=True)
    data_sufficient: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")

    status: Mapped[str] = mapped_column(String(30), default="pending_approval", index=True)
    # pending_approval|approved|rejected|fulfilled|cancelled
    decided_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    decision_note: Mapped[str | None] = mapped_column(Text, nullable=True)


class StockAlert(Base, TimestampMixin):
    """Alerte / anomalie détectée par le robot."""
    __tablename__ = "stock_alerts"

    id: Mapped[int] = mapped_column(primary_key=True)
    product_id: Mapped[int | None] = mapped_column(ForeignKey("products.id"), nullable=True, index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), nullable=True, index=True)
    product_name: Mapped[str | None] = mapped_column(String(200), nullable=True)
    variant_label: Mapped[str | None] = mapped_column(String(120), nullable=True)

    type: Mapped[str] = mapped_column(String(40), index=True)   # low_stock|stockout|stagnant|dormant|anomaly|discrepancy|...
    severity: Mapped[str] = mapped_column(String(20), default="warning", index=True)  # info|warning|critical
    title: Mapped[str] = mapped_column(String(200))
    message: Mapped[str | None] = mapped_column(Text, nullable=True)
    data: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    status: Mapped[str] = mapped_column(String(20), default="open", index=True)  # open|acknowledged|resolved
    acknowledged_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    acknowledged_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    resolved_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    dedup_key: Mapped[str | None] = mapped_column(String(200), index=True)


class StockMetric(Base):
    """Snapshot d'analyse produit/variante (recalculé à chaque tick, append-only)."""
    __tablename__ = "stock_metrics"

    id: Mapped[int] = mapped_column(primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), index=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), nullable=True, index=True)
    product_name: Mapped[str] = mapped_column(String(200), default="")
    variant_label: Mapped[str | None] = mapped_column(String(120), nullable=True)

    on_hand: Mapped[int] = mapped_column(Integer, default=0)
    reserved: Mapped[int] = mapped_column(Integer, default=0)
    available: Mapped[int] = mapped_column(Integer, default=0)

    units_sold_7d: Mapped[int] = mapped_column(Integer, default=0)
    units_sold_30d: Mapped[int] = mapped_column(Integer, default=0)
    units_sold_90d: Mapped[int] = mapped_column(Integer, default=0)
    velocity_per_day: Mapped[float] = mapped_column(default=0.0)        # vitesse de vente (fenêtre principale)
    velocity_window_days: Mapped[int] = mapped_column(Integer, default=30)
    days_of_stock: Mapped[float | None] = mapped_column(nullable=True)
    predicted_stockout_date: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    reorder_point: Mapped[int] = mapped_column(Integer, default=0)
    safety_stock: Mapped[int] = mapped_column(Integer, default=0)
    recommended_reorder_qty: Mapped[int] = mapped_column(Integer, default=0)
    dormant: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")     # stock dormant
    stagnant: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")    # ventes qui stagnent
    fast_moving: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0") # produit qui se vend vite
    critical: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")    # stock critique
    data_sufficient: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    first_sale_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    last_sale_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    sales_count_total: Mapped[int] = mapped_column(Integer, default=0)


class InventorySession(Base, TimestampMixin):
    """Inventaire physique."""
    __tablename__ = "inventory_sessions"

    id: Mapped[int] = mapped_column(primary_key=True)
    status: Mapped[str] = mapped_column(String(20), default="open", index=True)  # open|applied|cancelled
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    scope_product_id: Mapped[int | None] = mapped_column(ForeignKey("products.id"), nullable=True)
    created_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    applied_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    applied_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    total_discrepancies: Mapped[int] = mapped_column(Integer, default=0)
    total_adjustment_units: Mapped[int] = mapped_column(Integer, default=0)


class InventoryCount(Base, TimestampMixin):
    """Comptage d'une variante lors d'un inventaire physique."""
    __tablename__ = "inventory_counts"

    id: Mapped[int] = mapped_column(primary_key=True)
    session_id: Mapped[int] = mapped_column(ForeignKey("inventory_sessions.id"), index=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), nullable=True)
    product_name: Mapped[str] = mapped_column(String(200), default="")
    size_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    color_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    variant_label: Mapped[str | None] = mapped_column(String(120), nullable=True)
    system_quantity: Mapped[int] = mapped_column(Integer, default=0)    # stock théorique au moment du comptage
    counted_quantity: Mapped[int] = mapped_column(Integer, default=0)   # stock réel compté
    discrepancy: Mapped[int] = mapped_column(Integer, default=0)        # counted - system
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    counted_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)


class RobotState(Base, TimestampMixin):
    """État persistant du robot (ligne unique id=1) — reprise après redémarrage."""
    __tablename__ = "robot_state"

    id: Mapped[int] = mapped_column(primary_key=True)  # toujours 1
    status: Mapped[str] = mapped_column(String(20), default="active", server_default="active")  # active|stopped|error
    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    stopped_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    last_tick_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    last_tick_duration_ms: Mapped[int] = mapped_column(Integer, default=0)
    last_error: Mapped[str | None] = mapped_column(Text, nullable=True)
    last_error_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    ticks_count: Mapped[int] = mapped_column(Integer, default=0)
    restarts_count: Mapped[int] = mapped_column(Integer, default=0)
    config: Mapped[dict | None] = mapped_column(JSON, nullable=True)   # réglages du robot


class RobotAuditEvent(Base):
    """Journal append-only des actions du robot & des décisions admin."""
    __tablename__ = "robot_audit_events"

    id: Mapped[int] = mapped_column(primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), index=True)
    event_type: Mapped[str] = mapped_column(String(60), index=True)
    actor_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    actor_name: Mapped[str | None] = mapped_column(String(150), nullable=True)
    message: Mapped[str | None] = mapped_column(Text, nullable=True)
    data: Mapped[dict | None] = mapped_column(JSON, nullable=True)


# ---------------------------------------------------------------- fournisseurs
# Module fournisseurs : conserver les informations utiles. Le robot analyse ces
# informations mais NE passe JAMAIS de commande fournisseur, ne paie rien.
class Supplier(Base, TimestampMixin):
    __tablename__ = "suppliers"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(200), index=True)
    contact_name: Mapped[str | None] = mapped_column(String(150), nullable=True)
    email: Mapped[str | None] = mapped_column(String(255), nullable=True)
    phone: Mapped[str | None] = mapped_column(String(50), nullable=True)
    whatsapp_number: Mapped[str | None] = mapped_column(String(50), nullable=True)
    address: Mapped[str | None] = mapped_column(Text, nullable=True)
    city: Mapped[str | None] = mapped_column(String(100), nullable=True)
    country: Mapped[str | None] = mapped_column(String(100), nullable=True, default="Chine")
    website: Mapped[str | None] = mapped_column(String(255), nullable=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, server_default="1")

    # délai de livraison constaté (jours) — calculé/maintenu par le robot
    lead_time_days_observed: Mapped[float | None] = mapped_column(nullable=True)

    products_links: Mapped[list["SupplierProduct"]] = relationship(
        back_populates="supplier", cascade="all, delete-orphan")


class SupplierProduct(Base, TimestampMixin):
    """Produit acheté chez un fournisseur + prix d'achat."""
    __tablename__ = "supplier_products"
    __table_args__ = (UniqueConstraint("supplier_id", "product_id", name="uq_supplier_product"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    supplier_id: Mapped[int] = mapped_column(ForeignKey("suppliers.id"), index=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    purchase_price_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)  # prix d'achat
    supplier_sku: Mapped[str | None] = mapped_column(String(80), nullable=True)
    min_order_qty: Mapped[int] = mapped_column(Integer, default=1, server_default="1")
    lead_time_days: Mapped[int | None] = mapped_column(Integer, nullable=True)
    is_preferred: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    note: Mapped[str | None] = mapped_column(Text, nullable=True)

    supplier: Mapped[Supplier] = relationship(back_populates="products_links")
    product: Mapped[Product] = relationship()


class SupplierReceipt(Base, TimestampMixin):
    """Approvisionnement / réception fournisseur — historique (append-only)."""
    __tablename__ = "supplier_receipts"

    id: Mapped[int] = mapped_column(primary_key=True)
    supplier_id: Mapped[int | None] = mapped_column(ForeignKey("suppliers.id"), nullable=True, index=True)
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"), index=True)
    variant_id: Mapped[int | None] = mapped_column(ForeignKey("product_variants.id"), nullable=True)
    supplier_name: Mapped[str | None] = mapped_column(String(200), nullable=True)
    product_name: Mapped[str | None] = mapped_column(String(200), nullable=True)
    size_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    color_label: Mapped[str | None] = mapped_column(String(40), nullable=True)
    quantity: Mapped[int] = mapped_column(Integer, default=0)
    purchase_price_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)
    total_xof: Mapped[int | None] = mapped_column(Integer, nullable=True)
    received_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    reference: Mapped[str | None] = mapped_column(String(120), nullable=True)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)
    lead_time_days_actual: Mapped[int | None] = mapped_column(Integer, nullable=True)  # délai constaté
    stock_movement_id: Mapped[int | None] = mapped_column(ForeignKey("stock_movements.id"), nullable=True)


class PaymentProviderConfig(Base, TimestampMixin):
    """Configuration administrative des fournisseurs Mobile Money.

    IMPORTANT:
    - Aucun secret API ne doit être stocké ici en clair.
    - Les clés/secret sont lus côté serveur (variables d'environnement / coffre).
    - Un fournisseur n'est opérationnel que si configuré serveur + tests officiels
      validés + activation admin explicite.
    """
    __tablename__ = "payment_provider_configs"

    id: Mapped[int] = mapped_column(primary_key=True)
    provider: Mapped[str] = mapped_column(String(40), unique=True, index=True)
    display_name: Mapped[str] = mapped_column(String(80))
    enabled: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    mode: Mapped[str] = mapped_column(String(20), default="disabled", server_default="disabled")  # disabled|sandbox|live
    is_configured: Mapped[bool] = mapped_column(Boolean, default=False, server_default="0")
    last_checked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    note: Mapped[str | None] = mapped_column(Text, nullable=True)


# ---------------------------------------------------------------- publicité partenaires
class Partner(Base, TimestampMixin):
    """Partenaire commercial pouvant diffuser des publicités sur l'accueil."""
    __tablename__ = "partners"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(120), unique=True, index=True)
    contact_name: Mapped[str | None] = mapped_column(String(120), nullable=True)
    contact_phone: Mapped[str | None] = mapped_column(String(50), nullable=True)
    contact_email: Mapped[str | None] = mapped_column(String(180), nullable=True)
    website: Mapped[str | None] = mapped_column(String(300), nullable=True)
    logo_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, server_default="1")

    campaigns: Mapped[list["AdCampaign"]] = relationship(back_populates="partner")


class AdCampaign(Base, TimestampMixin):
    """Emplacement publicitaire diffusé sur la page d'accueil cliente.

    Visibilité contrôlée par `is_active` + fenêtre `[starts_at, ends_at]`
    + partenaire actif. Aucune diffusion automatique non autorisée.
    """
    __tablename__ = "ad_campaigns"

    id: Mapped[int] = mapped_column(primary_key=True)
    partner_id: Mapped[int] = mapped_column(ForeignKey("partners.id"), index=True)
    title: Mapped[str] = mapped_column(String(160))
    subtitle: Mapped[str | None] = mapped_column(String(240), nullable=True)
    image_url: Mapped[str] = mapped_column(Text)
    cta_label: Mapped[str] = mapped_column(String(60), default="Voir l'offre", server_default="Voir l'offre")
    target_type: Mapped[str] = mapped_column(String(20), default="none", server_default="none")  # none|product|url
    target_product_id: Mapped[int | None] = mapped_column(ForeignKey("products.id"), nullable=True)
    target_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    starts_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    ends_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, server_default="1")
    sort_order: Mapped[int] = mapped_column(Integer, default=0, server_default="0")

    partner: Mapped[Partner] = relationship(back_populates="campaigns")
    events: Mapped[list["AdEvent"]] = relationship(
        back_populates="campaign", cascade="all, delete-orphan")


class AdEvent(Base):
    """Statistiques de visibilité et de clics (dédupliqués par visiteur/jour)."""
    __tablename__ = "ad_events"
    __table_args__ = (
        UniqueConstraint("campaign_id", "event_type", "visitor_key", "event_date",
                         name="uq_ad_event_dedupe"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    campaign_id: Mapped[int] = mapped_column(ForeignKey("ad_campaigns.id"), index=True)
    event_type: Mapped[str] = mapped_column(String(12), index=True)  # view|click
    visitor_key: Mapped[str] = mapped_column(String(80), default="anonymous", server_default="anonymous")
    event_date: Mapped[str] = mapped_column(String(10))  # AAAA-MM-JJ (UTC)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())

    campaign: Mapped[AdCampaign] = relationship(back_populates="events")
