import QtQuick
import QtQuick.Window
import OpenNOW

OwnershipAcceptance {
    id: root
    property var host: null
    property var modal: null
    property var scroll: null
    property var primary: null
    property var controls: []
    property int controlIndex: 0
    property int phase: 0
    property int key: 0
    property bool settling: false
    onKeyChanged: if (key !== 0) settling = true
    property int modifiers: 0
    readonly property bool owned: Qt.application.arguments.indexOf("--details-owned") >= 0
    readonly property bool reportFocusCheck: Qt.application.arguments.indexOf("--details-session-report") >= 0
    property int playCount: 0
    property Connections playObserver: Connections {
        target: root.reportFocusCheck ? root.modal : null
        function onPlayRequested() { root.playCount++ }
    }

    function inside(item, bounds) {
        const top = item.mapToItem(bounds, 0, 0)
        const edge = item.mapToItem(bounds, item.width, item.height)
        check(top.x >= -1 && top.y >= -1 && edge.x <= bounds.width + 1 && edge.y <= bounds.height + 1,
            item.objectName + " exceeds its bounds: " + [top.x, top.y, edge.x, edge.y, bounds.width, bounds.height])
    }
    function buttons(item) {
        let found = []
        for (const child of item.children || []) {
            if (!child.visible || !child.enabled) continue
            if (child.activeFocusOnTab && typeof child.clicked === "function") found.push(child)
            else found = found.concat(buttons(child))
        }
        return found
    }
    function contained(item) {
        for (const child of item.children || []) {
            if (!child.visible) continue
            inside(child, item)
            contained(child)
        }
    }
    function polishLayout(item) {
        item.ensurePolished()
        for (const child of item.children || []) polishLayout(child)
        item.ensurePolished()
    }
    function unobscured(control) {
        const close = find(modal, "gameDetailsClose")
        const top = control.mapToItem(modal, 0, 0)
        const corner = close.mapToItem(modal, 0, 0)
        check(top.x + control.width <= corner.x || top.x >= corner.x + close.width
            || top.y + control.height <= corner.y || top.y >= corner.y + close.height,
            "close button covers " + control.objectName)
    }
    function verifyHomePlay(selected) {
        const poster = find(host, "desktopHomePoster-" + selected.id)
        check(poster, "Home rail poster was not created")
        AppController.inputMode = "keyboard"
        poster.current = true
        const play = find(poster, "desktopPosterPlay")
        check(play && play.visible, "Home poster Play button is not visible on the selected card")
        poster.activateAt(play.mapToItem(poster, play.width / 2, play.height / 2))
        const inspection = request(ShellStore.launchInspectRequestId)
        check(AppController.route === "home" && inspection && inspection.method === "catalog.launch.inspect"
            && inspection.params.appId === selected.id && inspection.params.variantId === selected.variants[0].id,
            "Home Play opened details instead of launching the selected store version")
        ShellStore.invalidateLaunchInspection()
        ShellStore.pendingLaunchParams = null
        ShellStore.streamState = "idle"
        ShellStore.streamMessage = ""
        poster.activateAt(Qt.point(poster.width / 2, DesktopTokens.px(8)))
        check(AppController.route === "game-detail" && ShellStore.selectedGame.id === selected.id,
            "Home card body no longer opens details")
    }
    function run(windowHost) {
        host = windowHost
        const scaleIndex = Qt.application.arguments.indexOf("--details-scale")
        const scale = scaleIndex >= 0 ? Number(Qt.application.arguments[scaleIndex + 1]) : 1
        ShellStore.settings = Object.assign({}, ShellStore.settings, {onboardingCompleted:true, desktopUiScale:scale,
            resolution:"1920x1080", fps:60, codec:"h264"})
        DesktopTokens.uiScale = scale
        ShellStore.authGeneration = 42
        ShellStore.authSession = {user:{userId:"fixture-user",displayName:"Layout fixture"},provider:{idpId:"fixture-provider",code:"NVIDIA"}}
        ShellStore.nativeRuntimeReady = true
        const owner = ShellStore.catalogOwnerState
        owner.resetCloudActions()
        const selected = game(owned ? 0 : 1)
        selected.title = owned ? "Single-store game" : "A multi-store game with a longer title"
        selected.publisherName = owned ? "Example publisher" : "Example publisher with a longer name"
        selected.dlss = owned ? null : {frameGeneration: 2}
        selected.heroImageUrl = "qrc:/qt/qml/OpenNOW/res/brand/desktop-renew.jpg"
        if (owned) {
            selected.variants = selected.variants.slice(0, 1)
            selected.variants[0].libraryStatus = "PLATFORM_SYNC"
        } else {
            selected.variants.push({id:"789",store:"XBOX",libraryStatus:"NOT_OWNED",librarySelected:false,gfnStatus:"AVAILABLE",playStatus:"UNKNOWN"})
        }
        selected.availableStores = selected.variants.map(variant => variant.store)
        selected.lastPlayed = "2026-09-07T18:49:52Z"
        owner.catalogGames = [selected]
        owner.catalogState = "ready"
        owner.catalogComplete = true
        if (owned && !reportFocusCheck) verifyHomePlay(selected)
        ShellStore.selectedGame = selected
        AppController.navigate("game-detail")
        if (reportFocusCheck) {
            modal = find(host, "desktopGameModal")
            const backend = "VideoToolbox AV1/Metal with a longer backend description"
            ShellStore.lastSessionReport = {gameTitle:selected.title, durationMs:120000,
                mediaBackend:host.Window.window.height === 540 ? (backend + " ").repeat(8) : backend,
                transport:"NVST", decoderErrors:null, outputErrors:null, drops:{audioPacketDropCount:12345678}}
            AppController.showOverlay("session-report")
            return true
        }
        primary = bindDetail(host)
        detail(owned ? "ready" : "ownership_required")
        if (!owned) owner.selectedLaunchDecision = {status:"ownership_required",
            message:"Confirm that you already own this store version before adding it to your GeForce NOW library. This does not buy the game or grant a license."}
        modal = find(host, "desktopGameModal")
        scroll = find(modal, "gameDetailsScroll")
        polishLayout(modal)
        return true
    }
    function advance() {
        if (reportFocusCheck)
            return advanceReportFocus()
        polishLayout(modal)
        if (settling) {
            settling = false
            return 0
        }
        if (phase === 0) {
            const title = find(modal, "gameDetailsTitle")
            const publisher = find(modal, "gameDetailsPublisher")
            check(title && publisher && publisher.text.startsWith(modal.game.publisherName + " · "),
                "the details header does not lead with the publisher")
            check(Math.abs(title.mapToItem(modal, 0, 0).x - publisher.mapToItem(modal, 0, 0).x) <= 1,
                "the publisher and game title do not share a left edge")
            check(!find(modal, "gameDlssChips") && !find(modal, "gameDlssPanel"),
                "the game prompt still shows DLSS comparisons")
            inside(primary, scroll)
            inside(find(modal, "gameDetailsClose"), modal)
            const body = find(modal, "gameDetailsBody")
            const sections = [find(modal, "gameDetailsReadiness"), find(modal, "gameDetailsPrimaryActions"),
                find(modal, "cloudLibraryActions"), find(modal, "gameDetailsSummary")]
            for (let i = 0; i < sections.length; ++i) {
                inside(sections[i], body)
                if (i > 0) check(sections[i].y - sections[i - 1].y - sections[i - 1].height >= DesktopTokens.px(20) - 1,
                    "adjacent sections lost their scaled vertical spacing: " + [i, sections[i].y, sections[i - 1].y, sections[i - 1].height, body.spacing, DesktopTokens.uiScale])
            }
            const summary = sections[3]
            const bottom = summary.mapToItem(scroll.contentItem, 0, summary.height).y
            check(Math.abs(scroll.contentHeight - bottom - DesktopTokens.px(24)) <= 1, "bottom padding is missing from the scroll extent")
            for (const card of summary.children) {
                if (!card.visible || card.width <= 0 || card.height <= 0) continue
                inside(card, summary)
                if (card.objectName === "gameDetailsSummaryCard") contained(card)
            }
            controls = buttons(body)
            check(controls.length >= 7, "missing detail controls")
            const actions = Array.from(find(modal, "gameDetailsPrimaryActions").children).filter(child => child.visible)
            const toggles = Array.from(find(modal, "gameDetailsToggles").children).filter(child => child.visible)
            check(actions[0] === primary && actions[1].objectName === "gameDetailsToggles"
                && toggles.map(child => child.objectName).join() === "gameDetailsFavorite,gameDetailsStreamSettings",
                "the stream settings button does not sit right after the favorite star")
            const settingsButton = find(modal, "gameDetailsStreamSettings")
            check(!settingsButton.primary && !settingsButton.Accessible.checked, "the details show the settings button as selected")
            check(!find(modal, "gameDetailsTune"), "the summary still offers a separate Tune button")
            controls[0].forceActiveFocus()
            phase = 1
            return 0
        }
        if (phase === 1) {
            const control = controls[controlIndex]
            check(control.activeFocus, "Tab did not reach " + control.objectName + " " + control.text)
            inside(control, scroll)
            unobscured(control)
            if (++controlIndex < controls.length) {
                key = Qt.Key_Tab
                return 0
            }
            check(scroll.contentHeight - DesktopTokens.px(24) <= scroll.height || scroll.contentY > 0,
                "keyboard focus did not reveal the footer")
            scroll.contentY = Math.max(0, scroll.contentHeight - scroll.height)
            phase = 2
            return 0
        }
        if (phase === 2) {
            inside(find(modal, "gameDetailsSummary"), scroll)
            if (!owned) {
                find(modal, "desktopStoreVariant0").forceActiveFocus()
                key = Qt.Key_Return
                phase = 3
                return 0
            }
            phase = 4
            primary.forceActiveFocus()
            key = Qt.Key_Return
            return 0
        }
        if (phase === 3) {
            check(ShellStore.selectedGame.selectedVariantIndex === 0, "keyboard selection changed the wrong store")
            ShellStore.selectGameVariant(1)
            detail("ownership_required")
            primary.forceActiveFocus()
            key = Qt.Key_Return
            phase = 4
            return 0
        }
        if (phase === 4) {
            if (owned) {
                check(ShellStore.launchInspectRequestId !== "", "owned action bypassed launch inspection")
                client.requestFailed(ShellStore.launchInspectRequestId, "network_error", "Fixture stops before session allocation")
            } else {
                check(ShellStore.ownershipConfirmation && ShellStore.ownershipConfirmation.variantId === "456",
                    "unowned action did not confirm the selected store version")
                ShellStore.ownershipConfirmation = null
            }
            check(count("session.create") === 0, "layout interactions allocated a session")
            primary.forceActiveFocus()
            key = Qt.Key_Escape
            phase = 5
            return 0
        }
        if (phase === 5) {
            check(!modal.opened, "Escape did not dismiss details")
            AppController.navigate("game-detail")
            detail(owned ? "ready" : "ownership_required")
            polishLayout(modal)
            phase = 6
            return 0
        }
        if (phase === 6) {
            inside(primary, scroll)
            check(primary.activeFocus, "reopening did not restore primary action focus")
            if (Qt.application.arguments.indexOf("--details-bottom") >= 0)
                scroll.contentY = Math.max(0, scroll.contentHeight - scroll.height)
            phase = 7
            return 0
        }
        if (phase === 7) {
            check(!modal.streamSettingsOpen && !find(modal, "gameStreamSettings"),
                "the game's stream settings start open")
            const favorite = find(modal, "gameDetailsFavorite")
            check(favorite.themedGlyph === "star" && favorite.Accessible.name === "Add to GeForce NOW favorites",
                "a game that is not a favorite shows a filled star")
            modal.game = Object.assign({}, modal.game, {favorited: true})
            check(favorite.themedGlyph === "starFilled" && Qt.colorEqual(favorite.glyphInk, Theme.accentColor("amber"))
                && favorite.Accessible.name === "Remove from GeForce NOW favorites", "a favorite does not show a filled, tinted star")
            modal.game = Qt.binding(function() { return ShellStore.selectedGame })
            check(favorite.themedGlyph === "star", "the star kept the favorite fill")
            check(!find(modal, "gameDetailsStreamSettingsMarker").visible, "a game without overrides is marked custom")
            find(modal, "gameDetailsStreamSettings").clicked()
            phase = 8
            return 0
        }
        if (phase === 8) {
            const section = find(modal, "gameStreamSettings")
            check(modal.streamSettingsOpen && section && section.visible, "the settings button did not show the game's stream settings")
            check(AppController.route === "game-detail", "the game's stream settings left the details for the global settings")
            for (const name of ["gameDetailsHero", "gameDetailsBody", "gameDetailsSummary", "gameDetailsPrimaryActions"])
                check(!find(modal, name).visible, name + " is still shown beside the stream settings")
            check(scroll.contentY === 0, "the stream settings did not start at the top")
            const back = find(section, "gameStreamSettingsBack")
            check(back.activeFocus, "showing the stream settings did not focus Back")
            inside(section, scroll.contentItem)
            for (const name of ["gameStreamSettingsBack", "gameStreamSettingsPlay", "gameStreamSettingsTitle",
                    "gameStreamSettingsBadge", "gameStreamSettingsReset", "gameStreamResolution",
                    "gameStreamFrameRateRow", "gameStreamBitrateRow"])
                inside(find(section, name), section)
            for (const name of ["gameStreamSettingsBack", "gameStreamSettingsPlay", "gameStreamSettingsFavorite",
                    "gameStreamSettingsToggle", "gameStreamSettingsReset"])
                unobscured(find(section, name))
            const header = Array.from(find(section, "gameStreamSettingsHeader").children).filter(child => child.visible)
            const headerToggles = Array.from(find(section, "gameStreamSettingsToggles").children).filter(child => child.visible)
            check(header[header.length - 2].objectName === "gameStreamSettingsPlay"
                && header[header.length - 1].objectName === "gameStreamSettingsToggles"
                && headerToggles.map(child => child.objectName).join() === "gameStreamSettingsFavorite,gameStreamSettingsToggle",
                "the stream settings header does not keep the star and the settings button after Play")
            const toggle = find(section, "gameStreamSettingsToggle")
            check(toggle.primary && toggle.Accessible.checked, "the settings button does not read as selected in the stream settings")
            check(Math.abs(scroll.contentHeight - section.mapToItem(scroll.contentItem, 0, section.height).y) <= 1,
                "the stream settings do not define the scroll extent")
            check(find(modal, "gameDetailsDialog").height === Math.min(modal.maximumDialogHeight, Math.ceil(section.height)),
                "the dialog does not follow the stream settings' height")
            const sectionControls = buttons(section)
            check(sectionControls.length > 0 && sectionControls[0] === back
                && sectionControls[sectionControls.length - 1].objectName === "gameStreamGlobalSettings",
                "the stream settings do not run from Back to the global settings link")
            check(!find(section, "gameStreamSettingsReset").enabled && !ShellStore.hasGameStreamOverride(modal.game),
                "a game without overrides offers a reset")
            find(section, "gameStreamFps-120").clicked()
            const write = client.requests[client.requests.length - 1]
            check(write.method === "settings.set" && write.params.key === "gameStreamOverrides"
                && JSON.stringify(write.params.value) === JSON.stringify({"fixture-parent": {fps: 120}}),
                "the frame rate was not saved as this game's override: " + JSON.stringify(write))
            check(ShellStore.settings.fps === 60
                && !client.requests.some(item => item.method === "settings.set" && item.params.key === "fps"),
                "the game's frame rate changed the global setting")
            client.responseReceived(write.id, {key: write.params.key, value: write.params.value})
            phase = 9
            return 0
        }
        if (phase === 9) {
            const section = find(modal, "gameStreamSettings")
            check(ShellStore.hasGameStreamOverride(modal.game, "fps") && modal.customStreamSettings
                && find(section, "gameStreamSettingsReset").enabled && find(section, "gameStreamFrameRateDefault").visible,
                "the overridden frame rate is not marked custom")
            key = Qt.Key_Escape
            phase = 10
            return 0
        }
        if (phase === 10) {
            check(modal.opened && !modal.streamSettingsOpen && !find(modal, "gameStreamSettings"),
                "Escape did not return from the stream settings to the details")
            check(find(modal, "gameDetailsHero").visible && find(modal, "gameDetailsSummary").visible,
                "the details did not come back")
            check(find(modal, "gameDetailsStreamSettings").activeFocus, "leaving the stream settings did not focus their button")
            check(find(modal, "gameDetailsStreamSettingsMarker").visible, "the settings button does not mark the game's own settings")
            find(modal, "gameDetailsStreamSettings").clicked()
            phase = 11
            return 0
        }
        if (phase === 11) {
            const section = find(modal, "gameStreamSettings")
            const reset = find(section, "gameStreamSettingsReset")
            check(modal.streamSettingsOpen && find(section, "gameStreamSettingsBack").activeFocus,
                "the settings button did not reopen the stream settings")
            // Space on the focused reset disables it; focus must land on a visible control.
            reset.forceActiveFocus()
            key = Qt.Key_Space
            phase = 12
            return 0
        }
        if (phase === 12) {
            const section = find(modal, "gameStreamSettings")
            const write = client.requests[client.requests.length - 1]
            check(write.method === "settings.set" && write.params.key === "gameStreamOverrides"
                && JSON.stringify(write.params.value) === "{}", "reset did not remove the game's overrides")
            client.responseReceived(write.id, {key: write.params.key, value: write.params.value})
            check(find(section, "gameStreamSettingsBack").activeFocus, "reset left focus on a disabled control")
            bitrateStep = 0
            phase = 20
            return 0
        }
        // One key press from a bitrate off the slider's scale reaches the whole number next to it.
        if (phase === 20) {
            const bitrate = find(find(modal, "gameStreamSettings"), "gameStreamBitrate")
            const step = bitrateSteps[bitrateStep]
            ShellStore.applySetting("gameStreamOverrides", {"fixture-parent": {maxBitrateMbps: step.from}})
            check(bitrate.valueText === step.from + " Mbps", "the slider does not show the saved " + step.from + ": " + bitrate.valueText)
            writes = count("settings.set")
            bitrate.control.forceActiveFocus()
            key = step.key
            phase = 21
            return 0
        }
        if (phase === 21) {
            // The slider saves shortly after the last key press.
            if (count("settings.set") === writes) return 0
            const section = find(modal, "gameStreamSettings")
            const step = bitrateSteps[bitrateStep]
            const write = client.requests[client.requests.length - 1]
            check(write.params.key === "gameStreamOverrides"
                && write.params.value["fixture-parent"].maxBitrateMbps === step.to,
                "one step from " + step.from + " did not save " + step.to + ": " + JSON.stringify(write.params))
            client.responseReceived(write.id, {key: write.params.key, value: write.params.value})
            check(find(section, "gameStreamBitrate").valueText === step.to + " Mbps", "the slider does not show the new " + step.to)
            if (++bitrateStep < bitrateSteps.length) {
                phase = 20
                return 0
            }
            ShellStore.applySetting("gameStreamOverrides", {})
            inspections = count("catalog.launch.inspect")
            find(section, "gameStreamBitrate").control.forceActiveFocus()
            key = Qt.Key_Return
            phase = 13
            return 0
        }
        if (phase === 13) {
            check(!ShellStore.hasGameStreamOverride(modal.game) && !modal.customStreamSettings,
                "the game kept overrides after reset")
            check(count("catalog.launch.inspect") === inspections && ShellStore.launchInspectRequestId === "",
                "Return in the stream settings started the game")
            const back = find(find(modal, "gameStreamSettings"), "gameStreamSettingsBack")
            back.forceActiveFocus()
            key = Qt.Key_Return
            phase = 14
            return 0
        }
        if (phase === 14) {
            check(count("catalog.launch.inspect") === inspections && ShellStore.launchInspectRequestId === "",
                "Return on Back started the game")
            if (modal.streamSettingsOpen) key = Qt.Key_Space
            phase = 15
            return 0
        }
        if (phase === 15) {
            check(modal.opened && !modal.streamSettingsOpen && find(modal, "gameDetailsBody").visible,
                "Back did not return to the details")
            check(find(modal, "gameDetailsStreamSettings").activeFocus && !find(modal, "gameDetailsStreamSettingsMarker").visible,
                "Back did not focus the settings button, or the reset game is still marked custom")
            find(modal, "gameDetailsStreamSettings").clicked()
            phase = 16
            return 0
        }
        if (phase === 16) {
            check(modal.streamSettingsOpen, "the settings button did not show the stream settings again")
            const toggle = find(find(modal, "gameStreamSettings"), "gameStreamSettingsToggle")
            toggle.forceActiveFocus()
            key = Qt.Key_Space
            phase = 17
            return 0
        }
        if (phase === 17) {
            check(modal.opened && !modal.streamSettingsOpen && find(modal, "gameDetailsBody").visible,
                "pressing the settings button again did not return to the details")
            check(find(modal, "gameDetailsStreamSettings").activeFocus, "returning with the settings button lost its focus")
            return 1
        }
        return 1
    }
    property int inspections: 0
    property int writes: 0
    property int bitrateStep: 0
    readonly property var bitrateSteps: [
        {from: 13.81, key: Qt.Key_Right, to: 14}, {from: 13.81, key: Qt.Key_Left, to: 13},
        {from: 0.22, key: Qt.Key_Right, to: 1}, {from: 74, key: Qt.Key_Right, to: 75},
        {from: 195, key: Qt.Key_Right, to: 200}, {from: 20, key: Qt.Key_Right, to: 25}
    ]

    function advanceReportFocus() {
        if (settling) {
            settling = false
            return 0
        }
        const window = host.Window.window
        check(window.active, "the desktop report check requires an active window")
        const loader = find(host, "mainRouteLoader")
        const report = find(host, "desktopSessionReport")
        if (phase === 0 || phase === 2) {
            check(AppController.overlay === "session-report" && report,
                  "the desktop session report is not displayed")
            check(!loader.enabled, "the report left the background route enabled")
            const done = find(report, "sessionReportDoneButton")
            const panel = find(report, "sessionReportPanel")
            const notice = find(report, "sessionReportErrorStatus")
            const reportScroll = find(report, "sessionReportScroll")
            polishLayout(panel)
            check(panel.color.a === 1, "the report panel lets the previous screen show through")
            inside(notice, panel)
            inside(done, panel)
            inside(find(report, "sessionReportDiagnosticsButton"), panel)
            function verifyNoControllerGlyphs(item) {
                if (item.visible && item.hasOwnProperty("glyph")
                        && typeof item.glyph === "string" && item.glyph !== "")
                    check(false, "desktop session report displays controller glyph " + item.glyph)
                for (const child of item.children || []) verifyNoControllerGlyphs(child)
            }
            verifyNoControllerGlyphs(report)
            function verifyMetricBounds(item) {
                if (item.objectName === "sessionReportMetricValue") {
                    inside(item, item.parent.parent)
                    check(item.contentWidth <= item.width + 1, "the report metric overflows its column")
                }
                for (const child of item.children || []) verifyMetricBounds(child)
            }
            verifyMetricBounds(reportScroll)
            if (window.height === 540) {
                check(reportScroll.interactive, "the compact report metrics cannot scroll (body "
                    + reportScroll.height + ", content " + reportScroll.contentHeight + ")")
                const footerPosition = notice.mapToItem(panel, 0, 0)
                reportScroll.contentY = reportScroll.contentHeight - reportScroll.height
                check(notice.mapToItem(panel, 0, 0).y === footerPosition.y,
                    "scrolling the metrics moved the error status")
            }
            check(done.activeFocus, "the queued game modal callback stole report focus")
            if (phase === 2)
                find(report, "sessionReportDiagnosticsButton").forceActiveFocus()
            key = Qt.Key_Return
            phase++
            return 0
        }
        if (phase === 1) {
            check(AppController.overlay === "" && AppController.route === "game-detail",
                  "Done did not dismiss only the report")
            check(loader.enabled && playCount === 0,
                  "report Enter reached the background game action")
            check(find(modal, "desktopGamePlay").activeFocus,
                  "closing the report did not restore game modal focus")
            AppController.showOverlay("session-report")
            phase++
            return 0
        }
        if (phase === 3) {
            check(AppController.route === "diagnostics" && AppController.overlay === "",
                  "the focused report Diagnostics action did not navigate")
            const diagnostics = find(host, "desktopDiagnosticsScreen")
            check(window.desktopSurfaceActive && diagnostics,
                  "desktop Diagnostics switched to the console shell")
            const exportReport = find(diagnostics, "diagnosticsExportReportButton")
            const exportEvidence = find(diagnostics, "diagnosticsExportEvidenceButton")
            check(exportReport && exportReport.visible && exportReport.enabled,
                  "desktop Diagnostics redacted report export is unavailable")
            check(exportEvidence && exportEvidence.visible && exportEvidence.enabled,
                  "desktop Diagnostics live evidence export is unavailable")
            check(playCount === 0 && loader.enabled, "report input leaked to the game modal")
            AppController.navigate("settings")
            window.applyConsoleSurface(true)
            phase++
            return 0
        }
        if (phase === 4) {
            if (window.desktopSurfaceActive || !window.consoleLaunchInputReady)
                return 0
            check(AppController.route === "settings", "console mode did not open settings")
            AppController.goBack()
            check(AppController.route === "game-detail" && !find(host, "desktopDiagnosticsScreen"),
                  "console Back did not skip Diagnostics")
            AppController.navigate("diagnostics")
            check(AppController.route !== "diagnostics" && !window.desktopSurfaceActive
                  && !find(host, "desktopDiagnosticsScreen"),
                  "console mode stayed on Diagnostics after direct navigation")
            AppController.navigate("home")
            AppController.showOverlay("session-report")
            const consoleReport = find(host, "consoleSessionReport")
            check(consoleReport && !find(consoleReport, "sessionReportDiagnosticsButton"),
                  "console session report offers Diagnostics")
            key = Qt.Key_X
            phase++
            return 0
        }
        if (phase === 5) {
            check(AppController.route === "home" && AppController.overlay === "session-report",
                  "X left the console session report")
            key = Qt.Key_Return
            phase++
            return 0
        }
        check(AppController.route === "home" && AppController.overlay === "",
              "Done did not dismiss the console session report")
        return 1
    }
}
