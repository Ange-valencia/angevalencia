"""Base de connecteur non opérationnel.

Sécurité par défaut : tout refusé tant que non configuré/activé.
Les intégrations réelles devront surcharger ces méthodes avec:
- appels HTTPS vers les API officielles,
- vérification de signature webhook,
- vérification montant/devise/référence/statut auprès du fournisseur,
- idempotence sur la référence externe.
"""
from __future__ import annotations

from ..base import (
    Money,
    NotOperationalError,
    PaymentIntent,
    PaymentIntentStatus,
    PaymentProvider,
    ProviderResult,
    WebhookVerification,
)


class DisabledConnector:
    provider: PaymentProvider

    def __init__(self, provider: PaymentProvider, settings: dict | None = None):
        self.provider = provider
        self.settings = settings or {}

    # --- configuration (serveur uniquement) ---
    def required_settings(self) -> list[str]:
        return []

    def is_configured(self) -> bool:
        required = self.required_settings()
        return bool(required) and all(bool(self.settings.get(k)) for k in required)

    def is_enabled(self) -> bool:
        # Activation explicite admin + configuration complète.
        return bool(self.settings.get("enabled")) and self.is_configured()

    def _blocked(self, action: str) -> ProviderResult:
        return ProviderResult(
            ok=False,
            status=PaymentIntentStatus.UNKNOWN,
            message=(
                f"{self.provider.value}: {action} indisponible. "
                "Fournisseur non configuré/activé ou tests officiels non validés."
            ),
        )

    def _require_operational(self, action: str) -> None:
        if not self.is_enabled():
            raise NotOperationalError(self._blocked(action).message)

    # --- opérations (bloquées par défaut) ---
    def create_payment(self, intent: PaymentIntent) -> ProviderResult:
        return self._blocked("création de paiement")

    def confirm_payment(self, provider_reference: str) -> ProviderResult:
        return self._blocked("confirmation de paiement")

    def cancel_payment(self, provider_reference: str) -> ProviderResult:
        return self._blocked("annulation de paiement")

    def refund_payment(self, provider_reference: str, amount: Money | None = None) -> ProviderResult:
        return self._blocked("remboursement")

    def verify_webhook(self, headers: dict[str, str], body: bytes) -> WebhookVerification:
        # Sécurité : jamais authentique par défaut.
        return WebhookVerification(
            authentic=False,
            reason=(
                f"{self.provider.value}: webhook rejeté (signature non configurée/vérifiée)."
            ),
        )
