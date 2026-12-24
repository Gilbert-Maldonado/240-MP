#!/usr/bin/env python3
"""
Idempotent Spotify setup & configuration script for 240-MP.

Safe to re-run anytime: detects existing auth tokens, standby title, and custom
standby image, and lets you keep or update each setting independently.

Writes ONLY to your local 240-MP data directory
(~/.local/share/240-MP/ on Linux, ~/Library/Application Support/240-MP/ on macOS)
— never inside the git repository. Auth file is created atomically with 0600
(owner-only) permissions.

Uses Python 3 standard library only (no pip installs required).
"""

import base64
import getpass
import json
import os
import platform
import secrets
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

REDIRECT_URI = "http://127.0.0.1:8888/callback"
SCOPE = "user-read-currently-playing"
AUTH_URL = "https://accounts.spotify.com/authorize"
TOKEN_URL = "https://accounts.spotify.com/api/token"
MODULE_ID = "com.240mp.spotify"
STANDBY_IMAGE_EXTS = (".png", ".jpg", ".jpeg", ".webp")


def default_data_root() -> str:
    env = os.environ.get("DATA_ROOT")
    if env:
        return env
    if platform.system() == "Darwin":
        return os.path.expanduser("~/Library/Application Support/240-MP")
    xdg = os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share"))
    return os.path.join(xdg, "240-MP")


def mask_id(val: str) -> str:
    if len(val) <= 8:
        return "****"
    return f"{val[:4]}...{val[-4:]}"


def load_json_file(path: str) -> dict:
    if not os.path.exists(path):
        return {}
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
            return data if isinstance(data, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def find_existing_standby_image(data_root: str) -> str:
    for ext in STANDBY_IMAGE_EXTS:
        candidate = os.path.join(data_root, f"spotify_standby{ext}")
        if os.path.exists(candidate):
            return candidate
    return ""


def remove_existing_standby_images(data_root: str) -> None:
    for ext in STANDBY_IMAGE_EXTS:
        candidate = os.path.join(data_root, f"spotify_standby{ext}")
        if os.path.exists(candidate):
            os.remove(candidate)


def exchange_code(client_id: str, client_secret: str, code: str) -> dict:
    basic = base64.b64encode(f"{client_id}:{client_secret}".encode("utf-8")).decode("ascii")
    body = urllib.parse.urlencode({
        "grant_type": "authorization_code",
        "code": code,
        "redirect_uri": REDIRECT_URI,
    }).encode("utf-8")

    req = urllib.request.Request(
        TOKEN_URL,
        data=body,
        headers={
            "Authorization": f"Basic {basic}",
            "Content-Type": "application/x-www-form-urlencoded",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"Spotify token exchange failed (HTTP {exc.code}): {detail}") from exc


def configure_auth(data_root: str) -> bool:
    auth_path = os.path.join(data_root, "spotify_auth.json")
    existing = load_json_file(auth_path)
    has_auth = bool(
        existing.get("client_id")
        and existing.get("client_secret")
        and existing.get("refresh_token")
    )

    print("── 1. Spotify Account Auth ──")
    if has_auth:
        print(f"Already configured (Client ID: {mask_id(existing['client_id'])})")
        keep = input("Keep existing Spotify auth token? [Y/n]: ").strip().lower()
        if keep in ("", "y", "yes"):
            print("Keeping existing auth.\n")
            return True
    else:
        print("Before continuing, create an app at https://developer.spotify.com/dashboard")
        print(f"and add this exact Redirect URI:\n  {REDIRECT_URI}")
        print("(Make sure the shop's Spotify Premium email is in the app's User Management allowlist.)\n")

    prev_id = existing.get("client_id", "")
    if prev_id:
        raw_id = input(f"Spotify Client ID [Enter to reuse {mask_id(prev_id)}]: ").strip()
        client_id = raw_id if raw_id else prev_id
    else:
        client_id = input("Spotify Client ID: ").strip()

    prev_secret = existing.get("client_secret", "")
    if prev_secret:
        raw_secret = getpass.getpass("Spotify Client Secret (hidden) [Enter to reuse existing]: ").strip()
        client_secret = raw_secret if raw_secret else prev_secret
    else:
        client_secret = getpass.getpass("Spotify Client Secret (hidden): ").strip()

    if not client_id or not client_secret:
        print("Error: Client ID and Client Secret are required.", file=sys.stderr)
        return False

    state = secrets.token_urlsafe(16)
    params = urllib.parse.urlencode({
        "client_id": client_id,
        "response_type": "code",
        "redirect_uri": REDIRECT_URI,
        "scope": SCOPE,
        "state": state,
        "show_dialog": "true",
    })
    url = f"{AUTH_URL}?{params}"

    print("\n1. Open this URL in any browser (phone or laptop) signed into the shop Spotify account:\n")
    print(url)
    print("\n2. After clicking Agree, your browser will redirect to a page that fails to load")
    print(f"   (starting with {REDIRECT_URI}?code=...).")
    print("3. Copy that ENTIRE URL from your browser's address bar and paste it below:\n")

    pasted = input("Paste redirected URL: ").strip()
    parsed = urllib.parse.urlparse(pasted)
    qs = urllib.parse.parse_qs(parsed.query)

    if "error" in qs:
        print(f"Error from Spotify: {qs['error'][0]}", file=sys.stderr)
        return False

    code = (qs.get("code") or [""])[0]
    returned_state = (qs.get("state") or [""])[0]
    if not code:
        print("Error: Could not find 'code=' in the pasted URL.", file=sys.stderr)
        return False
    if returned_state and returned_state != state:
        print("Error: OAuth state mismatch — please re-run setup.", file=sys.stderr)
        return False

    print("\nExchanging authorization code for tokens...")
    tok = exchange_code(client_id, client_secret, code)
    refresh_token = tok.get("refresh_token", "")
    access_token = tok.get("access_token", "")
    expires_in = int(tok.get("expires_in", 3600))

    if not refresh_token:
        print("Error: Spotify did not return a refresh_token.", file=sys.stderr)
        return False

    payload = {
        "client_id": client_id,
        "client_secret": client_secret,
        "refresh_token": refresh_token,
        "access_token": access_token,
        "expires_at": int(time.time()) + expires_in,
    }
    fd = os.open(auth_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(payload, f, indent=2)
        f.write("\n")
    os.chmod(auth_path, 0o600)
    print(f"Saved auth credentials (chmod 600) to: {auth_path}\n")
    return True


def configure_standby_title(data_root: str) -> None:
    config_path = os.path.join(data_root, "config.json")
    cfg = load_json_file(config_path)
    modules = cfg.setdefault("modules", {})
    mod_cfg = modules.setdefault(MODULE_ID, {})
    current = mod_cfg.get("standby_title", "").strip()

    print("── 2. Standby Screen Title ──")
    print(f"Current title: {current if current else 'SPOTIFY (default)'}")
    reply = input("New title [Enter to keep current, or '-' to reset to default]: ").strip()

    if reply == "":
        print("Keeping current standby title.\n")
        return

    if reply == "-":
        mod_cfg.pop("standby_title", None)
        print("Reset standby title to default (SPOTIFY).\n")
    else:
        mod_cfg["standby_title"] = reply
        print(f"Updated standby title to: {reply}\n")

    with open(config_path, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)
        f.write("\n")


def configure_standby_image(data_root: str) -> None:
    current = find_existing_standby_image(data_root)

    print("── 3. Optional Custom Standby Image ──")
    if current:
        print(f"Current image: {current}")
    else:
        print("Current image: None (using built-in VHS OSD standby screen)")

    reply = input(
        "Path to .png/.jpg/.webp image [Enter to keep current, or '-' to remove]: "
    ).strip()

    if reply == "":
        print("Keeping current standby image setting.\n")
        return

    if reply == "-":
        remove_existing_standby_images(data_root)
        print("Removed custom standby image (reverted to built-in VHS OSD screen).\n")
        return

    src = os.path.expanduser(reply)
    if not os.path.isfile(src):
        print(f"Warning: File not found ({src}) — keeping previous setting.\n", file=sys.stderr)
        return

    ext = os.path.splitext(src)[1].lower()
    if ext not in STANDBY_IMAGE_EXTS:
        print(
            f"Warning: Unsupported extension '{ext}' (use {', '.join(STANDBY_IMAGE_EXTS)}) — keeping previous setting.\n",
            file=sys.stderr,
        )
        return

    dest = os.path.join(data_root, f"spotify_standby{ext}")
    if os.path.abspath(src) != os.path.abspath(dest):
        remove_existing_standby_images(data_root)
        shutil.copy2(src, dest)
    print(f"Installed custom standby image to: {dest}\n")


def main() -> int:
    data_root = default_data_root()
    os.makedirs(data_root, exist_ok=True)

    print("=== 240-MP Spotify Setup ===\n")
    if not configure_auth(data_root):
        return 1
    configure_standby_title(data_root)
    configure_standby_image(data_root)

    print("Done! Open the SPOTIFY module in 240-MP (or press Enter while on it to refresh).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
