"""Upload et expédition des images (produits + photos du chat).

Stockage : fichiers persistants sous `settings.media_storage_dir`
(« {id}/original.jpg » + variantes « {id}/w640.jpg » générées à la demande),
servis publiquement via `GET /api/media/{id}`. Les anciennes images déjà en
base (blob dans `media.data`, sans `storage_path`) restent servies telles
 quelles — compatibilité ascendante.

URLs fiables : la forme canonique stockée pour un média est le **chemin
relatif** `/api/media/{id}` (jamais de scheme/host figé en base). Les
réponses API reconstruisent l'URL absolue à la volée depuis la base
publique (en-têtes `X-Forwarded-*` de Caddy, ou `PUBLIC_BASE_URL`), ce qui
corrige aussi les anciennes URLs absolues `http://…` déjà en base.
"""
import re
import os
from io import BytesIO
from pathlib import Path
from urllib.parse import urlparse

from fastapi import APIRouter, Depends, HTTPException, Request, Response, UploadFile
from PIL import Image, ImageOps
from sqlalchemy.orm import Session

# Support HEIC/HEIF (photos iPhone / certains Android) si la dépendance est
# disponible. Sans elle, on garde les formats historiques sans casser l'app.
try:  # pragma: no cover - dépend de l'environnement
    import pillow_heif

    pillow_heif.register_heif_opener()
except Exception:
    pass

from ..config import settings
from ..core.dependencies import require_admin
from ..database import get_db
from ..models import Media, User
from ..schemas import ProductOut

router = APIRouter()

MAX_W = 1600  # compression serveur : grand côté ≤1600 px
JPEG_Q = 85
# Formats acceptés (détection sur les octets réels). HEIC/HEIF est accepté
# quand le décodeur est disponible (pillow-heif) ; sinon l'upload renvoie
# une erreur claire au lieu de casser silencieusement.
ALLOWED_FORMATS = {"JPEG", "PNG", "WEBP", "HEIF", "HEIC", "MPO"}
VARIANT_WIDTHS = {"thumb": 640, "card": 320}

_MEDIA_ID_IN_PATH = re.compile(r"/api/media/(\d+)")


def _max_bytes() -> int:
    return max(1, settings.max_upload_mb) * 1024 * 1024


# ------------------------------------------------------------------ URLs
def public_base_url(request: Request | None = None) -> str:
    """Base publique (scheme://host[:port]) pour reconstruire les URLs."""
    configured = (settings.public_base_url or "").strip().rstrip("/")
    if configured:
        return configured
    if request is None:
        return ""
    proto = (request.headers.get("x-forwarded-proto") or request.url.scheme or "https")
    proto = proto.split(",")[0].strip()
    host = (request.headers.get("x-forwarded-host")
            or request.headers.get("host")
            or request.url.netloc)
    host = host.split(",")[0].strip()
    return f"{proto}://{host}" if host else ""


def media_id_of(url: str | None) -> int | None:
    """Extrait l'id média d'une URL/chemin `/api/media/{id}` (toute forme)."""
    if not url:
        return None
    m = _MEDIA_ID_IN_PATH.search(url)
    return int(m.group(1)) if m else None


def relative_media_path(url: str | None, variant: str | None = None) -> str | None:
    """Forme canonique relative `/api/media/{id}[?variant=…]` ou None si externe."""
    mid = media_id_of(url)
    if mid is None:
        return None
    if variant is None and url:
        query = urlparse(url).query
        if "variant=" in query:
            variant = query.split("variant=", 1)[1].split("&")[0] or None
    path = f"/api/media/{mid}"
    return f"{path}?variant={variant}" if variant else path


def normalize_stored_image_url(url: str | None) -> str:
    """URL à stocker en `product_images.url` : relative `/api/media/{id}`
    pour nos médias (quel que soit l'hôte/scheme reçu), inchangée sinon."""
    text = (url or "").strip()
    rel = relative_media_path(text)
    return rel if rel is not None else text


def absolutize_media_url(url: str | None, request: Request | None = None,
                         variant: str | None = None) -> str:
    """URL absolue prête à charger par les apps, reconstruite sur la base
    publique courante. Les URLs externes (hors `/api/media/`) sont inchangées."""
    text = (url or "").strip()
    if not text:
        return text
    rel = relative_media_path(text, variant=variant)
    if rel is None:
        return text
    base = public_base_url(request)
    return f"{base}{rel}" if base else rel


def short_product_description(description: str | None, fallback: str = "") -> str | None:
    """Extrait une description courte et pertinente pour une carte produit.

    Coupe proprement à la première phrase (ou à ~130 caractères sur un mot
    entier), sans jamais inventé de contenu. Renvoie None si aucune description
    exploitable : le client retombe alors sur le nom du produit.
    """
    import re
    text = re.sub(r"\s+", " ", (description or "").replace("\r", " ").replace("\n", " ")).strip()
    if not text:
        return None
    first = re.split(r"(?<=[.!?])\s+", text, maxsplit=1)[0].strip()
    candidate = first or text
    if len(candidate) <= 130:
        return candidate
    cut = candidate[:130].rsplit(" ", 1)[0].rstrip(" ,;:-")
    return (cut or candidate[:130]).rstrip(" ,;:-") + "…"


def product_out_with_media(product, request: Request | None = None) -> ProductOut:
    """ProductOut avec URLs images reconstruites (https public + miniature)."""
    out = ProductOut.model_validate(product)
    out.short_description = short_product_description(out.description)
    for image in out.images:
        mid = media_id_of(image.url)
        image.media_id = mid
        image.url = absolutize_media_url(image.url, request)
        image.thumbnail_url = absolutize_media_url(
            image.url, request, variant="thumb") if mid else image.url
    return out


# ------------------------------------------------------------------ stockage
def _storage_root() -> Path | None:
    root = Path(settings.media_storage_dir)
    try:
        root.mkdir(parents=True, exist_ok=True)
        return root if root.is_dir() else None
    except OSError:
        return None


def _media_source_bytes(media: Media) -> bytes | None:
    if media.storage_path:
        path = Path(settings.media_storage_dir) / media.storage_path
        try:
            if path.is_file():
                return path.read_bytes()
        except OSError:
            pass
    return media.data or None


def _flatten_to_rgb(img: Image.Image) -> Image.Image:
    if img.mode in ("RGBA", "LA") or (img.mode == "P" and "transparency" in img.info):
        rgba = img.convert("RGBA")
        bg = Image.new("RGB", rgba.size, (255, 255, 255))
        bg.paste(rgba, mask=rgba.split()[-1])
        return bg
    return img.convert("RGB")


def _encode_jpeg(img: Image.Image, quality: int = JPEG_Q) -> bytes:
    out = BytesIO()
    _flatten_to_rgb(img).save(out, "JPEG", quality=quality, optimize=True)
    return out.getvalue()


def store_uploaded_image(db: Session, file: UploadFile) -> Media:
    """Valide, optimise et stocke une image uploadée.

    Partagé par l'upload admin (produits) et les photos du chat (client/admin).
    L'appelant contrôle le commit (le `Media` est flushé, l'id est disponible).
    Stockage fichier persistant si possible, repli blob en base sinon.
    Formats acceptés : JPG/JPEG, PNG, WebP, HEIC/HEIF (si décodeur dispo).
    Les images sont normalisées en JPEG optimisé (orientation EXIF corrigée).
    """
    raw = file.file.read()
    if not raw:
        raise HTTPException(400, "Fichier vide")
    if len(raw) > _max_bytes():
        raise HTTPException(
            413,
            f"Image trop lourde (max {settings.max_upload_mb} Mo). "
            "Réduisez la photo ou choisissez une image plus légère.")

    # Validation du format réel (les octets, pas le nom ni le content-type).
    try:
        probe = Image.open(BytesIO(raw))
        fmt = (probe.format or "").upper()
    except Exception:
        raise HTTPException(
            415,
            "Format d'image non reconnu. Formats acceptés : JPG, PNG, WebP, HEIC. "
            "Réessayez avec une photo JPG/PNG.")
    if fmt not in ALLOWED_FORMATS:
        raise HTTPException(
            415,
            f"Format {fmt or 'inconnu'} non pris en charge. "
            "Formats acceptés : JPG, PNG, WebP, HEIC.")
    try:
        img = Image.open(BytesIO(raw))
        # Certains formats (HEIC) ne supportent pas verify() de la même façon;
        # on charge puis on normalise. exif_transpose corrige l'orientation.
        img.load()
        img = ImageOps.exif_transpose(img)
        img.thumbnail((MAX_W, MAX_W), Image.LANCZOS)
        processed = _encode_jpeg(img)
    except HTTPException:
        raise
    except Exception:
        if fmt in {"HEIF", "HEIC"}:
            raise HTTPException(
                415,
                "Photo HEIC/HEIF reçue mais le serveur ne peut pas la convertir "
                "pour le moment. Réessayez en JPG/PNG (ou activez le format "
                "compatible dans l'appareil photo).")
        raise HTTPException(
            400,
            "Fichier image illisible ou corrompu. Réessayez avec une autre photo.")

    media = Media(
        mimetype="image/jpeg", data=b"", storage_path=None,
        original_mimetype=(probe.format and Image.MIME.get(probe.format)) or file.content_type or "application/octet-stream",
        original_data=None,
    )
    db.add(media)
    db.flush()  # obtient l'id pour le chemin de stockage

    root = _storage_root()
    if root is not None:
        try:
            folder = root / str(media.id)
            folder.mkdir(parents=True, exist_ok=True)
            optimized_rel = f"{media.id}/optimized.jpg"
            source_ext = (probe.format or "bin").lower()
            original_rel = f"{media.id}/source.{source_ext}"
            # Write temporary siblings and atomically rename so GET never sees
            # a partial image if the process stops during an upload.
            for rel, content in ((optimized_rel, processed), (original_rel, raw)):
                target = root / rel
                temp = target.with_name(target.name + ".tmp")
                temp.write_bytes(content)
                os.replace(temp, target)
            media.storage_path = optimized_rel
            media.original_storage_path = original_rel
            media.data = b""
        except OSError:
            media.storage_path = None
            media.data = processed
            media.original_data = raw
    else:
        media.data = processed
        media.original_data = raw
    db.flush()
    return media


def _variant_bytes(media: Media, source: bytes, width: int) -> bytes:
    """Miniature (grand côté ≤ width) JPEG, mise en cache fichier si possible."""
    cache = None
    if media.storage_path:
        cache = (Path(settings.media_storage_dir)
                 / f"{media.id}/w{width}.jpg")
        try:
            if cache.is_file():
                return cache.read_bytes()
        except OSError:
            cache = None
    img = Image.open(BytesIO(source))
    img = ImageOps.exif_transpose(img)
    img.thumbnail((width, width), Image.LANCZOS)
    data = _encode_jpeg(img, quality=82)
    if cache is not None:
        try:
            cache.write_bytes(data)
        except OSError:
            pass
    return data


@router.post("/admin/uploads")
def upload_media(
    request: Request,
    file: UploadFile,
    db: Session = Depends(get_db),
    _: User = Depends(require_admin),
):
    """Reçoit une image (multipart), la stocke, renvoie son chemin canonique.

    `url` est relative (`/api/media/{id}`) : les apps la résolvent contre
    leur base API. `absolute_url` est fournie pour les consommateurs qui
    veulent une URL complète immédiate.
    """
    media = store_uploaded_image(db, file)
    db.commit()
    db.refresh(media)
    rel = f"/api/media/{media.id}"
    return {
        "id": media.id,
        "url": rel,
        "thumbnail_url": f"{rel}?variant=thumb",
        "absolute_url": absolutize_media_url(rel, request),
    }


@router.get("/media/{media_id}")
def get_media(media_id: int, variant: str | None = None,
              db: Session = Depends(get_db)):
    """Sert l'image optimisée, sa source (`variant=original`) ou miniature."""
    media = db.get(Media, media_id)
    if media is None:
        raise HTTPException(404, "Image introuvable")
    source = _media_source_bytes(media)
    if not source:
        raise HTTPException(404, "Image introuvable")
    immutable = bool(media.storage_path)
    cache_headers = {
        "Cache-Control": ("public, max-age=31536000, immutable" if immutable
                          else "public, max-age=86400"),
    }
    if variant is not None:
        if variant == "original":
            original = media.original_data
            if media.original_storage_path:
                try:
                    original = (Path(settings.media_storage_dir)
                                / media.original_storage_path).read_bytes()
                except OSError:
                    original = None
            if not original:
                raise HTTPException(404, "Fichier original introuvable")
            return Response(
                content=original,
                media_type=media.original_mimetype or "application/octet-stream",
                headers=cache_headers,
            )
        width = VARIANT_WIDTHS.get(variant)
        if width is None:
            raise HTTPException(400, "Variante d'image inconnue")
        try:
            data = _variant_bytes(media, source, width)
        except Exception:
            raise HTTPException(404, "Image introuvable")
        return Response(content=data, media_type="image/jpeg",
                        headers=cache_headers)
    return Response(
        content=source,
        media_type=media.mimetype or "image/jpeg",
        headers=cache_headers,
    )


MIN_COMPRESS_AT = 1200 * 1024  # on ne touche que les images ≥1,2 Mo

@router.post("/admin/compress-media")
def compress_old_media(request: Request, db: Session = Depends(get_db),
                       _: User = Depends(require_admin)):
    """Re-compresse les images volumineuses (fichier ou blob), en place."""
    medias = db.query(Media).all()
    done = skipped = 0
    before = after = 0
    root = _storage_root()
    for m in medias:
        raw = _media_source_bytes(m)
        if not raw or len(raw) < MIN_COMPRESS_AT:
            skipped += 1
            continue
        before += len(raw)
        try:
            img = Image.open(BytesIO(raw))
            img = ImageOps.exif_transpose(img)
            img.thumbnail((MAX_W, MAX_W), Image.LANCZOS)
            processed = _encode_jpeg(img)
        except Exception:
            skipped += 1
            continue
        if len(processed) >= len(raw):
            skipped += 1
            continue
        after += len(processed)
        if m.storage_path and root is not None:
            try:
                target = root / m.storage_path
                target.write_bytes(processed)
                for width in VARIANT_WIDTHS.values():
                    try:
                        (target.parent / f"w{width}.jpg").unlink(missing_ok=True)
                    except OSError:
                        pass
            except OSError:
                m.data = processed
        else:
            m.data = processed
        m.mimetype = "image/jpeg"
        done += 1
    db.commit()
    gain = (before - after) / 1048576
    base = public_base_url(request)
    return {
        "done": done, "skipped": skipped,
        "avant": before // 1048576, "après": after // 1048576,
        "gain_Mo": round(gain, 1),
        "revalidate": f"{base}/api/catalog/products?limit=1" if base else None,
    }
