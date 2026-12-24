import QtQuick
import Components

// Dedicated local-file/folder picker for writing NFC cards, launched from the
// NFC Reader screen so normal Local Files browsing stays pure playback.
FocusScope {
    id: pickerRoot

    property var navParams: ({})
    property var navListState: navParams.navListState || ({})
    property string folderPath: navParams.folderPath || localFilesBackend.mediaRoot()
    property string folderName: navParams.folderName || ""

    signal navigateTo(string path, var params, var listState)
    signal goBack()

    function displayName(item) {
        if (item.isWriteFolderAction) return "[WRITE CARD FOR THIS FOLDER]"
        if (item.isFolder) return item.name + "/"
        return item.name
    }

    function cardTitleFor(item) {
        if (!item) return ""
        if (item.isWriteFolderAction) return folderName !== "" ? folderName : "Media"
        if (item.isFolder) return item.name
        var dot = item.name.lastIndexOf(".")
        return dot > 0 ? item.name.substring(0, dot) : item.name
    }

    function canShuffleItem(item) {
        if (!item) return false
        return item.isWriteFolderAction || item.isFolder || /\.m3u8?$/i.test(item.name)
    }

    focus: true
    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace || event.key === Qt.Key_Back) {
            goBack()
            event.accepted = true
        }
    }

    // Header
    AppBar {
        iconSource: moduleRoot.moduleIcon
        title: "Write NFC Card"
        subtitle: folderName !== "" ? folderName : "Select a file or folder"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.125 //60
        anchors.leftMargin: root.sw * 0.125 //80
    }

    // Empty state
    Column {
        anchors.centerIn: parent
        spacing: root.sh * 0.0333333 //16
        visible: fileList.count === 0
        Text {
            text: "No items found"
            color: root.secondaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            horizontalAlignment: Text.AlignHCenter
            anchors.horizontalCenter: parent.horizontalCenter
            font.pixelSize: root.sh * 0.05 //24
        }
        Text {
            text: "Set a media directory in Local Files settings"
            color: root.tertiaryColor
            font.family: root.globalFont
            font.capitalization: Font.AllUppercase
            horizontalAlignment: Text.AlignHCenter
            anchors.horizontalCenter: parent.horizontalCenter
            font.pixelSize: root.sh * 0.0333333 //16
        }
    }

    // File & folder list
    ListView {
        id: fileList
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.topMargin: root.sh * 0.25 //120
        anchors.leftMargin: root.sw * 0.115625 //74
        width: root.sw * 0.76875 //492
        height: root.sh * 0.525 //252
        keyNavigationEnabled: true
        clip: true
        focus: true

        Keys.onReturnPressed: {
            var item = model[currentIndex]
            if (!item) return
            if (item.isFolder) {
                navigateTo("WriteCardPicker.qml",
                    { folderPath: item.path, folderName: item.name },
                    { currentIndex: fileList.currentIndex })
                return
            }
            if (!cardWriter.available) return
            cardWriter.cardRef      = item.path
            cardWriter.cardTitle    = pickerRoot.cardTitleFor(item)
            cardWriter.offerShuffle = pickerRoot.canShuffleItem(item)
            cardWriter.open()
        }

        delegate: Item {
            width: fileList.width
            height: root.sh * 0.0583333 //28

            Item {
                id: textClip
                width: Math.min(rowText.implicitWidth, fileList.width)
                height: parent.height
                clip: true

                Rectangle {
                    color: root.accentColor
                    anchors.fill: rowText
                    visible: fileList.currentIndex === index
                }

                Text {
                    id: rowText
                    text: pickerRoot.displayName(modelData)
                    color: fileList.currentIndex === index
                        ? root.surfaceColor
                        : (modelData.isWriteFolderAction ? root.accentColor : root.primaryColor)
                    font.family: root.globalFont
                    font.capitalization: Font.AllUppercase
                    anchors.verticalCenter: parent.verticalCenter
                    x: 0
                    topPadding: root.sh * 0.0041667 //2
                    leftPadding: root.sw * 0.009375 //6
                    rightPadding: root.sw * 0.009375 //6
                    bottomPadding: root.sh * 0.00625 //3
                    font.pixelSize: root.sh * 0.05 //24
                }

                SequentialAnimation {
                    running: (fileList.currentIndex === index) &&
                             (rowText.implicitWidth > textClip.width)
                    loops: Animation.Infinite
                    onRunningChanged: if (!running) rowText.x = 0
                    PauseAnimation { duration: 1500 }
                    NumberAnimation {
                        target: rowText; property: "x"
                        to: textClip.width - rowText.implicitWidth
                        duration: Math.abs(to) * 20
                    }
                    PauseAnimation { duration: 2000 }
                    PropertyAction { target: rowText; property: "x"; value: 0 }
                }
            }
        }

        Keys.onUpPressed: {
            if (count === 0) return
            if (currentIndex > 0) currentIndex--
            else currentIndex = count - 1
            fileList.positionViewAtIndex(fileList.currentIndex, ListView.Contain)
        }
        Keys.onDownPressed: {
            if (count === 0) return
            if (currentIndex < count - 1) currentIndex++
            else currentIndex = 0
            fileList.positionViewAtIndex(fileList.currentIndex, ListView.Contain)
        }
    }

    Component.onCompleted: {
        var loaded = localFilesBackend.getItems(folderPath)
        var rows = []
        // Inside any subfolder, offer writing a card for the folder itself right
        // at the top so users can write a whole-show folder with Select alone.
        if (folderName !== "" && folderPath !== "") {
            rows.push({
                isWriteFolderAction: true,
                isFolder: false,
                name: folderName,
                path: folderPath
            })
        }
        for (var i = 0; i < loaded.length; i++) {
            rows.push(loaded[i])
        }
        fileList.model = rows
        if (rows.length > 0) {
            var restore = (navListState.currentIndex !== undefined) ? navListState.currentIndex : 0
            fileList.currentIndex = Math.min(restore, rows.length - 1)
            fileList.positionViewAtIndex(fileList.currentIndex, ListView.Contain)
        }
        fileList.forceActiveFocus()
    }

    // Footer
    Text {
        id: footer
        text: root.hints.back + ":BACK " + root.hints.navigate + ":NAVIGATE " + root.hints.select + ":SELECT"
        color: root.tertiaryColor
        font.family: root.globalFont
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.bottomMargin: root.sh * 0.1041667 //50
        anchors.leftMargin: root.sw * 0.125 //80
        font.pixelSize: root.sh * 0.0333333 //16
    }

    NfcCardWriter {
        id: cardWriter
        anchors.fill: parent
        z: 10
        orderedLabel: "Play in Order"
        shuffleLabel: "Shuffle"
        onClosed: fileList.forceActiveFocus()
    }
}
