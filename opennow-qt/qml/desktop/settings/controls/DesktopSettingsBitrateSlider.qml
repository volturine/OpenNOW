import QtQuick
import QtQuick.Controls
import OpenNOW

// The slider travels over the bitrate stops, so every notch is a whole number of Mbps and the
// steps grow with the bitrate.
DesktopSettingsSlider {
    id: root
    property real bitrate: 75
    readonly property var stops: ShellStore.bitrateStops(bitrate)
    signal bitrateCommitted(real bitrate)
    from: 0; to: stops.length - 1; stepSize: 1; snapMode: Slider.SnapAlways
    value: stops.indexOf(bitrate)
    valueText: stops[Math.round(control.value)] + " Mbps"
    onCommitted: position => root.bitrateCommitted(root.stops[Math.round(position)])
}
