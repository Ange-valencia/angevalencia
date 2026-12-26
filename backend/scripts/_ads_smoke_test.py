"""Smoke test espace publicitaire partenaires (base SQLite temporaire isolée).

Lancement : cd backend && .venv/bin/python scripts/_ads_smoke_test.py
"""
import os
import sys
import tempfile
from datetime import datetime, timedelta

DB = os.path.join(tempfile.gettempdir(), "av_ads_test.db")
if os.path.exists(DB):
    os.remove(DB)
os.environ["DATABASE_URL"] = f"sqlite:///{DB}"
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from fastapi.testclient import TestClient  # noqa: E402

from app.core.security import create_access_token, hash_password  # noqa: E402
from app.database import SessionLocal  # noqa: E402
from app.main import app  # noqa: E402
from app.models import Category, Product, User  # noqa: E402

client = TestClient(app)
db = SessionLocal()
checks = []


def check(label, condition):
    assert condition, f"ÉCHEC: {label}"
    checks.append(label)
    print("OK", label)


admin = User(full_name="Admin Pub", phone="+2250700000199",
             email="adminpub@test.local", password_hash=hash_password("x"), role="admin")
client_user = User(full_name="Client Pub", phone="+2250700000198",
                   email="clientpub@test.local", password_hash=hash_password("x"), role="client")
db.add_all([admin, client_user])
category = db.query(Category).first() or Category(name="Test")
db.add(category)
db.flush()
product = Product(category_id=category.id, name="Produit Test",
                  description="Un téléphone performant avec une batterie longue durée. Livraison partout en Côte d'Ivoire.",
                  price_xof=50000, is_active=True)
db.add(product)
db.commit()

ha = {"Authorization": f"Bearer {create_access_token(admin.id, '', 'admin')}"}
hc = {"Authorization": f"Bearer {create_access_token(client_user.id, '', 'client')}"}
now = datetime.utcnow()
img = "/api/media/12"
partner = {"name": "Partenaire Alpha", "contact_name": "Awa", "is_active": True}
ad = {
    "partner_id": 1,
    "title": "Offre partenaire",
    "subtitle": "-20% cette semaine",
    "image_url": img,
    "cta_label": "Voir l'offre",
    "target_type": "product",
    "target_product_id": product.id,
    "is_active": True,
    "sort_order": 1,
}

# 1. Accès admin protégé
check("admin partners sans auth = 401", client.get("/api/admin/partners").status_code == 401)
check("admin ads sans auth = 401", client.get("/api/admin/ads").status_code == 401)

# 2. Partenaires
r = client.post("/api/admin/partners", headers=ha, json=partner)
check("création partenaire = 201", r.status_code == 201, )
pid = r.json()["id"]
check("doublon partenaire = 409",
      client.post("/api/admin/partners", headers=ha, json=partner).status_code == 409)
check("update partenaire = 200",
      client.put(f"/api/admin/partners/{pid}", headers=ha,
                 json={**partner, "website": "https://partenaire.ci"}).status_code == 200)

# 3. Campagnes et validation
bad = client.post("/api/admin/ads", headers=ha, json={**ad, "image_url": "javascript:alert(1)"})
check("image non autorisée = 400", bad.status_code == 400)
bad = client.post("/api/admin/ads", headers=ha, json={**ad, "target_type": "product", "target_product_id": 99999})
check("produit cible inexistant = 400", bad.status_code == 400)
bad = client.post("/api/admin/ads", headers=ha, json={
    **ad, "starts_at": (now + timedelta(days=2)).isoformat(),
    "ends_at": (now + timedelta(days=1)).isoformat()})
check("dates inversées = 400", bad.status_code == 400)

r = client.post("/api/admin/ads", headers=ha, json={
    **ad, "partner_id": pid,
    "starts_at": (now - timedelta(hours=1)).isoformat(),
    "ends_at": (now + timedelta(days=3)).isoformat()})
check("création campagne active = 201", r.status_code == 201, )
aid = r.json()["id"]
check("image absolue servie par l'API", r.json()["image_url"].endswith(img))
check("nom partenaire exposé", r.json()["partner_name"] == "Partenaire Alpha")

r = client.post("/api/admin/ads", headers=ha, json={
    **ad, "partner_id": pid, "title": "Campagne future",
    "starts_at": (now + timedelta(days=5)).isoformat()})
check("création campagne future = 201", r.status_code == 201)
future_id = r.json()["id"]

# 4. Diffusion publique filtrée
active = client.get("/api/ads/active", headers=hc)
check("ads actifs = 200", active.status_code == 200)
check("une seule campagne diffusée", [a["id"] for a in active.json()] == [aid])
check("URL image absolue", active.json()[0]["image_url"].endswith(img))

# 5. Statistiques réelles + déduplication
check("view = recorded", client.post(f"/api/ads/{aid}/view", json={"visitor_key": "tel-A"}).json()["recorded"] is True)
check("view doublon ignoré", client.post(f"/api/ads/{aid}/view", json={"visitor_key": "tel-A"}).json()["duplicate"] is True)
check("view autre visiteur comptée", client.post(f"/api/ads/{aid}/view", json={"visitor_key": "tel-B"}).json()["recorded"] is True)
check("click compté", client.post(f"/api/ads/{aid}/click", json={"visitor_key": "tel-A"}).json()["recorded"] is True)
check("click doublon ignoré", client.post(f"/api/ads/{aid}/click", json={"visitor_key": "tel-A"}).json()["duplicate"] is True)
check("campagne future non diffusée = 404",
      client.post(f"/api/ads/{future_id}/view", json={"visitor_key": "tel-A"}).status_code == 404)
board = client.get("/api/admin/ads", headers=ha).json()
mine = next(a for a in board["ads"] if a["id"] == aid)
check("stats views = 2", mine["stats"]["views"] == 2)
check("stats clicks = 1", mine["stats"]["clicks"] == 1)
check("CTR = 50.0", mine["stats"]["ctr"] == 50.0)
check("totaux cohérents", board["totals"]["views"] == 2 and board["totals"]["clicks"] == 1)

# 6. Désactivation partenaire -> retrait immédiat de la diffusion
client.put(f"/api/admin/partners/{pid}", headers=ha, json={**partner, "is_active": False})
check("partenaire inactif -> plus d'ads actifs", client.get("/api/ads/active", headers=hc).json() == [])
client.put(f"/api/admin/partners/{pid}", headers=ha, json={**partner, "is_active": True})

# 7. Description courte des produits
catalog = client.get("/api/catalog/products", headers=hc)
check("catalogue = 200", catalog.status_code == 200)
check("short_description renseignée", "batterie longue durée" in (catalog.json()[0]["short_description"] or ""))
check("short_description tronquée proprement", len(catalog.json()[0]["short_description"]) <= 131)

# 8. Suppression sécurisée
check("suppression partenaire avec campagnes = 409",
      client.delete(f"/api/admin/partners/{pid}", headers=ha).status_code == 409)
check("update campagne = 200",
      client.put(f"/api/admin/ads/{aid}", headers=ha, json={
          **ad, "partner_id": pid, "title": "Offre modifiée"}).status_code == 200)
check("delete campagne = 204",
      client.delete(f"/api/admin/ads/{aid}", headers=ha).status_code == 204)
check("delete future campagne = 204",
      client.delete(f"/api/admin/ads/{future_id}", headers=ha).status_code == 204)
check("delete partenaire = 204",
      client.delete(f"/api/admin/partners/{pid}", headers=ha).status_code == 204)

db.close()
print(f"\nTOUT OK — {len(checks)} vérifications")
