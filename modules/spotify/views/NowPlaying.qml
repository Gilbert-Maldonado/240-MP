import QtQuick
import QtQuick.Effects

FocusScope {
    id: spotifyRoot

    property var navParams: ({})
    signal goBack()

    property string standbyTitle: "SPOTIFY"
    property string clockText: ""

    function loadDisplaySettings() {
        var cfg = appCore.get_settings()
        var mod = (cfg.modules && cfg.modules[moduleRoot.moduleId]) || {}
        var title = mod.standby_title || mod.shop_name || ""
        standbyTitle = title !== "" ? title : "SPOTIFY"
        return parseInt(mod.poll_interval || "5") || 5
    }

    focus: true

    function formatMs(ms) {
        var s   = Math.max(0, Math.floor(ms / 1000))
        var h   = Math.floor(s / 3600)
        var m   = Math.floor((s % 3600) / 60)
        var sec = s % 60
        if (h > 0) return h + ":" + pad(m) + ":" + pad(sec)
        return pad(m) + ":" + pad(sec)
    }

    function pad(n) { return n < 10 ? "0" + n : "" + n }

    function updateClock() {
        var now = new Date()
        var h = now.getHours()
        var ampm = h >= 12 ? "PM" : "AM"
        var h12 = h % 12
        if (h12 === 0) h12 = 12
        clockText = pad(h12) + ":" + pad(now.getMinutes()) + " " + ampm
    }

    Timer {
        interval: 15000
        running: true
        repeat: true
        onTriggered: spotifyRoot.updateClock()
    }

    // Subtle animated 5-bar retro VU meter tick while playing.
    property int vuTick: 0
    Timer {
        interval: 220
        running: spotifyBackend.active && spotifyBackend.isPlaying
        repeat: true
        onTriggered: spotifyRoot.vuTick = (spotifyRoot.vuTick + 1) % 64
    }

    Component.onCompleted: {
        updateClock()
        // Keep the screen saver off while this shop display is open (same
        // pattern as Weather.qml).
        idleTracker.mpvActive = true

        var pollSec = loadDisplaySettings()
        spotifyBackend.start(pollSec)
    }

    Component.onDestruction: {
        if (idleTracker) {
            idleTracker.mpvActive = false
            idleTracker.resetActivity()
        }
    }

    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace
                || event.key === Qt.Key_Back) {
            goBack()
            event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            loadDisplaySettings()
            spotifyBackend.refreshNow()
            event.accepted = true
        }
    }

    // Background
    Rectangle {
        anchors.fill: parent
        color: root.surfaceColor
    }

    // Optional full-screen custom standby image (e.g. ~/.local/share/240-MP/spotify_standby.png).
    // When present and nothing is playing, renders edge-to-edge on black without
    // chrome so custom VHS sleeve artwork fills the CRT cleanly.
    Rectangle {
        id: customStandbyLayer
        visible: spotifyBackend.configured
                 && !spotifyBackend.active
                 && spotifyBackend.standbyImageUrl !== ""
                 && spotifyBackend.errorMessage === ""
        anchors.fill: parent
        color: "black"
        z: 5

        Image {
            anchors.fill: parent
            source: spotifyBackend.standbyImageUrl
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            cache: false
            smooth: true
        }
    }

    // -------------------------------------------------------------------------
    // CRT-safe content container
    // -------------------------------------------------------------------------
    Item {
        id: safeArea
        anchors.fill: parent
        anchors.leftMargin:   root.sw * 0.115625
        anchors.rightMargin:  root.sw * 0.115625
        anchors.topMargin:    root.sh * 0.1041667
        anchors.bottomMargin: root.sh * 0.1041667

        // --- TOP VCR OSD HEADER ---
        Item {
            id: osdHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.sh * 0.065

            // Left: PLAY ► / PAUSE ❚❚ / STOP ■ + retro VU bars
            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: root.sw * 0.018

                Text {
                    text: !spotifyBackend.configured
                            ? "SETUP"
                        : !spotifyBackend.active
                            ? "STOP \u25A0"
                        : spotifyBackend.isPlaying
                            ? "PLAY \u25BA"
                            : "PAUSE \u275A\u275A"
                    color: (spotifyBackend.active && spotifyBackend.isPlaying)
                           ? root.accentColor : root.primaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    font.pixelSize: root.sh * 0.044
                    anchors.verticalCenter: parent.verticalCenter
                }

                // 5-bar retro level meter (active while playing)
                Row {
                    visible: spotifyBackend.active
                    spacing: root.sw * 0.004
                    anchors.verticalCenter: parent.verticalCenter
                    Repeater {
                        model: 5
                        delegate: Item {
                            width: root.sw * 0.008
                            height: root.sh * 0.036
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: spotifyBackend.isPlaying
                                    ? parent.height * (0.25 + 0.75 * Math.abs(Math.sin((spotifyRoot.vuTick * 0.9) + index * 1.35)))
                                    : parent.height * 0.2
                                color: spotifyBackend.isPlaying ? root.accentColor : root.tertiaryColor
                            }
                        }
                    }
                }

                Text {
                    visible: spotifyBackend.active
                    text: "HI-FI STEREO"
                    color: root.tertiaryColor
                    font.family: root.globalFont
                    font.pixelSize: root.sh * 0.028
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            // Right: Live VCR timecode (playing) or wall clock (standby/setup)
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: spotifyBackend.active
                    ? (spotifyRoot.formatMs(spotifyBackend.progressMs)
                       + " / " + spotifyRoot.formatMs(spotifyBackend.durationMs))
                    : spotifyRoot.clockText
                color: root.primaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.038
            }
        }

        // Thin VCR divider rule under header
        Rectangle {
            id: topRule
            anchors.top: osdHeader.bottom
            anchors.topMargin: root.sh * 0.015
            anchors.left: parent.left
            anchors.right: parent.right
            height: Math.max(2, Math.round(root.sh * 0.004))
            color: root.tertiaryColor
            opacity: 0.6
        }

        // --- STATE 1: NOT CONFIGURED ---
        Column {
            visible: !spotifyBackend.configured
            anchors.centerIn: parent
            width: parent.width
            spacing: root.sh * 0.03

            Text {
                text: "SPOTIFY NOT LINKED"
                color: root.accentColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.052
                anchors.horizontalCenter: parent.horizontalCenter
            }

            Text {
                text: "RUN ON YOUR PI OVER SSH:\n\nPYTHON3 ~/240-MP/SCRIPTS/SETUP-SPOTIFY.PY"
                color: root.primaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.031
                horizontalAlignment: Text.AlignHCenter
                width: parent.width
                wrapMode: Text.WordWrap
                lineHeight: 1.35
                anchors.horizontalCenter: parent.horizontalCenter
            }

            Text {
                text: "SAVES CREDENTIALS LOCALLY TO:\n" + spotifyBackend.authFilePath()
                color: root.secondaryColor
                font.family: root.globalFont
                font.pixelSize: root.sh * 0.025
                horizontalAlignment: Text.AlignHCenter
                width: parent.width
                wrapMode: Text.WordWrap
                lineHeight: 1.35
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }

        // --- STATE 2: STANDBY (VCR OSD cassette + highlighted title bar) ---
        Column {
            visible: spotifyBackend.configured
                     && !spotifyBackend.active
                     && !customStandbyLayer.visible
            anchors.centerIn: parent
            width: parent.width
            spacing: root.sh * 0.045

            // Centered VHS icon + highlighted title block (matches Video 1 OSD)
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: root.sw * 0.025

                Item {
                    id: vhsIconBox
                    width: vhsIconImg.width
                    height: titleHighlight.height
                    anchors.verticalCenter: parent.verticalCenter

                    Image {
                        id: vhsIconImg
                        visible: false
                        height: titleHighlight.height * 0.92
                        sourceSize.height: Math.max(16, Math.round(height))
                        source: "../assets/images/vhs.svg"
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    MultiEffect {
                        anchors.fill: vhsIconImg
                        source: vhsIconImg
                        colorization: 1.0
                        colorizationColor: root.primaryColor
                    }
                }

                Rectangle {
                    id: titleHighlight
                    color: root.accentColor
                    width: Math.min(safeArea.width - vhsIconBox.width - root.sw * 0.04,
                                    standbyTitleText.implicitWidth + root.sw * 0.04)
                    height: standbyTitleText.implicitHeight + root.sh * 0.026
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        id: standbyTitleText
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, parent.width - root.sw * 0.025)
                        text: spotifyRoot.standbyTitle
                        color: root.surfaceColor
                        font.family: root.globalFont
                        font.capitalization: Font.AllUppercase
                        font.pixelSize: root.sh * 0.068
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                    }
                }
            }

            Text {
                text: spotifyBackend.errorMessage !== ""
                    ? spotifyBackend.errorMessage
                    : "STANDBY \u2014 NO TRACK PLAYING"
                color: spotifyBackend.errorMessage !== ""
                    ? root.primaryColor : root.secondaryColor
                font.family: root.globalFont
                font.capitalization: Font.AllUppercase
                font.pixelSize: root.sh * 0.031
                horizontalAlignment: Text.AlignHCenter
                width: parent.width
                wrapMode: Text.WordWrap
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }

        // --- STATE 3: NOW PLAYING ---
        Item {
            visible: spotifyBackend.configured && spotifyBackend.active
            anchors.top: topRule.bottom
            anchors.bottom: progressSection.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: root.sh * 0.04
            anchors.bottomMargin: root.sh * 0.035

            // Album Art Frame (left)
            Rectangle {
                id: artFrame
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(parent.height, parent.width * 0.42)
                height: width
                color: "black"
                border.color: root.tertiaryColor
                border.width: Math.max(2, Math.round(root.sh * 0.006))

                Image {
                    id: albumArt
                    anchors.fill: parent
                    anchors.margins: artFrame.border.width
                    source: spotifyBackend.albumArtUrl
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    smooth: true
                }

                // Fallback icon while artwork loads or if unavailable
                Text {
                    visible: albumArt.status !== Image.Ready
                    anchors.centerIn: parent
                    text: "\u266B"
                    color: root.tertiaryColor
                    font.family: root.globalFont
                    font.pixelSize: parent.height * 0.38
                }
            }

            // Track Metadata Column (right)
            Column {
                id: metaCol
                anchors.left: artFrame.right
                anchors.leftMargin: root.sw * 0.045
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: root.sh * 0.022

                // Track Title (with marquee if long)
                Item {
                    id: titleClip
                    width: parent.width
                    height: titleText.implicitHeight
                    clip: true

                    Text {
                        id: titleText
                        text: spotifyBackend.trackTitle
                        color: root.primaryColor
                        font.family: root.globalFont
                        font.capitalization: Font.AllUppercase
                        font.pixelSize: root.sh * 0.056
                        x: 0
                    }

                    SequentialAnimation {
                        running: spotifyBackend.active && titleText.implicitWidth > titleClip.width
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) titleText.x = 0
                        PauseAnimation { duration: 2000 }
                        NumberAnimation {
                            target: titleText; property: "x"
                            to: titleClip.width - titleText.implicitWidth
                            duration: Math.max(1500, Math.abs(to) * 22)
                        }
                        PauseAnimation { duration: 2000 }
                        PropertyAction { target: titleText; property: "x"; value: 0 }
                    }
                }

                // Artist Name (with marquee if long)
                Item {
                    id: artistClip
                    width: parent.width
                    height: artistText.implicitHeight
                    clip: true

                    Text {
                        id: artistText
                        text: spotifyBackend.artistName
                        color: root.accentColor
                        font.family: root.globalFont
                        font.capitalization: Font.AllUppercase
                        font.pixelSize: root.sh * 0.042
                        x: 0
                    }

                    SequentialAnimation {
                        running: spotifyBackend.active && artistText.implicitWidth > artistClip.width
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) artistText.x = 0
                        PauseAnimation { duration: 2400 }
                        NumberAnimation {
                            target: artistText; property: "x"
                            to: artistClip.width - artistText.implicitWidth
                            duration: Math.max(1500, Math.abs(to) * 22)
                        }
                        PauseAnimation { duration: 2000 }
                        PropertyAction { target: artistText; property: "x"; value: 0 }
                    }
                }

                // Album Name
                Text {
                    visible: spotifyBackend.albumName !== ""
                    text: spotifyBackend.albumName
                    color: root.secondaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    font.pixelSize: root.sh * 0.031
                    width: parent.width
                    elide: Text.ElideRight
                }

                // Subtle shop branding + transient warning line
                Text {
                    visible: spotifyBackend.errorMessage !== "" || spotifyRoot.standbyTitle !== "SPOTIFY"
                    text: spotifyBackend.errorMessage !== ""
                        ? spotifyBackend.errorMessage
                        : spotifyRoot.standbyTitle
                    color: spotifyBackend.errorMessage !== ""
                        ? root.accentColor : root.tertiaryColor
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    font.pixelSize: root.sh * 0.025
                    width: parent.width
                    elide: Text.ElideRight
                }
            }
        }

        // --- BOTTOM RETRO SEGMENTED PROGRESS BAR ---
        Item {
            id: progressSection
            visible: spotifyBackend.configured && spotifyBackend.active
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: footer.top
            anchors.bottomMargin: root.sh * 0.032
            height: root.sh * 0.026

            readonly property int segmentCount: 24
            readonly property real ratio: spotifyBackend.durationMs > 0
                ? Math.max(0, Math.min(1, spotifyBackend.progressMs / spotifyBackend.durationMs))
                : 0
            readonly property int filledCount: Math.round(ratio * segmentCount)

            Row {
                anchors.fill: parent
                spacing: Math.max(2, Math.round(root.sw * 0.005))

                Repeater {
                    model: progressSection.segmentCount
                    delegate: Rectangle {
                        width: (progressSection.width - (progressSection.segmentCount - 1) * Math.max(2, Math.round(root.sw * 0.005)))
                               / progressSection.segmentCount
                        height: parent.height
                        color: index < progressSection.filledCount
                               ? root.accentColor : root.tertiaryColor
                        opacity: index < progressSection.filledCount ? 1.0 : 0.28
                    }
                }
            }
        }

        // --- FOOTER ---
        Text {
            id: footer
            text: root.hints.back + ":BACK " + root.hints.select + ":REFRESH"
            color: root.tertiaryColor
            font.family: root.globalFont
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            font.pixelSize: root.sh * 0.031
        }
    }
}
