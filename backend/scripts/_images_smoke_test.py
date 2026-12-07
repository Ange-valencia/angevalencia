"""Smoke test du système d'images produits (base + stockage temporaires).

Lancer depuis backend/ :  .venv/bin/python scripts/_images_smoke_test.py
Vérifie : validation JPG/PNG/WebP, rejet des autres formats, stockage
fichier persistant, URLs relatives canoniques, reconstruction HTTPS à la
sérialisation (en-têtes forwarded), miniatures, compatibilité anciennes
URLs figées en base.
"""
import os
import random
import sys
import tempfile
from io import BytesIO

DB = os.path.join(tempfile.gettempdir(), "av_images_test.db")
MEDIA_DIR = os.path.join(tempfile.gettempdir(), "av_images_media_test")
if os.path.exists(DB):
    os.unlink(DB)
os.environ["DATABASE_URL"] = f"sqlite:///{DB}"
os.environ["MEDIA_STORAGE_DIR"] = MEDIA_DIR
os.environ["MAX_UPLOAD_MB"] = "1"  # petit plafond pour tester le 413
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from fastapi.testclient import TestClient  # noqa: E402
from PIL import Image  # noqa: E402

from app.core.security import create_access_token, hash_password  # noqa: E402
from app.database import SessionLocal  # noqa: E402
import app.main as main_module  # noqa: E402,F401
from app.models import Category, Media, Product, ProductImage, User  # noqa: E402


def ok(cond, label):
    assert cond, label
    print("OK", label)


http = TestClient(main_module.app)
db = SessionLocal()
admin = User(full_name="Admin Images", phone="+2250700000101",
             password_hash=hash_password("x"), role="admin")
client = User(full_name="Client Images", phone="+2250700000102",
              password_hash=hash_password("x"), role="client")
db.add_all([admin, client])
db.flush()
cat = db.query(Category).filter(Category.name == "Mode").first() or Category(
    name="Mode", icon="checkroom", is_active=True)
db.add(cat)
db.commit()
admin_id, client_id, cat_id = admin.id, client.id, cat.id
db.close()

HM = {"Authorization": f"Bearer {create_access_token(admin_id, '', 'admin')}"}
HA = {"Authorization": f"Bearer {create_access_token(client_id, '', 'client')}"}
FWD = {"X-Forwarded-Proto": "https", "X-Forwarded-Host": "public.test"}


def _png(size=(900, 700), color=(245, 124, 0)):
    buf = BytesIO()
    Image.new("RGB", size, color).save(buf, "PNG")
    return buf.getvalue()


def _upload(data, filename, ctype="image/png"):
    return http.post("/api/admin/uploads",
                     files={"file": (filename, data, ctype)}, headers=HM)


# --- upload PNG (avec alpha) : stockage fichier, URL relative canonique
buf = BytesIO()
Image.new("RGBA", (900, 700), (10, 20, 30, 128)).save(buf, "PNG")
r = _upload(buf.getvalue(), "photo.png")
assert r.status_code == 200, r.text
payload = r.json()
media_id = payload["id"]
ok(payload["url"] == f"/api/media/{media_id}",
   "upload : URL canonique relative /api/media/{id}")

db = SessionLocal()
media = db.get(Media, media_id)
ok(media.storage_path == f"{media_id}/original.jpg",
   "upload : storage_path fichier persistant")
ok(not media.data, "upload : octets NON stockés en base (data vide)")
file_path = os.path.join(MEDIA_DIR, media.storage_path)
ok(os.path.isfile(file_path) and os.path.getsize(file_path) > 0,
   "upload : fichier présent sur le disque")
db.close()

# --- lecture + variantes miniature
r = http.get(f"/api/media/{media_id}")
ok(r.status_code == 200 and r.headers["content-type"] == "image/jpeg",
   "GET original : image/jpeg optimisée")
ok(r.content == open(file_path, "rb").read(),
   "GET original : octets identiques au fichier stocké")
r = http.get(f"/api/media/{media_id}?variant=thumb")
thumb = Image.open(BytesIO(r.content))
ok(r.status_code == 200 and max(thumb.size) <= 640,
   f"GET ?variant=thumb : miniature ≤640px ({thumb.size})")
r = http.get(f"/api/media/{media_id}?variant=card")
card = Image.open(BytesIO(r.content))
ok(r.status_code == 200 and max(card.size) <= 320,
   f"GET ?variant=card : miniature ≤320px ({card.size})")
r = http.get(f"/api/media/{media_id}?variant=xxx")
ok(r.status_code == 400, "variante inconnue rejetée (400)")

# --- WebP accepté
buf = BytesIO()
Image.new("RGB", (300, 300), (0, 128, 0)).save(buf, "WEBP")
r = _upload(buf.getvalue(), "photo.webp", "image/webp")
ok(r.status_code == 200, f"upload WebP accepté ({r.status_code})")

# --- GIF / texte / corrompu rejetés
buf = BytesIO()
Image.new("RGB", (10, 10)).save(buf, "GIF")
r = _upload(buf.getvalue(), "anim.gif", "image/gif")
ok(r.status_code == 415, "upload GIF rejeté (415)")
r = _upload(b"ceci n'est pas une image", "photo.jpg", "image/jpeg")
ok(r.status_code == 415, "fichier non-image rejeté (415)")
r = _upload(b"\xff\xd8\xff\xe0corrompu", "photo.jpg", "image/jpeg")
ok(r.status_code in (400, 415), "JPEG corrompu rejeté")

# --- trop lourd (plafond de test = 1 Mo)
random.seed(42)
big = Image.new("RGB", (1200, 1200))
big.putdata([(random.randrange(256), random.randrange(256),
              random.randrange(256)) for _ in range(1200 * 1200)])
buf = BytesIO()
big.save(buf, "PNG")
assert len(buf.getvalue()) > 1024 * 1024
r = _upload(buf.getvalue(), "grosse.png")
ok(r.status_code == 413, "fichier au-dessus de MAX_UPLOAD_MB rejeté (413)")

# --- produit : normalisation des URLs stockées + reconstruction HTTPS
r = http.post("/api/admin/products", json={
    "category_id": cat_id, "name": "Produit Images Test", "price_xof": 5000,
    "is_active": True, "stock_tracking": False,
    "images": [
        f"http://angevalencia-api:8000/api/media/{media_id}",
        f"/api/media/{media_id}",
        "https://example.com/photo-externe.jpg",
    ],
}, headers=HM)
assert r.status_code == 200, r.text
product_id = r.json()["id"]
db = SessionLocal()
stored = [i.url for i in db.query(ProductImage)
          .filter(ProductImage.product_id == product_id)
          .order_by(ProductImage.position).all()]
db.close()
ok(stored == [f"/api/media/{media_id}", "https://example.com/photo-externe.jpg"],
   f"produit : URLs médias canonisées relatives + externe inchangée + dédup ({stored})")

r = http.get("/api/catalog/products?q=Produit%20Images%20Test",
             headers={**HA, **FWD})
must = r.json()
img = must[0]["images"][0]
ok(img["url"] == f"https://public.test/api/media/{media_id}",
   "catalogue : URL reconstruite en https public (forwarded proto/host)")
ok(img["thumbnail_url"] == f"https://public.test/api/media/{media_id}?variant=thumb",
   "catalogue : thumbnail_url reconstruite")
ok(img["media_id"] == media_id, "catalogue : media_id exposé")

# --- ancienne URL figée en base : la sérialisation la répare à la volée
db = SessionLocal()
legacy = Product(name="Produit Legacy", price_xof=1000, is_active=True,
                 delivery_delay_text="3 jours")
db.add(legacy)
db.flush()
db.add(ProductImage(product_id=legacy.id,
                    url=f"http://ancien-hote:8000/api/media/{media_id}",
                    position=0))
db.commit()
db.close()
r = http.get("/api/catalog/products?q=Produit%20Legacy", headers={**HA, **FWD})
img = r.json()[0]["images"][0]
ok(img["url"] == f"https://public.test/api/media/{media_id}",
   "legacy : ancienne URL http figée reconstruite en https à la lecture")

# --- fonction de normalisation bootstrap (nettoyage des lignes existantes)
from app.bootstrap import _normalize_stored_media_urls  # noqa: E402

db = SessionLocal()
_normalize_stored_media_urls(db)
db.commit()
row = (db.query(ProductImage)
       .filter(ProductImage.url.like("%ancien-hote%")).first())
ok(row is None, "legacy : _normalize_stored_media_urls canonise la base")
db.close()

print("\nTOUS LES TESTS IMAGES SONT OK")
