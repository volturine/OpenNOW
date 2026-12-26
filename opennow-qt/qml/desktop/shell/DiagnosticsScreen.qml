import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import OpenNOW

FocusScope {
    objectName: "desktopDiagnosticsScreen"
    Component.onCompleted: ShellStore.refreshDiagnostics()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: DesktopTokens.px(24)
        spacing: DesktopTokens.px(12)

        Flow {
            Layout.fillWidth: true
            spacing: DesktopTokens.px(8)

            DesktopSettingsButton {
                text: qsTr("Back")
                focus: true
                onClicked: AppController.goBack()
            }

            DesktopSettingsButton {
                objectName: "diagnosticsExportReportButton"
                text: ShellStore.diagnosticsExportRequestId ? qsTr("Exporting…") : qsTr("Export redacted report")
                enabled: !ShellStore.diagnosticsExportRequestId
                onClicked: ShellStore.exportDiagnostics()
            }

            DesktopSettingsButton {
                objectName: "diagnosticsExportEvidenceButton"
                text: ShellStore.acceptanceExportRequestId ? qsTr("Collecting evidence…") : qsTr("Export live evidence")
                enabled: !ShellStore.acceptanceExportRequestId
                onClicked: ShellStore.exportAcceptanceEvidence()
            }
        }

        Text {
            Layout.fillWidth: true
            text: qsTr("Runtime breadcrumbs are bounded, persistent, and redacted before export.")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.family: Theme.bodyFont
            font.pixelSize: DesktopTokens.px(13)
            Accessible.role: Accessible.StaticText
        }

        Text {
            Layout.fillWidth: true
            visible: text !== ""
            text: ShellStore.diagnosticsMessage
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.label
            font.family: Theme.bodyFont
            font.pixelSize: DesktopTokens.px(14)
            Accessible.role: Accessible.StaticText
        }

        ListView {
            activeFocusOnTab: true
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: ShellStore.diagnostics.entries || []
            ScrollBar.vertical: ScrollBar {}

            delegate: DesktopSettingsRow {
                required property var modelData
                width: ListView.view.width
                title: modelData.event || "event"
                description: modelData.detail || ""
                value: modelData.area || "core"
            }
        }
    }
}
