"""Connecteur MTN Mobile Money (préparation uniquement, NON opérationnel)."""
from __future__ import annotations

from ..base import PaymentProvider
from ._stub import DisabledConnector


class MtnMobileMoneyConnector(DisabledConnector):
    def __init__(self, settings: dict | None = None):
        super().__init__(PaymentProvider.MTN_MOBILE_MONEY, settings)

    def required_settings(self) -> list[str]:
        return [
            "enabled",
            "api_base_url",
            "subscription_key",
            "api_user",
            "api_key",
            "callback_secret",
        ]
