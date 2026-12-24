"""Connecteur Wave Money (préparation uniquement, NON opérationnel)."""
from __future__ import annotations

from ..base import PaymentProvider
from ._stub import DisabledConnector


class WaveMoneyConnector(DisabledConnector):
    def __init__(self, settings: dict | None = None):
        super().__init__(PaymentProvider.WAVE, settings)

    def required_settings(self) -> list[str]:
        # Clés attendues côté serveur (valeurs à fournir plus tard, jamais en client).
        return [
            "enabled",
            "api_base_url",
            "api_key",
            "webhook_secret",
            "merchant_id",
        ]
