"""Upload de médias (photos produits) et expédition des fichiers.

Vercel ne garantit pas de stockage persistant sur disque : les images uploadées
par l'admin sont donc stockées en base et servies via GET /api/media/{id}.
"""
from io import BytesIO

from fastapi import APIRouter, Depends, HTTPException, Request, Response, UploadFile
from PIL import Image, ImageOps
from sqlalchemy.orm import Session

from ..core.dependencies import require_admin
from ..database import get_db
from ..models import Media, User

router = APIRouter()

MAX_UPLOAD = 6 * 1024 * 1024  # ~6 Mo (limite Vercel : 4,5 Mo de corps de requête)

MAX_W = 1600  # compression serveur : grand côté ≤1600 px
JPEG_Q = 85   # qualité JPEG : ~25× plus léger que l'original sans perte visible


def store_uploaded_image(db: Session, file: UploadFile) -> Media:
    """Valide/compresse une image uploadée et la stocke en base.

    Partagé par l'upload admin (produits) et les photos du chat (client/admin).
    L'appelant contrôle le commit (le `Media` est flushé, l'id est disponible).
    """
    data = file.file.read()
    if not data:
        raise HTTPException(400, "Fichier vide")
    if len(data) > MAX_UPLOAD:
        raise HTTPException(413, "Image trop lourde (max ~5 Mo) — réduis la photo")
    content_type = file.content_type
    try:
        img = Image.open(BytesIO(data))
        img = ImageOps.exif_transpose(img)
        img.thumbnail((MAX_W, MAX_W), Image.LANCZOS)
        out = BytesIO()
        if img.mode in ("RGBA", "P", "LA"):
            bg = Image.new("RGB", img.size, (255, 255, 255))
            bg.paste(img, mask=img.split()[-1])
            img = bg
        img.convert("RGB").save(out, "JPEG", quality=JPEG_Q, optimize=True)
        if len(out.getvalue()) < len(data):
            data = out.getvalue()
            content_type = "image/jpeg"
    except Exception:
        pass
    media = Media(mimetype=content_type or "image/jpeg", data=data)
    db.add(media)
    db.flush()
    return media


@router.post("/admin/uploads")
def upload_media(
    request: Request,
    file: UploadFile,
    db: Session = Depends(get_db),
    _: User = Depends(require_admin),
):
    """Reçoit une image (multipart), la stocke en base, renvoie son URL."""
    media = store_uploaded_image(db, file)
    db.commit()
    db.refresh(media)
    base = str(request.base_url).rstrip("/")
    return {"id": media.id, "url": f"{base}/api/media/{media.id}"}


@router.get("/media/{media_id}")
def get_media(media_id: int, db: Session = Depends(get_db)):
    """Sert l'image (utilisée par les API produits — publique)."""
    media = db.get(Media, media_id)
    if media is None:
        raise HTTPException(404, "Image introuvable")
    return Response(
        content=media.data,
        media_type=media.mimetype,
        headers={"Cache-Control": "public, max-age=86400"},
    )

MIN_COMPRESS_AT = 1200 * 1024  # on ne touche que les blobs > 1,2 Mo (les petites restent)

@router.post("/admin/compress-media")
def compress_old_media(request: Request, db: Session = Depends(get_db),
                       _: User = Depends(require_admin)):
    """Migration admin : re-compresse TOUTES les images déjà stockées en base
    (≥1,2 Mo) à 1600 px / JPEG q85, en une passe. Idempotent."""
    medias = db.query(Media).all()
    done = skipped = 0
    before = after = 0
    for m in medias:
        if m.mimetype and "image" not in m.mimetype:
            skipped += 1
            continue
        raw = m.data or b""
        if len(raw) < MIN_COMPRESS_AT:
            skipped += 1
            continue
        before += len(raw)
        try:
            img = Image.open(BytesIO(raw))
            img = ImageOps.exif_transpose(img)
            img.thumbnail((MAX_W, MAX_W), Image.LANCZOS)
            out = BytesIO()
            img.convert("RGB").save(out, "JPEG", quality=JPEG_Q, optimize=True)
        except Exception:
            skipped += 1
            continue
        after += len(out.getvalue())
        m.data = out.getvalue()
        m.mimetype = "image/jpeg"
        done += 1
    db.commit()
    gain = (before - after) / 1048576
    return {
        "done": done, "skipped": skipped,
        "avant": before // 1048576, "après": after // 1048576,
        "gain_Mo": round(gain, 1),
        "revalidate": f"{str(request.base_url).rstrip('/')}/api/catalog/products?limit=1"
    }


@router.get("/media/{media_id}")
def get_media(media_id: int, db: Session = Depends(get_db)):
    """Sert l'image (utilisée par les API produits — publique)."""
    media = db.get(Media, media_id)
    if media is None:
        raise HTTPException(404, "Image introuvable")
    return Response(
        content=media.data,
        media_type=media.mimetype,
        headers={"Cache-Control": "public, max-age=86400"},
    )
