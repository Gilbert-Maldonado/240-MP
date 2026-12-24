# 240-MP Raspberry Pi Quick Guide

A succinct reference for updating your Pi, managing NFC cards, and configuring the Spotify "Now Playing" display.

---

## 1. Connect Over SSH

```bash
ssh <user>@raspberrypi.local
```

---

## 2. Updating 240-MP on the Pi

Your shows, playlists, `config.json`, `nfc_tags/`, and `spotify_auth.json` live in `~/.local/share/240-MP/` and your media folders — updating the app **never** touches them.

> **Important:** Do **not** run `sudo systemctl stop 240mp` over SSH — the `240mp-stop` service hook powers off the Pi when the service is stopped. Use `rm -f /opt/240mp/bin/240mp` + `cmake --install` + `sudo reboot` instead (or select **Quit → Exit to Terminal** on the TV first).

### Full update (after C++ or `CMakeLists.txt` changes)

```bash
cd ~/240-MP
git pull
cmake -B build
cmake --build build -j$(nproc)
rm -f /opt/240mp/bin/240mp
cmake --install build --prefix /opt/240mp
sudo reboot
```

### Fast update (QML-only changes — no rebuild needed)

```bash
cd ~/240-MP
git pull
cmake --install build --prefix /opt/240mp
sudo reboot
```

### Pulling upstream updates from `anthonycaccese/240-mp`
- **Easiest (GitHub UI):** Open your fork on GitHub → click **Sync fork → Update branch**, then run `git pull` on the Pi.
- **CLI (optional one-time remote setup):**
  ```bash
  git remote add upstream https://github.com/anthonycaccese/240-mp.git
  git fetch upstream && git merge upstream/main && git push origin main
  ```

### First-time build dependencies (on a fresh Pi)

```bash
sudo apt-get update
sudo apt-get install -y \
  git build-essential cmake \
  qt6-base-dev qt6-declarative-dev \
  qml6-module-qtquick qml6-module-qtquick-controls \
  qml6-module-qtquick-window \
  libqt6svg6 qt6-svg-dev qt6-svg-plugins qt6-wayland \
  libdrm-dev libxkbcommon-dev libssl-dev \
  libsdl2-dev libpcsclite-dev
```
*(Note: `libpcsclite-dev` is required for PC/SC NFC readers like the ACR122U. If you install it after an earlier build, run `rm -rf ~/240-MP/build && cmake -B build` so CMake detects it.)*

---

## 3. NFC Reader & Card Management

### How NFC scanning works
- **Works anywhere in the app:** Tapping a mapped NFC card from any screen—including while another show is playing or on the Spotify display—kills the current playback and starts the scanned card's media.
- **Shuffle rescan:** Lifting and retapping a shuffled card launches a fresh random episode.
- **Local Files stays pure playback:** Browsing Local Files never prompts about NFC writing.

### Write a new NFC card from the TV (no SSH needed)
1. Open the **NFC Reader** module.
2. Press **Enter / Select** (`WRITE CARD`).
3. Browse to any **folder**, **`.m3u` playlist**, or **video file**:
   - To map an entire folder, open it and select **`[WRITE CARD FOR THIS FOLDER]`** at the top.
   - To map a single video or `.m3u` playlist, select it directly.
4. Tap a card on the reader, then choose **Play in Order** or **Shuffle**.

### Tag file format (manual editing via SSH)
Tag files live in `~/.local/share/240-MP/nfc_tags/<Title>.txt`:
```text
04:A1:B2:C3:D4:E5:F6
/path/to/playlist.m3u
shuffle
```
- **Line 1:** Card UID
- **Line 2:** File path, folder path, `.m3u` playlist path, or YouTube URL
- **Line 3 (optional):** `shuffle` (omit to play in order with resume support)

### YouTube playlist NFC cards
1. Install the latest `yt-dlp` on the Pi (one-time):
   ```bash
   sudo wget https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -O /usr/local/bin/yt-dlp && sudo chmod a+rx /usr/local/bin/yt-dlp
   ```
2. Tap a blank card on the **NFC Reader** screen to create a stub file in `~/.local/share/240-MP/nfc_tags/`, then rename and edit it:
   ```text
   04:A1:B2:C3:D4:E5:F6
   https://www.youtube.com/playlist?list=YOUR_PLAYLIST_ID
   shuffle
   ```
   *(Omit `shuffle` to play sequentially with resume support. No reboot needed — `nfc_tags/` is rescanned on every tap. You can cap resolution to `480p`/`720p`/`1080p` in **Settings → NFC Reader → YouTube Video Resolution**.)*

---

## 4. Spotify "Now Playing" Display

- Polls Spotify **only** while the **SPOTIFY** screen is open (default every 5 seconds; configurable in **Settings → SPOTIFY → Refresh Interval**).
- Keeps the screensaver off while open.
- All credentials stay strictly local on the Pi (`chmod 600`) and are never committed to GitHub.

### One-time Spotify Developer Dashboard setup
1. Sign into [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) with the shop's **Spotify Premium** account.
2. Create an app and add this exact **Redirect URI**:
   ```
   http://127.0.0.1:8888/callback
   ```
3. Copy the **Client ID** and **Client Secret** (and ensure the shop account's email is listed under **User Management** if prompted).

### Run (or re-run) the setup script on the Pi

```bash
python3 ~/240-MP/scripts/setup-spotify.py
```

The script is **idempotent** — safe to re-run anytime to update just one setting while keeping the rest:
1. **Spotify Auth:** Press Enter to keep an existing token, or `n` to re-authenticate. *(During auth, the browser redirecting to `http://127.0.0.1:8888/callback?code=...` and showing "can't reach this page" is expected — copy that full URL from the address bar and paste it into the script.)*
2. **Standby Title:** Set the text shown on the built-in VHS OSD standby screen (saved to `config.json`).
3. **Custom Standby Image:** Point to a `.png`/`.jpg`/`.webp` file on the Pi (or enter `-` to remove it and revert to the VHS OSD screen).

### Upload a custom standby image from your Mac via `scp`

Copy directly to the exact file 240-MP reads (no reboot needed — just press **Enter** on the Spotify screen to refresh):

```bash
scp /path/to/your-image.jpg <user>@raspberrypi.local:.local/share/240-MP/spotify_standby.jpg
```
*(Supported extensions: `.png`, `.jpg`, `.jpeg`, `.webp`.)*

---

## 5. Handy Paths & Troubleshooting

| What | Path / Command |
|---|---|
| App install directory | `/opt/240mp` |
| Source repo on Pi | `~/240-MP` |
| Config & user data | `~/.local/share/240-MP/config.json` |
| NFC tag files | `~/.local/share/240-MP/nfc_tags/` |
| Spotify auth (local only, `0600`) | `~/.local/share/240-MP/spotify_auth.json` |
| Custom Spotify standby image | `~/.local/share/240-MP/spotify_standby.<ext>` |
| Backup config & tags | `cp -r ~/.local/share/240-MP ~/.local/share/240-MP.bak` |
| Check live app logs | `journalctl -u 240mp -b --no-pager -n 100` |
| Check NFC logs only | `journalctl -u 240mp -b --no-pager \| grep -i nfc` |
| Check Spotify logs only | `journalctl -u 240mp -b --no-pager \| grep -i spotify` |
