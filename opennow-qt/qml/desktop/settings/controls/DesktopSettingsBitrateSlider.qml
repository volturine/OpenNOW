import QtQuick
import OpenNOW

// The slider travels over the bitrate stops, so every notch is a whole number of Mbps and the
// steps grow with the bitrate.
DesktopSettingsSlider {
    id: root
    property real bitrate: 75
    readonly property real shownBitrate: ShellStore.bitrateAtPosition(control.value, bitrate)
    signal bitrateCommitted(real bitrate)
    from: 0; to: ShellStore.bitrateStops.length - 1; stepSize: 1
    value: ShellStore.bitratePosition(bitrate)
    valueText: shownBitrate + " Mbps"
    onCommitted: position => root.bitrateCommitted(ShellStore.bitrateAtPosition(position, root.bitrate))
}
