# AngeValencia

Marketplace AngeValencia : produits disponibles en Côte d'Ivoire.
Les clients paient le prix des produits dans l'application, puis récupèrent leur commande auprès d'une compagnie de transport locale (UTB / CTE / SBTA). Les frais de transport sont réglés directement à cette compagnie au retrait.

## Stack
- **Backend** : FastAPI + SQLAlchemy + PostgreSQL (voir `docs/STACK.md`)
- **Mobile/Web** : Flutter + Provider
- **Paiements** : Orange Money, Wave (en 2 temps : produit puis transport)

## Documentation
- `docs/CAHIER-DES-CHARGES.md` — spécifications fonctionnelles
- `docs/DECISIONS.md` — arbitrages des points ouverts (compagnies, retours, délais)
- `docs/STACK.md` — stack technique
- `docs/BASE-DONNEES.md` — modèle de données
- `docs/BACKLOG.md` — plan de développement
- `docs/CHAT-INTELLIGENT.md` — Assistance par écrit + robot de communication (modes, API, invariants)

## Structure
```
angevalencia/
├── docs/
├── backend/        # API FastAPI
├── mobile/         # App Flutter client (onglet Assistance intégré)
└── mobile_admin/   # App Flutter administration (Centre de communication)
```
