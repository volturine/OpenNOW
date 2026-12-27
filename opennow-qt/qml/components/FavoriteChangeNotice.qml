import QtQuick
import QtQuick.Controls
import OpenNOW

// Why a favourite went back, on whichever screen it was changed. It takes no focus, so a
// controller is never held by it.
Popup {
    id: root
    objectName: "favoriteChangeNotice"
    readonly property string message: ShellStore.favoriteChangeError

    visible: message !== ""
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: 24
    z: 1000
    width: Math.min(480, parent ? parent.width - 48 : 480)
    padding: 14
    modal: false
    focus: false
    closePolicy: Popup.NoAutoClose
    onMessageChanged: if (message !== "") hideTimer.restart()

    Timer { id: hideTimer; interval: 8000; onTriggered: ShellStore.favoriteChangeError = "" }

    background: Rectangle {
        radius: 14
        color: Theme.shell
        border.width: 1
        border.color: DesktopTokens.seam
        TapHandler { onTapped: ShellStore.favoriteChangeError = "" }
    }
    contentItem: Text {
        text: root.message
        textFormat: Text.PlainText
        color: Theme.lightMode ? Qt.darker(DesktopTokens.danger, 2) : DesktopTokens.danger
        font.family: DesktopTokens.bodyFont
        font.pixelSize: 15
        wrapMode: Text.WordWrap
        Accessible.role: Accessible.AlertMessage
        Accessible.name: text
    }
}
