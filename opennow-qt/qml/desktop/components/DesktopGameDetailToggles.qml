import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import OpenNOW

// The favorite star and, right after it, the button that swaps the game details modal between
// the details and this game's stream settings. Both faces show it, so the settings button reads
// as selected while the stream settings show and a second press returns to the details.
RowLayout {
    id: root
    property var game: null
    property bool settingsOpen: false
    property int buttonSize: DesktopTokens.px(52)
    property alias favoriteButton: favorite
    property alias settingsButton: settings
    signal settingsToggled()
    spacing: DesktopTokens.px(10)
    readonly property bool cloudFavorite: root.game !== null && ShellStore.isCloudFavorite(root.game)

    DesktopButton {
        id: favorite
        Layout.preferredWidth: root.buttonSize; Layout.preferredHeight: root.buttonSize
        themedGlyph: root.cloudFavorite ? "starFilled" : "star"; leftPadding: 0; rightPadding: 0
        glyphInk: root.cloudFavorite ? Theme.accentColor("amber") : Theme.label
        Accessible.name: root.cloudFavorite ? qsTr("Remove from GeForce NOW favorites") : qsTr("Add to GeForce NOW favorites")
        ToolTip.visible: hovered; ToolTip.text: Accessible.name
        enabled: ShellStore.signedIn && !ShellStore.cloudMutationBusy
        onClicked: if (root.game) ShellStore.toggleCloudFavorite(root.game)
    }
    DesktopButton {
        id: settings
        Layout.preferredWidth: root.buttonSize; Layout.preferredHeight: root.buttonSize
        themedGlyph: "sliders"; leftPadding: 0; rightPadding: 0
        primary: root.settingsOpen
        Accessible.name: qsTr("Stream settings for this game")
        Accessible.description: ShellStore.hasGameStreamOverride(root.game) ? qsTr("This game has its own stream settings")
            : qsTr("This game uses the global stream settings")
        Accessible.checkable: true
        Accessible.checked: root.settingsOpen
        ToolTip.visible: hovered; ToolTip.text: Accessible.name
        onClicked: root.settingsToggled()
        Rectangle {
            objectName: settings.objectName + "Marker"
            visible: ShellStore.hasGameStreamOverride(root.game)
            anchors.right: parent.right; anchors.top: parent.top
            anchors.margins: Math.round(root.buttonSize * 0.19)
            width: DesktopTokens.px(8); height: width; radius: width / 2
            color: Theme.focus
        }
    }
}
