"""Espace publicitaire partenaires (accueil client + administration).

- Diffusion publique limitée aux campagnes actives ET dans leur fenêtre
  `[starts_at, ends_at]` ET dont le partenaire est actif.
- Statistiques réelles de visibilité / clics, dédupliquées par visiteur et
  par jour quand le client fournit une clé de visiteur stable.
- Aucune publicité n'est créée automatiquement : tout est piloté par l'admin.
"""
import re
import uuid
from datetime import datetime, timezone
from urllib.parse import urlparse

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import func
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.dependencies import require_admin
from ..database import get_db
from ..models import AdCampaign, AdEvent, Partner, Product
from ..schemas import (AdCampaignIn, AdEventIn, AdOut, AdStatsOut,
                       PartnerIn, PartnerOut)
from .uploads import absolutize_media_url, normalize_stored_image_url

router = APIRouter()

_VISITOR_KEY = re.compile(r"[^A-Za-z0-9_-]")
_MEDIA_PATH = re.compile(r"^/api/media/\d+(\?variant=(thumb|card|original))?$")


def _now() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _naive_utc(value: datetime | None) -> datetime | None:
    if value is None:
        return None
    if value.tzinfo is not None:
        return value.astimezone(timezone.utc).replace(tzinfo=None)
    return value


def _valid_url(url: str, *, allow_media_path: bool = False) -> str:
    text = (url or "").strip()
    if allow_media_path and _MEDIA_PATH.match(text):
        return text
    parsed = urlparse(text)
    if parsed.scheme in ("http", "https") and parsed.netloc:
        return text
    raise HTTPException(
        400,
        "URL invalide : utilisez une image envoyée au serveur ou une adresse https://…",
    )


def _validate_campaign(data: AdCampaignIn, db: Session) -> None:
    _valid_url(data.image_url, allow_media_path=True)
    if data.partner_id is not None and db.get(Partner, data.partner_id) is None:
        raise HTTPException(404, "Partenaire introuvable")
    starts = _naive_utc(data.starts_at)
    ends = _naive_utc(data.ends_at)
    if starts is not None and ends is not None and starts >= ends:
        raise HTTPException(400, "La date de fin doit être postérieure à la date de début")
    if data.target_type == "product":
        if data.target_product_id is None or db.get(Product, data.target_product_id) is None:
            raise HTTPException(400, "Sélectionnez un produit existant pour cette publicité")
    elif data.target_type == "url":
        _valid_url(data.target_url or "")
    else:
        data.target_product_id = None
        data.target_url = None


def _stats_map(db: Session, campaign_ids: list[int]) -> dict[int, AdStatsOut]:
    if not campaign_ids:
        return {}
    rows = (db.query(AdEvent.campaign_id, AdEvent.event_type, func.count(AdEvent.id))
            .filter(AdEvent.campaign_id.in_(campaign_ids))
            .group_by(AdEvent.campaign_id, AdEvent.event_type).all())
    result = {cid: {"views": 0, "clicks": 0} for cid in campaign_ids}
    for cid, kind, count in rows:
        if cid in result and kind in ("view", "click"):
            result[cid][f"{kind}s"] = int(count)
    return {
        cid: AdStatsOut(
            views=v["views"],
            clicks=v["clicks"],
            ctr=round(100.0 * v["clicks"] / v["views"], 1) if v["views"] else 0.0,
        )
        for cid, v in result.items()
    }


def _ad_out(campaign: AdCampaign, request, stats: AdStatsOut | None = None,
            *, absolute: bool) -> AdOut:
    partner = campaign.partner
    image = (absolutize_media_url(campaign.image_url, request)
             if absolute else campaign.image_url)
    logo = None
    if partner and partner.logo_url:
        logo = (absolutize_media_url(partner.logo_url, request)
                if absolute else partner.logo_url)
    out = AdOut.model_validate(campaign, from_attributes=True)
    out.image_url = image
    out.partner_name = partner.name if partner else "Partenaire"
    out.partner_is_active = bool(partner.is_active) if partner else False
    out.partner_logo_url = logo
    out.stats = stats or AdStatsOut()
    return out


def _active_query(db: Session):
    now = _now()
    return (db.query(AdCampaign)
            .join(Partner, Partner.id == AdCampaign.partner_id)
            .filter(AdCampaign.is_active == True,  # noqa: E712
                    Partner.is_active == True,     # noqa: E712
                    (AdCampaign.starts_at.is_(None)) | (AdCampaign.starts_at <= now),
                    (AdCampaign.ends_at.is_(None)) | (AdCampaign.ends_at >= now)))


# ---------------------------------------------------------------- public (client)
@router.get("/ads/active", response_model=list[AdOut])
def list_active_ads(request: Request,
                    db: Session = Depends(get_db)):
    """Campagnes actuellement diffusables sur l'accueil, avec leurs statistiques."""
    campaigns = (_active_query(db)
                 .order_by(AdCampaign.sort_order, AdCampaign.id.desc()).all())
    stats = _stats_map(db, [c.id for c in campaigns])
    return [_ad_out(c, request, stats.get(c.id), absolute=True) for c in campaigns]


@router.post("/ads/{campaign_id}/{event_type}")
def record_ad_event(campaign_id: int, event_type: str,
                    data: AdEventIn | None = None,
                    db: Session = Depends(get_db)):
    """Enregistre une visibilité (`view`) ou un clic (`click`) réel."""
    if event_type not in ("view", "click"):
        raise HTTPException(404, "Événement inconnu")
    campaign = _active_query(db).filter(AdCampaign.id == campaign_id).first()
    if campaign is None:
        raise HTTPException(404, "Publicité non diffusée")
    raw = (data.visitor_key if data else None) or ""
    key = _VISITOR_KEY.sub("", raw.strip())[:80] or uuid.uuid4().hex[:24]
    event = AdEvent(
        campaign_id=campaign.id,
        event_type=event_type,
        visitor_key=key,
        event_date=_now().strftime("%Y-%m-%d"),
    )
    db.add(event)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()  # déjà compté pour ce visiteur aujourd'hui
        return {"recorded": False, "duplicate": True}
    return {"recorded": True, "duplicate": False}


# ---------------------------------------------------------------- administration
@router.get("/admin/partners", response_model=list[PartnerOut])
def admin_list_partners(db: Session = Depends(get_db),
                        _=Depends(require_admin)):
    return db.query(Partner).order_by(Partner.id.desc()).all()


@router.post("/admin/partners", response_model=PartnerOut, status_code=201)
def admin_create_partner(data: PartnerIn, db: Session = Depends(get_db),
                         _=Depends(require_admin)):
    name = data.name.strip()
    if db.query(Partner).filter(func.lower(Partner.name) == name.lower()).first():
        raise HTTPException(409, "Ce partenaire existe déjà")
    if data.logo_url:
        data.logo_url = normalize_stored_image_url(_valid_url(data.logo_url, allow_media_path=True))
    if data.website:
        data.website = _valid_url(data.website)
    values = data.model_dump(exclude_unset=True)
    values["name"] = name
    partner = Partner(**values)
    db.add(partner)
    db.commit()
    db.refresh(partner)
    return partner


@router.put("/admin/partners/{partner_id}", response_model=PartnerOut)
def admin_update_partner(partner_id: int, data: PartnerIn,
                         db: Session = Depends(get_db),
                         _=Depends(require_admin)):
    partner = db.get(Partner, partner_id)
    if partner is None:
        raise HTTPException(404, "Partenaire introuvable")
    values = data.model_dump(exclude_unset=True)
    if "name" in values:
        values["name"] = values["name"].strip()
        clash = db.query(Partner).filter(
            func.lower(Partner.name) == values["name"].lower(),
            Partner.id != partner_id).first()
        if clash:
            raise HTTPException(409, "Ce partenaire existe déjà")
    if values.get("logo_url"):
        values["logo_url"] = normalize_stored_image_url(_valid_url(values["logo_url"], allow_media_path=True))
    if values.get("website"):
        values["website"] = _valid_url(values["website"])
    for key, value in values.items():
        setattr(partner, key, value)
    db.commit()
    db.refresh(partner)
    return partner


@router.delete("/admin/partners/{partner_id}", status_code=204)
def admin_delete_partner(partner_id: int, db: Session = Depends(get_db),
                         _=Depends(require_admin)):
    partner = db.get(Partner, partner_id)
    if partner is None:
        raise HTTPException(404, "Partenaire introuvable")
    if db.query(AdCampaign).filter(AdCampaign.partner_id == partner_id).first():
        raise HTTPException(409, "Supprimez d'abord les publicités de ce partenaire")
    db.delete(partner)
    db.commit()
    return None


@router.get("/admin/ads")
def admin_list_ads(request: Request,
                   db: Session = Depends(get_db),
                   _=Depends(require_admin)):
    """Campagnes, partenaires et performances (visibilités, clics, CTR)."""
    campaigns = db.query(AdCampaign).order_by(
        AdCampaign.sort_order, AdCampaign.id.desc()).all()
    stats = _stats_map(db, [c.id for c in campaigns])
    partners = db.query(Partner).order_by(Partner.id.desc()).all()
    now = _now()
    total_views = sum(s.views for s in stats.values())
    total_clicks = sum(s.clicks for s in stats.values())
    return {
        "ads": [_ad_out(c, request, stats.get(c.id), absolute=True) for c in campaigns],
        "partners": [PartnerOut.model_validate(p) for p in partners],
        "totals": {
            "campaigns": len(campaigns),
            "active": sum(
                1 for c in campaigns
                if c.is_active and (c.partner and c.partner.is_active)
                and (c.starts_at is None or c.starts_at <= now)
                and (c.ends_at is None or c.ends_at >= now)
            ),
            "partners": len(partners),
            "views": total_views,
            "clicks": total_clicks,
            "ctr": round(100.0 * total_clicks / total_views, 1) if total_views else 0.0,
        },
    }


@router.post("/admin/ads", response_model=AdOut, status_code=201)
def admin_create_ad(data: AdCampaignIn, request: Request,
                    db: Session = Depends(get_db),
                    _=Depends(require_admin)):
    _validate_campaign(data, db)
    values = data.model_dump()
    values["starts_at"] = _naive_utc(values["starts_at"])
    values["ends_at"] = _naive_utc(values["ends_at"])
    values["image_url"] = normalize_stored_image_url(values["image_url"].strip())
    campaign = AdCampaign(**values)
    db.add(campaign)
    db.commit()
    db.refresh(campaign)
    return _ad_out(campaign, request, absolute=True)


@router.put("/admin/ads/{campaign_id}", response_model=AdOut)
def admin_update_ad(campaign_id: int, data: AdCampaignIn,
                    request: Request,
                    db: Session = Depends(get_db),
                    _=Depends(require_admin)):
    campaign = db.get(AdCampaign, campaign_id)
    if campaign is None:
        raise HTTPException(404, "Publicité introuvable")
    _validate_campaign(data, db)
    values = data.model_dump()
    values["starts_at"] = _naive_utc(values["starts_at"])
    values["ends_at"] = _naive_utc(values["ends_at"])
    values["image_url"] = normalize_stored_image_url(values["image_url"].strip())
    for key, value in values.items():
        setattr(campaign, key, value)
    db.commit()
    db.refresh(campaign)
    stats = _stats_map(db, [campaign.id])
    return _ad_out(campaign, request, stats.get(campaign.id), absolute=True)


@router.delete("/admin/ads/{campaign_id}", status_code=204)
def admin_delete_ad(campaign_id: int, db: Session = Depends(get_db),
                    _=Depends(require_admin)):
    campaign = db.get(AdCampaign, campaign_id)
    if campaign is None:
        raise HTTPException(404, "Publicité introuvable")
    db.delete(campaign)
    db.commit()
    return None
