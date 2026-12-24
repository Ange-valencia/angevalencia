"""Interface commune des fournisseurs Mobile Money (préparation, non opérationnelle).

Aucun fournisseur n'est actif tant que:
- ses identifiants réels ne sont pas configurés côté serveur,
- les tests officiels du fournisseur ne sont pas validés,
- il n'est pas activé explicitement par l'administration.

Ce module ne contient AUCUNE clé, AUCUN appel réel et ne simule aucun paiement.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Protocol


class PaymentProvider(str, Enum):
    WAVE = "wave"
    ORANGE_MONEY = "orange_money"
    MOOV_MONEY = "moov_money"
    MTN_MOBILE_MONEY = "mtn_mobile_money"


class PaymentIntentStatus(str, Enum):
    CREATED = "created"          # intention créée localement
    PENDING = "pending"          # en attente côté opérateur
    SUCCEEDED = "succeeded"      # confirmé par le fournisseur
    FAILED = "failed"
    CANCELLED = "cancelled"
    REFUND_PENDING = "refund_pending"
    REFUNDED = "refunded"
    UNKNOWN = "unknown"          # statut fournisseur non interprétable sans vérification


@dataclass(slots=True)
class Money:
    amount_xof: int
    currency: str = "XOF"

    def __post_init__(self) -> None:
        if self.currency != "XOF":
            raise ValueError("Seul XOF est supporté pour AngeValencia")
        if self.amount_xof < 0:
            raise ValueError("Le montant ne peut pas être négatif")


@dataclass(slots=True)
class PaymentIntent:
    provider: PaymentProvider
    external_reference: str          # référence côté AngeValencia (idempotence)
    amount: Money
    customer_phone: str | None = None
    description: str | None = None
    metadata: dict[str, Any] = field(default_factory=dict)


@dataclass(slots=True)
class ProviderResult:
    ok: bool
    status: PaymentIntentStatus
    provider_reference: str | None = None  # id côté fournisseur
    message: str = ""
    raw: dict[str, Any] = field(default_factory=dict)


@dataclass(slots=True)
class WebhookVerification:
    authentic: bool
    reason: str = ""
    event_type: str | None = None
    provider_reference: str | None = None
    external_reference: str | None = None
    amount_xof: int | None = None
    currency: str | None = None
    status: PaymentIntentStatus = PaymentIntentStatus.UNKNOWN
    raw: dict[str, Any] = field(default_factory=dict)


class PaymentProviderConnector(Protocol):
    """Contrat commun. Chaque connecteur est indépendant."""

    provider: PaymentProvider

    def is_configured(self) -> bool:
        """True uniquement si les identifiants serveur requis sont présents."""

    def is_enabled(self) -> bool:
        """Activation administrative explicite + configuration valide."""

    def create_payment(self, intent: PaymentIntent) -> ProviderResult:
        """Initie un paiement. Ne doit jamais être simulé comme réussi."""

    def confirm_payment(self, provider_reference: str) -> ProviderResult:
        """Vérifie le statut réel auprès du fournisseur (source de vérité)."""

    def cancel_payment(self, provider_reference: str) -> ProviderResult:
        """Annule si le fournisseur le permet."""

    def refund_payment(self, provider_reference: str, amount: Money | None = None) -> ProviderResult:
        """Rembourse si le fournisseur le permet."""

    def verify_webhook(self, headers: dict[str, str], body: bytes) -> WebhookVerification:
        """Vérifie la signature/authenticité du webhook. Rejette par défaut."""


class NotOperationalError(RuntimeError):
    """Levée quand un fournisseur n'est pas configuré/testé/activé."""
