"""Règles de réception des colis AngeValencia.

AngeValencia ne possède pas d'entrepôt et ne génère jamais le code de
récupération : la compagnie partenaire le produit elle-même. L'administrateur
ne fait qu'enregistrer l'expédition (une compagnie, un code réel).

Le gérant de la gare n'utilise pas AngeValencia : il vérifie le code dans le
système de sa propre compagnie.
"""

# Compagnies partenaires autorisées.
PARTNER_COMPANY_NAMES = ("UTB", "CTE", "SBTA")


def normalize_pickup_code(raw: str | None) -> str:
    """Retire uniquement les espaces autour du code, sans le transformer.

    Le code est communiqué par la compagnie : on ne change ni sa casse ni son
    contenu, pour qu'il corresponde exactement à son système.
    """
    return (raw or "").strip()
