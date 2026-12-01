"""Module fournisseurs (espace administrateur).

Conserver les informations utiles sur les fournisseurs. Le robot analyse ces
informations mais **ne passe jamais de commande fournisseur, ne paie rien**.
L'administrateur commande personnellement, réceptionne, puis ajoute/renseigne
les marchandises dans l'application.

- Nom, coordonnées.
- Produits achetés + prix d'achat.
- Historique des approvisionnements (append-only).
- Délais de livraison constatés (`lead_time_days_observed`, renseigné/analysé).
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func
from sqlalchemy.orm import Session

from ..core.dependencies import require_admin
from ..database import get_db
from ..models import (Product, StockMovement, Supplier, SupplierProduct,
                      SupplierReceipt, User)
from ..robot.schemas import SupplierIn, SupplierProductIn

router = APIRouter()


def _supplier_out(s: Supplier) -> dict:
    return {
        "id": s.id, "name": s.name, "contact_name": s.contact_name, "email": s.email,
        "phone": s.phone, "whatsapp_number": s.whatsapp_number, "address": s.address,
        "city": s.city, "country": s.country, "website": s.website, "notes": s.notes,
        "is_active": s.is_active, "lead_time_days_observed": s.lead_time_days_observed,
        "created_at": s.created_at.isoformat() if s.created_at else None,
        "products_count": len(s.products_links) if s.products_links else 0,
    }


def _product_link_out(link: SupplierProduct, db: Session) -> dict:
    product = db.get(Product, link.product_id)
    return {
        "id": link.id, "supplier_id": link.supplier_id, "product_id": link.product_id,
        "product_name": product.name if product else None,
        "purchase_price_xof": link.purchase_price_xof, "supplier_sku": link.supplier_sku,
        "min_order_qty": link.min_order_qty, "lead_time_days": link.lead_time_days,
        "is_preferred": link.is_preferred, "note": link.note,
    }


def _receipt_out(r: SupplierReceipt) -> dict:
    return {
        "id": r.id, "supplier_id": r.supplier_id, "product_id": r.product_id, "variant_id": r.variant_id,
        "supplier_name": r.supplier_name, "product_name": r.product_name,
        "size_label": r.size_label, "color_label": r.color_label, "quantity": r.quantity,
        "purchase_price_xof": r.purchase_price_xof, "total_xof": r.total_xof,
        "received_at": r.received_at.isoformat() if r.received_at else None, "reference": r.reference,
        "note": r.note, "lead_time_days_actual": r.lead_time_days_actual, "stock_movement_id": r.stock_movement_id,
    }


@router.get("")
def list_suppliers(db: Session = Depends(get_db), _: User = Depends(require_admin)):
    rows = db.query(Supplier).order_by(Supplier.name).all()
    return [_supplier_out(s) for s in rows]


@router.post("")
def create_supplier(data: SupplierIn, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    supplier = Supplier(**data.model_dump())
    db.add(supplier)
    db.commit()
    db.refresh(supplier)
    return _supplier_out(supplier)


@router.get("/{supplier_id}")
def get_supplier(supplier_id: int, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    supplier = db.get(Supplier, supplier_id)
    if supplier is None:
        raise HTTPException(404, "Fournisseur introuvable")
    return _supplier_out(supplier)


@router.put("/{supplier_id}")
def update_supplier(supplier_id: int, data: SupplierIn, db: Session = Depends(get_db),
                    _: User = Depends(require_admin)):
    supplier = db.get(Supplier, supplier_id)
    if supplier is None:
        raise HTTPException(404, "Fournisseur introuvable")
    for key, value in data.model_dump().items():
        setattr(supplier, key, value)
    db.commit()
    db.refresh(supplier)
    return _supplier_out(supplier)


@router.delete("/{supplier_id}", status_code=204)
def delete_supplier(supplier_id: int, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    supplier = db.get(Supplier, supplier_id)
    if supplier is None:
        raise HTTPException(404, "Fournisseur introuvable")
    # soft delete si historique
    has_history = db.query(SupplierReceipt).filter(SupplierReceipt.supplier_id == supplier_id).first()
    has_links = db.query(SupplierProduct).filter(SupplierProduct.supplier_id == supplier_id).first()
    if has_history or has_links:
        supplier.is_active = False
        db.commit()
        return
    db.delete(supplier)
    db.commit()


# ---------------- produits achetés ----------------
@router.get("/{supplier_id}/products")
def supplier_products(supplier_id: int, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    links = db.query(SupplierProduct).filter(SupplierProduct.supplier_id == supplier_id).all()
    return [_product_link_out(l, db) for l in links]


@router.post("/{supplier_id}/products")
def add_supplier_product(supplier_id: int, data: SupplierProductIn, db: Session = Depends(get_db),
                         _: User = Depends(require_admin)):
    supplier = db.get(Supplier, supplier_id)
    if supplier is None:
        raise HTTPException(404, "Fournisseur introuvable")
    product = db.get(Product, data.product_id)
    if product is None:
        raise HTTPException(404, "Produit introuvable")
    existing = (db.query(SupplierProduct)
                .filter(SupplierProduct.supplier_id == supplier_id, SupplierProduct.product_id == data.product_id).first())
    if existing is not None:
        for key, value in data.model_dump(exclude={"product_id"}).items():
            setattr(existing, key, value)
        db.commit(); db.refresh(existing)
        return _product_link_out(existing, db)
    link = SupplierProduct(supplier_id=supplier_id, **data.model_dump())
    db.add(link)
    db.commit(); db.refresh(link)
    return _product_link_out(link, db)


@router.delete("/{supplier_id}/products/{product_id}", status_code=204)
def remove_supplier_product(supplier_id: int, product_id: int, db: Session = Depends(get_db),
                            _: User = Depends(require_admin)):
    link = (db.query(SupplierProduct)
            .filter(SupplierProduct.supplier_id == supplier_id, SupplierProduct.product_id == product_id).first())
    if link is None:
        raise HTTPException(404, "Lien introuvable")
    db.delete(link)
    db.commit()


# ---------------- historique approvisionnements ----------------
@router.get("/{supplier_id}/history")
def supplier_history(supplier_id: int, db: Session = Depends(get_db), _: User = Depends(require_admin),
                     limit: int = 300):
    receipts = (db.query(SupplierReceipt).filter(SupplierReceipt.supplier_id == supplier_id)
                .order_by(SupplierReceipt.id.desc()).limit(limit).all())
    return [_receipt_out(r) for r in receipts]


@router.get("/{supplier_id}/stats")
def supplier_stats(supplier_id: int, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    supplier = db.get(Supplier, supplier_id)
    if supplier is None:
        raise HTTPException(404, "Fournisseur introuvable")
    total_units = db.query(func.coalesce(func.sum(SupplierReceipt.quantity), 0)).filter(SupplierReceipt.supplier_id == supplier_id).scalar() or 0
    total_spend = db.query(func.coalesce(func.sum(SupplierReceipt.total_xof), 0)).filter(SupplierReceipt.supplier_id == supplier_id).scalar() or 0
    receipts_count = db.query(func.count(SupplierReceipt.id)).filter(SupplierReceipt.supplier_id == supplier_id).scalar() or 0
    products_count = db.query(func.count(SupplierProduct.id)).filter(SupplierProduct.supplier_id == supplier_id).scalar() or 0
    # délai constaté moyen
    avg_lead = db.query(func.avg(SupplierReceipt.lead_time_days_actual)).filter(
        SupplierReceipt.supplier_id == supplier_id, SupplierReceipt.lead_time_days_actual.isnot(None)).scalar()
    links_avg_lead = db.query(func.avg(SupplierProduct.lead_time_days)).filter(
        SupplierProduct.supplier_id == supplier_id, SupplierProduct.lead_time_days.isnot(None)).scalar()
    observed = avg_lead if avg_lead is not None else (links_avg_lead if links_avg_lead is not None else supplier.lead_time_days_observed)
    return {
        "supplier_id": supplier_id, "name": supplier.name,
        "total_units_received": int(total_units), "total_spend_xof": int(total_spend),
        "receipts_count": int(receipts_count), "products_count": int(products_count),
        "lead_time_days_observed": observed,
    }
