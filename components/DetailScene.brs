' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' source/components/DetailScene.brs

' copyright 2026 Joe Huss
'


sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' UI nodes
    m.backButton = m.top.FindNode("backButton")
    m.titleLabel = m.top.FindNode("titleLabel")
    m.posterImage = m.top.FindNode("posterImage")
    m.descriptionLabel = m.top.FindNode("descriptionLabel")
    m.playButton = m.top.FindNode("playButton")
    m.infoLabel = m.top.FindNode("infoLabel")
    m.favoriteButton = m.top.FindNode("favoriteButton")
    m.ratingButton = m.top.FindNode("ratingButton")
    m.ratingBadge = m.top.FindNode("ratingBadge")
    m.contentRatingLabel = m.top.FindNode("contentRatingLabel")
    m.loadingLabel = m.top.FindNode("loadingLabel")
    m.fetchSpinner = m.top.FindNode("fetchSpinner")
    m.watchedButton = m.top.FindNode("watchedButton")
    m.likeButton = m.top.FindNode("likeButton")
    m.collectionButton = m.top.FindNode("collectionButton")
    ' [S-roku-47 phlix-roku-077] marker list/delete surface button.
    m.markerButton = m.top.FindNode("markerButton")
    ' [S-roku-029 phlix-roku-033] next-episode CTA button (row three).
    m.nextEpisodeButton = m.top.FindNode("nextEpisodeButton")

    if m.backButton <> invalid then
        m.backButton.ObserveField("buttonSelected", "OnBackPressed")
    end if

    if m.playButton <> invalid then
        m.playButton.ObserveField("buttonSelected", "OnPlayPressed")
    end if

    if m.favoriteButton <> invalid then
        m.favoriteButton.ObserveField("buttonSelected", "OnFavoriteToggle")
    end if

    if m.ratingButton <> invalid then
        m.ratingButton.ObserveField("buttonSelected", "OnRatingCommit")
    end if

    if m.watchedButton <> invalid then
        m.watchedButton.ObserveField("buttonSelected", "OnWatchedToggle")
    end if

    if m.likeButton <> invalid then
        m.likeButton.ObserveField("buttonSelected", "OnLikeToggle")
    end if

    if m.collectionButton <> invalid then
        m.collectionButton.ObserveField("buttonSelected", "OnCollectionPressed")
    end if
    ' [S-roku-47 phlix-roku-077] marker button opens the listing panel.
    if m.markerButton <> invalid then
        m.markerButton.ObserveField("buttonSelected", "OnMarkersPressed")
    end if
    ' [S-roku-029 phlix-roku-033] the next-episode stop launches the row the
    ' rail op answered for this series.
    if m.nextEpisodeButton <> invalid then
        m.nextEpisodeButton.ObserveField("buttonSelected", "OnNextEpisodePressed")
    end if

    ' [S-roku-37 phlix-roku-041] Collection picker wiring: selection is
    ' index-keyed into m.pickerCollections (the same law the similar grid
    ' uses), and the row list is rebuilt on every open, so a mutation never
    ' rides a stale position guess.
    m.collectionPickerPanel = m.top.FindNode("collectionPickerPanel")
    m.collectionPickerTitle = m.top.FindNode("collectionPickerTitle")
    m.collectionPickerList = m.top.FindNode("collectionPickerList")
    m.pickerCollections = []
    m.pickerMode = "add"
    ' [S-roku-37 r3 fix] Ownership stamp of the OPEN picker: the rows and mode
    ' were built for THIS item. A row action against a switched screen item is
    ' refused on this stamp (r4 MAJOR step 2), and the stamp dies with every
    ' picker exit path.
    m.pickerItemId = ""
    if m.collectionPickerList <> invalid then
        m.collectionPickerList.ObserveField("itemSelected", "OnCollectionRowSelected")
    end if

    ' [S-roku-47 phlix-roku-077] Markers overlay wiring: rows are the merged
    ' five-leg listing (one getItemMarkers per server MarkerType value, the
    ' only id-bearing read route); selection is index-keyed into m.markerRows
    ' rebuilt on every open — the same law the collection picker obeys, so a
    ' delete never rides a stale position guess.
    m.markersPanel = m.top.FindNode("markersPanel")
    m.markersPanelTitle = m.top.FindNode("markersPanelTitle")
    m.markersList = m.top.FindNode("markersList")
    m.markerRows = []
    m.markerReqQueue = []
    m.markersFetchPending = false
    m.markersPanelVisible = false
    ' [S-roku-47] Ownership stamp of the OPEN panel (the S-roku-37 r3 law):
    ' the rows were built for THIS item; a row action after a screen switch is
    ' refused on this stamp, and the stamp dies with every panel exit path.
    m.markersItemId = ""
    ' Delete-response context: ApiTask.ApplyEnvelope echoes only op/ok/data/
    ' error, so the arm remembers which row the dispatch named (set ONLY on a
    ' true SendMutation return — a swallowed request must not strand a phantom).
    m.pendingDeleteMarkerId = ""
    if m.markersList <> invalid then
        m.markersList.ObserveField("itemSelected", "OnMarkerRowSelected")
    end if

    ' [S-roku-028 phlix-roku-032] Play-from-beginning options menu, built on
    ' the markers/picker overlay precedent: an in-scene mode opened by the
    ' Options key, its single row committing the ONLY producer of the
    ' resume-overwrite (completeSession reached_end:false — the server has
    ' no start_from param; verified read-only against SessionController).
    ' Ownership stamp rides the S-roku-37 r3 law: the rows were built for
    ' THIS item. m.startOverItemId stamps the in-flight clear so a strayed
    ' answer never chains a play onto a switched screen item.
    m.optionsPanel = m.top.FindNode("optionsPanel")
    m.optionsPanelTitle = m.top.FindNode("optionsPanelTitle")
    m.optionsList = m.top.FindNode("optionsList")
    m.optionsPanelVisible = false
    m.optionsItemId = ""
    m.startOverItemId = ""
    if m.optionsList <> invalid then
        m.optionsList.ObserveField("itemSelected", "OnOptionsRowSelected")
    end if

    ' [S-roku-43c phlix-roku-044] Trailers / extras / cast listing surface
    ' (the display half of S-roku-43; part 1 f08175fe landed the ApiClient
    ' legs). [S-roku-011 phlix-roku-011] A section earns a strip stop only
    ' when it has rows AND its rows carry a real action — the two-gate law
    ' SectionHasRows + SectionHasRowAction (source/lib/
    ' DetailEnrichmentLaws.brs). Trailer/extra rows are TMDB links and
    ' server-local file paths: nothing a Roku Video can play, and the row
    ' ids are media_extras UUIDs, not media_items ids, so the standard
    ' getItem->getItemPlaybackInfo->PlayerScene.Show launch law has no
    ' honest carrier. Surfacing a focusable list whose OK does nothing is
    ' the dead-end bait the finding convicted, so those two panels are now
    ' HIDDEN per the repo's honest-degradation idiom: the stops never
    ' become visible and ShowDetailSectionPanel refuses them at the door.
    ' The legs still run and the chrome still exists (CHECK-113 pins) —
    ' the re-arm when the server grows a playable-extra contract is one
    ' allow-list line. Cast/crew are built from the detail payload itself
    ' (shapeDetail riders cast/crew — there is NO /cast route), and cast
    ' rows are credits prose, not a play affordance, so the cast section
    ' keeps its surface and costs zero requests. Headings ride Translate at
    ' open (detail_row_trailers / detail_row_extras / detail_row_cast —
    ' existing catalog keys, zero additions): no static XML chrome, the
    ' S-roku-37 picker precedent.
    m.trailersButton = m.top.FindNode("trailersButton")
    m.extrasButton = m.top.FindNode("extrasButton")
    m.castButton = m.top.FindNode("castButton")
    m.trailersPanel = m.top.FindNode("trailersPanel")
    m.trailersPanelTitle = m.top.FindNode("trailersPanelTitle")
    m.trailersList = m.top.FindNode("trailersList")
    m.extrasPanel = m.top.FindNode("extrasPanel")
    m.extrasPanelTitle = m.top.FindNode("extrasPanelTitle")
    m.extrasList = m.top.FindNode("extrasList")
    m.castPanel = m.top.FindNode("castPanel")
    m.castPanelTitle = m.top.FindNode("castPanelTitle")
    m.castList = m.top.FindNode("castList")
    if m.trailersButton <> invalid then
        m.trailersButton.ObserveField("buttonSelected", "OnTrailersPressed")
    end if
    if m.extrasButton <> invalid then
        m.extrasButton.ObserveField("buttonSelected", "OnExtrasPressed")
    end if
    if m.castButton <> invalid then
        m.castButton.ObserveField("buttonSelected", "OnCastPressed")
    end if
    ' Fetched section rows (label strings) + the cast rows built per render.
    m.trailerRows = []
    m.extrasRows = []
    m.castRows = []
    ' Which detail listing is currently open ('' = none): focus and teardown
    ' resolve the owning panel/button through this stamp.
    m.detailPanelOpen = ""
    ' Enrichment chain state: the three read legs queue and run through the
    ' SAME serialized apiTask door SendMutation provides — never back-to-
    ' back re-runs of one node (the CR-1 over-reach mechanics: firing several
    ' control="run" strokes without waiting for responses raced the runs
    ' against each other). Ownership stamp mirrors markersItemId.
    m.enrichQueue = []
    m.enrichFetchPending = false
    m.enrichItemId = ""

    ' [review roku__gameux CR-1] "More Like This" overlay wiring: selection is
    ' index-keyed into m.similarItems (the SearchScene results[] idiom), and
    ' the panel is entered ONLY through the OnActionDown ladder once it has
    ' content — visible is false until then, so no phantom focus stop exists.
    m.similarGrid = m.top.FindNode("similarGrid")
    m.similarPanel = m.top.FindNode("similarPanel")
    m.similarItems = []
    if m.similarGrid <> invalid then
        m.similarGrid.ObserveField("itemSelected", "OnSimilarSelected")
    end if

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.itemId = ""
    m.item = invalid
    m.playbackInfo = invalid

    ' R6.3: autoPlayOnLoad triggers auto-play after the item finishes loading.
    ' Set by PhlixApp.ProcessDeepLink for deep-linked movie/episode content.
    m.autoPlayOnLoad = false

    ' Actions-strip focus state machine. "none" = scene holds focus (play-on-OK
    ' works); "play"/"favorite"/"rating"/"watched"/"like"/"collection" = that
    ' strip button holds focus; "similar" = the "More Like This" overlay grid
    ' holds focus [CR-1; S-roku-01 widened the stop set to every visible
    ' button of both in-canvas rows]; "collectionPicker" = the collection
    ' picker overlay list holds focus [S-roku-37]; "markersPanel" = the markers
    ' overlay list holds focus [S-roku-47].
    m.actionFocus = "none"
    m.pendingRating = 0
    m.userData = invalid

    ' R7.11: Collections state - list of available collections.
    ' [S-roku-37 r1] Wire truth (server origin): GET /collections returns
    ' Collection::toArray() rows — id/name/library_id/... — and NO items key;
    ' membership is therefore NOT readable from the list. m.membership maps
    ' trimmed collection-id -> Boolean, filled ONLY by the bounded sequential
    ' GET /collections/{id} prefetch chain (the detail route is the sole
    ' wire source of an item list); absent key = membership UNKNOWN, and an
    ' unknown row degrades honestly to an add candidate. m.membershipLoaded
    ' gates reopen; m.probeQueue/m.probeCurrent are the chain cursor;
    ' m.lastMutation remembers which collection the in-flight add/remove
    ' named so the success arm can update the map (no response echo exists:
    ' ApiTask.ApplyEnvelope carries only op/ok/data/error).
    ' [S-roku-37 r2 fix2] The map is PER-ITEM derived truth, and the scene
    ' node is REUSED across deep-link re-pushes (PhlixApp.PushScreen runs
    ' LoadItem on the existing node; Init never re-runs), so the map carries
    ' the identity of the item it was built for: m.membershipItemId. A map
    ' whose owner is not the item on screen is never fresh — it can never
    ' speak for the current item (r3 MAJOR: previous item's truth flipping
    ' this item's picker mode).
    m.collections = []
    m.membership = {}
    m.membershipItemId = ""
    m.membershipLoaded = false
    m.probeQueue = []
    m.probeCurrent = ""
    m.lastMutation = invalid
    ' [S-roku-40b phlix-roku-037] Trailing "Manage playlists" sentinel row
    ' index while the picker is open (-1 = no row: the picker is closed, or
    ' remove mode forbids it). The sentinel lives OUTSIDE
    ' m.pickerCollections — the id law can never name it — so selection
    ' resolves against this stamp before any row lookup runs.
    m.pickerManageIndex = -1

    ' [W-min93 M-ROKU-22/23, review roku__exploiter m1/m2] In-flight guards —
    ' the ParentalControlsScene m.pendingOp serialization idiom at the detail
    ' surface. m.playPending: a Play press while getItemPlaybackInfo is
    ' outstanding is ignored (was: N concurrent PlayerScene instances, N
    ' stream sessions, self-inflicted 429s). m.mutationPending: at most one
    ' favorite/rating/watched/like/collection/marker mutation in flight; presses
    ' during the window are ignored instead of bursting requests and racing
    ' the revert-on-failure flips against a single shared apiTask stream.
    m.playPending = false
    m.mutationPending = false

    ' [S-roku-029 phlix-roku-033] Next-episode CTA state. m.nextEpisode is the
    ' rail row selected for the series on screen (invalid = no stop); the read
    ' rides its OWN held ApiTask node in the HomeScene LoadUpNextAsync shape
    ' (lazy-create once, never re-fire while running), so the shared m.apiTask
    ' stays dedicated to the mutation/playback chain (W-min93 serialization
    ' law) and this global feed never queues behind a marker leg.
    m.nextEpisode = invalid
    m.nextUpTask = invalid
    ' One auto-playing child launch at a time (the M-ROKU-22 concurrent-player
    ' class); cleared by OnChildRequestClose when whatever child was up is gone.
    m.nextLaunchOpen = false

    ' [MJ-1] Resume position for this item, in seconds, fetched once at load
    ' from the continue-watching feed (the only wire source of a per-item
    ' bookmark) and handed to PlayerScene.Show. Stays 0.0 when the item is
    ' not in the feed -> playback starts from the beginning, as before.
    m.resumeSeconds = 0.0
end sub

' Single serialization point for every detail-page mutation (see guards in
' Init). [W-min93 M-ROKU-23] [S-roku-37 r1] Returns whether the request
' ACTUALLY went out: callers that must remember dispatch context (the
' collection add/remove arms stamping m.lastMutation) may only remember it
' on a true return — a swallowed-by-pending request must not leave a
' phantom mutation for a later response to apply.
function SendMutation(request as Object) as Boolean
    if m.mutationPending then return false
    m.mutationPending = true
    m.apiTask.request = request
    m.apiTask.control = "run"
    return true
end function

' Release the mutation guard when the owning response lands (success OR
' failure — the arms below keep their own revert logic). [W-min93 M-ROKU-23]
sub EndMutation()
    m.mutationPending = false
end sub

sub LoadItem(itemId as String)
    ' [RT-093 W16L5, review roku__exploiter #2] Single-entry choke, the
    ' ProcessDeepLink/RT-002 precedent: every caller (deep-link routing,
    ' grid selection, similar list, up-next chain) passes here, so the
    ' shape law lives once and cannot be forgotten at a new call site.
    ' The refusal keeps m.itemId at its last law-abiding value ("" from
    ' Init on a cold scene) so every downstream `m.itemId = ""` guard
    ' stays inert, and retracts the loading cue MN-10-style so a refused
    ' re-load never strands a spinner on a stale frame. The invalid /
    ' numeric crash class at the typed boundary is stopped one level up,
    ' at the producer gates that judge the raw Dynamic before calling.
    if not IsSafeContentId(itemId) then
        print "DetailScene: LoadItem refused a malformed content id"
        if m.loadingLabel <> invalid then m.loadingLabel.visible = false
        if m.fetchSpinner <> invalid then m.fetchSpinner.visible = false
        return
    end if

    ' [S-roku-37 r3 fix] Deep-link/voice/ECP reuse re-runs LoadItem on a LIVE
    ' scene (Init never re-runs) — an open collection picker belongs to the
    ' PREVIOUS item. Tear it down FIRST, through the existing focus-restore
    ' law (CloseCollectionPicker moves focus; LoadItem itself never touches
    ' focus, and hiding the overlay without moving focus would strand it on a
    ' hidden node), while the state is still coherent for that item.
    if m.actionFocus = "collectionPicker" then
        CloseCollectionPicker()
    end if
    ' [S-roku-47 phlix-roku-077] The markers panel and its in-flight listing
    ' legs belong to the PREVIOUS item on the same reuse law: tear the overlay
    ' down through its focus-restore path first, then drop the chain state —
    ' a strayed answer for the old item meets the fetch-pending guard below
    ' and is refused, never merged onto the new item's rows.
    if m.actionFocus = "markersPanel" then
        CloseMarkersPanel()
    end if
    if m.markersFetchPending or m.markersPanelVisible then
        m.markersPanelVisible = false
        if m.markersPanel <> invalid then m.markersPanel.visible = false
        m.markersList.content = invalid
        m.markerRows = []
    end if
    m.markersFetchPending = false
    m.markerReqQueue = []
    m.markersItemId = ""
    m.pendingDeleteMarkerId = ""
    ' [S-roku-028 phlix-roku-032] The options menu and its in-flight
    ' start-over clear belong to the PREVIOUS item on the same reuse law:
    ' tear the overlay down through its focus-restore path first, then drop
    ' the stamp — a strayed completion answer for the old item meets the
    ' stamp guard below and is refused, never chained onto a new play.
    if m.actionFocus = "optionsMenu" then
        CloseOptionsMenu()
    end if
    if m.optionsPanelVisible then
        m.optionsPanelVisible = false
        if m.optionsPanel <> invalid then m.optionsPanel.visible = false
        if m.optionsList <> invalid then m.optionsList.content = invalid
    end if
    m.optionsItemId = ""
    m.startOverItemId = ""

    ' [S-roku-029 phlix-roku-033] The next-episode stop belongs to the PREVIOUS
    ' item on the reuse law: it hides at load and the row dies with it, so a
    ' re-render of a movie/episode page can never keep a series stop. The read
    ' itself needs no cancellation — an answer can only arm the stop when one
    ' of its rows names the item NOW on screen (DetailNextUpRowForSeries), so a
    ' strayed reply for a switched series is inert by construction.
    if m.nextEpisodeButton <> invalid then m.nextEpisodeButton.visible = false
    m.nextEpisode = invalid

    ' [S-roku-43c phlix-roku-044] The reuse law over the detail listings: the
    ' scene node survives deep-link re-pushes, so every previous item's
    ' section state drops here — open panel, mode, rows, stops, and the
    ' enrichment chain (queue + door claim + ownership stamp). Focus is NOT
    ' restored through the panel-close path here: the stops being cleared may
    ' be about to hide, and a load re-enters the ladder from "none" anyway.
    if m.detailPanelOpen <> "" then
        if m.actionFocus = "detailPanel" then m.actionFocus = "none"
        m.detailPanelOpen = ""
    end if
    if m.trailersPanel <> invalid then m.trailersPanel.visible = false
    if m.extrasPanel <> invalid then m.extrasPanel.visible = false
    if m.castPanel <> invalid then m.castPanel.visible = false
    if m.trailersList <> invalid then m.trailersList.content = invalid
    if m.extrasList <> invalid then m.extrasList.content = invalid
    if m.castList <> invalid then m.castList.content = invalid
    if m.trailersButton <> invalid then m.trailersButton.visible = false
    if m.extrasButton <> invalid then m.extrasButton.visible = false
    if m.castButton <> invalid then m.castButton.visible = false
    m.trailerRows = []
    m.extrasRows = []
    m.castRows = []
    m.enrichQueue = []
    m.enrichFetchPending = false
    m.enrichItemId = ""

    m.itemId = itemId

    ' Show loading indicator while data loads off the render thread.
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = true
    end if
    if m.fetchSpinner <> invalid then m.fetchSpinner.visible = true

    m.apiTask.request = { op: "getItem", itemId: itemId }
    m.apiTask.control = "run"

    ' [MJ-1] Parallel one-shot resume lookup on an ad-hoc task node (the
    ' HomeScene deferred-rail shape: fresh node per call, firmware-read state
    ' before control): the shared m.apiTask stays dedicated to the
    ' mutation/playback chain (W-min93 serialization law), and ApiTask's
    ' GET:/me/continue-watching cache usually serves this from the rail fetch
    ' that just happened - no extra network in the common path.
    LoadResumePosition()
end sub

' [MJ-1] The resume position reaches the detail page only through the
' continue-watching feed: the server exposes no per-item bookmark route
' (WatchHistory::getResumePosition has no HTTP surface), so the shipped list
' is queried once per load and matched by media_item_id here.
sub LoadResumePosition()
    task = CreateObject("roSGNode", "ApiTask")
    task.ObserveField("response", "OnApiResponse")
    m.top.Append(task) ' [S-roku-21] unattached task nodes never run on device
    task.request = { op: "getContinueWatching" }
    task.control = "run"
end sub

' [MJ-1] Pull this item's resume offset out of the continue-watching rows.
' Rows carry media_item_id + position_ticks (100ns units - the same
' convention HomeScene's rails divide by 10_000_000 for). A failed lookup is
' DEGRADED silently and on purpose (start at 0): resume is an enhancement
' and must never block, error or double-fire the Play button.
sub ApplyResumeFromContinueWatching(resp as Object)
    if resp = invalid or not resp.ok or resp.data = invalid then return
    items = invalid
    if type(resp.data) = "roAssociativeArray" and resp.data.DoesExist("items") then
        items = resp.data.items
    end if
    if items = invalid or type(items) <> "roArray" then return
    for each cw in items
        if cw <> invalid and type(cw) = "roAssociativeArray" then
            if cw.DoesExist("media_item_id") and cw.media_item_id = m.itemId then
                if cw.DoesExist("position_ticks") then
                    ' Numeric lift per the repo's boxed-type idiom (JSON numbers
                    ' arrive as roInteger/roLongInteger/roDouble; hand-built
                    ' assocarrays in unit paths carry the intrinsic names).
                    ticksType = type(cw.position_ticks)
                    if ticksType = "Integer" or ticksType = "roInt" or ticksType = "LongInteger" or ticksType = "roLongInteger" or ticksType = "Float" or ticksType = "roFloat" or ticksType = "Double" or ticksType = "roDouble" then
                        if cw.position_ticks > 0 then
                            m.resumeSeconds = cw.position_ticks / 10000000.0
                            ' ROK-23: disclose the resume on the button itself.
                            if m.playButton <> invalid then m.playButton.setField("text", PlayButtonLabel())
                        end if
                    end if
                end if
            end if
        end if
    end for
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getItem" then
        if not resp.ok or resp.data = invalid then
            ' MN-10: failure must retract the cue too, or the detail pane
            ' sits at "Loading" forever once the default-visible flicker
            ' is gone — the strand was pre-existing, the cure makes it
            ' impossible rather than merely rarer.
            if m.loadingLabel <> invalid then m.loadingLabel.visible = false
            if m.fetchSpinner <> invalid then m.fetchSpinner.visible = false
            return
        end if

        ' Hide loading indicator.
        if m.loadingLabel <> invalid then
            m.loadingLabel.visible = false
        end if
        if m.fetchSpinner <> invalid then m.fetchSpinner.visible = false

        m.item = resp.data
        RenderItem()

        ' R6.3: If deep-linked with autoPlayOnLoad, play immediately after load.
        if m.top.autoPlayOnLoad and IsPlayableItem(m.item) then
            m.top.autoPlayOnLoad = false
            OnPlayPressed()
        end if

        ' R7.4: Load additional enrichment data (similar items, ratings).
        LoadAdditionalData()
    else if resp.op = "getItemPlaybackInfo" then
        m.playPending = false
        ' MN-1: retract the cue. PlayItem() below normally transitions away;
        ' the restore keeps the swap honest if this scene survives the answer.
        if m.playButton <> invalid then m.playButton.text = PlayButtonLabel()
        ' Markers/chapters may legitimately be empty; launch the player either way.
        if resp.ok then
            m.playbackInfo = resp.data
        else
            m.playbackInfo = invalid
        end if
        PlayItem()
    else if resp.op = "favorite" then
        EndMutation()
        ' Optimistic flip already applied; revert on failure.
        if not resp.ok then
            if m.userData <> invalid then
                m.userData.favorite = false
                RenderFavorite()
            end if
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_favorite_save_message"))
        end if
    else if resp.op = "unfavorite" then
        EndMutation()
        if not resp.ok then
            if m.userData <> invalid then
                m.userData.favorite = true
                RenderFavorite()
            end if
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_favorite_remove_message"))
        end if
    else if resp.op = "setRating" then
        EndMutation()
        if not resp.ok then
            ' Revert to the server's last-known rating.
            if m.userData <> invalid then
                m.pendingRating = 0
                if m.userData.DoesExist("rating") and m.userData.rating <> invalid then
                    m.pendingRating = m.userData.rating
                end if
                RenderRating()
            end if
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_rating_save_message"))
        end if
    else if resp.op = "clearRating" then
        EndMutation()
        if not resp.ok then
            if m.userData <> invalid then
                m.pendingRating = 0
                if m.userData.DoesExist("rating") and m.userData.rating <> invalid then
                    m.pendingRating = m.userData.rating
                end if
                RenderRating()
            end if
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_rating_clear_message"))
        end if
    else if resp.op = "markWatched" then
        EndMutation()
        ' Optimistic update already applied; revert on failure.
        if not resp.ok then
            if m.userData <> invalid then
                m.userData.watched = false
                RenderWatched()
            end if
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_watched_mark_message"))
        end if
    else if resp.op = "markUnwatched" then
        EndMutation()
        ' Optimistic update already applied; revert on failure.
        if not resp.ok then
            if m.userData <> invalid then
                m.userData.watched = true
                RenderWatched()
            end if
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_watched_unmark_message"))
        end if
    else if resp.op = "like" then
        EndMutation()
        ' Optimistic update already applied; revert on failure.
        if not resp.ok then
            if m.userData <> invalid then
                m.userData.liked = not m.userData.liked
                RenderLike()
            end if
            ShowErrorDialog(m.top, Translate("common_error"), GetErrorMessage(resp.error))
        end if
    else if resp.op = "getItemSimilar" then
        ' [S-roku-43c phlix-roku-044] Similar enrichment became ONE leg of the
        ' serialized detail-enrichment chain (with the trailers and extras
        ' legs below). The door releases FIRST on every chain arm — the
        ' S-roku-47 r1 release-before-guard law: a stray or discarded leg
        ' must never strand the shared task door mid-mutation. "More Like
        ' This" stays the only enrichment with an action (selecting a
        ' suggestion re-enters DetailScene); trailers/extras are informational
        ' listings and cast/crew build from the detail payload itself.
        EndMutation()
        HandleEnrichmentArm(resp.op, resp.ok = true, resp.data)
        AdvanceEnrichmentLeg()
    else if resp.op = "getItemTrailers" then
        ' [S-roku-43c phlix-roku-044] Trailers leg: rows parse through the
        ' part-1 wire-truth shape ({trailers:[...],count}); a failed or empty
        ' answer leaves the stop hidden (no fabricated chrome).
        EndMutation()
        HandleEnrichmentArm(resp.op, resp.ok = true, resp.data)
        AdvanceEnrichmentLeg()
    else if resp.op = "getItemExtras" then
        ' [S-roku-43c phlix-roku-044] Extras leg twin of the trailers arm.
        EndMutation()
        HandleEnrichmentArm(resp.op, resp.ok = true, resp.data)
        AdvanceEnrichmentLeg()
    else if resp.op = "getItemMarkers" then
        ' [S-roku-47 phlix-roku-077] One leg of the five-leg per-type marker
        ' listing (the only id-bearing read route is /markers/search?type=X,
        ' one MarkerType per call). A failed leg is tolerated honestly (the
        ' type may 404/400 on the server while the rest answer); the merged
        ' result is what the user sees.
        ' [S-roku-47 r1 MAJOR cure] NO stray-answer guard may sit ABOVE this
        ' release: SendMutation closes the serialization door and EndMutation
        ' is its only clear, so a mid-chain LoadItem teardown (which drops
        ' markersFetchPending without answering the leg) would let the leg's
        ' envelope return at a pre-release guard and strand the door shut for
        ' the life of the reused scene — silently wedging every mutation-gated
        ' action after it. EndMutation FIRST (the S-roku-37 chain-arm law the
        ' getCollections/getCollection arms and the deleteMarker arm obey); the
        ' guard AFTER the release still suppresses stray-chain consumption.
        EndMutation()
        if not m.markersFetchPending then return

        if resp.ok and resp.data <> invalid then
            m.markerRows = MergeMarkerRows(m.markerRows, resp.data)
        end if
        if m.markerReqQueue.Count() > 0 then
            if not AdvanceMarkerLeg() then return
        else
            m.markersFetchPending = false
            ShowMarkersPanel()
        end if
    else if resp.op = "deleteMarker" then
        ' [S-roku-47 phlix-roku-077] The close-first law means the panel is
        ' already hidden when this lands; success drops the named row from the
        ' cached listing and re-shows ONLY if the user reopened meanwhile.
        ' Failure keeps every row (no optimistic delete existed to revert) and
        ' speaks the generic catalog caption — a 403 foreign-row or a 404 gone
        ' row surface the same honest sentence (M-ROKU-03 law).
        EndMutation()
        deletedId = m.pendingDeleteMarkerId
        m.pendingDeleteMarkerId = ""
        if resp.ok then
            kept = []
            for each row in m.markerRows
                if MarkerIdText(row.id) <> deletedId then kept.Push(row)
            end for
            m.markerRows = kept
            if m.markersPanelVisible then ShowMarkersPanel()
        else
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_marker_delete_message"))
        end if
    else if resp.op = "getCollections" then
        EndMutation()
        ' R7.11: Store collections list. [S-roku-37 r1] The picker does NOT
        ' open from here: list rows carry no items (server toArray), so mode
        ' would always be a guess. The bounded membership prefetch chain runs
        ' first and opens the picker when its truth table is as complete as
        ' the wire allows.
        m.membershipLoaded = false
        if resp.ok and resp.data <> invalid then
            collectionsArray = invalid
            if type(resp.data) = "roAssociativeArray" and resp.data.DoesExist("collections") then
                collectionsArray = resp.data.collections
            else if type(resp.data) = "roArray" then
                collectionsArray = resp.data
            end if
            if collectionsArray <> invalid then
                m.collections = collectionsArray
            else
                m.collections = []
            end if
        end if
        StartCollectionMembershipChain()
    else if resp.op = "getCollection" then
        ' [S-roku-37 r1] Membership probe answer. The chain serializes through
        ' SendMutation/mutationPending, so m.probeCurrent is exactly the id
        ' this response answers (no response echo exists). A detail that lands
        ' records true/false for its collection; a failed detail leaves the
        ' key ABSENT = unknown, and unknown rides the add arm honestly.
        EndMutation()
        probedId = m.probeCurrent
        m.probeCurrent = ""
        if not CollectionCacheOwnedByItem(m.membershipItemId, m.itemId) then
            ' [S-roku-37 r2 fix2] The item switched mid-chain (deep-link
            ' re-push): this answer belongs to the PREVIOUS item. Drop the
            ' record and ABORT the chain — A's probes must never continue
            ' under B's name; the next press re-runs it under the new stamp.
            m.probeQueue = []
            return
        end if
        if probedId <> "" and m.membership <> invalid then
            if resp.ok and resp.data <> invalid and type(resp.data) = "roAssociativeArray" then
                if resp.data.DoesExist("items") then
                    m.membership[probedId] = CollectionDetailRowsHoldsItem(resp.data.items, m.itemId)
                end if
            end if
        end if
        NextMembershipProbe()
    else if resp.op = "addToCollection" then
        EndMutation()
        ' [S-roku-37 r1] Success updates the membership map and re-renders
        ' the label; the picker reopens from the map, never stale. A failure
        ' forgets the dispatch WITHOUT touching the map (no optimistic flip
        ' exists to revert).
        ApplyCollectionMutationOutcome(resp.ok = true)
        if not resp.ok then
            ShowErrorDialog(m.top, Translate("common_error"), GetErrorMessage(resp.error))
        end if
    else if resp.op = "removeFromCollection" then
        EndMutation()
        ApplyCollectionMutationOutcome(resp.ok = true)
        if not resp.ok then
            ShowErrorDialog(m.top, Translate("common_error"), GetErrorMessage(resp.error))
        end if
    else if resp.op = "getContinueWatching" then
        ' [MJ-1] Reply of the LoadResumePosition one-shot lookup: it rides its
        ' own task node but the same op-multiplexed observer, so the file's
        ' single-response-handler shape is preserved.
        ApplyResumeFromContinueWatching(resp)
    else if resp.op = "completeSession" then
        ' [S-roku-028 phlix-roku-032] The start-over resume clear answers
        ' through the shared serialized door: release it FIRST (the
        ' S-roku-37 chain-arm law), then resolve ownership. The clear was
        ' dispatched for the item stamped at send; a strayed answer after a
        ' deep-link item switch is refused and never chains a play.
        EndMutation()
        clearItemId = m.startOverItemId
        m.startOverItemId = ""
        if not DetailStartOverAnswerOwnsItem(clearItemId, m.itemId) then return
        ' The bookmark is gone: the button speaks PLAY again, and the row
        ' that fed it leaves the scene state so PlayItem threads 0.
        m.resumeSeconds = 0.0
        if m.playButton <> invalid then m.playButton.setField("text", PlayButtonLabel())
        ' Fire the play whether the clear landed or not — the user chose to
        ' start over, and a failed clear still plays from the beginning
        ' (the resume row only re-appears on the next feed read).
        OnPlayPressed()
    else if resp.op = "getNextUp" then
        ' [S-roku-029 phlix-roku-033] The rail answer for the series page. It
        ' rides its OWN held task node (the LoadResumePosition shape — the
        ' shared m.apiTask stays dedicated to the mutation/playback chain) but
        ' the same op-multiplexed observer, so the file's single-response-
        ' handler shape is preserved. NO EndMutation: this leg never claimed
        ' the serialization door (SendMutation is for mutations on m.apiTask),
        ' so releasing a door it does not hold would open the door under an
        ' in-flight mutation.
        ApplyNextUpRow(resp)
    end if
end sub

sub RenderItem()
    item = m.item

    ' RT-092 [review roku__exploiter #1]: every scalar below arrives boxed from
    ' DecodeJson. The old guards screened only `<> invalid`, so a String field
    ' write, a `+` concat, or a `* 60` arithmetic on a non-matching boxed type
    ' crashed at runtime. Each crossing now routes through the shared lift; the
    ' `<> invalid` gate on the RAW value is kept so a genuinely-absent field
    ' behaves exactly as before (no write), and only the malformed-shape row
    ' that used to crash now degrades to the lift's sentinel.
    if m.titleLabel <> invalid then
        if item.name <> invalid then m.titleLabel.text = TextOrEmpty(item.name)
    end if

    if m.descriptionLabel <> invalid then
        if item.overview <> invalid then
            m.descriptionLabel.text = TextOrEmpty(item.overview)
        end if
    end if

    posterUrl = TextOrEmpty(item.poster_url)
    if m.posterImage <> invalid and posterUrl <> "" then
        m.posterImage.uri = SafeImageUrl(GetServerUrl(), posterUrl)
    end if

    ' Info line: year + runtime (MINUTES) + content-rating LABEL + chapter count.
    if m.infoLabel <> invalid then
        info = ""
        ' RT-092 [review roku__exploiter #1]: year/runtime are boxed wire
        ' values. Guard the SHAPE then consume the NATIVE member — str()/
        ' arithmetic on a guard-passed member are the ContinueWatchPercent
        ' idiom; a missing key answers invalid and IsBoxedNumber is false.
        if IsBoxedNumber(item.year) then
            info = info + str(item.year).trim()
        end if
        if IsBoxedNumber(item.runtime) then
            if info <> "" then info = info + " • "
            info = info + FormatTime(item.runtime * 60)
        end if
        ' RT-092 companion: a boxed-numeric rating used to CRASH the `info +`
        ' concat (String + Integer = Type Mismatch). The render intent — the
        ' rating participates in the info line — is kept: strings pass through
        ' TextOrEmpty, numerics stringify honestly, and only Boolean/Array/AA
        ' shapes (never a legitimate rating) degrade to no-segment.
        rating = TextOrEmpty(item.rating)
        if rating = "" and IsBoxedNumber(item.rating) then
            rating = str(item.rating).trim()
        end if
        if rating <> "" then
            if info <> "" then info = info + " • "
            info = info + rating
        end if
        ' P2-S5: show chapter count if chapters are available on the item.
        if item.chapters <> invalid and type(item.chapters) = "roArray" and item.chapters.count() > 0 then
            if info <> "" then info = info + " • "
            info = info + DetailChaptersCountText(item.chapters.count())
        end if
        m.infoLabel.text = info
    end if

    ' Show play button only for playable leaf types (see PlayableTypes() - it
    ' covers audio/track/audiobook/video too, not just movie/episode).
    if m.playButton <> invalid then
        m.playButton.visible = IsPlayableItem(item)
    end if

    ' Favorite + rating strip: only when the server injected user_data (auth'd
    ' and the store is wired). DoesExist guards the optional key.
    m.userData = invalid
    if item.DoesExist("user_data") then
        m.userData = item.user_data
    end if

    if m.userData = invalid then
        if m.favoriteButton <> invalid then m.favoriteButton.visible = false
        if m.ratingButton <> invalid then m.ratingButton.visible = false
        if m.watchedButton <> invalid then m.watchedButton.visible = false
        if m.likeButton <> invalid then m.likeButton.visible = false
        if m.collectionButton <> invalid then m.collectionButton.visible = false
        ' [S-roku-47 phlix-roku-077] Markers are the server's per-user write
        ' surface: anonymous users see neither the read legs nor the delete
        ' route, so the button rides the exact same visibility gate.
        if m.markerButton <> invalid then m.markerButton.visible = false
    else
        if m.favoriteButton <> invalid then m.favoriteButton.visible = true
        if m.ratingButton <> invalid then m.ratingButton.visible = true
        if m.watchedButton <> invalid then m.watchedButton.visible = true
        if m.likeButton <> invalid then m.likeButton.visible = true
        if m.collectionButton <> invalid then m.collectionButton.visible = true
        if m.markerButton <> invalid then m.markerButton.visible = true

        m.pendingRating = 0
        if m.userData.DoesExist("rating") and m.userData.rating <> invalid then
            m.pendingRating = m.userData.rating
        end if

        RenderFavorite()
        RenderRating()
        RenderWatched()
        RenderLike()
        RenderCollection()
    end if

    ' Render aggregate rating (star badge showing the average score)
    RenderAggregateRating()

    ' P1-S8: Render content rating (G, PG, PG-13, R, etc.)
    RenderContentRating()

    ' [S-roku-43c phlix-roku-044] Cast/crew ride the detail payload itself
    ' (shapeDetail riders; there is no /cast route to fetch): rebuild the
    ' cast rows on every render and gate the Cast stop on rows existing.
    ' Trailers/extras stops are gated here too so a re-render of a rowless
    ' item cannot resurrect a stale stop from the previous render.
    ApplyDetailSectionStops()

    ' [S-roku-029 phlix-roku-033] The next-episode CTA is a SERIES-page
    ' affordance: GET /users/me/next-up answers one row per STARTED series
    ' (server WatchHistory::getNextUp walks the episode order to the first
    ' unwatched episode and stamps each row with its series_id), so the read
    ' fires only for a series item — a movie/episode page costs zero requests
    ' and grows no stop. The answer arms the button in the getNextUp response
    ' arm; a finished series (no row names it), an anonymous user and a failed
    ' read all leave it hidden — the empty-means-no-stop law every other
    ' section on this page obeys (OpenSimilarPanel). The ApiTask leg caches the
    ' path, so the common case rides the Home rail fetch that just happened.
    if DetailItemIsSeries(item) then LoadNextUpAsync()
end sub

sub RenderFavorite()
    if m.favoriteButton = invalid or m.userData = invalid then return

    isFav = false
    if m.userData.DoesExist("favorite") and m.userData.favorite = true then isFav = true

    if isFav then
        m.favoriteButton.text = Translate("detail_favorite_remove")
    else
        m.favoriteButton.text = Translate("detail_favorite_add")
    end if
end sub

sub RenderRating()
    if m.ratingButton = invalid then return

    if m.pendingRating > 0 then
        m.ratingButton.text = TranslateWithParams("detail_rating_label", { rating: m.pendingRating })
    else
        m.ratingButton.text = Translate("detail_rating_not_set")
    end if
end sub

' ---------------------------------------------------------------------
' R7.5: Render watched/unwatched button state.
' When user_data.watched is not set (first load), defaults to "unwatched"
' so the button shows "Mark as Watched".
' ---------------------------------------------------------------------
sub RenderWatched()
    if m.watchedButton = invalid then return
    if m.userData = invalid then return

    isWatched = false
    if m.userData.DoesExist("watched") and m.userData.watched = true then isWatched = true

    if isWatched then
        m.watchedButton.text = Translate("detail_watched_unmark")
    else
        m.watchedButton.text = Translate("detail_watched_mark")
    end if
end sub

' ---------------------------------------------------------------------
' R7.5: Render like button state.
' When user_data.liked is true, shows "Unlike". Otherwise shows "Like".
' ---------------------------------------------------------------------
sub RenderLike()
    if m.likeButton = invalid then return
    if m.userData = invalid then return

    isLiked = false
    if m.userData.DoesExist("liked") and m.userData.liked = true then isLiked = true

    if isLiked then
        m.likeButton.text = Translate("detail_like_unlike")
    else
        m.likeButton.text = Translate("detail_like_like")
    end if
end sub

' ---------------------------------------------------------------------
' [S-roku-37 r1 phlix-roku-041] Membership law in pure, headless-drivable
' pieces — WIRE TRUTH: GET /collections answers Collection::toArray() rows
' (id/name/library_id/... NO items key); the only route carrying an item
' list is GET /collections/{id}, whose items are RAW DB rows (top-level id)
' — see components/CollectionScene.brs' CARDINAL LANDMINE note. Every pure
' judgement over that wire shape lives in source/lib/CollectionPickerLaws.brs
' [S-roku-37 r3 fix] (symbol-indexed for both device program and headless
' suite); tests/unit/DetailSceneCollectionPicker.test.brs pins each one.
' Only the scene reader below stays: it consults m.* state.
' ---------------------------------------------------------------------

' Scene-side single source consulted by RenderCollection and the picker
' filter: does the probe map KNOW this collection holds the item? The map is
' read through the item-identity accessor [S-roku-37 r2 fix2], so a stale
' (other item's) map reads as empty here too — the label stays honest add.
function CollectionHoldsItem(col as Object) as Boolean
    return CollectionKnownMembership(col, CollectionMembershipMapForItem(m.membershipLoaded, m.membershipItemId, m.itemId, m.membership))
end function

' ---------------------------------------------------------------------
' R7.11: Render collection button state. Shows "Add to Collection" when
' collections are available. Button is visible only when userData exists.
' ---------------------------------------------------------------------
sub RenderCollection()
    if m.collectionButton = invalid then return
    if m.userData = invalid then return

    ' [S-roku-37] Same behavior, shared law: no collections loaded, or the
    ' item in none of them -> add label; in at least one -> remove label.
    itemInCollection = false
    if m.collections <> invalid then
        for each col in m.collections
            if CollectionHoldsItem(col) then
                itemInCollection = true
                exit for
            end if
        end for
    end if
    if itemInCollection then
        m.collectionButton.text = Translate("detail_collection_remove")
    else
        m.collectionButton.text = Translate("detail_collection_add")
    end if
end sub

' ---------------------------------------------------------------------
' R7.11: Handle collection button press (the picker itself lives below,
' behind the membership prefetch chain).
' ---------------------------------------------------------------------
sub OnCollectionPressed()
    if m.itemId = "" or m.userData = invalid then return
    if m.mutationPending then return

    ' [S-roku-37 r1] Fresh list -> fetch it (the getCollections arm then runs
    ' the membership chain, which opens the picker). Loaded list but no map
    ' yet (e.g. rows prefetched by another flow path) -> run the chain now.
    ' Map already built -> open straight away.
    if m.collections.count() = 0 then
        SendMutation({ op: "getCollections" })
        return
    end if
    if not CollectionMembershipFresh(m.membershipLoaded, m.membershipItemId, m.itemId) then
        StartCollectionMembershipChain()
        return
    end if

    ShowCollectionPicker()
end sub

' ---------------------------------------------------------------------
' [S-roku-37 r1] The bounded membership prefetch. Every usable list row
' gets ONE GET /collections/{id} probe — fired STRICTLY one at a time
' through SendMutation (mutationPending serializes the chain: each probe
' arm EndMutations before queueing its successor, so a fire-and-forget
' burst on the single task node is structurally impossible). When the
' queue drains the map is as true as the wire allows, the label re-renders
' from it, and the picker opens.
' ---------------------------------------------------------------------
sub StartCollectionMembershipChain()
    m.membership = {}
    m.membershipLoaded = false
    ' [S-roku-37 r2 fix2] Stamp the map's owner BEFORE any row can derive
    ' from it: every reader pairs this stamp with the live m.itemId, so a
    ' later item switch demotes the map to empty-truth instead of serving
    ' the previous item's membership as fact. Recorded cost of this option
    ' (a) law (r3 INFO-2): one serialized GET /collections/{id} round-trip
    ' per collection; other detail mutations park behind mutationPending
    ' for the chain's duration. A batch membership endpoint or lazy first-
    ' ambiguity probing would retire the cost — future-wave note, deliberate
    ' today.
    m.membershipItemId = m.itemId
    queue = []
    if m.collections <> invalid then
        for each col in m.collections
            key = CollectionRowKey(col)
            if key <> "" then queue.Push(key)
        end for
    end if
    m.probeQueue = queue
    NextMembershipProbe()
end sub

sub NextMembershipProbe()
    if m.probeQueue.Count() = 0 then
        m.membershipLoaded = true
        RenderCollection()
        ShowCollectionPicker()
        return
    end if
    nextId = m.probeQueue[0]
    m.probeQueue = m.probeQueue.Delete(0)
    m.probeCurrent = nextId
    if not SendMutation({ op: "getCollection", collectionId: nextId }) then
        ' Unreachable in the serialized flow (every entry point has just
        ' released the guard), but a dropped probe must degrade, never hang
        ' the chain: forget this probe's unknown and open with what is known.
        ' [S-roku-37 r2 fix2 r3 INFO-1] Drain the queue too — never strand
        ' un-drained probe ids behind a loaded=true flag.
        m.probeQueue = []
        m.probeCurrent = ""
        m.membershipLoaded = true
        RenderCollection()
        ShowCollectionPicker()
    end if
end sub

' ===================================================================== '
' [S-roku-47 phlix-roku-077] The markers panel: a per-type listing of    '
' the item's user markers with a delete leg. The listing is a five-leg   '
' chain (GET /media/{id}/markers/search?type=X per server MarkerType     '
' value — the only id-bearing marker read; plain /markers answers in     '
' seconds without ids). Legs ride the SAME serialized apiTask one at a   '
' time through SendMutation (the shared mutationPending serialization    '
' law — listing and favorite/rating/collection writes never interleave   '
' on one task node); MergeMarkerRows owns every merge/sort/dedupe         '
' judgement. Selection dispatches DELETE /media/{id}/markers/{markerId}; '
' the server list is item-scoped across users, so a foreign row answers  '
' 403 — surfaced as the same generic catalog caption as any other delete '
' failure, never the wire prose. Heading and captions ride Translate     '
' only: no static XML chrome (the S-roku-37 picker precedent).          '
' ===================================================================== '

' Button handler: build the five listing legs and start the chain. Every
' refusal is silent-by-design (a stale press during another mutation or a
' re-entrant open while the chain runs), matching the picker gate posture.
sub OnMarkersPressed()
    if m.itemId = "" or m.userData = invalid then return
    if m.markersFetchPending or m.mutationPending then return

    reqs = BuildMarkerListRequests(m.itemId)
    if reqs = invalid or reqs.Count() = 0 then return
    m.markerRows = []
    m.markerReqQueue = reqs
    ' Stamp ownership at open: the rows answer about THIS item only.
    m.markersItemId = m.itemId
    m.markersFetchPending = true
    if not AdvanceMarkerLeg() then
        m.markersFetchPending = false
        m.markerReqQueue = []
    end if
end sub

' Pop and dispatch the next listing leg through the serialized mutation
' door. A false return is reachable ONLY on the opening press (an in-flight
' mutation race past OnMarkersPressed's own gate — that caller unwinds the
' fetch); mid-chain the response arm releases the door before advancing, so
' a refusal there is unreachable, which is what makes the arm's non-unwinding
' return path honest rather than a stall hazard.
function AdvanceMarkerLeg() as Boolean
    if m.markerReqQueue.Count() = 0 then return false
    leg = m.markerReqQueue[0]
    m.markerReqQueue.Delete(0)
    return SendMutation(leg)
end function

' Render the merged rows (MergeMarkerRows output is already usable-only
' and sorted, so content rows and m.markerRows positions stay 1:1 — the
' selection handler resolves by index without a re-filter guess).
sub ShowMarkersPanel()
    if m.markersPanel = invalid or m.markersList = invalid then return

    if m.markerRows.Count() = 0 then
        ' Honest empty: the item has no user markers the wire could show.
        m.markersItemId = ""
        ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_no_markers_available"))
        return
    end if

    content = CreateObject("roSGNode", "ContentNode")
    for each row in m.markerRows
        node = content.CreateChild("ContentNode")
        line = MarkerRowTimeText(row) + " · " + Translate(MarkerTypeLabelKey(row.type))
        label = MarkerRowLabel(row)
        if label <> "" then line = line + " · " + label
        node.Title = line
        node.accessibleLabel = line
    end for

    if m.markersPanelTitle <> invalid then m.markersPanelTitle.text = Translate("detail_markers")
    m.markersList.content = content
    m.markersPanel.visible = true
    m.markersList.SetFocus(true)
    m.markersPanelVisible = true
    m.actionFocus = "markersPanel"
end sub

' Leave the panel: hide the overlay, drop rows/stamp (the S-roku-37 r3
' law — only an open panel may claim rows), and hand focus back through
' the strip button only while it can legally hold it.
sub CloseMarkersPanel()
    if m.markersPanel <> invalid then m.markersPanel.visible = false
    m.markersPanelVisible = false
    m.markerRows = []
    m.markersItemId = ""
    if m.markerButton <> invalid and m.markerButton.visible then
        m.markerButton.SetFocus(true)
        m.actionFocus = "marker"
    else
        m.actionFocus = "none"
        m.top.SetFocus(true)
    end if
end sub

' Row selection = delete request under the pure laws. The overlay closes
' FIRST (the picker's result-lands-on-the-page law), the id text rides the
' delete leg, and the response arm owns the row removal.
sub OnMarkerRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if m.markersItemId <> m.itemId then
        ' Deep-link reuse switched the item while the panel was open: these
        ' rows were never about the current item — refuse, never mis-delete.
        CloseMarkersPanel()
        return
    end if
    if index < 0 or index >= m.markerRows.Count() then return
    row = m.markerRows[index]
    req = BuildMarkerDeleteRequest(m.itemId, row.id)
    CloseMarkersPanel()
    if req = invalid then
        ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_error_marker_delete_message"))
        return
    end if
    if SendMutation(req) then
        m.pendingDeleteMarkerId = req.markerId
    end if
end sub

' ---------------------------------------------------------------------
' [S-roku-028 phlix-roku-032] THE play-from-beginning options menu.
' Finding roku-032: Play always honored the server resume and no surface
' offered start-over. The chosen semantics are the seat's first arm —
' the server exposes NO start_from playback-info param (verified
' read-only against phlix-server SessionController + the vendored route
' manifest), and POST /sessions/{id}/complete with reached_end:false
' DELETES the resume row (PlaybackController::clearProgress), so the
' explicit user choice clears the bookmark through the already-wired
' completeSession op and plays from 0. The row-select leg is the ONLY
' producer of that overwrite in the client — resume is otherwise
' untouched. The menu is the markers/picker overlay precedent: opaque
' full-plane Rectangle, heading + row title minted from the catalog at
' open (zero XML chrome), focus mode with Back as the exit and
' left/right walls, up/down deferred so the LabelList scrolls.
' ---------------------------------------------------------------------

' Ownership law (pure, headless-pinned): the completion answer may chain
' a play ONLY for the item it was dispatched for. An empty/foreign/
' switched stamp refuses — the S-roku-37 r3 ownership class.
function DetailStartOverAnswerOwnsItem(stampedId as String, currentItemId as String) as Boolean
    if stampedId = "" then return false
    return stampedId = currentItemId
end function

' The menu is for a playable item with a bookmark to clear. No resume
' means the request would be a no-op POST against the server's row for
' the CURRENT session — and the door stays free for real mutations.
' MEASURED brs defect class (this lane's probe): a primitive passed
' through an `as Object` parameter arrives BOXED (Float -> roFloat) and
' brs aborts `Attempting to compare non-primitive values` on `roFloat > 0`
' where the device unboxes it; `Dynamic` keeps the primitive shape on
' both runtimes (the OpCarriesContentId(op as Dynamic) precedent), so the
' value rides Dynamic and the numeric census (the
' ApplyResumeFromContinueWatching shape family) gates the compare —
' invalid and non-numbers answer false, never an abort.
function DetailOptionsMenuAllowed(playable as Boolean, resumeSeconds as Dynamic, mutationPending as Boolean) as Boolean
    if not playable then return false
    if mutationPending then return false
    t = type(resumeSeconds)
    if t <> "Integer" and t <> "roInt" and t <> "LongInteger" and t <> "roLongInteger" and t <> "Float" and t <> "roFloat" and t <> "Double" and t <> "roDouble" then return false
    return resumeSeconds > 0
end function

sub ShowOptionsMenu()
    if m.optionsPanel = invalid or m.optionsList = invalid then return

    content = CreateObject("roSGNode", "ContentNode")
    node = content.CreateChild("ContentNode")
    node.Title = Translate("detail_play_from_beginning")
    node.accessibleLabel = node.Title

    if m.optionsPanelTitle <> invalid then m.optionsPanelTitle.text = Translate("detail_options")
    m.optionsList.content = content
    m.optionsPanel.visible = true
    m.optionsList.SetFocus(true)
    m.optionsPanelVisible = true
    m.optionsItemId = m.itemId
    m.actionFocus = "optionsMenu"
end sub

' Leave the menu: hide the overlay, drop the ownership stamp, and hand
' focus back through the strip button only while it can legally hold it
' (the CloseMarkersPanel law).
sub CloseOptionsMenu()
    if m.optionsPanel <> invalid then m.optionsPanel.visible = false
    m.optionsPanelVisible = false
    m.optionsItemId = ""
    if m.playButton <> invalid and m.playButton.visible then
        m.playButton.SetFocus(true)
        m.actionFocus = "play"
    else
        m.actionFocus = "none"
        m.top.SetFocus(true)
    end if
end sub

' Row selection = the explicit start-over choice. The overlay closes
' FIRST (the picker's result-lands-on-the-page law), then the resume
' clear rides the serialized mutation door; the completeSession response
' arm owns the zeroing and the play.
sub OnOptionsRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if m.optionsItemId <> m.itemId then
        ' Deep-link reuse switched the item while the menu was open: these
        ' rows were never about the current item — refuse, never mis-clear.
        CloseOptionsMenu()
        return
    end if
    if index <> 0 then return
    itemId = m.itemId
    CloseOptionsMenu()
    if SendMutation({ op: "completeSession", mediaItemId: itemId, reachedEnd: false }) then
        m.startOverItemId = itemId
    end if
end sub

' ---------------------------------------------------------------------
' [S-roku-37 phlix-roku-041] THE collection picker. Was: "roAlert only
' supports up to 3 buttons. For now, use the first collection." — it
' persisted m.collections[0] with no user choice (wrong-data writes) and
' left RemoveItemFromCollection dead code. roAlert cannot carry an
' arbitrary-length list, so the picker is an in-scene overlay: a LabelList
' of every targetable collection, built on the similarPanel precedent
' (opaque Rectangle, focus mode, index-keyed selection). Mode and rows come
' from the probe map filled by StartCollectionMembershipChain (list rows
' carry no items — Collection::toArray — so the detail route is the only
' membership source): "remove", offering ONLY the known containers, iff the
' item is known to be in one; otherwise "add" over every usable row, known-
' false and unknown alike. Edge-key law while the overlay holds focus:
' Back closes; left/right are CLAIMED WALLS (the LabelList has no use for
' them, and releasing them could let default navigation park focus on a
' sibling the overlay covers while actionFocus still names
' "collectionPicker" — the S-roku-01 desync walls exist to prevent);
' up/down are DEFERRED so the list scrolls in both directions — the scene
' handler runs before the list's own handling, so claiming either would
' blind-scroll an arbitrary-length picker. Vertical edge posture is the
' same firmware deferral the similar overlay has always carried (recorded
' parity decision, INFO-4 r1).
' ---------------------------------------------------------------------
sub ShowCollectionPicker()
    if m.collectionPickerPanel = invalid or m.collectionPickerList = invalid then return
    if m.collections = invalid then m.collections = []

    rows = []
    for each col in m.collections
        if CollectionRowUsable(col) then rows.Push(col)
    end for
    ' [S-roku-37 r2 fix2] Belt to the OnCollectionPressed gate: read the map
    ' through the item-identity accessor, so a stale (other item's) map
    ' degrades to empty-honest here rather than flipping mode from a truth
    ' that was never about this item.
    map = CollectionMembershipMapForItem(m.membershipLoaded, m.membershipItemId, m.itemId, m.membership)
    mode = CollectionPickerModeFor(rows, map)
    rows = CollectionPickerRowsFor(rows, map, mode)

    if rows.count() = 0 then
        ' Two honest empties: nothing to choose from, vs. collections on
        ' screen whose ids cannot ride the mutation wire.
        ' [S-roku-40b phlix-roku-037] The FIRST honest empty was a dead
        ' end: a user with no collections could not create one from here,
        ' and creation is exactly the playlist surface the finding names.
        ' The manager's New arm is always available (part 1's own escape
        ' law — "empty list must stay escapable"), so the zero-collections
        ' case now opens the manager instead of dialoging; the second
        ' empty (collections present, ids unusable) keeps its honest
        ' dialog unchanged.
        if DetailZeroCollectionsEscape(m.collections.count(), rows.count()) then
            OpenPlaylistManager()
        else
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_collection_no_id"))
        end if
        ' [S-roku-40b phlix-roku-037] The dead-end dialog's copy dies with
        ' it: detail_no_collections_available is removed from all seven
        ' catalogs in this commit (S-roku-47 fix1 precedent — dead copy is
        ' deleted, not shelved), the leaf census net-held at 538 (+1
        ' playlists_manage / -1 dead on the replayed base — the 556 figure
        ' was the pre-replay measure at 75bc0a83, retained here only as
        ' dated history) while the set still bumps: a moved keyset is a
        ' moved set.
        return
    end if

    content = CreateObject("roSGNode", "ContentNode")
    for each col in rows
        node = content.CreateChild("ContentNode")
        name = TextOrEmpty(col.name)
        if name = "" then name = Translate("common_collection")
        node.Title = name
        node.accessibleLabel = name
    end for

    ' [S-roku-40b phlix-roku-037] Trailing "Manage playlists" row, ADD
    ' mode only: in remove mode the user is already acting on the
    ' membership truth, and the manager is the forward path (create /
    ' rename / delete), not an exit from removal. The pure index law
    ' decides the trailing slot; -1 (remove mode) mints no row.
    manageIndex = DetailPlaylistManageIndex(rows.count(), mode)
    if manageIndex >= 0 then
        node = content.CreateChild("ContentNode")
        manageLabel = Translate("playlists_manage")
        node.Title = manageLabel
        node.accessibleLabel = manageLabel
    end if

    if m.collectionPickerTitle <> invalid then
        if mode = "remove" then
            m.collectionPickerTitle.text = Translate("detail_collection_remove")
        else
            m.collectionPickerTitle.text = Translate("detail_collection_add")
        end if
    end if

    m.pickerCollections = rows
    m.pickerMode = mode
    ' [S-roku-37 r3 fix] These rows/mode are THIS item's truth — stamp it.
    m.pickerItemId = m.itemId
    ' [S-roku-40b phlix-roku-037] Stamp the sentinel's index (or -1). The
    ' row is deliberately NOT in m.pickerCollections, so selection reads
    ' this stamp first — the id law can never resolve the trailing row.
    m.pickerManageIndex = manageIndex
    m.collectionPickerList.content = content
    m.collectionPickerPanel.visible = true
    m.collectionPickerList.SetFocus(true)
    m.actionFocus = "collectionPicker"
end sub

' Leave the picker: hide the overlay and hand focus back through the pure
' exit-stop law (the strip button only while it can legally hold focus), so
' the state machine never names a node that does not hold focus.
sub CloseCollectionPicker()
    if m.collectionPickerPanel <> invalid then m.collectionPickerPanel.visible = false
    m.pickerCollections = []
    ' [S-roku-37 r3 fix] The ownership stamp dies with the picker on EVERY
    ' exit path — an open overlay is the only thing allowed to claim rows.
    m.pickerItemId = ""
    ' [S-roku-40b phlix-roku-037] Same law, same death, for the sentinel
    ' index: a closed overlay can never empower a trailing manage row.
    m.pickerManageIndex = -1
    if CollectionPickerExitStop(m.collectionButton <> invalid and m.collectionButton.visible) = "collection" then
        m.collectionButton.SetFocus(true)
        m.actionFocus = "collection"
    else
        m.actionFocus = "none"
        m.top.SetFocus(true)
    end if
end sub

' ---------------------------------------------------------------------
' [S-roku-40b phlix-roku-037] Pure laws for the detail-side playlist
' manage surface: the sentinel-row index decision, its selection match,
' the zero-collections escape, the manager-open gate, and the
' child-identity rule that invalidates the collection cache when the
' playlist manager closes. Scene-local (the picker state machine that
' consumes them lives here); pinned by the DetailScenePlaylistManage
' suite through the components/DetailScene.brs door — third door of
' this file, DetailSceneExtrasChain/DetailSceneYear/
' DetailSceneCollectionPicker precedent.
' ---------------------------------------------------------------------
function DetailPlaylistManageIndex(rowCount as Integer, mode as String) as Integer
    ' The manage row rides the picker only on the FORWARD path (add):
    ' remove mode is membership surgery on lists that already exist, and
    ' -1 says so — no sentinel slot is minted, no index is empowered.
    if mode = "add" then return rowCount
    return -1
end function

function DetailPlaylistManageSelected(index as Integer, manageIndex as Integer) as Boolean
    if manageIndex < 0 then return false
    return index = manageIndex
end function

function DetailZeroCollectionsEscape(collectionsCount as Integer, pickerRows as Integer) as Boolean
    return collectionsCount = 0 and pickerRows = 0
end function

function DetailManageOpenAllowed(mutationPending as Boolean) as Boolean
    return not mutationPending
end function

function DetailChildIsPlaylistManager(subType as String) as Boolean
    return subType = "PlaylistScene"
end function

' Open the playlist manager (part 1's scene) as a child. The node
' self-drives from its own Init — it builds its own ApiTask, loads
' collections, and keeps "New" always available: the part-1 escape law
' ("empty list must stay escapable") is exactly what makes this call the
' cure for the old zero-collections dead-end dialog. The close returns
' through the shared OnChildRequestClose machinery (CHECK27 R6 idiom:
' the OBSERVING parent removes the child inside the child's own dispatch
' arm). The silent refusal while a mutation is in flight matches the
' page's other gates (OnCollectionPressed :882); it is unreachable from
' both real call sites (the picker only opens on an idle scene), kept as
' the belt.
sub OpenPlaylistManager()
    if not DetailManageOpenAllowed(m.mutationPending) then return
    manager = CreateObject("roSGNode", "PlaylistScene")
    m.top.Append(manager)
    manager.ObserveField("requestClose", "OnChildRequestClose")
    manager.SetFocus(true)
end sub

' The manager creates, renames and deletes collections (playlists ARE
' collections — part 1). Every cached truth this scene holds about them
' — the list, the per-item membership map, the probe chain — is stale by
' construction the moment the child closes, so the cache dies with it:
' the next picker press refetches from zero (the OnCollectionPressed
' count=0 arm → getCollections chain) instead of acting on yesterday's
' lists. A write against a deleted playlist id is the silent-mis-target
' class the finding's cousins proved; Init-shape reset is the honest
' floor. RenderCollection re-labels the strip button from the empty map
' (add-vs-remove degrades add-honest until the next chain lands).
sub InvalidateCollectionCacheAfterManage()
    m.collections = []
    m.membership = {}
    m.membershipItemId = ""
    m.membershipLoaded = false
    m.probeQueue = []
    m.probeCurrent = ""
    RenderCollection()
end sub

' The picker's answer: resolve the focused row back to the collection the
' user actually chose (never a position guess) through the pure index→
' trimmed-id law, then run the mutation the open-time mode promised. The
' overlay closes FIRST so the result — or a failure dialog — lands on the
' page, not behind the panel.
sub OnCollectionRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    ' [S-roku-37 r3 fix] r4 MAJOR step 2: the visible rows were built for the
    ' stamped item. If the screen switched (deep-link reuse while the overlay
    ' was open), A's rows can NEVER act against B — refuse and close; a silent
    ' mis-targeted write is exactly the phlix-roku-041 defect class.
    if not CollectionCacheOwnedByItem(m.pickerItemId, m.itemId) then
        CloseCollectionPicker()
        return
    end if
    ' [S-roku-40b phlix-roku-037] The trailing "Manage playlists" row:
    ' resolved through the stamp BEFORE any id lookup — the sentinel is not
    ' in m.pickerCollections, so the id law would honestly refuse it and
    ' the no-id dialog would lie. Close through the normal exit law FIRST
    ' (the overlay never survives its own answer; its stamp dies with it,
    ' so the manage index is read while the picker is still open), then
    ' hand off to the playlist manager.
    if DetailPlaylistManageSelected(index, m.pickerManageIndex) then
        CloseCollectionPicker()
        OpenPlaylistManager()
        return
    end if
    collectionId = PickerSelectedRowId(m.pickerCollections, index)
    CloseCollectionPicker()

    if collectionId = "" then
        ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_collection_no_id"))
        return
    end if

    if m.pickerMode = "remove" then
        RemoveItemFromCollection(collectionId)
    else
        AddItemToCollection(collectionId)
    end if
end sub

' [S-roku-37 r1] MINOR-3 cure, as a pure-verdict-driven arm helper: the op
' saved at dispatch names its own map effect, so a SUCCESS lands the truth
' (map entry + label re-render: no stale "Add" button, no silently
' re-addable row, reopen reads fresh membership). Failure touches nothing —
' the map never carried an optimistic flip, so there is nothing to revert.
' [S-roku-37 r2 fix2] the item-identity limb now lives INSIDE the pure
' CollectionMutationWriteVerdict law: a drifted, duplicate, or foreign
' answer returns "" and can never write the map (the old separate ok /
' mut=invalid screens are absorbed by it; the stamp carries itemId).
sub ApplyCollectionMutationOutcome(ok as Boolean)
    mut = m.lastMutation
    m.lastMutation = invalid
    verdict = CollectionMutationWriteVerdict(mut, ok, m.itemId, m.membershipItemId)
    if verdict = "" then return
    key = TextOrEmpty(mut.collectionId)
    if key = "" then return
    if m.membership = invalid then m.membership = {}
    if verdict = "true" then
        m.membership[key] = true
    else
        m.membership[key] = false
    end if
    RenderCollection()
end sub

' ---------------------------------------------------------------------
' R7.11: Add the current item to a collection.
' @param collectionId String - the collection ID to add to
' ---------------------------------------------------------------------
sub AddItemToCollection(collectionId as String)
    ' [RT-093 W16L5] Server-returned collection ids (picker rows) flow in
    ' here; shape-judge both ids before they ride the request dict into the
    ' /collections/ path.
    if not IsSafeContentId(m.itemId) or not IsSafeContentId(collectionId) then return

    ' [S-roku-37 r1] Remember the dispatch ONLY when it truly went out: the
    ' response echo carries no request fields, so the success arm reads this
    ' to know which map key the verdict belongs to.
    if SendMutation({ op: "addToCollection", collectionId: collectionId, itemId: m.itemId }) then
        m.lastMutation = { op: "addToCollection", collectionId: collectionId, itemId: m.itemId }
    end if
end sub

' ---------------------------------------------------------------------
' R7.11: Remove the current item from a collection.
' @param collectionId String - the collection ID to remove from
' ---------------------------------------------------------------------
sub RemoveItemFromCollection(collectionId as String)
    ' [RT-093 W16L5] Same custody as the add arm: both ids shape-judged.
    if not IsSafeContentId(m.itemId) or not IsSafeContentId(collectionId) then return

    ' [S-roku-37 r1] Same dispatch-remembered law as the add arm.
    if SendMutation({ op: "removeFromCollection", collectionId: collectionId, itemId: m.itemId }) then
        m.lastMutation = { op: "removeFromCollection", collectionId: collectionId, itemId: m.itemId }
    end if
end sub

sub RenderAggregateRating()
    if m.ratingBadge = invalid then return

    item = m.item
    aggregateScore = invalid

    ' Try to extract aggregate rating from item data.
    ' Check common paths: ratings.aggregate.score, ratings.aggregate, rating
    if item <> invalid then
        if item.DoesExist("ratings") and item.ratings <> invalid then
            ratings = item.ratings
            if type(ratings) = "roAssociativeArray" then
                ' Try aggregate sub-object
                if ratings.DoesExist("aggregate") then
                    agg = ratings.aggregate
                    if type(agg) = "roAssociativeArray" then
                        ' RT-092 [review roku__exploiter #1]: aggregateScore
                        ' crosses into RatingBadge.xml's type="float" field at
                        ' the write below; the direct-agg and rating-fallback
                        ' arms already gate numeric, these two arms lifted raw.
                        ' Gate the shape, store the NATIVE member (the sibling
                        ' direct-agg arm below does exactly this).
                        if agg.DoesExist("score") and IsBoxedNumber(agg.score) then
                            aggregateScore = agg.score
                        else if agg.DoesExist("rating") and IsBoxedNumber(agg.rating) then
                            aggregateScore = agg.rating
                        end if
                    else if type(agg) = "Float" or type(agg) = "roFloat" or type(agg) = "Integer" or type(agg) = "roInt" then
                        ' Direct numeric aggregate rating
                        aggregateScore = agg
                    end if
                end if
            end if
        end if

        ' Fallback: direct rating field if numeric and 0-10 range
        if aggregateScore = invalid and item.DoesExist("rating") then
            r = item.rating
            if type(r) = "Float" or type(r) = "roFloat" or type(r) = "Integer" or type(r) = "roInt" then
                if r >= 0 and r <= 10 then
                    aggregateScore = r
                end if
            end if
        end if
    end if

    ' Set the score on the badge (0 if not found - badge handles "N/A")
    if m.ratingBadge <> invalid then
        if aggregateScore = invalid then
            m.ratingBadge.score = 0
        else
            m.ratingBadge.score = aggregateScore
        end if
    end if
end sub

sub RenderContentRating()
    ' P1-S8: Display content rating label (G, PG, PG-13, R, etc.) prominently
    if m.contentRatingLabel = invalid then return

    item = m.item
    if item = invalid then
        m.contentRatingLabel.text = ""
        return
    end if

    contentRating = invalid

    ' Try to get content rating from item data
    ' Common paths: content_rating (string label), rating (0-6 int)
    if item.DoesExist("content_rating") and item.content_rating <> invalid then
        contentRating = item.content_rating
    else if item.DoesExist("rating") and item.rating <> invalid then
        r = item.rating
        ' If rating is a number 0-6, convert to content label
        if type(r) = "Integer" or type(r) = "roInt" or type(r) = "Float" or type(r) = "roFloat" then
            contentRating = RatingLabel(r)
        else if type(r) = "String" or type(r) = "roString" then
            ' Already a string label
            contentRating = r
        end if
    end if

    if contentRating <> invalid and contentRating <> "" then
        m.contentRatingLabel.text = TranslateWithParams("detail_rated_label", { rating: contentRating })
    else
        m.contentRatingLabel.text = ""
    end if
end sub

sub OnBackPressed()
    m.top.requestClose = true
end sub

sub OnPlayPressed()
    if m.itemId = "" or m.item = invalid then return

    ' [W-min93 M-ROKU-22] One playback request at a time: a press while the
    ' playback-info read is outstanding is ignored (the flag clears in the
    ' response arm, and a failed launch never leaves it stuck because the arm
    ' runs for ok AND error envelopes).
    if m.playPending then return

    ' Only playable leaf types have a stream to request. This mirrors the
    ' play-button visibility gate above, so Play is never a silent no-op for an
    ' item whose button we chose to show.
    if IsPlayableItem(m.item) then
        m.playPending = true
        ' MN-1: the playback-info fetch is a network round-trip and repeat
        ' presses are gated off above - the button was a silent no-op for its
        ' whole latency. Swap the label to the shipped loading copy (the
        ' CHECK58 sole-writer law is about the DESCRIPTION strip; this is the
        ' button's own title).
        if m.playButton <> invalid then m.playButton.text = Translate("common_loading")
        m.apiTask.request = { op: "getItemPlaybackInfo", itemId: m.itemId }
        m.apiTask.control = "run"
    end if
end sub

sub OnFavoriteToggle()
    if m.userData = invalid or m.itemId = "" then return
    if m.mutationPending then return

    isFav = false
    if m.userData.DoesExist("favorite") and m.userData.favorite = true then isFav = true

    if isFav then
        ' Optimistic: clear locally, fire unfavorite; revert on failure.
        m.userData.favorite = false
        RenderFavorite()
        SendMutation({ op: "unfavorite", itemId: m.itemId })
    else
        m.userData.favorite = true
        RenderFavorite()
        SendMutation({ op: "favorite", itemId: m.itemId })
    end if
end sub

sub OnRatingCommit()
    if m.userData = invalid or m.itemId = "" then return
    if m.mutationPending then return

    if m.pendingRating <= 0 then
        ' 0 = clear the rating.
        m.userData.rating = invalid
        RenderRating()
        SendMutation({ op: "clearRating", itemId: m.itemId })
    else
        m.userData.rating = m.pendingRating
        RenderRating()
        SendMutation({ op: "setRating", itemId: m.itemId, rating: m.pendingRating })
    end if
end sub

' ---------------------------------------------------------------------
' R7.5: Toggle watched state.
' Optimistically updates local state and reverts on failure.
' ---------------------------------------------------------------------
sub OnWatchedToggle()
    if m.userData = invalid or m.itemId = "" then return
    if m.mutationPending then return

    isWatched = false
    if m.userData.DoesExist("watched") and m.userData.watched = true then isWatched = true

    if isWatched then
        ' Optimistic: mark as unwatched
        m.userData.watched = false
        RenderWatched()
        SendMutation({ op: "markUnwatched", itemId: m.itemId })
    else
        ' Optimistic: mark as watched
        m.userData.watched = true
        RenderWatched()
        SendMutation({ op: "markWatched", itemId: m.itemId })
    end if
end sub

' ---------------------------------------------------------------------
' R7.5: Toggle like state.
' Optimistically updates local state and reverts on failure.
' ---------------------------------------------------------------------
sub OnLikeToggle()
    if m.userData = invalid or m.itemId = "" then return
    if m.mutationPending then return

    isLiked = false
    if m.userData.DoesExist("liked") and m.userData.liked = true then isLiked = true

    if isLiked then
        ' Optimistic: mark as unliked
        m.userData.liked = false
        RenderLike()
        SendMutation({ op: "like", itemId: m.itemId })
    else
        ' Optimistic: mark as liked
        m.userData.liked = true
        RenderLike()
        SendMutation({ op: "like", itemId: m.itemId })
    end if
end sub

sub PlayItem()
    playerScene = CreateObject("roSGNode", "PlayerScene")
    m.top.Append(playerScene)
    playerScene.ObserveField("requestClose", "OnChildRequestClose")
    ' [S-roku-12, phlix-roku-013] Trickplay BIF scrub previews ARE wired — in
    ' PlayerScene, not here: the scene dispatches the getTrickplay op against
    ' GET /media/{id}/trickplay and applies the signed trickplay_bif_url to
    ' Video.bifDisplay when the server has a binary .bif on disk (it omits the
    ' key otherwise). The old "server gap: no BIF URL is currently exposed"
    ' note was stale; DetailScene passes no trickplay state of its own.

    playerScene.Show(m.itemId, {
        item: m.item
        playbackInfo: m.playbackInfo
        ' [MJ-1] Thread the load-time resume offset straight through - same
        ' field name and seconds unit the HomeScene continue rail uses; 0
        ' when the item carries no bookmark (unchanged behavior).
        resumeSeconds: m.resumeSeconds
    })
end sub

' requestClose contract (docs/navigation.md): the OBSERVING parent removes the
' child that raised the signal and takes focus back - the mirror of
' PhlixApp.PopScreen. The old one-line bubble re-set this scene's own
' requestClose, a signal that dies below HomeScene, leaving Back a silent
' no-op on the Home-opened screens [review roku__casualgamer C1].
' PopScreen tolerates its pre-removal unobserve because its removal runs
' in the very arm doing the unobserving - pruning can never roll back an
' already-committed RemoveChild. These handlers run INSIDE the child's
' requestClose dispatch, and a scene must never unobserve the field from
' an arm registered before its parent's (its own Teardown): the parent's
' removal arm could be pruned mid-dispatch (C03-r2; CHECK27 R6). A
' detached child's observers are freed with its subtree anyway.
sub OnChildRequestClose(event as Object)
    child = event.GetNode()
    if child = invalid or child.GetParent() <> m.top then return
    m.top.RemoveChild(child)
    m.top.SetFocus(true)
    ' [S-roku-029 phlix-roku-033] A closed child frees the next-episode CTA to
    ' launch again: the stamp exists only to keep one auto-playing child alive
    ' at a time (the M-ROKU-22 concurrent-player class), and whatever child the
    ' user came back from, nothing is outstanding any more.
    m.nextLaunchOpen = false
    ' [S-roku-40b phlix-roku-037] A closed playlist manager may have
    ' created/renamed/deleted collections while it was up — everything this
    ' scene caches about them is stale by construction. Drop the cache
    ' (Init-shape) so the next picker press refetches; the focus law below
    ' is untouched (the manager is neither the similar grid nor a play
    ' return, so it lands the honest "none" arm).
    if DetailChildIsPlaylistManager(child.GetSubtype()) then
        InvalidateCollectionCacheAfterManage()
    end if
    ' [CR-1] Coming back from a "More Like This" child detail: the panel this
    ' grid lives in is still open, so hand focus back where the user was
    ' instead of the bare scene (the overlay's only stop is the grid).
    if m.actionFocus = "similar" and m.similarGrid <> invalid then
        m.similarGrid.SetFocus(true)
    else
        ' [S-roku-01] Any other child (e.g. the player) closes onto the bare
        ' scene: the scene now holds focus, so the state machine must say so.
        ' Leaving a stale stop name here would arm the play-on-OK gate below
        ' against a button that no longer has focus and swallow OK.
        m.actionFocus = "none"
    end if
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    ' S-roku-55 [phlix-roku-057]: boundary normalization of legacy/ECP
    ' transport aliases ("instantreplay"/"rev"/"fwd"/"playpause" heritage
    ' spellings) onto the current RSG arm names this scene matches.
    key = NormalizeTransportKeyAlias(key)

    if press then
        if key = "back" then
            ' [CR-1] Back inside the enrichment overlay closes the overlay,
            ' not the scene — the panel is a mode of this page, and leaving
            ' detail because a user backed out of "More Like This" is the
            ' two-backs-for-one-exit trap the grid would otherwise create.
            ' [S-roku-47 phlix-roku-077] Back inside the markers panel exits
            ' the MODE, not the scene — same two-backs-for-one-exit law the
            ' overlay arms above enforce, first in the ladder.
            ' [S-roku-43c phlix-roku-044] The detail-section overlays (trailers/
            ' extras/cast) join the ladder at the head: Back closes the listing
            ' mode, never the scene.
            if m.actionFocus = "detailPanel" then
                CloseDetailSectionPanel()
                handled = true
            else if m.actionFocus = "markersPanel" then
                CloseMarkersPanel()
                handled = true
            else if m.actionFocus = "similar" then
                CloseSimilarPanel()
                handled = true
            else if m.actionFocus = "collectionPicker" then
                ' [S-roku-37] Back inside the picker exits the MODE, not the
                ' scene — the same two-backs-for-one-exit law the overlay
                ' above enforces.
                CloseCollectionPicker()
                handled = true
            else if m.actionFocus = "optionsMenu" then
                ' [S-roku-028 phlix-roku-032] Back inside the options menu
                ' exits the MODE, not the scene — same law.
                CloseOptionsMenu()
                handled = true
            else
                m.top.requestClose = true
                handled = true
            end if
        else if key = "options" then
            ' [S-roku-028 phlix-roku-032] The Options key opens the play-
            ' from-beginning menu — the Plex/Roku convention the finding
            ' names. Options while the menu is up closes it (the PlayerScene
            ' sync-panel toggle law). It is offered ONLY when the scene
            ' holds focus or a strip stop does (never from inside another
            ' overlay: the picker/markers/panel/similar modes own the screen
            ' while they are up) and ONLY while a bookmark exists to clear;
            ' with no resume the key is inert, not a dead-end dialog. A
            ' pending mutation OR an outstanding playback-info fetch keeps
            ' the door clear for what is already in flight.
            if m.actionFocus = "optionsMenu" then
                CloseOptionsMenu()
                handled = true
            else if m.actionFocus <> "collectionPicker" and m.actionFocus <> "markersPanel" and m.actionFocus <> "detailPanel" and m.actionFocus <> "similar" then
                if DetailOptionsMenuAllowed(IsPlayableItem(m.item), m.resumeSeconds, m.mutationPending or m.playPending) then
                    ShowOptionsMenu()
                end if
                handled = true
            end if
        else if key = "play" then
            ' Dedicated Play remote button always plays.
            OnPlayPressed()
            handled = true
        else if key = "OK" then
            ' [S-roku-01 phlix-roku-001] This arm used to match "select", a key
            ' onKeyEvent never delivers (the RSG set is back/up/down/left/
            ' right/OK/replay/play/rewind/fastforward/options) — dead code, and
            ' with it the only play-on-OK path for current voice remotes, which
            ' have no Play key. "OK" is the real key (PlayerScene and
            ' PhotoViewerScene ship the same arm).
            ' Preserve play-on-OK ONLY when the scene holds focus. When a strip
            ' button is focused the framework fires its buttonSelected for OK, so
            ' do not also play (let the button consume it).
            if m.actionFocus = "none" then
                OnPlayPressed()
                handled = true
            else
                handled = false
            end if
        else if key = "down" then
            handled = OnActionDown()
        else if key = "up" then
            handled = OnActionUp()
        else if key = "left" or key = "right" then
            ' [S-roku-01] While the strip is entered it fully owns horizontal
            ' input so the default arrow navigation can't drift focus among the
            ' sibling Buttons and desync m.actionFocus. Rating keeps its value
            ' control; every other stop walks its own row, and the row edges are
            ' walls (the ladder claims the key rather than letting the framework
            ' move focus to a node the state machine does not track).
            handled = OnActionHorizontal(m.actionFocus, key = "left")
        end if
    end if

    return handled
end function

' The two in-canvas actions rows (both render inside the info panel, at
' y=330 and y=400 — the old doc here claimed the rows sat below the canvas
' and were "both gone"; false, they are the whole point of the strip).
' [S-roku-01 phlix-roku-001] The ladder now walks EVERY visible stop instead
' of the old scene -> favorite -> rating -> grid cycle that skipped play,
' watched, like and collection even though the renderer makes them visible.
' Row contents are filtered to the visible buttons, so unauthenticated users
' (favorite/rating/watched/like/collection hidden) and non-playable items
' (Play hidden) never aim the ladder at an invisible target.
function StripRowTop() as Object
    row = []
    if m.playButton <> invalid and m.playButton.visible then row.Push("play")
    if m.favoriteButton <> invalid and m.favoriteButton.visible then row.Push("favorite")
    if m.ratingButton <> invalid and m.ratingButton.visible then row.Push("rating")
    return row
end function

function StripRowBottom() as Object
    row = []
    if m.watchedButton <> invalid and m.watchedButton.visible then row.Push("watched")
    if m.likeButton <> invalid and m.likeButton.visible then row.Push("like")
    if m.collectionButton <> invalid and m.collectionButton.visible then row.Push("collection")
    ' [S-roku-47 phlix-roku-077] marker opens the listing panel (row-2 stop).
    if m.markerButton <> invalid and m.markerButton.visible then row.Push("marker")
    return row
end function

' [S-roku-43c phlix-roku-044] Row three: the detail-section stops. A stop
' exists only while its rows landed (ApplyDetailSectionStops keeps visibility
' honest), so an item without trailers never grows a trailers row member —
' the empty=no-stop law of the similar grid, applied to the strip.
function StripRowDetails() as Object
    row = []
    if m.trailersButton <> invalid and m.trailersButton.visible then row.Push("trailers")
    if m.extrasButton <> invalid and m.extrasButton.visible then row.Push("extras")
    if m.castButton <> invalid and m.castButton.visible then row.Push("cast")
    ' [S-roku-029 phlix-roku-033] The next-episode stop joins row three after
    ' cast (its x-order on the panel); it exists ONLY while the rail answered a
    ' row for this series, so a finished series never grows the member.
    if m.nextEpisodeButton <> invalid and m.nextEpisodeButton.visible then row.Push("nextEpisode")
    return row
end function

function StripButton(name as String) as Object
    if name = "play" then return m.playButton
    if name = "favorite" then return m.favoriteButton
    if name = "rating" then return m.ratingButton
    if name = "watched" then return m.watchedButton
    if name = "like" then return m.likeButton
    if name = "collection" then return m.collectionButton
    if name = "marker" then return m.markerButton ' [S-roku-47]
    if name = "trailers" then return m.trailersButton ' [S-roku-43c]
    if name = "extras" then return m.extrasButton ' [S-roku-43c]
    if name = "cast" then return m.castButton ' [S-roku-43c]
    if name = "nextEpisode" then return m.nextEpisodeButton ' [S-roku-029]
    return invalid
end function

function StripRowIndex(row as Object, name as String) as Integer
    for i = 0 to row.Count() - 1
        if row[i] = name then return i
    end for
    return -1
end function

' Move focus onto a strip stop, tracking it in the state machine. Honest
' Boolean: a missing or invisible button is not a stop and refuses.
function FocusStrip(name as String) as Boolean
    button = StripButton(name)
    if button = invalid or not button.visible then return false
    button.SetFocus(true)
    m.actionFocus = name
    return true
end function

' Hand focus back to the bare scene (play-on-OK becomes live again).
sub ReleaseStripFocus()
    m.actionFocus = "none"
    m.top.SetFocus(true)
end sub

' Move focus DOWN through the actions strip: scene -> play -> favorite ->
' rating (top row), then watched -> like -> collection (bottom row), then
' the "More Like This" grid (only once it has content — empty = no stop
' exists). When the focused stop vanished underneath a re-render, re-enter
' the ladder from its head rather than dead-ending.
function OnActionDown() as Boolean
    if m.actionFocus = "similar" then return false
    ' [S-roku-37] Inside the picker, Down is LIST SCROLLING (the focused
    ' LabelList consumes it once the scene handler declines) — never a strip
    ' move. Up is declined the same way below; Back is the mode's exit.
    if m.actionFocus = "collectionPicker" then return false
    ' [S-roku-47] The markers list consumes Down as scrolling, exactly like
    ' the picker above — never a strip move.
    if m.actionFocus = "markersPanel" then return false
    ' [S-roku-43c phlix-roku-044] The three detail-section lists (trailers/
    ' extras/cast) consume Down as scrolling the same way — never a strip
    ' move; Back is the mode's exit, mirroring the markers law.
    if m.actionFocus = "detailPanel" then return false
    ' [S-roku-028 phlix-roku-032] The options list consumes Down as
    ' scrolling the same way — never a strip move.
    if m.actionFocus = "optionsMenu" then return false

    topRow = StripRowTop()
    bottomRow = StripRowBottom()
    detailsRow = StripRowDetails()

    if m.actionFocus = "none" then
        if topRow.Count() > 0 then return FocusStrip(topRow[0])
        if bottomRow.Count() > 0 then return FocusStrip(bottomRow[0])
        if detailsRow.Count() > 0 then return FocusStrip(detailsRow[0])
        return OpenSimilarPanel()
    end if

    if StripRowIndex(topRow, m.actionFocus) >= 0 then
        if bottomRow.Count() > 0 then return FocusStrip(bottomRow[0])
        if detailsRow.Count() > 0 then return FocusStrip(detailsRow[0])
        return OpenSimilarPanel()
    end if

    if StripRowIndex(bottomRow, m.actionFocus) >= 0 then
        if detailsRow.Count() > 0 then return FocusStrip(detailsRow[0])
        return OpenSimilarPanel()
    end if

    ' [S-roku-43c] Row three is the last stop before the grid.
    if StripRowIndex(detailsRow, m.actionFocus) >= 0 then
        return OpenSimilarPanel()
    end if

    if topRow.Count() > 0 then return FocusStrip(topRow[0])
    if bottomRow.Count() > 0 then return FocusStrip(bottomRow[0])
    if detailsRow.Count() > 0 then return FocusStrip(detailsRow[0])
    return false
end function

' Move focus UP through the actions strip: grid -> bottom row -> top row ->
' scene. Inside a row Up leaves the row (Down walks rows, Up returns; the
' rating/favorite column behavior of the old ladder, one level up).
function OnActionUp() as Boolean
    if m.actionFocus = "similar" then
        CloseSimilarPanel()
        return true
    end if
    if m.actionFocus = "collectionPicker" then return false ' [S-roku-37] list scroll, not a strip move
    if m.actionFocus = "markersPanel" then return false ' [S-roku-47] same list-scroll law
    if m.actionFocus = "detailPanel" then return false ' [S-roku-43c] same list-scroll law
    if m.actionFocus = "optionsMenu" then return false ' [S-roku-028] same list-scroll law

    topRow = StripRowTop()
    bottomRow = StripRowBottom()
    detailsRow = StripRowDetails()

    ' [S-roku-43c] Row three leaves upward exactly like row two: last stop of
    ' the details row returns to the last stop of row two.
    if StripRowIndex(detailsRow, m.actionFocus) >= 0 then
        if bottomRow.Count() > 0 then return FocusStrip(bottomRow[bottomRow.Count() - 1])
        if topRow.Count() > 0 then return FocusStrip(topRow[topRow.Count() - 1])
        ReleaseStripFocus()
        return true
    end if

    if StripRowIndex(bottomRow, m.actionFocus) >= 0 then
        if topRow.Count() > 0 then return FocusStrip(topRow[topRow.Count() - 1])
        ReleaseStripFocus()
        return true
    end if

    if StripRowIndex(topRow, m.actionFocus) >= 0 then
        ReleaseStripFocus()
        return true
    end if

    return false
end function

' Left/right while a strip stop holds focus: rating keeps its value-control
' law (decrement/increment, clamped 0..10) and every other stop walks the
' visible buttons of its own row. A row edge is a wall: the ladder claims the
' key so default navigation cannot move focus to a node m.actionFocus does
' not track. Scene and grid hold focus outside the strip: false lets the
' framework handle the key as before.
function OnActionHorizontal(current as String, goLeft as Boolean) as Boolean
    ' [S-roku-37 r1 INFO-4] The picker overlay CLAIMS left/right as walls:
    ' the LabelList has no horizontal use for them, and releasing them would
    ' let default navigation park focus on a sibling the opaque overlay
    ' covers while m.actionFocus still names "collectionPicker" — exactly
    ' the desync the S-roku-01 walls exist to prevent.
    if current = "collectionPicker" then return true
    ' [S-roku-47] The markers overlay walls left/right the same way: the
    ' LabelList has no horizontal use for them and default navigation must
    ' not park focus on a node the state machine does not track.
    if current = "markersPanel" then return true
    ' [S-roku-43c] The detail-section overlays wall left/right identically.
    if current = "detailPanel" then return true
    ' [S-roku-028] The options menu walls left/right identically.
    if current = "optionsMenu" then return true

    if current = "rating" then
        if goLeft then
            if m.pendingRating > 0 then m.pendingRating = m.pendingRating - 1
        else
            if m.pendingRating < 10 then m.pendingRating = m.pendingRating + 1
        end if
        RenderRating()
        return true
    end if

    row = StripRowTop()
    if StripRowIndex(row, current) < 0 then row = StripRowBottom()
    if StripRowIndex(row, current) < 0 then row = StripRowDetails() ' [S-roku-43c]
    idx = StripRowIndex(row, current)
    if idx < 0 then return false

    target = idx
    if goLeft then
        target = idx - 1
    else
        target = idx + 1
    end if
    if target < 0 or target >= row.Count() then return true
    return FocusStrip(row[target])
end function

' Enter the "More Like This" overlay. Honest Boolean: the stop exists only
' when the similar fetch landed content — callers treat false as "Down is a
' wall here", never as failure. The opaque Rectangle already covers the page
' chrome; focus lands on the grid itself (index 0 default on first SetFocus).
function OpenSimilarPanel() as Boolean
    if m.similarPanel = invalid or m.similarGrid = invalid then return false
    if m.similarItems.Count() = 0 then return false

    m.similarPanel.visible = true
    m.similarGrid.SetFocus(true)
    m.actionFocus = "similar"
    return true
end function

' Leave the overlay: hide the panel, restore the scene. The grid keeps its
' last selection index, so re-entering lands where the user left off.
sub CloseSimilarPanel()
    if m.similarPanel <> invalid then m.similarPanel.visible = false
    m.actionFocus = "none"
    m.top.SetFocus(true)
end sub

' ---------------------------------------------------------------------
' R7.4: Detail enrichment - fetch additional data after main item loads.
' [review roku__gameux CR-1] This used to fire FOUR requests back-to-back
' (similar, ratings, trailers, extras) by re-setting m.apiTask.request and
' control="run" four times — on one serialized task node, so the later runs
' raced the earlier ones, and three of the four fed display code written
' against fabricated response shapes (cast/crew never had a route; trailers
' and extras ship TMDB YouTube links / local file paths, which Roku Video
' cannot play; the ratings fetch had no UI consumer). Only the similar wire
' is both live and actionable on this platform, so it is the only fetch
' that survives.
' ---------------------------------------------------------------------
' ---------------------------------------------------------------------
' [S-roku-43c phlix-roku-044] DETAIL ENRICHMENT CHAIN (display half of
' S-roku-43; part 1 f08175fe landed the ApiClient legs). R7.4 originally
' fired FOUR back-to-back control="run" strokes at this point — three of
' them over fabricated response shapes — and the re-runs raced the shared
' task node (CR-1). Only the similar leg survived the cut, dispatched as a
' single unserialized run. Restored under this step as THREE legs —
' similar, trailers, extras — serialized through the SendMutation door the
' markers chain introduced: every leg owns the door until its response
' lands, the responses dispatch on the SAME observed node, so the race is
' structurally gone rather than merely unlikely. The door trade is honest:
' a user press that arrives inside the chain window is refused silent-by-
' design (same posture as an open markers chain — see the refusal notes in
' the CHANGELOG bank entry), which is strictly better than the CR-1 shape
' where racing strokes could strand a request mid-flight. Cast/crew are NOT
' a leg: they ride the detail payload (ApplyDetailSectionStops), zero cost.
' A leg whose answer fails or is empty simply leaves its stop hidden — the
' empty-means-no-focus-stop law every section shares with OpenSimilarPanel.
' ---------------------------------------------------------------------
sub LoadAdditionalData()
    if m.itemId = "" or m.item = invalid then return

    reqs = BuildEnrichmentRequests(m.itemId)
    if reqs = invalid then return

    ' Fresh item: stale stops from a previous render die at open (the
    ' teardown above already dropped rows/queue; this covers a chain opened
    ' against nodes that survived without a LoadItem pass).
    if m.trailersButton <> invalid then m.trailersButton.visible = false
    if m.extrasButton <> invalid then m.extrasButton.visible = false
    m.trailerRows = []
    m.extrasRows = []
    ' Stamp ownership at open: the legs answer about THIS item only.
    m.enrichQueue = reqs
    m.enrichItemId = m.itemId
    m.enrichFetchPending = true
    if not AdvanceEnrichmentLeg() then
        ' Refusal is reachable ONLY here (an in-flight mutation past the
        ' door's own gate on the response stroke): unwind the chain silently,
        ' exactly the markers open-refusal posture.
        m.enrichFetchPending = false
        m.enrichQueue = []
        m.enrichItemId = ""
    end if
end sub

' Pop and dispatch the next chain leg through the serialized door. A false
' return is reachable only from a caller that still holds the door claim;
' mid-chain the response arm releases BEFORE advancing, so a refusal there
' is unreachable (which keeps the arm's non-unwinding path honest rather
' than a stall hazard). A drained queue closes the chain: the ownership
' stamp dies with it, pending clears, and true comes back so no arm reads
' the close as a refusal.
function AdvanceEnrichmentLeg() as Boolean
    leg = NextEnrichmentLeg(m.enrichQueue)
    if leg = invalid then
        m.enrichFetchPending = false
        m.enrichItemId = ""
        return true
    end if
    return SendMutation(leg)
end function

' The three chain arms' shared judgement, extracted so the headless suite
' drives it directly (OnApiResponse needs a live event object no fake
' carries — the pure-laws extraction is the S-roku-37 r4 idiom). Returns
' true when the response belongs to the running chain. A stray leg (chain
' closed or the item switched underneath it) is refused WITHOUT touching any
' section state; a failed leg is tolerated honestly (its rows stay empty and
' its stop stays hidden — never a fabricated listing).
' [S-roku-43c fix1 phlix-roku-044] Check 26 (API-envelope reads stay
' behind the unwrap choke): the r1 carrier read a bare payload key through
' an envelope-named formal (`data.items`), which the textual-custody regex
' convicts regardless of where the value came from — at this arm the
' response envelope is unwrapped by the caller (resp.data is passed
' positionally), so the parameter carries the PAYLOAD, not the envelope.
' Renaming the formal to `payload` states that fact at the signature. The
' law itself is untouched (no guard-weakening per ceiling-silence); call
' sites and both headless suites drive this function positionally, so the
' rename is caller-inert.
function HandleEnrichmentArm(op as String, ok as Boolean, payload as Object) as Boolean
    if not m.enrichFetchPending then return false
    if m.enrichItemId <> m.itemId then return false

    if op = "getItemSimilar" then
        if ok and payload <> invalid then
            similarItems = payload
            if type(payload) = "roAssociativeArray" then
                if payload.DoesExist("items") then similarItems = payload.items
            end if
            DisplaySimilar(similarItems)
        end if
    else if op = "getItemTrailers" then
        if ok then m.trailerRows = DetailSectionRowLabels(TrailersFromResponse(payload))
        ApplyDetailSectionStops()
    else if op = "getItemExtras" then
        if ok then m.extrasRows = DetailSectionRowLabels(ExtrasFromResponse(payload))
        ApplyDetailSectionStops()
    else
        return false
    end if
    return true
end function

' Gate the three section stops on rows actually present AND on the section
' carrying a real row action (built on the similarPanel no-phantom-stop law;
' the action gate is [S-roku-011 phlix-roku-011] — a focusable list whose OK
' does nothing is the dead-end bait that law convicts, so trailers/extras
' never become visible at all). Cast rows rebuild from the current detail
' payload on every pass; trailers/extras reflect the stored chain results, so
' a re-render can neither invent a stop nor keep a stale one.
sub ApplyDetailSectionStops()
    m.castRows = CastRowsFromItem(m.item)
    if m.castButton <> invalid then m.castButton.visible = SectionHasRows(m.castRows) and SectionHasRowAction("cast")
    if m.trailersButton <> invalid then m.trailersButton.visible = SectionHasRows(m.trailerRows) and SectionHasRowAction("trailers")
    if m.extrasButton <> invalid then m.extrasButton.visible = SectionHasRows(m.extrasRows) and SectionHasRowAction("extras")
end sub

' ---------------------------------------------------------------------
' [S-roku-029 phlix-roku-033] THE NEXT-EPISODE CTA (finding roku-033).
' The series page made the viewer hunt the season grid for the next
' unwatched episode even though the resume intelligence already ships: the
' Home Up Next rail op (components/HomeScene.brs LoadUpNextAsync ->
' { op: "getNextUp" }) answers GET /users/me/next-up, one row per STARTED
' series, and every row carries the series_id of the series it belongs to
' (server WatchHistory::shapeNextEpisode; the row's media id rides
' media_item_id/id per the RT-090 wrapper law). This is that same op
' reused at the series level: one stop on the detail's third row,
' content-gated on the empty-means-no-stop law every other section here
' obeys, and selecting it launches the returned episode. Zero new wire
' routes, zero new catalog leaves (the label is the EXISTING
' common_up_next copy, CHECK25-paired below), and the read rides its own
' held ApiTask node so the shared mutation door stays free (W-min93).
' ---------------------------------------------------------------------

' Does the detail payload describe a series? The only shape allowed to ask
' the rail. Case-insensitive on a defensive copy (the IsPlayableType
' type-guard rationale): a missing or non-string type member answers false
' and never crashes the compare.
function DetailItemIsSeries(item as Object) as Boolean
    if item = invalid or type(item) <> "roAssociativeArray" then return false
    if not item.DoesExist("type") then return false
    t = type(item.type)
    if t <> "String" and t <> "roString" then return false
    return LCase(item.type.Trim()) = "series"
end function

' Pick the rail row that belongs to THIS series (pure, headless-pinned —
' the S-roku-37 r4 idiom). `payload` is the UNWRAPPED envelope body: the
' caller passes resp.data positionally exactly like HandleEnrichmentArm,
' because CHECK26 owns the unwrap choke. The wrapper is {items: [...]}
' (RT-090): a non-AA payload, an absent/non-array items key, an empty
' items array (the series is finished — the honest zero) and a wrapper
' naming no such series all answer invalid: no row, no stop.
function DetailNextUpRowForSeries(payload as Object, seriesId as String) as Object
    if seriesId = "" then return invalid
    if payload = invalid or type(payload) <> "roAssociativeArray" then return invalid
    if not payload.DoesExist("items") then return invalid
    items = payload.items
    if items = invalid or type(items) <> "roArray" then return invalid
    for each row in items
        if type(row) = "roAssociativeArray" and DetailNextUpRowSeriesId(row) = seriesId then
            return row
        end if
    end for
    return invalid
end function

' The row's series stamp, lifted through the boxed-string choke (a JSON
' number or an invalid member is not a series id).
function DetailNextUpRowSeriesId(row as Object) as String
    if row = invalid or type(row) <> "roAssociativeArray" then return ""
    if not row.DoesExist("series_id") then return ""
    return TextOrEmpty(row.series_id)
end function

' The row's play target: shapeNextEpisode mints media_item_id from the
' episode row id and id carries the same value; either can be absent or
' malformed on a strayed payload, so each candidate meets the estate
' content-id shape law (RT-093) before it may name a launch. No legal id
' answers "" — the stop never arms for a row the player could not load.
function NextEpisodeLaunchId(row as Object) as String
    if row = invalid or type(row) <> "roAssociativeArray" then return ""
    if row.DoesExist("media_item_id") and IsSafeContentId(row.media_item_id) then return TextOrEmpty(row.media_item_id)
    if row.DoesExist("id") and IsSafeContentId(row.id) then return TextOrEmpty(row.id)
    return ""
end function

' Fire the rail read on its own held node (the HomeScene LoadUpNextAsync
' law: lazy-create once, never re-fire while running, one dedicated
' observer, and the node is Appended because an unattached task never runs
' on device — S-roku-21). The shared m.apiTask stays dedicated to the
' mutation/playback chain; the ApiTask leg's own GET /users/me/next-up
' cache usually serves this from the Home rail fetch that just happened.
sub LoadNextUpAsync()
    if m.nextUpTask = invalid then
        m.nextUpTask = CreateObject("roSGNode", "ApiTask")
        m.nextUpTask.ObserveField("response", "OnApiResponse")
        m.top.Append(m.nextUpTask)
    end if
    if m.nextUpTask.state = "run" then return
    m.nextUpTask.request = { op: "getNextUp" }
    m.nextUpTask.control = "run"
end sub

' Arm the stop from the rail answer (the response arm hands it the
' envelope). A failed or empty answer is a silent no-op: the button stays
' hidden, never a dead-end dialog. The row must name the item on screen
' NOW, so an answer that lands after a deep-link switch finds a different
' seriesId and is refused — the stop can never be armed for a series the
' user left (the S-roku-37 r3 ownership class, applied to a read).
sub ApplyNextUpRow(resp as Object)
    if resp = invalid or not resp.ok or resp.data = invalid then return
    if m.itemId = "" or not DetailItemIsSeries(m.item) then return
    row = DetailNextUpRowForSeries(resp.data, m.itemId)
    if row = invalid then return
    if NextEpisodeLaunchId(row) = "" then return
    m.nextEpisode = row
    if m.nextEpisodeButton <> invalid then m.nextEpisodeButton.visible = true
end sub

' The CTA: launch the row's episode. Playback rides the shipped auto-play-
' after-load leg (R6.3, the deep-link shape): a fresh DetailScene child for
' the episode, told to play when it lands. That is the repo's single honest
' play path — getItem -> getItemPlaybackInfo -> PlayItem — because the rail
' row carries no playback info and the series page must not guess one; the
' child also threads its own resume bookmark (a fresh next-up episode
' carries none, so it starts at zero). The one-shot stamp is the W-min93
' M-ROKU-22 posture this CTA newly needs: unlike the similar grid, a press
' here starts a stream, so a second press while the launched child lives is
' refused instead of stacking a second player.
sub OnNextEpisodePressed()
    if m.nextEpisode = invalid then return
    if m.nextLaunchOpen then return
    episodeId = NextEpisodeLaunchId(m.nextEpisode)
    if episodeId = "" then return
    child = CreateObject("roSGNode", "DetailScene")
    m.top.Append(child)
    child.ObserveField("requestClose", "OnChildRequestClose")
    child.autoPlayOnLoad = true
    child.LoadItem(episodeId)
    m.nextLaunchOpen = true
end sub

' Section buttons open their cached panel — NO fetch on press (the legs ran
' at load; a re-fetch would re-race the chain for zero freshness the listing
' needs). Empty means the button is already hidden, so the guard is for
' re-entrant presses only; an open detail panel likewise refuses (one panel
' at a time, the markers/picker posture).
sub OnTrailersPressed()
    if m.trailerRows.Count() = 0 then return
    if m.detailPanelOpen <> "" then return
    ShowDetailSectionPanel("trailers")
end sub

sub OnExtrasPressed()
    if m.extrasRows.Count() = 0 then return
    if m.detailPanelOpen <> "" then return
    ShowDetailSectionPanel("extras")
end sub

sub OnCastPressed()
    if m.castRows.Count() = 0 then return
    if m.detailPanelOpen <> "" then return
    ShowDetailSectionPanel("cast")
end sub

' Open one listing: label rows -> ContentNode children (Title +
' accessibleLabel, the ShowMarkersPanel chrome law), heading rides
' Translate AT OPEN (no static XML chrome), focus goes to the list and the
' scene enters the "detailPanel" mode one stamp owns (m.detailPanelOpen
' names which panel — focus return resolves through it).
'
' [S-roku-057 phlix-roku-066] REBUILD-ON-OPEN law: the ContentNode tree is
' created fresh from the CURRENT m.*Rows on every call, so a re-open can
' never show a stale node — the panel is always current with the scene's
' cached rows. The one staleness vector that remains, pinned: those rows
' are the scene-load snapshot (cast rebuilt from m.item on every
' ApplyDetailSectionStops pass; trailers/extras are the stored chain
' results, no fetch on press per the law above), so a server-side change
' while the page stays open surfaces on the NEXT scene entry, not
' mid-visit. That is the finding's own accepted posture — the markers-panel
' response-observer refresh has nothing to observe here, because these legs
' complete before the surface can be opened. Headless conviction:
' DetailSceneExtrasChain::TestCastPanelRebuildsOnReopen.
sub ShowDetailSectionPanel(which as String)
    panel = invalid
    title = invalid
    list = invalid
    rows = invalid
    headingKey = ""
    if which = "trailers" then
        panel = m.trailersPanel
        title = m.trailersPanelTitle
        list = m.trailersList
        rows = m.trailerRows
        headingKey = "detail_row_trailers"
    else if which = "extras" then
        panel = m.extrasPanel
        title = m.extrasPanelTitle
        list = m.extrasList
        rows = m.extrasRows
        headingKey = "detail_row_extras"
    else if which = "cast" then
        panel = m.castPanel
        title = m.castPanelTitle
        list = m.castList
        rows = m.castRows
        headingKey = "detail_row_cast"
    end if
    if panel = invalid or list = invalid then return
    if not SectionHasRows(rows) then return
    ' [S-roku-011 phlix-roku-011] Second gate at the door, mirroring
    ' ApplyDetailSectionStops: a section whose rows carry no action is never
    ' opened, even if a caller reaches here with rows loaded and the stop
    ' hidden. The strip buttons are the only live callers today, so this
    ' cannot strand a focus state — it is the belt the honest-hide law needs
    ' so no future caller can re-grow the dead-end panel behind it.
    if not SectionHasRowAction(which) then return

    content = CreateObject("roSGNode", "ContentNode")
    for each line in rows
        node = content.CreateChild("ContentNode")
        node.Title = line
        node.accessibleLabel = line
    end for

    if title <> invalid then title.text = Translate(headingKey)
    list.content = content
    panel.visible = true
    list.SetFocus(true)
    m.detailPanelOpen = which
    m.actionFocus = "detailPanel"
end sub

' Leave a listing: hide the open panel, drop the stamp, and hand focus back
' through the owning strip button only while it can legally hold it
' (CloseMarkersPanel law). The three panels are mutually exclusive by the
' open-gate, so one shared close covers all.
sub CloseDetailSectionPanel()
    which = m.detailPanelOpen
    m.detailPanelOpen = ""
    if which = "trailers" then
        if m.trailersPanel <> invalid then m.trailersPanel.visible = false
    else if which = "extras" then
        if m.extrasPanel <> invalid then m.extrasPanel.visible = false
    else if which = "cast" then
        if m.castPanel <> invalid then m.castPanel.visible = false
    end if

    button = invalid
    if which = "trailers" then
        button = m.trailersButton
    else if which = "extras" then
        button = m.extrasButton
    else if which = "cast" then
        button = m.castButton
    end if
    if button <> invalid and button.visible then
        button.SetFocus(true)
        m.actionFocus = which
    else
        m.actionFocus = "none"
        m.top.SetFocus(true)
    end if
end sub

' ---------------------------------------------------------------------
' R7.4: Render the "More Like This" overlay from the /similar response.
' Similar items structure (server getSimilarItems): [{id, title, posterUrl,
' year, score, reason}, ...]. [review roku__gameux CR-1] This used to be a
' no-op that only parked the array on m.similarData ("displayed if UI nodes
' existed" - none ever did, and the Row chrome that did exist was off-canvas
' and unreachable); the ratings sibling that shared this fetch stayed dead
' and is gone (part 1 law: no UI consumer). [S-roku-43c phlix-roku-044]
' RESTORED: the trailers/extras listing arms (chain above) and the cast/crew
' listing (detail payload riders) return as gated stops — the display halves
' the original over-reach deleted; the fetches were the fabricated part, the
' listing surface was owed.
' Now it actually feeds the PosterGrid the scene ships, so the enrichment is
' real and reachable.
' ---------------------------------------------------------------------
sub DisplaySimilar(similarItems as Object)
    if similarItems = invalid then return
    if type(similarItems) <> "roArray" then return
    if similarItems.count() = 0 then return
    if m.similarGrid = invalid then return

    m.similarItems = similarItems

    content = CreateObject("roSGNode", "ContentNode")
    for each sim in similarItems
        if type(sim) = "roAssociativeArray" then
            node = content.CreateChild("ContentNode")
            if sim.title <> invalid then node.Title = sim.title
            if sim.title <> invalid then node.accessibleLabel = sim.title
            if sim.posterUrl <> invalid and sim.posterUrl <> "" then
                node.HDPosterUrl = SafeImageUrl(GetServerUrl(), sim.posterUrl)
            else
                node.HDPosterUrl = "pkg:/images/placeholder.png"
            end if
            ' RT-036: the old gate tested type(sim.year) = "Int", a name the
            ' firmware never emits — measured with a headless brs probe: a
            ' JSON-parsed member answers "Integer" (hand-built members
            ' answer "Integer" too; "roInt" is what type() shows through a
            ' boxed Object formal — re-measured w12L3-R3), never "Int", so
            ' the arm was dead and the year line rendered for nobody. The
            ' repo's boxed-family idiom (same as the resume lift above)
            ' restores the intended behaviour across every numeric spelling;
            ' str().trim() keeps the render shape. The revival's render is
            ' pinned headless by tests/unit/DetailSceneYear.test.brs (the
            ' harness EXTRA_SOURCES loader brings in this component; a
            ' dead-arm re-death plant and a family-narrowing plant each
            ' measured red against the suite).
            yearType = type(sim.year)
            if sim.year <> invalid and (yearType = "Integer" or yearType = "roInt" or yearType = "LongInteger" or yearType = "roLongInteger" or yearType = "Float" or yearType = "roFloat" or yearType = "Double" or yearType = "roDouble") then
                node.ShortDescriptionLine1 = str(sim.year).trim()
            end if
        end if
    end for

    m.similarGrid.content = content
end sub

' Grid selection carries the focused index; resolve it back to the similar
' item's media id and open a fresh DetailScene child (the child-scene +
' OnChildRequestClose idiom this scene already uses for PlayerScene).
sub OnSimilarSelected(event as Object)
    index = event.getData()
    if index < 0 or index >= m.similarItems.Count() then return

    sim = m.similarItems[index]
    if sim = invalid or type(sim) <> "roAssociativeArray" then return

    mediaId = sim.id
    ' [RT-093 W16L5, review roku__exploiter #2 - this site is named in the
    ' finding] The old invalid/"" probe let numeric and delimiter-bearing
    ' server ids through to the typed LoadItem call and onward into path
    ' concat; the shape law subsumes both dead arms.
    if not IsSafeContentId(mediaId) then return

    child = CreateObject("roSGNode", "DetailScene")
    m.top.Append(child)
    child.ObserveField("requestClose", "OnChildRequestClose")
    child.LoadItem(mediaId)
end sub

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
' ROK-23: "Resume" when a continue-watching bookmark will seek on launch
' (m.resumeSeconds > 0, the same value threaded to PlayerScene), else "Play".
function PlayButtonLabel() as String
    if m.resumeSeconds <> invalid and m.resumeSeconds > 0 then return Translate("common_resume")
    return Translate("common_play")
end function

sub ApplyXmlChrome()
    n = m.top.findNode("backButton")
    if n <> invalid then n.text = Translate("common_back")
    n = m.top.findNode("playButton")
    if n <> invalid then n.text = PlayButtonLabel()
    n = m.top.findNode("loadingLabel")
    if n <> invalid then n.text = Translate("common_loading")
    ' [S-roku-47 phlix-roku-077] CHECK25 pairing for the "Markers" XML
    ' literal: the row-2 strip button joins the same override net the other
    ' action buttons ride.
    n = m.top.findNode("markerButton")
    if n <> invalid then n.text = Translate("detail_markers")
    ' [S-roku-43c phlix-roku-044] Detail-section stop chrome. The heading keys
    ' already exist in all seven catalogs (detail row_* leaves — the browse-row
    ' names); these pairings are the CHECK25 override path for the XML fallback
    ' literals on the three buttons. Panel headings ride Translate at open
    ' (ShowDetailSectionPanel) — no static XML panel text, per the picker/
    ' markers precedent.
    n = m.top.findNode("trailersButton")
    if n <> invalid then n.text = Translate("detail_row_trailers")
    n = m.top.findNode("extrasButton")
    if n <> invalid then n.text = Translate("detail_row_extras")
    ' [S-roku-029 phlix-roku-033] CHECK25 pairing for the next-episode stop:
    ' the "Up Next" XML literal is the EXISTING common_up_next leaf (the same
    ' copy the Home rail heading and the player card speak), so the CTA ships
    ' with zero catalog change — the mint + set-bump rotation the S-roku-14
    ' lesson describes is owed only when a NEW leaf enters the seven catalogs.
    n = m.top.findNode("nextEpisodeButton")
    if n <> invalid then n.text = Translate("common_up_next")
    n = m.top.findNode("castButton")
    if n <> invalid then n.text = Translate("detail_row_cast")
end sub
