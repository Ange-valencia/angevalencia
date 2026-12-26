from datetime import datetime
from typing import Literal

from pydantic import BaseModel, EmailStr, Field


# ---------------------------------------------------------------- auth
class RegisterIn(BaseModel):
    full_name: str = Field(min_length=2, max_length=150)
    email: EmailStr
    phone: str = Field(pattern=r"^(\+?225)?[0-9]{8,10}$",
                       description="Numéro ivoirien +225")

    model_config = {
        "json_schema_extra": {
            "examples": [
                {"full_name": "Awa Kouadio", "email": "awa@exemple.ci",
                 "phone": "+2250708091011"},
            ]
        }
    }


class RegisterVerifyIn(BaseModel):
    email: EmailStr
    code: str = Field(pattern=r"^\d{4}$", min_length=4, max_length=4,
                      description="Code OTP à 4 chiffres reçu par e-mail")


class FindAccountIn(BaseModel):
    identifier: str = Field(min_length=3,
                            description="Email ou téléphone du compte client")


class LoginRequestIn(BaseModel):
    identifier: str = Field(min_length=3,
                            description="Email ou téléphone du compte client")


class LoginVerifyIn(LoginRequestIn):
    code: str = Field(pattern=r"^\d{4}$", min_length=4, max_length=4,
                      description="Code OTP à 4 chiffres reçu par e-mail")


class LoginIn(BaseModel):
    identifier: str = Field(min_length=3, description="Email ou téléphone")
    password: str


class UserOut(BaseModel):
    id: int
    full_name: str
    email: str | None = None
    phone: str | None = None
    whatsapp_number: str | None = None
    role: str
    city_id: int | None = None
    preferred_company_id: int | None = None

    model_config = {"from_attributes": True}


class AuthOut(BaseModel):
    token: str
    user: UserOut


class HandoffExchangeIn(BaseModel):
    code: str = Field(min_length=20, max_length=200)


class HandoffOut(BaseModel):
    code: str
    expires_in: int


class ProfileUpdateIn(BaseModel):
    full_name: str | None = Field(default=None, min_length=2, max_length=150)
    email: EmailStr | None = None
    phone: str | None = Field(default=None, pattern=r"^(\+?225)?[0-9]{8,10}$")
    whatsapp: str | None = Field(default=None, pattern=r"^(\+?225)?[0-9]{8,10}$")
    city_id: int | None = None
    preferred_company_id: int | None = None


# ---------------------------------------------------------------- transport
class CityOut(BaseModel):
    id: int
    name: str

    model_config = {"from_attributes": True}


class CompanyOut(BaseModel):
    id: int
    name: str
    priority: int

    model_config = {"from_attributes": True}


class CityCompaniesOut(BaseModel):
    city: CityOut
    companies: list[CompanyOut]


class TransportCompanyCitiesIn(BaseModel):
    company_id: int = Field(gt=0)
    city_names: list[str] = Field(default_factory=list, max_length=300)


class TransportNetworkUpdateIn(BaseModel):
    companies: list[TransportCompanyCitiesIn] = Field(min_length=1, max_length=3)


# ---------------------------------------------------------------- catalogue
class CategoryOut(BaseModel):
    id: int
    name: str
    icon: str | None = None
    is_clothing: bool
    sort_order: int
    subcategories: list[str] = []

    model_config = {"from_attributes": True}


class CategoryIn(BaseModel):
    name: str = Field(min_length=2, max_length=80)
    icon: str | None = None
    is_clothing: bool = False
    sort_order: int = 0
    is_active: bool = True


class ProductSizeOut(BaseModel):
    id: int
    size_label: str

    model_config = {"from_attributes": True}


class ProductColorOut(BaseModel):
    id: int
    color_label: str

    model_config = {"from_attributes": True}


class ProductImageOut(BaseModel):
    id: int
    url: str
    position: int
    # Médias servis par l'API (/api/media/{id}) : reconstruits à la
    # sérialisation (URL absolue https + miniature). None pour les URLs externes.
    media_id: int | None = None
    thumbnail_url: str | None = None

    model_config = {"from_attributes": True}


class ProductVariantIn(BaseModel):
    size_label: str | None = None
    color_label: str | None = None
    name: str | None = None
    sku: str | None = None
    quantity: int = Field(default=0, ge=0)        # quantité réellement réceptionnée
    purchase_price_xof: int | None = Field(default=None, ge=0)  # prix d'achat variante
    reorder_point: int | None = Field(default=None, ge=0)
    safety_stock: int | None = Field(default=None, ge=0)


class ProductVariantOut(BaseModel):
    id: int
    product_id: int
    size_label: str = ""
    color_label: str = ""
    variant_label: str = ""
    sku: str | None = None
    name: str | None = None
    is_active: bool = True
    on_hand: int = 0
    reserved: int = 0
    damaged: int = 0
    available: int = 0
    reorder_point: int | None = None
    safety_stock: int | None = None

    model_config = {"from_attributes": True}


class ProductOut(BaseModel):
    id: int
    category_id: int | None = None
    subcategory: str | None = None
    name: str
    description: str | None = None
    # Description courte (1 à 2 phrases) pour les cartes produits de l'accueil.
    short_description: str | None = None
    price_xof: int
    promo_price_xof: int | None = None
    delivery_delay_text: str
    is_flash_offer: bool
    flash_discount_pct: int | None = None
    flash_ends_at: datetime | None = None
    is_popular: bool
    is_active: bool
    images: list[ProductImageOut] = []
    sizes: list[ProductSizeOut] = []
    colors: list[ProductColorOut] = []
    average_rating: float | None = None
    review_count: int = 0
    # Répartition du nombre d'avis par note ("1".."5"), avis masqués exclus.
    rating_distribution: dict[str, int] = {}
    # robot intelligent de stock
    stock_tracking: bool = False
    stock_on_hand: int = 0
    stock_reserved: int = 0
    stock_available: int = 0
    in_stock: bool = True
    reorder_point: int | None = None
    safety_stock: int | None = None
    lead_time_days: int | None = None
    purchase_price_xof: int | None = None
    supplier_id: int | None = None
    variants: list[ProductVariantOut] = []

    model_config = {"from_attributes": True}


class ProductIn(BaseModel):
    category_id: int | None = None
    subcategory: str | None = None
    name: str = Field(min_length=2, max_length=200)
    description: str | None = None
    price_xof: int = Field(gt=0)
    promo_price_xof: int | None = Field(default=None, ge=0, lt=10_000_000_000)
    delivery_delay_text: str | None = None
    is_flash_offer: bool = False
    flash_discount_pct: int | None = Field(default=None, ge=1, le=90)
    flash_ends_at: datetime | None = None
    is_popular: bool = False
    is_active: bool = True
    images: list[str] = []
    sizes: list[str] = []
    colors: list[str] = []
    # robot intelligent de stock
    stock_tracking: bool = False
    reorder_point: int | None = Field(default=None, ge=0)
    safety_stock: int | None = Field(default=None, ge=0)
    lead_time_days: int | None = Field(default=None, ge=0)
    # prix d'achat (coût fournisseur) + fournisseur + réception
    purchase_price_xof: int | None = Field(default=None, ge=0)
    supplier_id: int | None = None
    # quantité réellement réceptionnée (entrée de stock automatique par le robot)
    initial_stock: int | None = Field(default=None, ge=0)
    # variantes individuelles avec quantités réceptionnées
    variants: list[ProductVariantIn] = []


# ---------------------------------------------------------------- commandes
class OrderItemIn(BaseModel):
    product_id: int
    quantity: int = Field(ge=1)
    size_label: str | None = None
    color_label: str | None = None


class OrderCreateIn(BaseModel):
    items: list[OrderItemIn] = Field(min_length=1)
    city_id: int
    company_id: int | None = None
    payment_method: str = Field(pattern="^(orange_money|wave)$")
    operator_transaction_id: str | None = Field(default=None, max_length=100)
    payer_number: str | None = Field(default=None, max_length=50)
    amount_received_xof: int | None = None


class OrderItemOut(BaseModel):
    id: int
    product_id: int
    product_name: str
    size_label: str | None = None
    color_label: str | None = None
    unit_price_xof: int
    quantity: int
    line_total_xof: int

    model_config = {"from_attributes": True}


class OrderStatusOut(BaseModel):
    status: str
    note: str | None = None
    changed_at: datetime | None = None

    model_config = {"from_attributes": True}


class PaymentOut(BaseModel):
    id: int
    type: str
    method: str
    amount_xof: int
    status: str
    operator_transaction_id: str | None = None
    payer_number: str | None = None
    amount_received_xof: int | None = None
    confirmed_at: datetime | None = None

    model_config = {"from_attributes": True}


# ---------------------------------------------------------------- configuration paiement
class PaymentConfigOut(BaseModel):
    orange_money_number: str | None = None
    wave_number: str | None = None
    instructions: str | None = None

    model_config = {"from_attributes": True}


class PaymentConfigUpdateIn(BaseModel):
    orange_money_number: str | None = Field(default=None, max_length=20)
    wave_number: str | None = Field(default=None, max_length=20)
    instructions: str | None = None


class OrderOut(BaseModel):
    id: int
    code: str
    unique_code: str | None = None
    status: str
    tracking_status: str = "attente_paiement"
    total_product_xof: int
    shipping_fee_xof: int | None = None
    shipping_fee_status: str
    city_id: int | None = None
    company_id: int | None = None
    pickup_code: str | None = None
    city: CityOut | None = None
    company: CompanyOut | None = None
    paid_at: datetime | None = None
    user: UserOut | None = None
    items: list[OrderItemOut] = []
    status_history: list[OrderStatusOut] = []
    payments: list[PaymentOut] = []
    created_at: datetime | None = None

    model_config = {"from_attributes": True}


class OrderTrackingEventOut(BaseModel):
    status: str
    note: str | None = None
    changed_by_name: str | None = None
    changed_at: datetime | None = None

    model_config = {"from_attributes": True}


class AdminOrderOut(OrderOut):
    tracking_history: list[OrderTrackingEventOut] = []


class OrderStatusUpdateIn(BaseModel):
    status: str = Field(min_length=3, max_length=30)
    note: str | None = None


class ShipmentIn(BaseModel):
    """Expédition remise à une compagnie partenaire.

    Le code de récupération est généré par la compagnie : il est saisi ici
    tel quel et n'est jamais produit par AngeValencia.
    """
    company_id: int
    pickup_code: str = Field(min_length=1, max_length=50,
                             description="Code exact communiqué par la compagnie")
    note: str | None = Field(default=None, max_length=500)


class OrderTrackingUpdateIn(BaseModel):
    status: str = Field(min_length=3, max_length=30)
    note: str | None = Field(default=None, max_length=500)


class ShippingPaymentIn(BaseModel):
    payment_method: str = Field(pattern="^(orange_money|wave)$")
    operator_transaction_id: str | None = Field(default=None, max_length=100)


class PayShippingOut(BaseModel):
    payment_status: str
    shipping_fee_status: str


# ---------------------------------------------------------------- avis clients
class ReviewIn(BaseModel):
    product_id: int
    rating: int = Field(ge=1, le=5, description="Note de 1 à 5 étoiles")
    comment: str | None = Field(default=None, max_length=1000)
    # Identité publique facultative : jamais d'e-mail ni de téléphone.
    public_name: str | None = Field(default=None, max_length=80)


class ReviewOut(BaseModel):
    id: int
    product_id: int
    rating: int
    comment: str | None = None
    user_name: str
    verified_purchase: bool = True
    created_at: datetime | None = None


class ReviewSummaryOut(BaseModel):
    """Synthèse publique affichée sur la fiche produit."""
    product_id: int
    average: float | None = None
    count: int = 0
    distribution: dict[str, int] = {}


class ReviewEligibilityOut(BaseModel):
    """Droit de noter : achat payé et récupéré, un seul avis par produit."""
    product_id: int
    eligible: bool
    reason: str = ""
    order_id: int | None = None
    purchased_at: datetime | None = None
    review: ReviewOut | None = None


class ReviewModerationIn(BaseModel):
    is_hidden: bool
    reason: str | None = Field(default=None, max_length=500)


# ---------------------------------------------------------------- notifications
class NotificationOut(BaseModel):
    id: int
    type: str
    title: str
    body: str | None = None
    is_read: bool
    product_id: int | None = None
    created_at: datetime | None = None

    model_config = {"from_attributes": True}


# ---------------------------------------------------------------- code oublié (PIN)
class MessageOut(BaseModel):
    message: str


class PinResetRequestIn(BaseModel):
    whatsapp: str = Field(pattern=r"^(\+?225)?[0-9]{8,10}$",
                          description="Numéro WhatsApp du client")


class PinResetConfirmIn(BaseModel):
    whatsapp: str = Field(pattern=r"^(\+?225)?[0-9]{8,10}$")
    code: str = Field(min_length=4, max_length=10,
                      description="Code de déverrouillage reçu via WhatsApp")
    password: str = Field(pattern=r"^\d{4}$", min_length=4, max_length=4,
                          description="Nouveau code PIN à 4 chiffres")


class PinResetRequestOut(BaseModel):
    id: int
    user_id: int | None = None
    full_name: str
    whatsapp: str
    code: str
    status: str
    created_at: datetime | None = None
    expires_at: datetime | None = None

    model_config = {"from_attributes": True}


# ---------------------------------------------------------------- admin
class AdminLoginIn(BaseModel):
    identifier: str = Field(min_length=3, description="Email ou téléphone admin")
    password: str


class AdminPasswordChangeIn(BaseModel):
    current_password: str = Field(min_length=1)
    new_password: str = Field(min_length=4, max_length=64)


class AdminProfileUpdateIn(BaseModel):
    """Changement de l'identifiant admin — le mot de passe actuel est requis.

    L'identifiant (téléphone ou tout autre libellé de connexion) est libre :
    seule la longueur (3 à 50 caractères) est contrôlée. L'email, s'il est
    fourni, doit rester un email valide. Au moins un des deux doit être
    renseigné pour pouvoir se reconnecter.
    """
    current_password: str = Field(min_length=1)
    full_name: str | None = Field(default=None, min_length=2, max_length=150)
    email: EmailStr | None = None
    phone: str | None = Field(
        default=None, min_length=3, max_length=50,
        description="Identifiant de connexion (téléphone ou libellé libre)")


class ProductSizeIn(BaseModel):
    size_label: str = Field(min_length=1, max_length=20)


# ---------------------------------------------------------------- publicité partenaires
class PartnerIn(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    contact_name: str | None = Field(default=None, max_length=120)
    contact_phone: str | None = Field(default=None, max_length=50)
    contact_email: str | None = Field(default=None, max_length=180)
    website: str | None = Field(default=None, max_length=300)
    logo_url: str | None = None
    notes: str | None = None
    is_active: bool = True


class PartnerOut(PartnerIn):
    id: int
    created_at: datetime | None = None

    model_config = {"from_attributes": True}


class AdCampaignIn(BaseModel):
    partner_id: int
    title: str = Field(min_length=2, max_length=160)
    subtitle: str | None = Field(default=None, max_length=240)
    image_url: str = Field(min_length=1, max_length=1000)
    cta_label: str = Field(default="Voir l'offre", min_length=1, max_length=60)
    target_type: Literal["none", "product", "url"] = "none"
    target_product_id: int | None = None
    target_url: str | None = None
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    is_active: bool = True
    sort_order: int = 0


class AdStatsOut(BaseModel):
    views: int = 0
    clicks: int = 0
    ctr: float = 0.0


class AdOut(AdCampaignIn):
    id: int
    partner_name: str = ""
    partner_is_active: bool = True
    partner_logo_url: str | None = None
    created_at: datetime | None = None
    stats: AdStatsOut = AdStatsOut()

    model_config = {"from_attributes": True}


class AdEventIn(BaseModel):
    visitor_key: str | None = Field(default=None, max_length=80)
