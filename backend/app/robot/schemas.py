"""Schémas Pydantic du robot intelligent de stock."""
from __future__ import annotations

from pydantic import BaseModel, Field


class StockIn(BaseModel):
    """Entrée de marchandises."""
    product_id: int
    quantity: int = Field(gt=0)
    size_label: str | None = None
    color_label: str | None = None
    justification: str | None = None
    reference: str | None = None
    origin: str = "admin"


class StockAdjustIn(BaseModel):
    """Ajustement de stock (justification obligatoire)."""
    product_id: int
    quantity_delta: int = Field(description="Variation signée (+/-)")
    size_label: str | None = None
    color_label: str | None = None
    justification: str = Field(min_length=1, max_length=1000)
    origin: str = "admin"
    movement_type: str = "adjustment"


class VariantStockIn(BaseModel):
    """Définir/ajuster le stock d'une variante."""
    product_id: int
    size_label: str | None = None
    color_label: str | None = None
    on_hand: int | None = Field(default=None, ge=0, description="Si fourni, fixe le stock physique (via ajustement)")
    sku: str | None = None
    name: str | None = None
    reorder_point: int | None = Field(default=None, ge=0)
    safety_stock: int | None = Field(default=None, ge=0)


class ReverseMovementIn(BaseModel):
    justification: str = Field(min_length=1, max_length=1000)


class ReturnValidateIn(BaseModel):
    condition: str = Field(description="good | damaged | defective | missing")
    reintegrate_quantity: int | None = Field(default=None, ge=0)
    note: str | None = None


class ProposalDecisionIn(BaseModel):
    note: str | None = None


class RobotConfigIn(BaseModel):
    tick_interval_seconds: int | None = Field(default=None, ge=1)
    reservation_ttl_minutes: int | None = Field(default=None, ge=1)
    collection_grace_days: int | None = Field(default=None, ge=0)
    velocity_window_days: int | None = Field(default=None, ge=1)
    fast_window_days: int | None = Field(default=None, ge=1)
    critical_threshold: int | None = Field(default=None, ge=0)
    soon_out_days: int | None = Field(default=None, ge=0)
    stagnant_days: int | None = Field(default=None, ge=1)
    dormant_days: int | None = Field(default=None, ge=1)
    fast_seller_velocity: float | None = Field(default=None, ge=0)
    safety_days: int | None = Field(default=None, ge=0)
    lead_time_days: int | None = Field(default=None, ge=0)
    review_period_days: int | None = Field(default=None, ge=0)
    anomaly_spike_factor: float | None = Field(default=None, ge=1)
    anomaly_min_units: int | None = Field(default=None, ge=1)
    min_history_days: int | None = Field(default=None, ge=0)


class ProductStockTrackingIn(BaseModel):
    stock_tracking: bool
    reorder_point: int | None = Field(default=None, ge=0)
    safety_stock: int | None = Field(default=None, ge=0)
    lead_time_days: int | None = Field(default=None, ge=0)


class InventorySessionIn(BaseModel):
    note: str | None = None
    scope_product_id: int | None = None


class InventoryCountIn(BaseModel):
    product_id: int
    size_label: str | None = None
    color_label: str | None = None
    counted_quantity: int = Field(ge=0)
    note: str | None = None


class SupplierIn(BaseModel):
    name: str = Field(min_length=1, max_length=200)
    contact_name: str | None = None
    email: str | None = None
    phone: str | None = None
    whatsapp_number: str | None = None
    address: str | None = None
    city: str | None = None
    country: str | None = None
    website: str | None = None
    notes: str | None = None
    is_active: bool = True
    lead_time_days_observed: float | None = Field(default=None, ge=0)


class SupplierProductIn(BaseModel):
    product_id: int
    purchase_price_xof: int | None = Field(default=None, ge=0)
    supplier_sku: str | None = None
    min_order_qty: int = Field(default=1, ge=1)
    lead_time_days: int | None = Field(default=None, ge=0)
    is_preferred: bool = False
    note: str | None = None
