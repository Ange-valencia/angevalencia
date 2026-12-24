"""Connecteur Moov Money (préparation uniquement, NON opérationnel)."""
from __future__ import annotations

from ..base import PaymentProvider
from ._stub import DisabledConnector


class MoovMoneyConnector(DisabledConnector):
    def __init__(self, settings: dict | None = None):
        super().__init__(PaymentProvider.MOOV_MONEY, settings)

    def required_settings(self) -> list[str]:
        return [
            "enabled",
            "api_base_url",
            "api_key",
            "merchant_id",
            "webhook_secret",
        ]
