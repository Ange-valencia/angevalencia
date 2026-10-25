"""Prix effectif d'un produit (promo permanente et/ou offre flash active)."""
from datetime import datetime, timezone

from .models import Product


def effective_price_xof(product: Product) -> int:
    """Prix effectif : offre flash active d'abord, sinon prix promo, sinon prix
    de base.

    - Offre flash : réduction en % limitée dans le temps (compte à rebours).
    - Promo : prix réduit permanent, indépendant de l'offre flash.
    Un produit peut cumuler les deux ; l'offre flash temporaire l'emporte tant
    qu'elle est active.
    """
    if (product.is_flash_offer and product.flash_discount_pct
            and product.flash_ends_at is not None
            and product.flash_ends_at > datetime.now(timezone.utc)):
        return round(product.price_xof * (100 - product.flash_discount_pct) / 100)
    if (product.promo_price_xof is not None
            and 0 < product.promo_price_xof < product.price_xof):
        return product.promo_price_xof
    return product.price_xof