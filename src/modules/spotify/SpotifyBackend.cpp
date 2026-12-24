#include "SpotifyBackend.h"

#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrl>
#include <QUrlQuery>

#ifdef Q_OS_LINUX
#include <resolv.h>
#endif

namespace {
constexpr char kAuthFileName[] = "spotify_auth.json";
constexpr char kTokenUrl[]     = "https://accounts.spotify.com/api/token";
constexpr char kNowPlayingUrl[] =
    "https://api.spotify.com/v1/me/player/currently-playing?additional_types=track,episode";

// Picks a crisp medium-to-large square artwork (~300px preferred for CRT).
QString pickAlbumArt(const QJsonArray &images) {
    if (images.isEmpty()) return {};
    QString bestUrl;
    int bestDiff = 1000000;
    for (const QJsonValue &v : images) {
        const QJsonObject obj = v.toObject();
        const QString url = obj["url"].toString();
        if (url.isEmpty()) continue;
        const int w = obj["width"].toInt(0);
        const int diff = (w > 0) ? qAbs(w - 300) : 999999;
        if (bestUrl.isEmpty() || diff < bestDiff) {
            bestUrl = url;
            bestDiff = diff;
        }
    }
    return bestUrl;
}
} // namespace

SpotifyBackend::SpotifyBackend(const QString &dataRoot, QObject *parent)
    : QObject(parent)
    , m_dataRoot(dataRoot)
    , m_nam(new QNetworkAccessManager(this))
    , m_pollTimer(new QTimer(this))
    , m_tickTimer(new QTimer(this))
{
    m_pollTimer->setInterval(m_pollIntervalMs);
    connect(m_pollTimer, &QTimer::timeout, this, &SpotifyBackend::poll);

    m_tickTimer->setInterval(1000);
    connect(m_tickTimer, &QTimer::timeout, this, &SpotifyBackend::onTick);

    loadAuth();
    detectStandbyImage();
}

SpotifyBackend::~SpotifyBackend() {
    stop();
}

QString SpotifyBackend::authFilePath() const {
    return m_dataRoot + "/" + QLatin1String(kAuthFileName);
}

bool SpotifyBackend::loadAuth() {
    m_clientId.clear();
    m_clientSecret.clear();
    m_refreshToken.clear();
    m_accessToken.clear();
    m_expiresAt = 0;

    QFile f(authFilePath());
    if (!f.open(QIODevice::ReadOnly)) {
        const bool changed = m_configured;
        m_configured = false;
        if (changed) emit stateChanged();
        return false;
    }

    const QJsonObject obj = QJsonDocument::fromJson(f.readAll()).object();
    m_clientId     = obj["client_id"].toString().trimmed();
    m_clientSecret = obj["client_secret"].toString().trimmed();
    m_refreshToken = obj["refresh_token"].toString().trimmed();
    m_accessToken  = obj["access_token"].toString().trimmed();
    m_expiresAt    = obj["expires_at"].toVariant().toLongLong();

    const bool nowConfigured = !m_clientId.isEmpty()
                               && !m_clientSecret.isEmpty()
                               && !m_refreshToken.isEmpty();
    const bool changed = (nowConfigured != m_configured);
    m_configured = nowConfigured;
    if (changed) emit stateChanged();
    return m_configured;
}

void SpotifyBackend::saveAuth() {
    QDir().mkpath(m_dataRoot);
    QFile f(authFilePath());
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        qWarning("[Spotify] Failed to save %s: %s",
                 qPrintable(authFilePath()), qPrintable(f.errorString()));
        return;
    }
    // Enforce owner-only permissions before writing secrets to disk.
    f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    QJsonObject obj;
    obj["client_id"]     = m_clientId;
    obj["client_secret"] = m_clientSecret;
    obj["refresh_token"] = m_refreshToken;
    obj["access_token"]  = m_accessToken;
    obj["expires_at"]    = m_expiresAt;
    f.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
    f.close();
}

void SpotifyBackend::detectStandbyImage() {
    static const QStringList kNames = {
        QStringLiteral("spotify_standby.png"),
        QStringLiteral("spotify_standby.jpg"),
        QStringLiteral("spotify_standby.jpeg"),
        QStringLiteral("spotify_standby.webp"),
    };
    QString found;
    for (const QString &name : kNames) {
        const QString full = m_dataRoot + "/" + name;
        if (QFile::exists(full)) {
            found = QUrl::fromLocalFile(full).toString();
            break;
        }
    }
    if (found != m_standbyImageUrl) {
        m_standbyImageUrl = found;
        emit stateChanged();
    }
}

void SpotifyBackend::onSettingChanged(const QString &moduleId, const QString &key, const QVariant &value) {
    if (moduleId != QLatin1String("com.240mp.spotify")) return;
    if (key == QLatin1String("poll_interval")) {
        const int sec = qBound(3, value.toString().section(' ', 0, 0).toInt(), 60);
        m_pollIntervalMs = sec * 1000;
        if (m_running) m_pollTimer->setInterval(m_pollIntervalMs);
    }
}

void SpotifyBackend::resetNetworkManager() {
#ifdef Q_OS_LINUX
    // Reload /etc/resolv.conf in case 240mp started before DHCP/Wi-Fi populated DNS.
    res_init();
#endif
    if (m_nam) {
        m_nam->clearConnectionCache();
        m_nam->clearAccessCache();
        m_nam->deleteLater();
    }
    m_nam = new QNetworkAccessManager(this);
}

void SpotifyBackend::start(int pollIntervalSec) {
    m_pollIntervalMs = qBound(3, pollIntervalSec, 60) * 1000;
    m_running = true;
    m_consecutiveErrors = 0;
    m_errorMessage.clear();
    detectStandbyImage();

    if (!loadAuth()) {
        qInfo("[Spotify] No credentials at %s", qPrintable(authFilePath()));
        emit stateChanged();
        return;
    }

    m_pollTimer->setInterval(m_pollIntervalMs);
    m_pollTimer->start();
    m_tickTimer->start();
    poll();
}

void SpotifyBackend::stop() {
    m_running = false;
    m_pollTimer->stop();
    m_tickTimer->stop();
    if (m_activeReply) {
        m_activeReply->abort();
        m_activeReply->deleteLater();
        m_activeReply = nullptr;
    }
    m_refreshingToken = false;
}

void SpotifyBackend::refreshNow() {
    if (!m_running) return;
    detectStandbyImage();
    if (!loadAuth()) return;
    if (m_activeReply) {
        m_activeReply->abort();
        m_activeReply->deleteLater();
        m_activeReply = nullptr;
    }
    m_refreshingToken = false;
    m_consecutiveErrors = 0;
    resetNetworkManager();
    if (!m_pollTimer->isActive()) m_pollTimer->start();
    if (!m_tickTimer->isActive()) m_tickTimer->start();
    poll();
}

void SpotifyBackend::onTick() {
    if (!m_active || !m_isPlaying || m_durationMs <= 0) return;
    const int next = qMin(m_progressMs + 1000, m_durationMs);
    if (next != m_progressMs) {
        m_progressMs = next;
        emit progressChanged();
    }
    // Track just ended locally — fetch the next track immediately.
    if (m_progressMs >= m_durationMs && !m_activeReply) {
        poll();
    }
}

void SpotifyBackend::setError(const QString &msg) {
    if (m_errorMessage == msg) return;
    m_errorMessage = msg;
    emit stateChanged();
}

void SpotifyBackend::poll() {
    if (!m_running || !m_configured) return;
    if (m_activeReply || m_refreshingToken) return;

    const qint64 now = QDateTime::currentSecsSinceEpoch();
    if (m_accessToken.isEmpty() || now >= m_expiresAt - 60) {
        refreshAccessToken();
        return;
    }
    fetchCurrentlyPlaying(true);
}

void SpotifyBackend::refreshAccessToken() {
    if (m_refreshingToken || !m_configured) return;
    m_refreshingToken = true;

    QNetworkRequest req{QUrl(QLatin1String(kTokenUrl))};
    req.setTransferTimeout(10000);
    req.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
    req.setHeader(QNetworkRequest::ContentTypeHeader,
                  QStringLiteral("application/x-www-form-urlencoded"));
    const QByteArray basic = (m_clientId + ":" + m_clientSecret).toUtf8().toBase64();
    req.setRawHeader("Authorization", "Basic " + basic);

    QUrlQuery form;
    form.addQueryItem(QStringLiteral("grant_type"), QStringLiteral("refresh_token"));
    form.addQueryItem(QStringLiteral("refresh_token"), m_refreshToken);

    QNetworkReply *reply = m_nam->post(req, form.toString(QUrl::FullyEncoded).toUtf8());
    m_activeReply = reply;

    connect(reply, &QNetworkReply::finished, this, [this, reply]() {
        m_refreshingToken = false;
        if (m_activeReply == reply) m_activeReply = nullptr;
        reply->deleteLater();

        if (!m_running) return;

        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QByteArray body = reply->readAll();
        if (reply->error() != QNetworkReply::NoError || status < 200 || status >= 300) {
            qWarning("[Spotify] Token refresh failed (HTTP %d): %s",
                     status, qPrintable(reply->errorString()));
            if (status == 400 || status == 401) {
                setError(QStringLiteral("SPOTIFY AUTH EXPIRED — RE-RUN SETUP-SPOTIFY.PY"));
            } else {
                m_consecutiveErrors++;
                resetNetworkManager();
                if (m_consecutiveErrors >= 3)
                    setError(QStringLiteral("CANNOT REACH SPOTIFY — RETRYING..."));
            }
            return;
        }

        const QJsonObject obj = QJsonDocument::fromJson(body).object();
        const QString newToken = obj["access_token"].toString();
        if (newToken.isEmpty()) {
            setError(QStringLiteral("INVALID TOKEN RESPONSE FROM SPOTIFY"));
            return;
        }

        m_accessToken = newToken;
        const int expiresIn = obj["expires_in"].toInt(3600);
        m_expiresAt = QDateTime::currentSecsSinceEpoch() + expiresIn;
        const QString rotatedRefresh = obj["refresh_token"].toString();
        if (!rotatedRefresh.isEmpty())
            m_refreshToken = rotatedRefresh;

        saveAuth();
        qDebug("[Spotify] Access token refreshed (expires in %ds)", expiresIn);
        fetchCurrentlyPlaying(false);
    });
}

void SpotifyBackend::fetchCurrentlyPlaying(bool allowRetryOn401) {
    if (!m_running || m_accessToken.isEmpty()) return;

    QNetworkRequest req{QUrl(QLatin1String(kNowPlayingUrl))};
    req.setTransferTimeout(10000);
    req.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
    req.setRawHeader("Authorization", "Bearer " + m_accessToken.toUtf8());

    QNetworkReply *reply = m_nam->get(req);
    m_activeReply = reply;

    connect(reply, &QNetworkReply::finished, this, [this, reply, allowRetryOn401]() {
        if (m_activeReply == reply) m_activeReply = nullptr;
        reply->deleteLater();

        if (!m_running) return;

        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();

        if (status == 401 && allowRetryOn401) {
            qDebug("[Spotify] Access token rejected (401) — refreshing");
            m_accessToken.clear();
            m_expiresAt = 0;
            refreshAccessToken();
            return;
        }

        if (status == 429) {
            const int retryAfter = qMax(5, reply->rawHeader("Retry-After").toInt());
            qWarning("[Spotify] Rate limited (429) — backing off %ds", retryAfter);
            m_pollTimer->start(retryAfter * 1000);
            return;
        }

        // Restore normal poll interval after any earlier 429 backoff.
        if (m_pollTimer->interval() != m_pollIntervalMs)
            m_pollTimer->setInterval(m_pollIntervalMs);

        if (status == 204) {
            // Nothing currently playing -> standby screen.
            m_consecutiveErrors = 0;
            const bool changed = m_active || m_isPlaying || !m_errorMessage.isEmpty();
            m_active = false;
            m_isPlaying = false;
            m_errorMessage.clear();
            if (changed) emit stateChanged();
            return;
        }

        if (reply->error() != QNetworkReply::NoError || status < 200 || status >= 300) {
            qWarning("[Spotify] Poll failed (HTTP %d): %s",
                     status, qPrintable(reply->errorString()));
            if (status == 403) {
                setError(QStringLiteral("SPOTIFY FORBIDDEN (CHECK PREMIUM & DASHBOARD ALLOWLIST)"));
            } else {
                m_consecutiveErrors++;
                resetNetworkManager();
                if (m_consecutiveErrors >= 3)
                    setError(QStringLiteral("CONNECTION ISSUE — RETRYING..."));
            }
            return;
        }

        m_consecutiveErrors = 0;

        const QJsonObject root = QJsonDocument::fromJson(reply->readAll()).object();
        const QJsonObject item = root["item"].toObject();
        if (item.isEmpty()) {
            const bool changed = m_active || m_isPlaying || !m_errorMessage.isEmpty();
            m_active = false;
            m_isPlaying = false;
            m_errorMessage.clear();
            if (changed) emit stateChanged();
            return;
        }

        const bool playing   = root["is_playing"].toBool(false);
        const int  progress  = root["progress_ms"].toInt(0);
        const int  duration  = item["duration_ms"].toInt(0);
        const QString title  = item["name"].toString();
        const QString type   = root["currently_playing_type"].toString();

        QString artist;
        QString album;
        QString artUrl;

        if (type == QLatin1String("episode")) {
            const QJsonObject show = item["show"].toObject();
            artist = show["publisher"].toString();
            album  = show["name"].toString();
            artUrl = pickAlbumArt(item["images"].toArray());
            if (artUrl.isEmpty()) artUrl = pickAlbumArt(show["images"].toArray());
        } else {
            QStringList artists;
            for (const QJsonValue &a : item["artists"].toArray()) {
                const QString n = a.toObject()["name"].toString();
                if (!n.isEmpty()) artists.append(n);
            }
            artist = artists.join(QStringLiteral(", "));
            const QJsonObject albumObj = item["album"].toObject();
            album  = albumObj["name"].toString();
            artUrl = pickAlbumArt(albumObj["images"].toArray());
        }

        const bool metaChanged = !m_active
                                 || m_isPlaying != playing
                                 || m_trackTitle != title
                                 || m_artistName != artist
                                 || m_albumName != album
                                 || m_albumArtUrl != artUrl
                                 || m_durationMs != duration
                                 || !m_errorMessage.isEmpty();

        m_active       = true;
        m_isPlaying    = playing;
        m_trackTitle   = title;
        m_artistName   = artist;
        m_albumName    = album;
        m_albumArtUrl  = artUrl;
        m_durationMs   = duration;
        m_progressMs   = qBound(0, progress, duration > 0 ? duration : progress);
        m_errorMessage.clear();

        if (metaChanged) emit stateChanged();
        emit progressChanged();
    });
}
