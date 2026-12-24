#pragma once

#include <QObject>
#include <QString>
#include <QTimer>
#include <QNetworkAccessManager>
#include <QPointer>
#include <QVariant>

class QNetworkReply;

class SpotifyBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool    configured   READ configured   NOTIFY stateChanged)
    Q_PROPERTY(bool    active       READ active       NOTIFY stateChanged)
    Q_PROPERTY(bool    isPlaying    READ isPlaying    NOTIFY stateChanged)
    Q_PROPERTY(QString trackTitle   READ trackTitle   NOTIFY stateChanged)
    Q_PROPERTY(QString artistName   READ artistName   NOTIFY stateChanged)
    Q_PROPERTY(QString albumName    READ albumName    NOTIFY stateChanged)
    Q_PROPERTY(QString albumArtUrl  READ albumArtUrl  NOTIFY stateChanged)
    Q_PROPERTY(int     progressMs       READ progressMs       NOTIFY progressChanged)
    Q_PROPERTY(int     durationMs       READ durationMs       NOTIFY stateChanged)
    Q_PROPERTY(QString errorMessage     READ errorMessage     NOTIFY stateChanged)
    Q_PROPERTY(QString standbyImageUrl  READ standbyImageUrl  NOTIFY stateChanged)

public:
    explicit SpotifyBackend(const QString &dataRoot, QObject *parent = nullptr);
    ~SpotifyBackend() override;

    bool    configured()   const { return m_configured; }
    bool    active()       const { return m_active; }
    bool    isPlaying()    const { return m_isPlaying; }
    QString trackTitle()   const { return m_trackTitle; }
    QString artistName()   const { return m_artistName; }
    QString albumName()    const { return m_albumName; }
    QString albumArtUrl()  const { return m_albumArtUrl; }
    int     progressMs()      const { return m_progressMs; }
    int     durationMs()      const { return m_durationMs; }
    QString errorMessage()    const { return m_errorMessage; }
    QString standbyImageUrl() const { return m_standbyImageUrl; }

    Q_INVOKABLE void    start(int pollIntervalSec = 5);
    Q_INVOKABLE void    stop();
    Q_INVOKABLE void    refreshNow();
    Q_INVOKABLE QString authFilePath() const;

signals:
    void stateChanged();
    void progressChanged();

public slots:
    void onSettingChanged(const QString &moduleId, const QString &key, const QVariant &value);

private:
    bool loadAuth();
    void saveAuth();
    void detectStandbyImage();
    void resetNetworkManager();
    void poll();
    void refreshAccessToken();
    void fetchCurrentlyPlaying(bool allowRetryOn401);
    void onTick();
    void setError(const QString &msg);

    QString                m_dataRoot;
    QNetworkAccessManager *m_nam = nullptr;
    QPointer<QNetworkReply> m_activeReply;
    QTimer                *m_pollTimer = nullptr;
    QTimer                *m_tickTimer = nullptr;
    int                    m_pollIntervalMs = 5000;
    int                    m_consecutiveErrors = 0;
    bool                   m_running = false;
    bool                   m_refreshingToken = false;

    // Credentials loaded exclusively from $DATA_ROOT/spotify_auth.json
    QString m_clientId;
    QString m_clientSecret;
    QString m_refreshToken;
    QString m_accessToken;
    qint64  m_expiresAt = 0;

    // Playback state
    bool    m_configured = false;
    bool    m_active = false;
    bool    m_isPlaying = false;
    QString m_trackTitle;
    QString m_artistName;
    QString m_albumName;
    QString m_albumArtUrl;
    int     m_progressMs = 0;
    int     m_durationMs = 0;
    QString m_errorMessage;
    QString m_standbyImageUrl;
};
