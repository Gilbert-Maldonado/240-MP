#!/usr/bin/env python3
"""
One-time Spotify OAuth setup for 240-MP.

Writes credentials ONLY to your local 240-MP data directory
(~/.local/share/240-MP/spotify_auth.json on Linux, or
~/Library/Application Support/240-MP/spotify_auth.json on macOS)
with owner-only (0600) permissions — never inside the git repository.

Uses Python 3 standard library only (no pip installs required).
"""

import base64
import getpass
import json
import os
import platform
import secrets
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

REDIRECT_URI = "http://127.0.0.1:8888/callback"
SCOPE = "user-read-currently-playing"
AUTH_URL = "https://accounts.spotify.com/authorize"
TOKEN_URL = "https://accounts.spotify.com/api/token"


def default_data_root() -> str:
    env = os.environ.get("DATA_ROOT")
    if env:
        return env
    if platform.system() == "Darwin":
        return os.path.expanduser("~/Library/Application Support/240-MP")
    xdg = os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share"))
    return os.path.join(xdg, "240-MP")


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


def main() -> int:
    print("=== 240-MP Spotify Setup ===\n")
    print("Before continuing, create an app at https://developer.spotify.com/dashboard")
    print(f"and add this exact Redirect URI:\n  {REDIRECT_URI}\n")
    print("(Make sure the shop's Spotify Premium email is in the app's User Management allowlist.)\n")

    client_id = input("Spotify Client ID: ").strip()
    client_secret = getpass.getpass("Spotify Client Secret (hidden): ").strip()
    if not client_id or not client_secret:
        print("Error: Client ID and Client Secret are required.", file=sys.stderr)
        return 1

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
        return 1

    code = (qs.get("code") or [""])[0]
    returned_state = (qs.get("state") or [""])[0]
    if not code:
        print("Error: Could not find 'code=' in the pasted URL.", file=sys.stderr)
        return 1
    if returned_state and returned_state != state:
        print("Error: OAuth state mismatch — please re-run setup.", file=sys.stderr)
        return 1

    print("\nExchanging authorization code for tokens...")
    tok = exchange_code(client_id, client_secret, code)
    refresh_token = tok.get("refresh_token", "")
    access_token = tok.get("access_token", "")
    expires_in = int(tok.get("expires_in", 3600))

    if not refresh_token:
        print("Error: Spotify did not return a refresh_token.", file=sys.stderr)
        return 1

    data_root = default_data_root()
    os.makedirs(data_root, exist_ok=True)
    out_path = os.path.join(data_root, "spotify_auth.json")

    payload = {
        "client_id": client_id,
        "client_secret": client_secret,
        "refresh_token": refresh_token,
        "access_token": access_token,
        "expires_at": int(time.time()) + expires_in,
    }
    fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(payload, f, indent=2)
        f.write("\n")
    os.chmod(out_path, 0o600)

    print(f"\nSaved credentials (chmod 600) to:\n  {out_path}")
    print("\nDone! Open the SPOTIFY module in 240-MP (or press Enter to refresh).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
