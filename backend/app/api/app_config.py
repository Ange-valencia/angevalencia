from fastapi import APIRouter, Response
import json
import os
from typing import Any

router = APIRouter()

DEFAULT_CONFIG: dict[str, Any] = {
    "version": 1,
    "client": {
        "remote_ui": {
            "enabled": False,
            "url": "https://2-29-14-242.sslip.io/web/client/",
            "version": "0.0.0",
            "min_shell_version_code": 9,
            "fallback_to_native": True,
        }
    },
    "admin": {
        "remote_ui": {
            "enabled": False,
            "url": "https://2-29-14-242.sslip.io/web/admin/",
            "version": "0.0.0",
            "min_shell_version_code": 9,
            "fallback_to_native": True,
        }
    },
}


def _config_path() -> str:
    explicit = os.environ.get("APP_CONFIG_PATH")
    if explicit:
        return explicit
    if os.path.isdir("/data"):
        return "/data/app_config.json"
    return os.path.join(os.getcwd(), "app_config.json")


def _merge(base: dict[str, Any], override: dict[str, Any]) -> dict[str, Any]:
    """Fusionne la configuration lue avec les valeurs par défaut.

    Permet de déployer un fichier partiel sans casser les clés manquantes.
    """
    result = dict(base)
    for key, value in override.items():
        if isinstance(value, dict) and isinstance(result.get(key), dict):
            result[key] = _merge(result[key], value)
        else:
            result[key] = value
    return result


def load_config() -> dict[str, Any]:
    path = _config_path()
    if not os.path.exists(path):
        return DEFAULT_CONFIG
    try:
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
        if not isinstance(data, dict):
            return DEFAULT_CONFIG
        return _merge(DEFAULT_CONFIG, data)
    except Exception:
        return DEFAULT_CONFIG


@router.get("/app-config")
def app_config(response: Response):
    """Configuration distante des applications (UI web, bascules, versions).

    Le shell natif interroge cet endpoint au démarrage et à chaque reprise.
    Il peut ainsi activer/désactiver l'interface web distante sans reconstruire
    ni republier d'APK.
    """
    response.headers["Cache-Control"] = "no-store, max-age=0"
    return load_config()
