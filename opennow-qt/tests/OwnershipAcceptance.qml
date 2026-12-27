import QtQuick
import OpenNOW

QtObject {
    property QtObject client: QtObject {
        property string state: "ready"
        property string lastError: ""
        property int sequence: 0
        property var requests: []
        signal responseReceived(string requestId, var result)
        signal requestFailed(string requestId, string code, string message)
        signal eventReceived(string name, var payload)
        function markUiReady() {}
        function logShellDiagnostic(message) {}
        function request(method, params, timeout) {
            const id = "ownership-" + (++sequence)
            requests.push({id:id, method:method, params:params})
            return id
        }
        function cancel(id) { requestFailed(id, "cancelled", "Cancelled"); return true }
    }
    function check(value, message) { if (!value) throw new Error("Ownership: " + message) }
    function game(selected) {
        return {id:"fixture-parent", uuid:"fixture-parent", title:"Store ownership fixture", playabilityState:"PLAYABLE", selectedVariantIndex:selected,
            availableStores:["STEAM", "EPIC"], isInLibrary:true, favorited:false, variants:[
                {id:"123", store:"STEAM", libraryStatus:"MANUAL", inLibrary:true, librarySelected:true, gfnStatus:"AVAILABLE", playStatus:"PLAYABLE"},
                {id:"456", store:"EPIC", libraryStatus:"NOT_OWNED", inLibrary:false, librarySelected:false, gfnStatus:"AVAILABLE", playStatus:"UNKNOWN"}
            ]}
    }
    function request(id) { return client.requests.find(item => item.id === id) }
    function count(method) { return client.requests.filter(item => item.method === method).length }
    function find(item, name) {
        if (item.objectName === name) return item
        for (const child of item.children || []) {
            const found = find(child, name)
            if (found) return found
        }
        return null
    }
    function replyInspection(status, freshGame) {
        const pending = request(ShellStore.launchInspectRequestId)
        check(pending && pending.method === "catalog.launch.inspect", "missing shared launch inspection")
        client.responseReceived(pending.id, {appId:pending.params.appId, variantId:pending.params.variantId,
            scope:ShellStore.catalogOwnerState.authScope, game:freshGame || ShellStore.selectedGame,
            decision:{status:status,message:status === "ready" ? "Ready to play this store version." : "Ownership of this store version must be confirmed."}})
    }
    function detail(status) {
        const owner = ShellStore.catalogOwnerState
        owner.cancelDetailRequest()
        owner.selectedLaunchDecision = {status:status, message:status === "ownership_required" ? "Confirm that you already own the Epic Games Store license." : "Ready to play this store version."}
    }
    function bindDetail(host) {
        const modal = find(host, "desktopGameModal")
        const primary = find(host, "desktopGamePlay") || find(host, "consolePlayButton")
        check(primary, "production detail action was not created")
        if (modal) modal.game = Qt.binding(function() { return ShellStore.selectedGame })
        else {
            let item = primary
            while (item && item.previewGame === undefined) item = item.parent
            check(item, "production console detail was not created")
            item.previewGame = null
        }
        return primary
    }
    function verifyRendered(host) {
        const primary = find(host, "desktopGamePlay") || find(host, "consolePlayButton")
        const bounds = find(host, "gameDetailsDialog") || host
        check(primary && primary.visible, "rendered primary action is missing")
        const top = primary.mapToItem(bounds, 0, 0)
        const bottom = primary.mapToItem(bounds, primary.width, primary.height)
        check(top.x >= 0 && top.y >= 0 && bottom.x <= bounds.width && bottom.y <= bounds.height,
            "rendered primary action is clipped at this size or scale")
        if (ShellStore.ownershipConfirmation) {
            const confirm = find(host, "cloudOwnershipConfirm")
            check(confirm && confirm.visible, "rendered confirmation action is missing")
            const edge = confirm.mapToItem(host, confirm.width, confirm.height)
            check(edge.x <= host.width && edge.y <= host.height, "confirmation exceeds the window")
        }
        return true
    }
    function favoriteGame(id, favorited) {
        return Object.assign(game(0), {id:id, uuid:id, title:id, favorited:favorited})
    }
    function favorites() { return JSON.stringify(ShellStore.favoriteGameIds) }
    function answerFavorites(owner, games) {
        owner.refreshFavorites()
        client.responseReceived(owner.favoritesRequestId, {games:games,sections:[],coverage:"unknown",complete:false,scope:owner.authScope})
    }
    function answerWrite(owner, game) {
        const write = request(owner.favoriteWriteRequestId)
        client.responseReceived(write.id, {appId:write.params.appId,variantId:"",scope:owner.authScope,game:game})
        return write
    }
    function verifyFavorites(owner) {
        const target = ShellStore.selectedGame
        const ownershipMessage = owner.mutationMessage
        ShellStore.toggleFavorite(target)
        const add = request(owner.favoriteWriteRequestId)
        check(add.method === "catalog.favorites.add" && add.params.appId === "fixture-parent"
            && add.params.scope.generation === 42, "favorite was not sent to the account by its game ID")
        check(ShellStore.isFavorite(target) && !ShellStore.cloudMutationBusy, "favorite waited for the account or blocked Play")
        client.requestFailed(add.id, "network_error", "The response was lost")
        check(!ShellStore.isFavorite(target) && ShellStore.favoriteChangeError !== "" && owner.mutationMessage === ownershipMessage,
            "a favorite that failed was kept, failed silently or replaced an ownership message")
        check(count("catalog.favorites.add") === 1, "a failed favorite was sent again")

        // Quick changes to one game leave only the last one waiting.
        ShellStore.toggleFavorite(target)
        ShellStore.toggleFavorite(target)
        ShellStore.toggleFavorite(target)
        check(count("catalog.favorites.add") === 2 && owner.favoriteWrites.length === 2, "quick changes were all queued")
        answerWrite(owner, Object.assign({}, target, {favorited:true}))
        answerWrite(owner, Object.assign({}, target, {favorited:true}))
        check(ShellStore.isFavorite(target) && owner.favoriteWrites.length === 0, "the last quick change was lost")

        // The account's list wins, in this device's Home order, with games outside Library.
        const outside = favoriteGame("outside-library", true)
        const read = owner.favoritesRequestId
        check(read !== "", "the account list was not read after the last change")
        client.responseReceived(read, {games:[outside, Object.assign({}, target, {favorited:true})],sections:[],scope:owner.authScope})
        check(favorites() === '["fixture-parent","outside-library"]' && ShellStore.favoriteGames.length === 2,
            "another device's favorite did not arrive")
        ShellStore.setHomeOrder(["outside-library", "fixture-parent"])
        answerFavorites(owner, [Object.assign({}, target, {favorited:true}), outside])
        check(favorites() === '["outside-library","fixture-parent"]', "a refresh lost the Home order")
        owner.refreshFavorites()
        client.requestFailed(owner.favoritesRequestId, "network_error", "Favorites could not be refreshed")
        check(ShellStore.favoriteGames.length === 2 && ShellStore.favoritesError !== "", "a failed read erased the last good list")
        answerFavorites(owner, [Object.assign({}, target, {favorited:true})])
        check(favorites() === '["fixture-parent"]', "a favorite removed on another device stayed")

        // A failed removal goes back to its place.
        answerFavorites(owner, [Object.assign({}, target, {favorited:true}), outside])
        ShellStore.toggleFavorite(target)
        check(favorites() === '["outside-library"]', "a removal waited for the account")
        client.requestFailed(owner.favoriteWriteRequestId, "network_error", "The response was lost")
        check(favorites() === '["fixture-parent","outside-library"]', "a failed removal lost its Home position")

        // A Library read that began before a removal cannot bring the favorite back.
        ShellStore.toggleFavorite(target)
        answerWrite(owner, Object.assign({}, target, {favorited:false}))
        owner.catalogGames = [Object.assign(game(0), {favorited:true})]
        answerFavorites(owner, [outside])
        check(favorites() === '["outside-library"]', "an old Library page restored a removed favorite")
        owner.catalogGames = [game(0)]

        // Library names favorites the account's list left out; the list decides about those it had.
        owner.resetCloudActions()
        ShellStore.setSetting("favoriteGameIds", ["fixture-parent", "outside-library"])
        owner.catalogComplete = false
        answerFavorites(owner, [outside])
        check(favorites() === '["fixture-parent","outside-library"]', "a list read before Library moved or lost a favorite")
        owner.catalogGames = [Object.assign(game(0), {favorited:true})]
        owner.catalogComplete = true
        owner.readFavoriteExtras()
        owner.syncFavorites()
        check(favorites() === '["fixture-parent","outside-library"]', "a favorite only Library knew was lost")
        answerFavorites(owner, [outside, Object.assign({}, target, {favorited:true})])
        answerFavorites(owner, [outside])
        check(favorites() === '["outside-library"]', "an old Library flag kept a favorite removed elsewhere")
        owner.catalogGames = [game(0)]

        // Home pins from before favorites were on the account are added to it once.
        owner.resetCloudActions()
        ShellStore.settings = Object.assign({}, ShellStore.settings, {favoriteGameIds:["pin-a", "outside-library", "pin-gone", "pin-b"], favoritesAccount:""})
        const adds = count("catalog.favorites.add")
        answerFavorites(owner, [outside])
        check(count("catalog.favorites.add") === adds + 1 && ShellStore.favoriteGameIds.length === 4, "Home pins were dropped or sent all at once")
        answerWrite(owner, favoriteGame("pin-a", true))
        client.requestFailed(owner.favoriteWriteRequestId, "catalog_game_not_found", "Gone")
        check(ShellStore.settings.favoritesAccount === "moving:fixture-provider:fixture-user", "pins counted as moved before the last one")
        answerWrite(owner, favoriteGame("pin-b", true))
        check(ShellStore.settings.favoritesAccount === "fixture-provider:fixture-user"
            && favorites() === '["pin-a","outside-library","pin-b"]', "Home pins did not move to the account")

        // A pin that got no answer stays on Home and is tried again next time.
        owner.resetCloudActions()
        ShellStore.settings = Object.assign({}, ShellStore.settings, {favoriteGameIds:["pin-c"], favoritesAccount:""})
        answerFavorites(owner, [])
        const refused = request(owner.favoriteWriteRequestId)
        client.responseReceived(refused.id, {appId:"pin-c",variantId:"",scope:owner.authScope,outcome:"unconfirmed",
            error:{code:"upstream_error",httpStatus:503}, game:favoriteGame("pin-c", false)})
        client.responseReceived(owner.favoritesRequestId, {games:[],sections:[],scope:owner.authScope})
        check(favorites() === '["pin-c"]' && ShellStore.settings.favoritesAccount === "moving:fixture-provider:fixture-user" && owner.favoriteWrites.length === 0,
            "a Home pin was lost to a server error or retried in a loop")
        check([{code:"graphql_error",graphql:[{code:"BAD_USER_INPUT"}]}, {code:"upstream_error",httpStatus:404}].every(owner.favoriteRefused)
            && ![{code:"graphql_error",graphql:[{code:"UNAUTHENTICATED"}]}, {code:"graphql_error",graphql:[{code:null}]},
                {code:"http_unauthorized",httpStatus:401}].some(owner.favoriteRefused), "a refusal was mistaken for a passing failure or the reverse")
        owner.resetCloudActions()
        answerFavorites(owner, [])
        client.responseReceived(owner.favoriteWriteRequestId, {appId:"pin-c",variantId:"",scope:owner.authScope,outcome:"unconfirmed",
            error:{code:"graphql_error",httpStatus:200,graphql:[{code:"BAD_USER_INPUT"}]}, game:favoriteGame("pin-c", false)})
        check(favorites() === "[]" && ShellStore.settings.favoritesAccount === "fixture-provider:fixture-user", "a Home pin NVIDIA refused was kept")

        // Another account never shows this one's favorites.
        owner.resetCloudActions()
        ShellStore.settings = Object.assign({}, ShellStore.settings, {favoriteGameIds:["theirs"], favoritesAccount:"moving:fixture-provider:someone-else"})
        check(ShellStore.favoriteGameIds.length === 0, "another account's favorites were shown")
        const before = count("catalog.favorites.add")
        owner.catalogComplete = false
        answerFavorites(owner, [])
        owner.syncFavorites()
        check(favorites() === "[]", "another account's favorites appeared before Library was read")
        owner.catalogComplete = true
        answerFavorites(owner, [outside])
        check(favorites() === '["outside-library"]' && count("catalog.favorites.add") === before
            && ShellStore.settings.favoritesAccount === "fixture-provider:fixture-user", "another account's favorites were uploaded")
        const stale = (ShellStore.toggleFavorite(target), owner.favoriteWriteRequestId)
        owner.resetCloudActions()
        client.responseReceived(stale, {appId:"fixture-parent",variantId:"",game:Object.assign({}, target, {favorited:true})})
        check(owner.mutationState === "idle" && owner.remoteFavorites.length === 0, "an answer for the previous session was used")
        ShellStore.settings = Object.assign({}, ShellStore.settings, {favoriteGameIds:[]})
    }
    function run(host) {
        const owner = ShellStore.catalogOwnerState
        ShellStore.settings = Object.assign({}, ShellStore.settings, {onboardingCompleted:true, favoriteGameIds:[], favoritesAccount:"fixture-provider:fixture-user",
            desktopUiScale:Qt.application.arguments.indexOf("--ownership-scaled") >= 0 ? 1.4 : 1})
        ShellStore.authGeneration = 42
        ShellStore.authSession = {user:{userId:"fixture-user",displayName:"Library fixture"},provider:{idpId:"fixture-provider",code:"NVIDIA"}}
        ShellStore.nativeRuntimeReady = true
        owner.resetCloudActions()
        owner.catalogGames = [game(0)]
        owner.catalogState = "ready"
        owner.catalogComplete = true
        ShellStore.selectedGame = game(1)
        AppController.navigate("game-detail")
        const primary = bindDetail(host)
        detail("ownership_required")
        const initialWrites = count("catalog.ownership.add")
        primary.clicked()
        check(owner.ownershipConfirmation && owner.ownershipConfirmation.variantId === "456", "Own Game did not capture the exact Epic variant")
        check(count("catalog.ownership.add") === initialWrites, "opening confirmation wrote ownership")
        owner.ownershipConfirmation = null
        check(count("catalog.ownership.add") === initialWrites, "cancelling wrote ownership")
        ShellStore.requestOwnershipConfirmation("add")
        ShellStore.selectGameVariant(0)
        ShellStore.confirmOwnership()
        check(count("catalog.ownership.add") === initialWrites, "variant change kept stale confirmation")
        ShellStore.selectGameVariant(1)
        ShellStore.requestOwnershipConfirmation("add")
        const confirm = find(host, "cloudOwnershipConfirm")
        check(confirm, "production ownership confirmation button was not created")
        confirm.clicked()
        const mutation = request(owner.mutationRequestId)
        check(mutation.method === "catalog.ownership.add" && mutation.params.appId === "fixture-parent"
            && mutation.params.variantId === "456" && mutation.params.confirmedExistingLicense === true
            && mutation.params.scope.generation === 42, "ownership mutation target or confirmation was lost")
        const beforeDuplicate = client.requests.length
        ShellStore.confirmOwnership()
        check(client.requests.length === beforeDuplicate, "confirmation sent twice")
        const updated = game(1)
        updated.variants[1] = Object.assign({}, updated.variants[1], {libraryStatus:"MANUAL", inLibrary:true, librarySelected:true, playStatus:"PLAYABLE"})
        client.responseReceived(mutation.id, {appId:"fixture-parent", variantId:"456", scope:owner.authScope,
            outcome:"acknowledged", reconciliation:"confirmed", game:updated, message:"Cloud ownership confirmed."})
        check(owner.mutationState === "confirmed" && ShellStore.selectedGame.variants[1].libraryStatus === "MANUAL", "fresh ownership was not adopted")
        check(count("session.create") === 0 && count("session.remote.list") === 0, "confirming ownership auto-launched")
        ShellStore.selectPreferredVariant()
        const preference = request(owner.mutationRequestId)
        check(preference.method === "catalog.ownership.select" && preference.params.variantId === "456", "preference changed the wrong store")
        client.requestFailed(preference.id, "network_error", "The response was lost")
        check(owner.mutationState === "unconfirmed" && owner.mutationMessage.indexOf("confirm") >= 0, "ambiguous mutation was hidden")
        check(count("catalog.ownership.select") === 1, "ambiguous mutation was retried")
        verifyFavorites(owner)

        ShellStore.selectedGame = game(1)
        const beforeStops = count("session.stop")
        const beforeCreates = count("session.create")
        ShellStore.activeSession = {sessionId:"existing-seat",appId:"999",status:2}
        ShellStore.launchSelectedGame()
        replyInspection("ownership_required")
        check(count("session.remote.list") === 0 && count("session.stop") === beforeStops && count("session.create") === beforeCreates,
            "unowned launch disturbed the existing game")
        check(ShellStore.activeSession.sessionId === "existing-seat", "failed guard dropped the active seat")
        ShellStore.selectedGame = game(0)
        ShellStore.launchSelectedGame()
        const staleInspection = request(ShellStore.launchInspectRequestId)
        ShellStore.selectGameVariant(1)
        client.responseReceived(staleInspection.id, {appId:"fixture-parent",variantId:"123",scope:owner.authScope,decision:{status:"ready"}})
        check(count("session.remote.list") === 0, "variant change accepted stale ready decision")
        ShellStore.selectedGame = game(0)
        ShellStore.launchSelectedGame()
        replyInspection("ready")
        const discovery = request(ShellStore.remoteSessionsRequestId)
        check(discovery && discovery.params.appId === "123" && discovery.params.catalogAppId === "fixture-parent", "launch boundary conflated parent and variant IDs")
        client.responseReceived(discovery.id, {sessions:[{sessionId:"existing-seat",appId:"999",streamingBaseUrl:"https://fixture.invalid/"}]})
        ShellStore.resolveSessionConflict("new")
        replyInspection("ownership_required")
        check(count("session.stop") === beforeStops && ShellStore.activeSession.sessionId === "existing-seat", "failed replacement guard stopped the existing game")

        ShellStore.activeSession = null
        const staleGame = game(0)
        staleGame.variants[0].inLibrary = false
        ShellStore.selectedGame = staleGame
        ShellStore.launchSelectedGame()
        replyInspection("ready", game(0))
        check(request(ShellStore.remoteSessionsRequestId).params.accountLinked === true, "fresh selected-variant metadata did not replace the stale launch flags")
        client.responseReceived(ShellStore.remoteSessionsRequestId, {sessions:[]})
        check(request(ShellStore.launchInspectRequestId).method === "catalog.launch.inspect", "create continuation bypassed revalidation")
        client.requestFailed(ShellStore.launchInspectRequestId, "upstream_error", "Availability could not be refreshed")
        check(count("session.create") === beforeCreates, "failed create guard allocated a seat")
        ShellStore.createPendingSession()
        replyInspection("ready")
        const created = request(ShellStore.streamCreateRequestId)
        check(created.params.appId === "123" && created.params.variantId === "123" && created.params.scope.generation === 42, "fresh create lost exact selection")
        client.responseReceived(created.id, {session:null})
        ShellStore.pendingLaunchParams = null
        ShellStore.streamState = "idle"
        ShellStore.acceptDirectLaunch("456", "Store ownership fixture")
        const lookup = request(ShellStore.directLookupRequestId)
        check(lookup.method === "catalog.game.get" && lookup.params.variantId === "456", "numeric direct launch did not resolve exact variant")
        client.responseReceived(lookup.id, {game:game(0),scope:owner.authScope})
        check(ShellStore.selectedGame.selectedVariantIndex === 1 && request(ShellStore.launchInspectRequestId).params.variantId === "456", "direct launch silently reused Steam")
        replyInspection("ownership_required")
        check(!ShellStore.gameMatchesDirectLaunch(game(0), {appId:"999",title:"Store ownership fixture"}), "direct ID mismatch fell back to title")
        owner.catalogGames = [game(0)]
        const writesBeforeResume = count("catalog.ownership.add") + count("catalog.ownership.select")
        ShellStore.selectGameForSession({appId:"456"})
        check(ShellStore.selectedGame.selectedVariantIndex === 1 && writesBeforeResume === count("catalog.ownership.add") + count("catalog.ownership.select"),
            "existing-seat selection changed stores or wrote ownership")
        ShellStore.selectedGame = game(1)
        const removedVariant = game(0)
        removedVariant.variants = removedVariant.variants.slice(0, 1)
        owner.adoptGame(removedVariant)
        check(ShellStore.selectedGame.selectedVariantIndex === -1 && ShellStore.selectedLaunchAppId() === "",
            "detail refresh replaced a missing selected variant with another store")

        ShellStore.selectedGame = game(0)
        const createsBeforeOutage = count("session.create")
        ShellStore.launchSelectedGame()
        replyInspection("ready")
        client.requestFailed(ShellStore.remoteSessionsRequestId, "session_discovery_failed", "A region is unavailable")
        check(ShellStore.launchInspectStage === "create" && ShellStore.lastError === "",
            "a regional outage blocked the new launch or bypassed revalidation")
        replyInspection("ready")
        check(count("session.create") === createsBeforeOutage + 1,
            "a new launch did not reach CloudMatch after incomplete discovery")
        client.requestFailed(ShellStore.streamCreateRequestId, "session_conflict", "An existing game is running")
        check(ShellStore.launchConflictDetected, "CloudMatch's existing-session conflict was lost")
        replyInspection("ready")
        client.requestFailed(ShellStore.remoteSessionsRequestId, "session_discovery_failed", "The existing game could not be found")
        check(ShellStore.streamState === "error" && count("session.create") === createsBeforeOutage + 1
            && count("session.stop") === beforeStops,
            "failed conflict discovery created another session or stopped the existing game")
        ShellStore.pendingLaunchParams = null
        ShellStore.launchConflictDetected = false
        ShellStore.streamState = "idle"

        ShellStore.lastError = ""
        owner.mutationMessage = ""
        owner.catalogGames = [game(0)]
        owner.catalogState = "ready"
        ShellStore.selectedGame = game(1)
        detail("ownership_required")
        AppController.navigate("game-detail")
        const currentPrimary = bindDetail(host)
        ShellStore.requestOwnershipConfirmation("add")
        check(currentPrimary.text === "I own this game", "unowned production action was labeled " + currentPrimary.text)
        check(find(host, "cloudOwnershipConfirm"), "final production confirmation is missing")
        if (Qt.application.arguments.indexOf("--ownership-error") >= 0) {
            owner.ownershipConfirmation = null
            owner.mutationState = "unconfirmed"
            owner.mutationMessage = "Could not confirm the update. Refresh this game before trying again; it may already have reached GeForce NOW."
        }
        if (Qt.application.arguments.indexOf("--ownership-scaled") >= 0) DesktopTokens.uiScale = 1.4
        return true
    }
}
