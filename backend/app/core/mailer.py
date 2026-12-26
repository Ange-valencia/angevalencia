"""Envoi d'e-mails transactionnels via l'API Brevo.

La clé API est lue uniquement depuis la variable d'environnement
BREVO_API_KEY (fichier .env du serveur, non versionné). Elle n'est jamais
journalisée, renvoyée par l'API, ni incluse dans un APK.
"""
import json
import socket
import urllib.error
import urllib.request

from ..config import settings


class MailerError(RuntimeError):
    """Erreur d'envoi (configuration absente ou API Brevo injoignable)."""


def is_configured() -> bool:
    return bool(settings.brevo_api_key and settings.brevo_sender_email)


def _ipv4_getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
    """Force IPv4 (contournement blocage TLS IPv6 vers api.brevo.com)."""
    return socket._orig_getaddrinfo(host, port, socket.AF_INET, type, proto, flags)


def send_email(to: str, subject: str, text: str) -> None:
    if not is_configured():
        raise MailerError("Envoi d'e-mail non configuré sur le serveur")

    payload = {
        "sender": {
            "email": settings.brevo_sender_email,
            "name": settings.brevo_sender_name,
        },
        "to": [{"email": to}],
        "subject": subject,
        "textContent": text,
    }
    request = urllib.request.Request(
        settings.brevo_api_url,
        data=json.dumps(payload).encode("utf-8"),
        method="POST",
        headers={
            "accept": "application/json",
            "content-type": "application/json",
            "api-key": settings.brevo_api_key,
        },
    )

    # Force IPv4 uniquement pendant l'appel (évite blocage TLS IPv6).
    if not hasattr(socket, "_orig_getaddrinfo"):
        socket._orig_getaddrinfo = socket.getaddrinfo
    socket.getaddrinfo = _ipv4_getaddrinfo
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            response.read()
    except urllib.error.HTTPError as exc:
        # On ne relaie jamais les en-têtes ni la clé : uniquement un code
        # HTTP générique et le message d'erreur Brevo (sans secret).
        detail = exc.read().decode("utf-8", errors="replace")[:300]
        raise MailerError(
            f"Brevo a refusé l'envoi (HTTP {exc.code}): {detail}") from None
    except Exception as exc:
        raise MailerError(f"Échec de l'envoi Brevo: {exc}") from None
    finally:
        socket.getaddrinfo = socket._orig_getaddrinfo
