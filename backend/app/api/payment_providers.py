"""Administration des fournisseurs Mobile Money (préparation).

- Aucun secret exposé.
- Activation individuelle possible uniquement si le fournisseur est configuré
  côté serveur (variables d'environnement) ET explicitement activé.
- Aucun fournisseur n'est opérationnel sans identifiants réels + tests officiels.
"""
from __future__ import annotations

import os
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.orm import Session

from ..core.dependencies import require_admin
from ..database import get_db
from ..models import PaymentProviderConfig
from ..payments.registry import get_connector, providers_status

router = APIRouter()


def _server_config(provider: str) -> dict:
    """Lit la configuration serveur (env uniquement). AUCUN secret ne sort d'ici."""
    # Convention: ANGEVALENCIA_<PROVIDER>_<KEY>
    prefix = f"ANGEVALENCIA_{provider.upper()}_"
    # On ne retourne que des booléens/metadata non sensibles.
    env = {k[len(prefix):].lower(): v for k, v in os.environ.items() if k.startswith(prefix)}
    # enabled côté env n'est pas utilisé pour activer; l'admin décide.
    return env


def _is_server_configured(provider: str) -> bool:
    cfg = _server_config(provider)
    connector = get_connector(provider, {provider: {**cfg, "enabled": True}})
    # is_configured() vérifie la présence des champs requis (valeurs non exposées)
    return connector.is_configured()


class ProviderOut(BaseModel):
    provider: str
    display_name: str
    enabled: bool
    mode: str
    configured_server_side: bool
    operational: bool
    note: str | None = None


class ProviderToggleIn(BaseModel):
    enabled: bool


@router.get("/admin/payment-providers", response_model=list[ProviderOut])
def list_payment_providers(_: object = Depends(require_admin), db: Session = Depends(get_db)):
    rows = db.query(PaymentProviderConfig).order_by(PaymentProviderConfig.id.asc()).all()
    out = []
    for row in rows:
        configured = _is_server_configured(row.provider)
        row.is_configured = configured
        # Sécurité: un provider ne peut pas rester "enabled" sans config serveur.
        if row.enabled and not configured:
            row.enabled = False
            row.mode = "disabled"
        out.append(ProviderOut(
            provider=row.provider,
            display_name=row.display_name,
            enabled=row.enabled,
            mode=row.mode,
            configured_server_side=configured,
            operational=False,  # jamais opérationnel tant que tests officiels non validés
            note=row.note,
        ))
    db.commit()
    return out


@router.post("/admin/payment-providers/{provider}/toggle", response_model=ProviderOut)
def toggle_payment_provider(provider: str, data: ProviderToggleIn,
                            _: object = Depends(require_admin), db: Session = Depends(get_db)):
    row = db.query(PaymentProviderConfig).filter(PaymentProviderConfig.provider == provider).first()
    if row is None:
        raise HTTPException(404, "Fournisseur inconnu")
    configured = _is_server_configured(provider)
    row.is_configured = configured
    if data.enabled:
        if not configured:
            raise HTTPException(400, "Configuration serveur incomplète (clés API côté serveur requises). Activation refusée.")
        # Préparation uniquement : on enregistre l'intention, mais le mode reste non opérationnel
        # tant que l'intégration réelle + tests officiels ne sont pas validés.
        row.enabled = True
        row.mode = "disabled"  # garde-fou: pas de mode live/sandbox automatique
        row.note = (row.note or "") + " | Activation admin enregistrée (NON opérationnel sans tests officiels)."
    else:
        row.enabled = False
        row.mode = "disabled"
    row.last_checked_at = datetime.now(timezone.utc)
    db.commit()
    return ProviderOut(
        provider=row.provider,
        display_name=row.display_name,
        enabled=row.enabled,
        mode=row.mode,
        configured_server_side=configured,
        operational=False,
        note=row.note,
    )
