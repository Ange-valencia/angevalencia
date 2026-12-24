"""Connecteur Orange Money (préparation uniquement, NON opérationnel)."""
from __future__ import annotations

from ..base import PaymentProvider
from ._stub import DisabledConnector


class OrangeMoneyConnector(DisabledConnector):
    def __init__(self, settings: dict | None = None):
        super().__init__(PaymentProvider.ORANGE_MONEY, settings)

    def required_settings(self) -> list[str]:
        return [
            "enabled",
            "api_base_url",
            "client_id",
            "client_secret",
            "merchant_key",
            "webhook_secret",
        ]
