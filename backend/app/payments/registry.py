"""Registre des connecteurs Mobile Money.

Les connecteurs sont enregistrés explicitement. Aucun n'est opérationnel
sans configuration serveur + activation admin + validation des tests officiels.
"""
from __future__ import annotations

from .base import PaymentProvider, PaymentProviderConnector
from .providers.moov import MoovMoneyConnector
from .providers.mtn import MtnMobileMoneyConnector
from .providers.orange import OrangeMoneyConnector
from .providers.wave import WaveMoneyConnector


def build_default_connectors(config: dict | None = None) -> dict[PaymentProvider, PaymentProviderConnector]:
    cfg = config or {}
    connectors: list[PaymentProviderConnector] = [
        WaveMoneyConnector(cfg.get("wave", {})),
        OrangeMoneyConnector(cfg.get("orange_money", {})),
        MoovMoneyConnector(cfg.get("moov_money", {})),
        MtnMobileMoneyConnector(cfg.get("mtn_mobile_money", {})),
    ]
    return {c.provider: c for c in connectors}


def get_connector(provider: str | PaymentProvider, config: dict | None = None) -> PaymentProviderConnector:
    key = PaymentProvider(provider)
    connectors = build_default_connectors(config)
    if key not in connectors:
        raise KeyError(f"Fournisseur inconnu: {provider}")
    return connectors[key]


def providers_status(config: dict | None = None) -> list[dict]:
    """État exposable à l'admin (sans secrets)."""
    out = []
    for p, c in build_default_connectors(config).items():
        out.append({
            "provider": p.value,
            "configured": c.is_configured(),
            "enabled": c.is_enabled(),
            "operational": c.is_enabled(),  # enabled implique configured
            "mode": "disabled",  # aucun mode réel/sandbox activé par défaut
        })
    return out
