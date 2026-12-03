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

    ' [S-roku-37 phlix-roku-041] Collection picker wiring: selection is
    ' index-keyed into m.pickerCollections (the same law the similar grid
    ' uses), and the row list is rebuilt on every open, so a mutation never
    ' rides a stale position guess.
    m.collectionPickerPanel = m.top.FindNode("collectionPickerPanel")
    m.collectionPickerTitle = m.top.FindNode("collectionPickerTitle")
    m.collectionPickerList = m.top.FindNode("collectionPickerList")
    m.pickerCollections = []
    m.pickerMode = "add"
    if m.collectionPickerList <> invalid then
        m.collectionPickerList.ObserveField("itemSelected", "OnCollectionRowSelected")
    end if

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
    ' picker overlay list holds focus [S-roku-37].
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

    ' [W-min93 M-ROKU-22/23, review roku__exploiter m1/m2] In-flight guards —
    ' the ParentalControlsScene m.pendingOp serialization idiom at the detail
    ' surface. m.playPending: a Play press while getItemPlaybackInfo is
    ' outstanding is ignored (was: N concurrent PlayerScene instances, N
    ' stream sessions, self-inflicted 429s). m.mutationPending: at most one
    ' favorite/rating/watched/like/collection mutation in flight; presses
    ' during the window are ignored instead of bursting requests and racing
    ' the revert-on-failure flips against a single shared apiTask stream.
    m.playPending = false
    m.mutationPending = false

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
        ' R7.4: "More Like This" enrichment — the one enrichment wire that is
        ' both live (WebPortalRouter /media/{id}/similar) AND playable on this
        ' platform (the items are media items; selecting one re-enters
        ' DetailScene). Trailers/extras/cast/crew fetches were removed with
        ' CR-1: no HTTP-playable url shape, cast/crew no route at all.
        if resp.ok and resp.data <> invalid then
            similarItems = invalid
            if type(resp.data) = "roAssociativeArray" then
                if resp.data.DoesExist("items") then
                    similarItems = resp.data.items
                else
                    similarItems = resp.data
                end if
            end if
            DisplaySimilar(similarItems)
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
            info = info + TranslateWithParams("detail_chapters_count", { count: item.chapters.count() })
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
    else
        if m.favoriteButton <> invalid then m.favoriteButton.visible = true
        if m.ratingButton <> invalid then m.ratingButton.visible = true
        if m.watchedButton <> invalid then m.watchedButton.visible = true
        if m.likeButton <> invalid then m.likeButton.visible = true
        if m.collectionButton <> invalid then m.collectionButton.visible = true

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
' pieces (tests/unit/DetailSceneCollectionPicker.test.brs pins each one).
'
' WIRE TRUTH that forced this rewrite: GET /collections answers Collection::
' toArray() rows — id/name/library_id/smart flags — with NO items key, so
' the r0 law (scan col.items) could never know anything on the real wire and
' the picker's remove mode was unreachable. The ONLY route carrying an item
' list is GET /collections/{id}, whose items are RAW DB rows: top-level
' id/name/type, poster_url/overview/year under metadata.* — the CARDINAL
' LANDMINE note of components/CollectionScene.brs. Membership therefore
' arrives through the bounded sequential detail-prefetch chain (StartCol-
' lectionMembershipChain below), recorded per TRIMMED collection id in
' m.membership; these functions own every judgement over that map.
' ---------------------------------------------------------------------

' Usable row id as IsSafeContentId judges it (String shape; trimmed value
' in [0-9A-Za-z_-]); returns the RAW value so callers keep Trim in their own
' hands, "" when the row cannot ride the mutation wire.
function CollectionRowId(col as Object) as String
    if type(col) <> "roAssociativeArray" then return ""
    if not col.DoesExist("id") then return ""
    if not IsSafeContentId(col.id) then return ""
    return col.id
end function

' Membership-map key law: every store and every lookup uses the TRIMMED id.
' IsSafeContentId passes " abc " on its own trim, so raw-vs-trimmed key
' drift would silently orphan a probe answer.
function CollectionRowKey(col as Object) as String
    return CollectionRowId(col).Trim()
end function

' A picker row must be able to ride the mutation wire: IsSafeContentId on
' the raw id is exactly the law AddItemToCollection/RemoveItemFromCollection
' enforce, so rows that fail it are filtered at BUILD time and a selection
' can never land on a dead row.
function CollectionRowUsable(col as Object) as Boolean
    return CollectionRowId(col) <> ""
end function

' Detail-route membership test over the RAW item rows GET /collections/{id}
' answers: only a top-level String id equal to itemId counts — TextOrEmpty
' lifts Strings alone, so a boxed-number id row can never false-match.
function CollectionDetailRowsHoldsItem(items as Object, itemId as String) as Boolean
    if type(items) <> "roArray" then return false
    for each entry in items
        if type(entry) = "roAssociativeArray" then
            if entry.DoesExist("id") and TextOrEmpty(entry.id) = itemId then return true
        end if
    end for
    return false
end function

' Known-truth lookup over the probe map. An ABSENT key is UNKNOWN, which is
' deliberately FALSE here: an unknown row stays an add candidate — a failed
' detail fetch must never hide a collection from the add list (documented
' honest degradation).
function CollectionKnownMembership(col as Object, membership as Object) as Boolean
    key = CollectionRowKey(col)
    if key = "" then return false
    if membership = invalid then return false
    if not membership.DoesExist(key) then return false
    return membership[key] = true
end function

' [S-roku-37 r2 fix2] Item identity for the membership cache. The map answers
' "does THIS item live in that collection", so it may only be read while it
' still belongs to the item on screen (the reused-node law the r3 MAJOR
' named). An unowned map (empty owner) is never fresh by construction.
function CollectionCacheOwnedByItem(ownerId as String, itemId as String) as Boolean
    if TextOrEmpty(ownerId) = "" then return false
    if TextOrEmpty(itemId) = "" then return false
    return ownerId = itemId
end function

function CollectionMembershipFresh(loaded as Boolean, ownerId as String, itemId as String) as Boolean
    if not loaded then return false
    return CollectionCacheOwnedByItem(ownerId, itemId)
end function

' The map a consumer may read for the item on screen: the owned map while
' fresh, an EMPTY map otherwise — every row then degrades to the honest
' unknown (add candidate), never the previous item's truth.
function CollectionMembershipMapForItem(loaded as Boolean, ownerId as Object, itemId as Object, membership as Object) as Object
    if not CollectionMembershipFresh(loaded, TextOrEmpty(ownerId), TextOrEmpty(itemId)) then return {}
    if membership = invalid then return {}
    return membership
end function

' A mutation answer may only write the map when it was dispatched FOR the
' item on screen: failure, an absent stamp, a drifted item, or a junk op all
' answer "" (no write). One pinned law for the MINOR-3 cure plus identity.
function CollectionMutationWriteVerdict(mut as Object, ok as Boolean, itemId as Object) as String
    if not ok then return ""
    if type(mut) <> "roAssociativeArray" then return ""
    if not mut.DoesExist("itemId") then return ""
    if TextOrEmpty(itemId) = "" then return ""
    if TextOrEmpty(mut.itemId) <> TextOrEmpty(itemId) then return ""
    return CollectionMutationMapVerdict(mut.op)
end function

' Scene-side single source consulted by RenderCollection and the picker
' filter: does the probe map KNOW this collection holds the item? The map is
' read through the item-identity accessor [S-roku-37 r2 fix2], so a stale
' (other item's) map reads as empty here too — the label stays honest add.
function CollectionHoldsItem(col as Object) as Boolean
    return CollectionKnownMembership(col, CollectionMembershipMapForItem(m.membershipLoaded, m.membershipItemId, m.itemId, m.membership))
end function

' Picker mode from the map over the usable rows: "remove" iff at least one
' row is known-true. Unknown/false rows can never flip the mode — and on the
' real wire the reverse (always-add) is exactly what r0 shipped unknowingly.
function CollectionPickerModeFor(rows as Object, membership as Object) as String
    if type(rows) <> "roArray" then return "add"
    for each col in rows
        if CollectionKnownMembership(col, membership) then return "remove"
    end for
    return "add"
end function

' The visible list: "remove" offers ONLY the containing collections (the
' mutation must name a collection the item is really in); "add" offers every
' usable row — known-false and unknown alike.
function CollectionPickerRowsFor(rows as Object, membership as Object, mode as String) as Object
    out = []
    if type(rows) <> "roArray" then return out
    for each col in rows
        if mode = "remove" then
            if CollectionKnownMembership(col, membership) then out.Push(col)
        else
            out.Push(col)
        end if
    end for
    return out
end function

' Post-mutation map verdict, pure: the mutation op names its own effect;
' any other op is not a membership change ("" = leave the map alone).
' [S-roku-37 r1] String-token law: a function returning `as Object` boxes
' Booleans into roBooleans, which compare UNequal against literals on the
' brs headless runtime (device-safe, test-blind) — plain Strings pin the
' same three-state law identically on both runtimes. TextOrEmpty judges the
' op so a non-String never rides an invalid-compare.
function CollectionMutationMapVerdict(op as Object) as String
    key = TextOrEmpty(op)
    if key = "addToCollection" then return "true"
    if key = "removeFromCollection" then return "false"
    return ""
end function

' Focus-stop law when the picker closes: the strip button is a legal stop
' only while it exists AND is visible (invisible-without-user_data mirrors
' the similar overlay's honest-stop law); otherwise the scene itself.
function CollectionPickerExitStop(buttonFocusable as Boolean) as String
    if buttonFocusable then return "collection"
    return "none"
end function

' Selection resolution: index -> trimmed still-usable collection id; "" for
' out-of-bounds or a row that lost its shape law in the interim. The whole
' "never a position guess" contract in one pure line-set.
function PickerSelectedRowId(rows as Object, index as Integer) as String
    if type(rows) <> "roArray" then return ""
    if index < 0 or index >= rows.Count() then return ""
    return CollectionRowKey(rows[index])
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
        if m.collections.count() = 0 then
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_no_collections_available"))
        else
            ShowErrorDialog(m.top, Translate("common_error"), Translate("detail_collection_no_id"))
        end if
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

    if m.collectionPickerTitle <> invalid then
        if mode = "remove" then
            m.collectionPickerTitle.text = Translate("detail_collection_remove")
        else
            m.collectionPickerTitle.text = Translate("detail_collection_add")
        end if
    end if

    m.pickerCollections = rows
    m.pickerMode = mode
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
    if CollectionPickerExitStop(m.collectionButton <> invalid and m.collectionButton.visible) = "collection" then
        m.collectionButton.SetFocus(true)
        m.actionFocus = "collection"
    else
        m.actionFocus = "none"
        m.top.SetFocus(true)
    end if
end sub

' The picker's answer: resolve the focused row back to the collection the
' user actually chose (never a position guess) through the pure index→
' trimmed-id law, then run the mutation the open-time mode promised. The
' overlay closes FIRST so the result — or a failure dialog — lands on the
' page, not behind the panel.
sub OnCollectionRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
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
    verdict = CollectionMutationWriteVerdict(mut, ok, m.itemId)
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
    ' P2-S5: trickplay BIF previews are not wired on Roku — the server provides
    ' sprite-sheet format (sprite.jpg + timeline.json) but Roku's Video.bifDisplay
    ' requires a binary BIF file. The dead m.trickplay plumbing was removed to
    ' avoid leaving write-only state (server gap: no BIF URL is currently exposed).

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
            if m.actionFocus = "similar" then
                CloseSimilarPanel()
                handled = true
            else if m.actionFocus = "collectionPicker" then
                ' [S-roku-37] Back inside the picker exits the MODE, not the
                ' scene — the same two-backs-for-one-exit law the overlay
                ' above enforces.
                CloseCollectionPicker()
                handled = true
            else
                m.top.requestClose = true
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
    return row
end function

function StripButton(name as String) as Object
    if name = "play" then return m.playButton
    if name = "favorite" then return m.favoriteButton
    if name = "rating" then return m.ratingButton
    if name = "watched" then return m.watchedButton
    if name = "like" then return m.likeButton
    if name = "collection" then return m.collectionButton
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

    topRow = StripRowTop()
    bottomRow = StripRowBottom()

    if m.actionFocus = "none" then
        if topRow.Count() > 0 then return FocusStrip(topRow[0])
        if bottomRow.Count() > 0 then return FocusStrip(bottomRow[0])
        return OpenSimilarPanel()
    end if

    if StripRowIndex(topRow, m.actionFocus) >= 0 then
        if bottomRow.Count() > 0 then return FocusStrip(bottomRow[0])
        return OpenSimilarPanel()
    end if

    if StripRowIndex(bottomRow, m.actionFocus) >= 0 then
        return OpenSimilarPanel()
    end if

    if topRow.Count() > 0 then return FocusStrip(topRow[0])
    if bottomRow.Count() > 0 then return FocusStrip(bottomRow[0])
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

    topRow = StripRowTop()
    bottomRow = StripRowBottom()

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
sub LoadAdditionalData()
    if m.itemId = "" or m.item = invalid then return

    m.apiTask.request = { op: "getItemSimilar", itemId: m.itemId }
    m.apiTask.control = "run"
end sub

' ---------------------------------------------------------------------
' R7.4: Render the "More Like This" overlay from the /similar response.
' Similar items structure (server getSimilarItems): [{id, title, posterUrl,
' year, score, reason}, ...]. [review roku__gameux CR-1] This used to be a
' no-op that only parked the array on m.similarData ("displayed if UI nodes
' existed" - none ever did, and the Row chrome that did exist was off-canvas
' and unreachable); the cast/ratings/trailers/extras siblings that shared
' this fetch were dead chrome over fabricated response shapes and are gone.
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
end sub
