"""Test contrôlé de synchronisation administration -> client.

Base et stockage d'images temporaires : aucun produit réel n'est touché.

Lancer depuis backend/ :  .venv/bin/python scripts/_sync_smoke_test.py

Vérifie de bout en bout via l'API HTTP réelle :
- téléversement d'une image par l'admin, produit créé avec cette image ;
- apparition immédiate dans le catalogue client (nom, prix, image) ;
- service de l'image (original + miniature) ;
- modification du prix par l'admin -> nouvelle valeur côté client ;
- suppression du produit -> disparu du catalogue client ;
- le produit « réel » existant reste intact.
"""
import os
import sys
import tempfile
from io import BytesIO

DB = os.path.join(tempfile.gettempdir(), "av_sync_test.db")
MEDIA_DIR = os.path.join(tempfile.gettempdir(), "av_sync_media_test")
if os.path.exists(DB):
    os.unlink(DB)
os.environ["DATABASE_URL"] = f"sqlite:///{DB}"
os.environ["MEDIA_STORAGE_DIR"] = MEDIA_DIR
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from fastapi.testclient import TestClient  # noqa: E402
from PIL import Image  # noqa: E402

from app.core.security import create_access_token, hash_password  # noqa: E402
from app.database import SessionLocal  # noqa: E402
import app.main as main_module  # noqa: E402,F401
from app.models import Category, Product, User  # noqa: E402


def ok(cond, label):
    assert cond, label
    print("OK", label)


http = TestClient(main_module.app)
db = SessionLocal()
admin = User(full_name="Admin Synchro", phone="+2250700000201",
             password_hash=hash_password("x"), role="admin")
client = User(full_name="Client Synchro", phone="+2250700000202",
              password_hash=hash_password("x"), role="client")
db.add_all([admin, client])
db.flush()
cat = db.query(Category).filter(Category.name == "Mode").first() or Category(
    name="Mode", icon="checkroom", is_active=True)
db.add(cat)
db.flush()
real = Product(category_id=cat.id, name="Produit Réel Existant",
               price_xof=9999, is_active=True, delivery_delay_text="3 jours")
db.add(real)
db.commit()
admin_id, client_id, cat_id, real_id = admin.id, client.id, cat.id, real.id
db.close()

HM = {"Authorization": f"Bearer {create_access_token(admin_id, '', 'admin')}"}
HC = {"Authorization": f"Bearer {create_access_token(client_id, '', 'client')}"}
FWD = {"X-Forwarded-Proto": "https", "X-Forwarded-Host": "public.test"}

# --- 1. L'admin téléverse une vraie image PNG
buf = BytesIO()
Image.new("RGB", (800, 600), (245, 124, 0)).save(buf, "PNG")
r = http.post("/api/admin/uploads",
              files={"file": ("test.png", buf.getvalue(), "image/png")},
              headers=HM)
assert r.status_code == 200, r.text
media_id = r.json()["id"]
ok(True, f"admin : image téléversée (media {media_id})")

# --- 2. L'admin crée un produit avec cette image
payload = {
    "category_id": cat_id, "name": "Produit Synchro Test",
    "description": "Produit créé par le test de synchronisation.",
    "price_xof": 1000, "delivery_delay_text": "3 jours",
    "is_active": True, "stock_tracking": False,
    "images": [f"/api/media/{media_id}"],
}
r = http.post("/api/admin/products", json=payload, headers=HM)
assert r.status_code == 200, r.text
product_id = r.json()["id"]
ok(True, f"admin : produit créé (id {product_id})")

# --- 3. Le client le voit immédiatement dans son catalogue
r = http.get("/api/catalog/products?q=Produit%20Synchro%20Test",
             headers={**HC, **FWD})
assert r.status_code == 200, r.text
found = r.json()
assert len(found) == 1, found
p = found[0]
assert p["id"] == product_id and p["price_xof"] == 1000, p
assert p["images"] and p["images"][0]["media_id"] == media_id, p["images"]
ok(True, "client : produit visible avec son image (prix 1000)")

# --- 4. L'image est réellement servie (original + miniature)
r = http.get(f"/api/media/{media_id}")
assert r.status_code == 200 and r.headers["content-type"] == "image/jpeg", r.status_code
ok(True, f"image servie : original {len(r.content)} octets")
r = http.get(f"/api/media/{media_id}?variant=thumb")
thumb = Image.open(BytesIO(r.content))
assert r.status_code == 200 and max(thumb.size) <= 640, thumb.size
ok(True, f"image servie : miniature {thumb.size}")

# --- 5. L'admin modifie le prix -> le client voit la nouvelle valeur
payload["price_xof"] = 2500
r = http.put(f"/api/admin/products/{product_id}", json=payload, headers=HM)
assert r.status_code == 200 and r.json()["price_xof"] == 2500, r.text
r = http.get("/api/catalog/products?q=Produit%20Synchro%20Test",
             headers={**HC, **FWD})
assert r.json()[0]["price_xof"] == 2500, r.json()
ok(True, "client : prix modifié par l'admin visible (1000 -> 2500)")

# --- 6. Suppression du produit de test
r = http.delete(f"/api/admin/products/{product_id}", headers=HM)
assert r.status_code == 204, r.text
r = http.get("/api/catalog/products?q=Produit%20Synchro%20Test",
             headers={**HC, **FWD})
assert r.json() == [], r.json()
r = http.get("/api/admin/products", headers=HM)
assert all(item["id"] != product_id for item in r.json()), r.json()
ok(True, "admin : produit de test supprimé (absent admin + client)")

# --- 7. Le produit réel n'a jamais été touché
db = SessionLocal()
real = db.get(Product, real_id)
assert real is not None and real.price_xof == 9999 and real.name == "Produit Réel Existant"
db.close()
r = http.get("/api/catalog/products?q=Produit%20R%C3%A9el%20Existant",
             headers={**HC, **FWD})
assert len(r.json()) == 1 and r.json()[0]["id"] == real_id, r.json()
ok(True, "produit réel intact (admin + client)")

print("\nTOUS LES TESTS DE SYNCHRONISATION SONT OK")
