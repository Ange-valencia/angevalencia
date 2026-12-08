#!/usr/bin/env python3
"""Synchronise les sous-domaines DuckDNS AngeValencia avec l'IP publique.

Le jeton n'est JAMAIS passé en argument, ni affiché, ni journalisé : il est
lu dans un fichier root:root 600 dont le chemin est DUCKDNS_TOKEN_FILE
(défaut : /etc/angevalencia/duckdns.token). La sortie ne contient que des
noms de domaine, des IP et des statuts.

Installé sur le serveur sous /usr/local/bin/angevalencia-duckdns-sync et
lancé par angevalencia-duckdns.timer (au démarrage puis toutes les 5 min).
"""
import os
import socket
import sys
import time
import urllib.request

DOMAINS = ("angevalencia-client", "angevalencia-admin")
TOKEN_FILE = os.environ.get("DUCKDNS_TOKEN_FILE",
                           "/etc/angevalencia/duckdns.token")
IP_CHECK_URL = "https://api.ipify.org"


def log(message: str) -> None:
    print(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {message}", flush=True)


def read_token() -> str:
    try:
        with open(TOKEN_FILE, encoding="utf-8") as handle:
            return handle.read().strip()
    except FileNotFoundError:
        return ""
    except OSError as exc:
        log(f"Jeton illisible dans {TOKEN_FILE} : {exc}")
        return ""


def public_ip() -> str | None:
    try:
        with urllib.request.urlopen(IP_CHECK_URL, timeout=10) as response:
            return response.read().decode().strip()
    except Exception:
        return None


def update(token: str) -> str:
    # L'URL contient le jeton : elle n'est jamais journalisée. Sans paramètre
    # ip=, DuckDNS enregistre l'IP source de la requête (le serveur).
    url = ("https://www.duckdns.org/update?domains="
           + ",".join(DOMAINS) + "&token=" + token)
    try:
        with urllib.request.urlopen(url, timeout=15) as response:
            return response.read().decode().strip()
    except Exception as exc:  # message sans URL ni jeton
        return f"ERREUR ({type(exc).__name__})"


def main() -> int:
    token = read_token()
    if not token:
        log(f"Aucun jeton DuckDNS dans {TOKEN_FILE} : rien à faire.")
        return 0

    result = update(token)
    if result != "OK":
        log(f"Mise à jour DuckDNS échouée : {result}")
        return 1

    ip = public_ip()
    synced = True
    for name in DOMAINS:
        fqdn = f"{name}.duckdns.org"
        try:
            resolved = sorted({entry[4][0] for entry in
                               socket.getaddrinfo(fqdn, None, socket.AF_INET)})
        except socket.gaierror:
            resolved = []
        if not resolved:
            log(f"{fqdn} : pas encore de réponse DNS (propagation en cours).")
            synced = False
        elif ip and ip not in resolved:
            log(f"{fqdn} : résout {', '.join(resolved)} ≠ IP publique {ip}.")
            synced = False
        else:
            log(f"{fqdn} : synchronisé ({', '.join(resolved)}).")
    return 0 if synced else 1


if __name__ == "__main__":
    sys.exit(main())
