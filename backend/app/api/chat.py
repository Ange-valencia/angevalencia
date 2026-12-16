"""Messagerie écrite client <-> boutique + robot de communication.

Routage :
- client : `/api/chat/...`           (`require_client`)
- admin  : `/api/admin/chat/...`     (`require_admin`)

Communication 100 % écrite : aucun appel vocal/vidéo n'est exposé ici.

Temps réel : le projet fonctionne historiquement en interrogation
(polling) côté applications ; les endpoints `?after_id=` permettent aux
écrans de ne récupérer que les nouveaux messages toutes les quelques
secondes, ce qui donne un chat quasi instantané sans rupture de session.
"""
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Query, Request, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy import or_
from sqlalchemy.orm import Session

from ..chat.robot import (assistant_ai_ready, build_order_text, generate_reply,
                          get_robot_config, greeting_text, RobotReply)
from ..core.dependencies import require_admin, require_client
from ..database import get_db
from ..models import (CONVERSATION_MODES, ChatMessage, ChatRobotConfig,
                      Conversation, Media, Notification, Order, Product, User)
from .uploads import public_base_url, store_uploaded_image

router = APIRouter()        # client, monté sur /api/chat
admin_router = APIRouter()  # admin, monté sur /api/admin/chat

_ROBOT_NAME = "Assistant Angevalencia"
_TEAM_NAME = "Équipe AngeValencia"


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(dt: datetime | None) -> str | None:
    return dt.isoformat() if dt is not None else None


# ------------------------------------------------------------------ schémas
class CreateConversationIn(BaseModel):
    subject: str | None = Field(default=None, max_length=200)
    initial_message: str | None = Field(default=None, max_length=4000)
    product_id: int | None = None
    order_id: int | None = None


class SendMessageIn(BaseModel):
    body: str = Field(default="", max_length=4000)
    media_id: int | None = None


class ModeIn(BaseModel):
    mode: str


class RobotConfigIn(BaseModel):
    enabled: bool | None = None
    default_mode: str | None = None
    greeting: str | None = Field(default=None, max_length=1000)


class RobotToggleIn(BaseModel):
    enabled: bool


class RobotActionIn(BaseModel):
    action: str
    message: str | None = Field(default=None, max_length=4000)
    order_id: int | None = None


class DraftApproveIn(BaseModel):
    body: str | None = Field(default=None, max_length=4000)


# ------------------------------------------------------------------ helpers
def _base(request: Request) -> str:
    return public_base_url(request) or str(request.base_url).rstrip("/")


def _sender_name(msg: ChatMessage) -> str:
    if msg.sender_type == "robot":
        return _ROBOT_NAME
    if msg.sender_type == "system":
        return "AngeValencia"
    if msg.sender is not None:
        return msg.sender.full_name
    return _TEAM_NAME if msg.sender_type == "admin" else "Client"


def _msg_out(msg: ChatMessage, base: str) -> dict:
    return {
        "id": msg.id,
        "conversation_id": msg.conversation_id,
        "sender_type": msg.sender_type,
        "sender_id": msg.sender_id,
        "sender_name": _sender_name(msg),
        "body": msg.body or "",
        "media_id": msg.media_id,
        "media_url": (f"{base}/api/media/{msg.media_id}" if msg.media_id else None),
        "kind": msg.kind,
        "intent": msg.intent,
        "status": msg.status,
        "delivered_at": _iso(msg.delivered_at),
        "read_at": _iso(msg.read_at),
        "created_at": _iso(msg.created_at),
        "updated_at": _iso(msg.updated_at),
    }


def _unread_counts(db: Session, conversation_id: int) -> tuple[int, int, int]:
    """(non lus côté client, non lus côté admin, brouillons robot en attente)."""
    base_q = db.query(ChatMessage).filter(
        ChatMessage.conversation_id == conversation_id,
        ChatMessage.status == "sent", ChatMessage.read_at.is_(None))
    for_client = base_q.filter(ChatMessage.sender_type.in_(("admin", "robot"))).count()
    for_admin = base_q.filter(ChatMessage.sender_type == "client").count()
    drafts = (db.query(ChatMessage)
              .filter(ChatMessage.conversation_id == conversation_id,
                      ChatMessage.status == "draft").count())
    return for_client, for_admin, drafts


def _effective_mode(db: Session, conv: Conversation) -> str:
    cfg = get_robot_config(db)
    if not cfg.enabled:
        return "human"  # robot coupé globalement : seul l'admin répond
    return conv.mode if conv.mode in CONVERSATION_MODES else "robot"


def _conv_out(db: Session, conv: Conversation, base: str,
              admin_view: bool = False) -> dict:
    cfg = get_robot_config(db)
    unread_client, unread_admin, drafts = _unread_counts(db, conv.id)
    last = (db.query(ChatMessage)
            .filter(ChatMessage.conversation_id == conv.id,
                    ChatMessage.status == "sent",
                    ChatMessage.sender_type != "system")
            .order_by(ChatMessage.id.desc()).first())
    if last is None:
        last = (db.query(ChatMessage)
                .filter(ChatMessage.conversation_id == conv.id,
                        ChatMessage.status == "sent")
                .order_by(ChatMessage.id.desc()).first())
    out = {
        "id": conv.id,
        "client_id": conv.client_id,
        "subject": conv.subject,
        "status": conv.status,
        "mode": conv.mode,
        "effective_mode": _effective_mode(db, conv),
        "robot_global_enabled": cfg.enabled,
        "needs_human": bool(conv.needs_human),
        "handoff_requested_at": _iso(conv.handoff_requested_at),
        "context_product_id": conv.context_product_id,
        "context_order_id": conv.context_order_id,
        "context_product_name": (conv.context_product.name
                                 if conv.context_product else None),
        "context_order_code": (conv.context_order.code
                               if conv.context_order else None),
        "last_message_at": _iso(conv.last_message_at),
        "closed_at": _iso(conv.closed_at),
        "created_at": _iso(conv.created_at),
        "updated_at": _iso(conv.updated_at),
        "unread_for_client": unread_client,
        "unread_for_admin": unread_admin,
        "pending_drafts": drafts,
        "is_pending_for_admin": bool(
            conv.status == "open" and (conv.needs_human or unread_admin > 0)),
        "last_message": (_msg_out(last, base) if last else None),
    }
    if admin_view and conv.client is not None:
        out["client"] = {
            "id": conv.client.id,
            "full_name": conv.client.full_name,
            "phone": conv.client.phone,
            "email": conv.client.email,
        }
    return out


def _sent_messages(db: Session, conv: Conversation, base: str,
                   after_id: int = 0, limit: int = 200) -> list[dict]:
    q = (db.query(ChatMessage)
         .filter(ChatMessage.conversation_id == conv.id,
                 ChatMessage.status == "sent"))
    if after_id:
        q = q.filter(ChatMessage.id > after_id)
    rows = q.order_by(ChatMessage.id.asc()).limit(max(1, min(limit, 500))).all()
    return [_msg_out(m, base) for m in rows]


def _draft_messages(db: Session, conv: Conversation, base: str) -> list[dict]:
    rows = (db.query(ChatMessage)
            .filter(ChatMessage.conversation_id == conv.id,
                    ChatMessage.status == "draft")
            .order_by(ChatMessage.id.asc()).all())
    return [_msg_out(m, base) for m in rows]


def _client_payload(db: Session, conv: Conversation, base: str) -> dict:
    return {"conversation": _conv_out(db, conv, base, admin_view=False),
            "messages": _sent_messages(db, conv, base)}


def _admin_payload(db: Session, conv: Conversation, base: str,
                   created: ChatMessage | None = None) -> dict:
    payload = {"conversation": _conv_out(db, conv, base, admin_view=True),
               "messages": _sent_messages(db, conv, base),
               "drafts": _draft_messages(db, conv, base)}
    if created is not None:
        payload["created_message"] = _msg_out(created, base)
    return payload


def _get_client_conversation(db: Session, conversation_id: int,
                             user: User) -> Conversation:
    conv = db.get(Conversation, conversation_id)
    if conv is None or conv.client_id != user.id:
        raise HTTPException(404, "Conversation introuvable")
    return conv


def _get_any_conversation(db: Session, conversation_id: int) -> Conversation:
    conv = db.get(Conversation, conversation_id)
    if conv is None:
        raise HTTPException(404, "Conversation introuvable")
    return conv


def _add_message(db: Session, conv: Conversation, sender_type: str,
                 sender_id: int | None, body: str, media_id: int | None = None,
                 kind: str = "chat", intent: str | None = None,
                 status: str = "sent") -> ChatMessage:
    now = _now()
    msg = ChatMessage(
        conversation_id=conv.id, sender_type=sender_type, sender_id=sender_id,
        body=body or "", media_id=media_id, kind=kind, intent=intent,
        status=status, created_at=now, updated_at=now)
    db.add(msg)
    db.flush()
    conv.last_message_at = now
    conv.updated_at = now
    return msg


def _notify_client(db: Session, conv: Conversation, title: str, body: str) -> None:
    db.add(Notification(
        user_id=conv.client_id, order_id=conv.context_order_id,
        type="chat_message", title=title, body=(body or "")[:300] or None))


def _notify_admins(db: Session, conv: Conversation, preview: str) -> None:
    client = conv.client
    name = client.full_name if client else "Un client"
    for admin in db.query(User).filter(User.role == "admin").all():
        db.add(Notification(
            user_id=admin.id, order_id=conv.context_order_id,
            type="chat_message_admin", title="Nouveau message Assistance",
            body=f"{name} : {preview}"[:300]))


def _mark_delivered(db: Session, conv: Conversation, recipient: str) -> None:
    types = ("admin", "robot") if recipient == "client" else ("client",)
    now = _now()
    rows = (db.query(ChatMessage)
            .filter(ChatMessage.conversation_id == conv.id,
                    ChatMessage.status == "sent",
                    ChatMessage.sender_type.in_(types),
                    ChatMessage.delivered_at.is_(None)).all())
    for row in rows:
        row.delivered_at = now


def _mark_read(db: Session, conv: Conversation, recipient: str) -> None:
    types = ("admin", "robot") if recipient == "client" else ("client",)
    now = _now()
    rows = (db.query(ChatMessage)
            .filter(ChatMessage.conversation_id == conv.id,
                    ChatMessage.status == "sent",
                    ChatMessage.sender_type.in_(types),
                    ChatMessage.read_at.is_(None)).all())
    for row in rows:
        row.read_at = now
        if row.delivered_at is None:
            row.delivered_at = now


def _apply_robot_handoff(conv: Conversation, reply: RobotReply) -> None:
    """Conséquences d'un transfert détecté par le robot."""
    if not reply.needs_human:
        return
    conv.needs_human = True
    if reply.intent == "handoff_request":
        conv.handoff_requested_at = _now()
        conv.mode = "human"
    elif reply.intent in ("problem_handoff", "fallback_handoff"):
        conv.mode = "human"
    # photo_received : needs_human suffit — le robot ne répondra plus tant
    # que l'admin n'a pas repris la main (mode ou réponse manuelle).


def _robot_send_or_draft(db: Session, conv: Conversation, reply: RobotReply,
                         as_draft: bool) -> ChatMessage:
    msg = _add_message(
        db, conv, "robot", None, reply.text, kind="chat",
        intent=reply.intent, status="draft" if as_draft else "sent")
    if not as_draft:
        _notify_client(db, conv, "Réponse Assistance Angevalencia", reply.text)
    _apply_robot_handoff(conv, reply)
    return msg


def _process_client_message(db: Session, conv: Conversation,
                            msg: ChatMessage) -> ChatMessage | None:
    """Applique les règles de mode après un message du client."""
    conv.status = "open"
    conv.closed_at = None
    cfg = get_robot_config(db)
    if not cfg.enabled or conv.mode == "human":
        conv.needs_human = True  # en attente d'une réponse humaine
        return None
    if conv.needs_human:
        return None  # transfert en cours : le robot se tait
    reply = generate_reply(db, conv, msg.body or "",
                           has_media=msg.media_id is not None)
    return _robot_send_or_draft(db, conv, reply, as_draft=(conv.mode == "assistance"))


def _validate_media(db: Session, media_id: int | None) -> None:
    if media_id is not None and db.get(Media, media_id) is None:
        raise HTTPException(404, "Photo introuvable")


def _validate_send(body: str, media_id: int | None) -> str:
    text = (body or "").strip()
    if not text and media_id is None:
        raise HTTPException(400, "Écrivez un message ou joignez une photo")
    return text


# ================================================================== CLIENT
@router.get("/conversations")
def list_conversations(request: Request, user: User = Depends(require_client),
                       db: Session = Depends(get_db)):
    convs = (db.query(Conversation)
             .filter(Conversation.client_id == user.id)
             .order_by(Conversation.id.desc()).all())
    base = _base(request)
    return [_conv_out(db, c, base) for c in convs]


@router.post("/conversations")
def create_conversation(data: CreateConversationIn, request: Request,
                        user: User = Depends(require_client),
                        db: Session = Depends(get_db)):
    cfg = get_robot_config(db)
    product = None
    order = None
    if data.product_id:
        product = db.get(Product, data.product_id)
        if product is None or not product.is_active:
            raise HTTPException(404, "Produit introuvable")
    if data.order_id:
        order = db.get(Order, data.order_id)
        if order is None or order.user_id != user.id:
            raise HTTPException(404, "Commande introuvable")

    subject = (data.subject or "").strip() or None
    if subject is None and product is not None:
        subject = f"Question sur {product.name}"
    if subject is None and order is not None:
        subject = f"Question sur la commande {order.code}"

    default_mode = cfg.default_mode if cfg.default_mode in CONVERSATION_MODES else "robot"
    conv = Conversation(
        client_id=user.id, subject=subject, status="open", mode=default_mode,
        context_product_id=(product.id if product else None),
        context_order_id=(order.id if order else None))
    db.add(conv)
    db.flush()

    initial = (data.initial_message or "").strip()
    if initial:
        msg = _add_message(db, conv, "client", user.id, initial)
        _process_client_message(db, conv, msg)
        _notify_admins(db, conv, initial)
    elif cfg.enabled and default_mode in ("robot", "assistance"):
        if product is not None:
            reply = generate_reply(db, conv, product.name)
            _robot_send_or_draft(db, conv, reply,
                                 as_draft=(default_mode == "assistance"))
        elif order is not None:
            reply = generate_reply(db, conv, order.code or "")
            _robot_send_or_draft(db, conv, reply,
                                 as_draft=(default_mode == "assistance"))
        else:
            reply = RobotReply(text=greeting_text(db, conv), intent="greeting")
            _robot_send_or_draft(db, conv, reply,
                                 as_draft=(default_mode == "assistance"))
    db.commit()
    db.refresh(conv)
    return _client_payload(db, conv, _base(request))


@router.get("/conversations/{conversation_id}")
def get_conversation(conversation_id: int, request: Request,
                     user: User = Depends(require_client),
                     db: Session = Depends(get_db)):
    conv = _get_client_conversation(db, conversation_id, user)
    _mark_delivered(db, conv, "client")
    db.commit()
    db.refresh(conv)
    return _client_payload(db, conv, _base(request))


@router.get("/conversations/{conversation_id}/messages")
def list_messages(conversation_id: int, request: Request,
                  after_id: int = Query(default=0, ge=0),
                  limit: int = Query(default=200, le=500),
                  user: User = Depends(require_client),
                  db: Session = Depends(get_db)):
    conv = _get_client_conversation(db, conversation_id, user)
    _mark_delivered(db, conv, "client")
    db.commit()
    return _sent_messages(db, conv, _base(request), after_id=after_id, limit=limit)


@router.post("/conversations/{conversation_id}/messages")
def send_message(conversation_id: int, data: SendMessageIn, request: Request,
                 user: User = Depends(require_client),
                 db: Session = Depends(get_db)):
    conv = _get_client_conversation(db, conversation_id, user)
    text = _validate_send(data.body, data.media_id)
    _validate_media(db, data.media_id)
    msg = _add_message(db, conv, "client", user.id, text,
                       media_id=data.media_id,
                       kind="photo" if data.media_id else "chat")
    _process_client_message(db, conv, msg)
    _notify_admins(db, conv, text or "Photo envoyée")
    db.commit()
    db.refresh(conv)
    return _client_payload(db, conv, _base(request))


@router.post("/conversations/{conversation_id}/read")
def mark_conversation_read(conversation_id: int, request: Request,
                           user: User = Depends(require_client),
                           db: Session = Depends(get_db)):
    conv = _get_client_conversation(db, conversation_id, user)
    _mark_read(db, conv, "client")
    db.commit()
    db.refresh(conv)
    return _client_payload(db, conv, _base(request))


@router.post("/conversations/{conversation_id}/request-admin")
def request_admin(conversation_id: int, request: Request,
                  user: User = Depends(require_client),
                  db: Session = Depends(get_db)):
    conv = _get_client_conversation(db, conversation_id, user)
    conv.mode = "human"
    conv.needs_human = True
    conv.handoff_requested_at = _now()
    conv.status = "open"
    conv.closed_at = None
    _add_message(db, conv, "system", None,
                 "Vous avez demandé à parler à un administrateur. "
                 "Un membre de l'équipe vous répondra ici, par écrit.",
                 kind="handoff")
    _notify_admins(db, conv, "Le client demande un administrateur")
    db.commit()
    db.refresh(conv)
    return _client_payload(db, conv, _base(request))


@router.post("/conversations/{conversation_id}/close")
def close_conversation(conversation_id: int, request: Request,
                       user: User = Depends(require_client),
                       db: Session = Depends(get_db)):
    conv = _get_client_conversation(db, conversation_id, user)
    conv.status = "closed"
    conv.closed_at = _now()
    _add_message(db, conv, "system", None, "Conversation fermée.", kind="system")
    db.commit()
    db.refresh(conv)
    return _client_payload(db, conv, _base(request))


@router.post("/conversations/{conversation_id}/reopen")
def reopen_conversation(conversation_id: int, request: Request,
                        user: User = Depends(require_client),
                        db: Session = Depends(get_db)):
    conv = _get_client_conversation(db, conversation_id, user)
    conv.status = "open"
    conv.closed_at = None
    db.commit()
    db.refresh(conv)
    return _client_payload(db, conv, _base(request))


@router.post("/upload")
def upload_chat_photo(request: Request, file: UploadFile,
                      db: Session = Depends(get_db),
                      _: User = Depends(require_client)):
    """Photo jointe à un message client (même pipeline que les uploads admin)."""
    media = store_uploaded_image(db, file)
    db.commit()
    db.refresh(media)
    return {"id": media.id, "url": f"/api/media/{media.id}",
            "absolute_url": f"{_base(request)}/api/media/{media.id}"}


# ================================================================== ADMIN
def _config_out(db: Session) -> dict:
    cfg = get_robot_config(db)
    return {
        "enabled": bool(cfg.enabled),
        "default_mode": cfg.default_mode,
        "greeting": cfg.greeting or greeting_text(db, _GreetingStub()),
        "greeting_is_default": cfg.greeting is None,
        "generative_ai_configured": assistant_ai_ready(),
        "updated_at": _iso(cfg.updated_at),
    }


class _GreetingStub:
    client = None


def _set_mode(db: Session, conv: Conversation, mode: str) -> None:
    if mode not in CONVERSATION_MODES:
        raise HTTPException(400, "Mode invalide (human, robot ou assistance)")
    changed = conv.mode != mode
    conv.mode = mode
    conv.needs_human = False
    if mode != "human":
        conv.handoff_requested_at = None
    if changed:
        texts = {
            "human": "L'administrateur a repris la conversation : "
                     "le robot ne répond plus automatiquement.",
            "robot": "Le robot reprend la conversation.",
            "assistance": "Mode assistance : le robot prépare les réponses, "
                          "l'administrateur valide leur envoi.",
        }
        _add_message(db, conv, "system", None, texts[mode], kind="mode")


@admin_router.get("/conversations")
def admin_list_conversations(request: Request, q: str | None = None,
                             status: str | None = None, mode: str | None = None,
                             limit: int = Query(default=100, le=500),
                             offset: int = Query(default=0, ge=0),
                             admin: User = Depends(require_admin),
                             db: Session = Depends(get_db)):
    query = (db.query(Conversation)
             .join(User, User.id == Conversation.client_id)
             .order_by(Conversation.id.desc()))
    if q:
        like = f"%{q.strip()}%"
        query = query.filter(or_(
            User.full_name.ilike(like), User.phone.ilike(like),
            User.email.ilike(like), Conversation.subject.ilike(like)))
    convs = query.all()
    base = _base(request)
    items = []
    for conv in convs:
        out = _conv_out(db, conv, base, admin_view=True)
        if mode and conv.mode != mode:
            continue
        if status:
            pending = out["is_pending_for_admin"]
            ok = {
                "pending": pending,
                "unread": out["unread_for_admin"] > 0 and conv.status == "open",
                "waiting_client": out["unread_for_client"] > 0 and conv.status == "open",
                "open": conv.status == "open",
                "closed": conv.status == "closed",
                "needs_human": bool(conv.needs_human),
            }.get(status)
            if ok is None:
                raise HTTPException(400, "Filtre de statut invalide")
            if not ok:
                continue
        items.append(out)
    total = len(items)
    return {"total": total, "items": items[offset:offset + limit]}


@admin_router.get("/conversations/{conversation_id}")
def admin_get_conversation(conversation_id: int, request: Request,
                           admin: User = Depends(require_admin),
                           db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    _mark_delivered(db, conv, "admin")
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request))


@admin_router.get("/conversations/{conversation_id}/messages")
def admin_list_messages(conversation_id: int, request: Request,
                        after_id: int = Query(default=0, ge=0),
                        limit: int = Query(default=200, le=500),
                        admin: User = Depends(require_admin),
                        db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    _mark_delivered(db, conv, "admin")
    db.commit()
    return _sent_messages(db, conv, _base(request), after_id=after_id, limit=limit)


@admin_router.get("/conversations/{conversation_id}/drafts")
def admin_list_drafts(conversation_id: int, request: Request,
                      admin: User = Depends(require_admin),
                      db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    return _draft_messages(db, conv, _base(request))


@admin_router.post("/conversations/{conversation_id}/messages")
def admin_send_message(conversation_id: int, data: SendMessageIn, request: Request,
                       admin: User = Depends(require_admin),
                       db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    text = _validate_send(data.body, data.media_id)
    _validate_media(db, data.media_id)
    if conv.mode == "robot":
        # Répondre personnellement = reprise immédiate du contrôle.
        _set_mode(db, conv, "human")
    conv.needs_human = False
    conv.status = "open"
    conv.closed_at = None
    msg = _add_message(db, conv, "admin", admin.id, text,
                       media_id=data.media_id,
                       kind="photo" if data.media_id else "chat")
    _notify_client(db, conv, "Réponse de l'équipe AngeValencia",
                   text or "Photo envoyée")
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request), created=msg)


@admin_router.post("/conversations/{conversation_id}/read")
def admin_mark_read(conversation_id: int, request: Request,
                    admin: User = Depends(require_admin),
                    db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    _mark_read(db, conv, "admin")
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request))


@admin_router.post("/conversations/{conversation_id}/mode")
def admin_set_mode(conversation_id: int, data: ModeIn, request: Request,
                   admin: User = Depends(require_admin),
                   db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    _set_mode(db, conv, data.mode)
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request))


@admin_router.post("/conversations/{conversation_id}/robot/stop")
def admin_stop_robot(conversation_id: int, request: Request,
                     admin: User = Depends(require_admin),
                     db: Session = Depends(get_db)):
    """Interruption immédiate : le robot cesse de répondre dans cette conversation."""
    conv = _get_any_conversation(db, conversation_id)
    _set_mode(db, conv, "human")
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request))


def _require_robot_enabled(db: Session) -> ChatRobotConfig:
    cfg = get_robot_config(db)
    if not cfg.enabled:
        raise HTTPException(409, "Le robot est désactivé globalement "
                                 "(Centre de communication → robot). "
                                 "Réactivez-le pour lui confier une action.")
    return cfg


def _latest_client_message(db: Session, conv: Conversation) -> ChatMessage | None:
    return (db.query(ChatMessage)
            .filter(ChatMessage.conversation_id == conv.id,
                    ChatMessage.status == "sent",
                    ChatMessage.sender_type == "client")
            .order_by(ChatMessage.id.desc()).first())


def _robot_answer_latest(db: Session, conv: Conversation) -> ChatMessage:
    latest = _latest_client_message(db, conv)
    if latest is None:
        raise HTTPException(400, "Aucun message du client à traiter pour le moment")
    reply = generate_reply(db, conv, latest.body or "",
                           has_media=latest.media_id is not None)
    # En mode assistance, même une demande admin passe par la validation.
    return _robot_send_or_draft(db, conv, reply, as_draft=(conv.mode == "assistance"))


@admin_router.post("/conversations/{conversation_id}/robot/reply-now")
def admin_robot_reply_now(conversation_id: int, request: Request,
                          admin: User = Depends(require_admin),
                          db: Session = Depends(get_db)):
    _require_robot_enabled(db)
    conv = _get_any_conversation(db, conversation_id)
    created = _robot_answer_latest(db, conv)
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request), created=created)


@admin_router.post("/conversations/{conversation_id}/robot-actions")
def admin_robot_action(conversation_id: int, data: RobotActionIn, request: Request,
                       admin: User = Depends(require_admin),
                       db: Session = Depends(get_db)):
    """Actions SORTANTES du robot : uniquement sur ordre explicite de l'admin.

    - contact_client : le robot contacte CE client (message fourni ou accueil) ;
    - transmit_info  : transmet exactement l'information dictée par l'admin ;
    - track_order    : envoie le vrai suivi d'une commande du client ;
    - answer_questions : le robot répond à la dernière question du client.
    Aucune diffusion spontanée à la clientèle n'existe dans cette API.
    """
    _require_robot_enabled(db)
    conv = _get_any_conversation(db, conversation_id)
    action = (data.action or "").strip()
    created: ChatMessage
    if action == "answer_questions":
        created = _robot_answer_latest(db, conv)
    elif action == "transmit_info":
        text = (data.message or "").strip()
        if not text:
            raise HTTPException(400, "Écrivez l'information à transmettre")
        created = _add_message(db, conv, "robot", None, text, intent="admin_transmit")
        _notify_client(db, conv, "Message de l'équipe AngeValencia", text)
    elif action == "contact_client":
        text = (data.message or "").strip()
        if not text:
            first = ""
            if conv.client is not None and conv.client.full_name:
                first = conv.client.full_name.strip().split()[0]
            text = (f"Bonjour {first}, ".replace("Bonjour , ", "Bonjour ")
                    + "l'équipe AngeValencia vous contacte au sujet de votre "
                      "demande. Nous restons à votre écoute ici même, par écrit.")
        created = _add_message(db, conv, "robot", None, text, intent="admin_contact")
        _notify_client(db, conv, "Message de l'équipe AngeValencia", text)
    elif action == "track_order":
        order = None
        if data.order_id:
            order = db.get(Order, data.order_id)
            if order is None or order.user_id != conv.client_id:
                raise HTTPException(404, "Commande introuvable pour ce client")
        elif conv.context_order_id:
            cand = db.get(Order, conv.context_order_id)
            if cand is not None and cand.user_id == conv.client_id:
                order = cand
        if order is None:
            order = (db.query(Order).filter(Order.user_id == conv.client_id)
                     .order_by(Order.id.desc()).first())
        if order is None:
            raise HTTPException(400, "Ce client n'a aucune commande à suivre")
        conv.context_order_id = order.id
        created = _add_message(db, conv, "robot", None,
                               build_order_text(db, order), intent="admin_track_order")
        _notify_client(db, conv, "Suivi de votre commande", created.body)
    else:
        raise HTTPException(400, "Action robot inconnue "
                                 "(contact_client, transmit_info, track_order, answer_questions)")
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request), created=created)


@admin_router.post("/conversations/{conversation_id}/drafts/{message_id}/approve")
def admin_approve_draft(conversation_id: int, message_id: int,
                        data: DraftApproveIn, request: Request,
                        admin: User = Depends(require_admin),
                        db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    msg = db.get(ChatMessage, message_id)
    if msg is None or msg.conversation_id != conv.id or msg.status != "draft":
        raise HTTPException(404, "Brouillon introuvable")
    edited = (data.body or "").strip()
    if edited:
        msg.body = edited
    msg.status = "sent"
    msg.updated_at = _now()
    conv.needs_human = False
    conv.last_message_at = msg.updated_at
    _notify_client(db, conv, "Réponse Assistance Angevalencia", msg.body)
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request), created=msg)


@admin_router.post("/conversations/{conversation_id}/drafts/{message_id}/reject")
def admin_reject_draft(conversation_id: int, message_id: int, request: Request,
                       admin: User = Depends(require_admin),
                       db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    msg = db.get(ChatMessage, message_id)
    if msg is None or msg.conversation_id != conv.id or msg.status != "draft":
        raise HTTPException(404, "Brouillon introuvable")
    msg.status = "discarded"
    msg.updated_at = _now()
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request))


@admin_router.post("/conversations/{conversation_id}/close")
def admin_close_conversation(conversation_id: int, request: Request,
                             admin: User = Depends(require_admin),
                             db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    conv.status = "closed"
    conv.closed_at = _now()
    _add_message(db, conv, "system", None, "Conversation fermée par l'équipe.",
                 kind="system")
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request))


@admin_router.post("/conversations/{conversation_id}/reopen")
def admin_reopen_conversation(conversation_id: int, request: Request,
                              admin: User = Depends(require_admin),
                              db: Session = Depends(get_db)):
    conv = _get_any_conversation(db, conversation_id)
    conv.status = "open"
    conv.closed_at = None
    db.commit()
    db.refresh(conv)
    return _admin_payload(db, conv, _base(request))


@admin_router.post("/upload")
def admin_upload_chat_photo(request: Request, file: UploadFile,
                            db: Session = Depends(get_db),
                            _: User = Depends(require_admin)):
    media = store_uploaded_image(db, file)
    db.commit()
    db.refresh(media)
    return {"id": media.id, "url": f"/api/media/{media.id}",
            "absolute_url": f"{_base(request)}/api/media/{media.id}"}


@admin_router.get("/robot-config")
def admin_get_robot_config(admin: User = Depends(require_admin),
                           db: Session = Depends(get_db)):
    return _config_out(db)


@admin_router.put("/robot-config")
def admin_update_robot_config(data: RobotConfigIn,
                              admin: User = Depends(require_admin),
                              db: Session = Depends(get_db)):
    cfg = get_robot_config(db)
    if data.default_mode is not None:
        if data.default_mode not in CONVERSATION_MODES:
            raise HTTPException(400, "Mode par défaut invalide")
        cfg.default_mode = data.default_mode
    if data.enabled is not None:
        cfg.enabled = data.enabled
    if data.greeting is not None:
        cfg.greeting = data.greeting.strip() or None
    cfg.updated_by_id = admin.id
    db.commit()
    db.refresh(cfg)
    return _config_out(db)


@admin_router.post("/robot/toggle")
def admin_toggle_robot(data: RobotToggleIn,
                       admin: User = Depends(require_admin),
                       db: Session = Depends(get_db)):
    cfg = get_robot_config(db)
    cfg.enabled = data.enabled
    cfg.updated_by_id = admin.id
    db.commit()
    db.refresh(cfg)
    return _config_out(db)


def _day_of(dt: datetime | None):
    if dt is None:
        return None
    if dt.tzinfo is not None:
        return dt.astimezone(timezone.utc).date()
    return dt.date()


@admin_router.get("/stats")
def admin_chat_stats(admin: User = Depends(require_admin),
                     db: Session = Depends(get_db)):
    from datetime import date as _date
    today = _date.today()
    convs = db.query(Conversation).all()
    messages = db.query(ChatMessage).filter(ChatMessage.status == "sent").all()
    by_mode = {"human": 0, "robot": 0, "assistance": 0}
    for c in convs:
        if c.mode in by_mode:
            by_mode[c.mode] += 1
    pending = 0
    for c in convs:
        if c.status != "open":
            continue
        _, unread_admin, _ = _unread_counts(db, c.id)
        if c.needs_human or unread_admin > 0:
            pending += 1
    cfg = get_robot_config(db)
    return {
        "robot_enabled": bool(cfg.enabled),
        "default_mode": cfg.default_mode,
        "total_conversations": len(convs),
        "open_conversations": sum(1 for c in convs if c.status == "open"),
        "closed_conversations": sum(1 for c in convs if c.status == "closed"),
        "pending_conversations": pending,
        "needs_human_conversations": sum(1 for c in convs if c.needs_human),
        "conversations_today": sum(1 for c in convs if _day_of(c.created_at) == today),
        "by_mode": by_mode,
        "unread_for_admin": sum(1 for m in messages
                                if m.sender_type == "client" and m.read_at is None),
        "unread_for_client": sum(1 for m in messages
                                 if m.sender_type in ("admin", "robot") and m.read_at is None),
        "pending_drafts": (db.query(ChatMessage)
                           .filter(ChatMessage.status == "draft").count()),
        "messages_today": sum(1 for m in messages if _day_of(m.created_at) == today),
        "robot_messages_today": sum(1 for m in messages
                                     if m.sender_type == "robot" and _day_of(m.created_at) == today),
        "admin_messages_today": sum(1 for m in messages
                                     if m.sender_type == "admin" and _day_of(m.created_at) == today),
        "client_messages_today": sum(1 for m in messages
                                      if m.sender_type == "client" and _day_of(m.created_at) == today),
    }
