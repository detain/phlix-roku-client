'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/FavoritesScene.brs

' copyright 2026 Joe Huss
'

'
' Favorites browse screen: a one-shot PosterGrid of the user's favorited items.
' Mirrors SearchScene's results-grid + ApiTask + type-routed selection idiom,
' minus the keyboard/debounce - the load fires once on Init via the `getFavorites`
' op (ApiClient.getFavorites -> GET /users/me/favorites). Favorites are normal
' canonical media items, so selecting one routes exactly like LibraryScene/
' SearchScene:
'   series  -> SeriesScene (LoadSeries)
'   season  -> SeasonScene (LoadSeason)
'   else    -> DetailScene (LoadItem)   (every other media_items.type:
'                                        movie/episode/video/audio/track/
'                                        music/album/artist/book/photo/
'                                        audiobook -- note `photo`, there
'                                        is no `image` member)

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Favorites grid.
    m.favoritesGrid = m.top.FindNode("favoritesGrid")
    if m.favoritesGrid <> invalid then
        m.favoritesGrid.ObserveField("itemSelected", "OnResultSelected")
        m.favoritesGrid.ObserveField("itemFocused", "OnResultFocused")
        m.favoritesGrid.ObserveField("visibleRect", "OnGridVisibleRectChange")
        m.favoritesGrid.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' RT-094: focusable retry for the failure arm (HomeScene exemplar);
    ' its title localizes through ApplyXmlChrome via common_retry (CHECK25).
    m.retryButton = m.top.FindNode("retryButton")
    if m.retryButton <> invalid then
        m.retryButton.ObserveField("buttonSelected", "OnFavoritesRetryPressed")
    end if

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    ' R5.4: Observe visibility to refetch when returning after a favorite change
    ' in a child scene (e.g., DetailScene).
    m.top.ObserveField("visible", "OnVisibilityChanged")

    m.results = []

    ' Paging state for infinite scroll (R5.4)
    m.offset = 0
    m.limit = GetPageSize() ' ROK-S4: memory-tier page size (AppContext.GetPageSize)
    m.hasMore = true
    m.loadingPage = false
    m.contentNode = invalid
    m.prefetchThreshold = 15 ' one screen (5 cols x 3 rows = 15 visible)

    if m.statusLabel <> invalid then
        m.statusLabel.text = Translate("common_loading")
    end if

    ' One-shot load on Init (no keyboard, no debounce).
    m.apiTask.request = {
        op: "getFavorites"
        options: { limit: m.limit, offset: m.offset }
    }
    m.apiTask.control = "run"
end sub

' Load next page of items. Guard prevents concurrent page requests.
sub LoadMoreItems()
    ' Guard: do not run two page requests at once
    if m.loadingPage then return
    if not m.hasMore then return

    m.loadingPage = true

    if m.statusLabel <> invalid then
        m.statusLabel.text = Translate("common_loading")
    end if

    m.apiTask.request = {
        op: "getFavorites"
        options: { limit: m.limit, offset: m.offset }
    }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getFavorites" then
        ' Hide loading indicator
        if m.statusLabel <> invalid and m.loadingPage then
            m.statusLabel.text = ""
        end if

        ' RT-094 [review roku__gameux, w15L9 R-B]: a FAILED browse used to
        ' render "No favorites yet" - emptiness dressed over a dead server.
        ' The pure choke (headless-pinned by
        ' tests/unit/FavoritesSceneRoutines.test.brs, routing custody by
        ' CHECK101) now owns the failure-vs-empty verdict, and the failure
        ' branch speaks only the failure key with a focusable retry.
        browseOutcome = FavoritesBrowseOutcome(resp.ok = true, resp.data <> invalid and resp.data.items <> invalid)
        if browseOutcome = "favorites_failed" then
            m.results = []
            if m.favoritesGrid <> invalid then
                m.favoritesGrid.content = CreateObject("roSGNode", "ContentNode")
            end if
            if m.statusLabel <> invalid and not m.loadingPage then
                m.statusLabel.text = Translate("favorites_failed")
            end if
            if m.retryButton <> invalid and not m.loadingPage then
                m.retryButton.visible = true
                m.retryButton.SetFocus(true)
            end if
            m.loadingPage = false
            m.hasMore = false
            return
        end if

        newItems = resp.data.items
        itemCount = newItems.count()

        ' First page: create ContentNode; subsequent pages: append to existing
        if m.offset = 0 then
            m.results = newItems
            m.contentNode = CreateObject("roSGNode", "ContentNode")
            m.favoritesGrid.content = m.contentNode
        else
            m.results.append(newItems)
        end if

        ' Build ContentNode children for the new items
        for each item in newItems
            caption = BuildResultCaption(item)

            contentItem = m.contentNode.AddChild({
                Title: caption
                accessibleLabel: caption
                ShortDescriptionLine1: caption
                Type: item.type
                id: item.id
            })

            if item.overview <> invalid then
                contentItem.Description = item.overview
            end if

            ' poster_url is an absolute URL (TMDB or local) or null.
            ' ROK-3: lazy poster - URL stored now, HDPosterUrl set by the shared windowed activator
            SetLazyPosterUrl(contentItem, item, "poster_url")
        end for

        ' Update paging state
        m.offset = m.offset + itemCount
        m.hasMore = (itemCount = m.limit)
        m.loadingPage = false

        if m.statusLabel <> invalid then
            if m.results.Count() = 0 then
                m.statusLabel.text = Translate("favorites_empty")
            else
                m.statusLabel.text = ""
            end if
        end if

        ' RT-094: a healthy response stands the failure chrome down.
        if m.retryButton <> invalid then m.retryButton.visible = false
    end if
end sub

' RT-094: browse failure-vs-empty verdict, pure so the headless suite can
' convict it. A non-ok response or a payload without a usable items member
' is a FAILURE; a usable payload returns "" and the success path owns the
' honest empty distinction. The scene compares the returned key against
' its own literal (dynamic Translate keys are CHECK20's exempt-tracked
' class - favorites must not grow a second one).
function FavoritesBrowseOutcome(ok as Boolean, hasItems as Boolean) as String
    if not ok or not hasItems then return "favorites_failed"
    return ""
end function

sub OnFavoritesRetryPressed()
    if m.retryButton <> invalid then m.retryButton.visible = false
    RefetchFavorites()
end sub

' Caption per result type: episodes use the episode caption; everything else
' shows its name.
function BuildResultCaption(item as Object) as String
    if item = invalid then return ""

    if item.type = "episode" then
        return EpisodeCaption(item)
    end if

    if item.DoesExist("name") and item.name <> invalid then
        return item.name
    end if
    return ""
end function

sub OnResultSelected(event as Object)
    index = event.getData()

    if index < 0 or index >= m.results.Count() then return

    item = m.results[index]
    if item = invalid then return

    ' [RT-093 W16L5, review roku__exploiter #2] Server-returned row ids are
    ' routed to typed scene parameters below; the shape law judges the raw
    ' Dynamic before that boundary (full note: CollectionScene's matching
    ' OnItemSelected gate). Ignore-posture on refusal.
    if not IsSafeContentId(item.id) then
        print "FavoritesScene: ignoring a grid item with a malformed id"
        return
    end if

    ' Favorites can be any type; route every type sensibly.
    if item.type = "series" then
        ShowSeries(item.id, item.name)
    else if item.type = "season" then
        ShowSeason(item.id, item.name)
    else
        ShowItemDetail(item.id)
    end if
end sub

sub OnResultFocused(event as Object)
    index = event.getData()
    if index < 0 or index >= m.results.Count() then return

    item = m.results[index]
    if item = invalid then return

    if m.statusLabel <> invalid then
        if item.overview <> invalid then
            m.statusLabel.text = item.overview
        else
            m.statusLabel.text = BuildResultCaption(item)
        end if
    end if

    ' Prefetch: trigger LoadMoreItems when focus approaches end of loaded set
    ' (within one screen = 15 items for a 5x3 grid)
    if m.results.Count() > 0 and index >= m.results.Count() - m.prefetchThreshold then
        LoadMoreItems()
    end if
end sub

sub ShowSeries(seriesId as String, seriesName as String)
    name = seriesName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "SeriesScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadSeries(seriesId, name)
end sub

sub ShowSeason(seasonId as String, seasonName as String)
    name = seasonName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "SeasonScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadSeason(seasonId, name)
end sub

sub ShowItemDetail(itemId as String)
    scene = CreateObject("roSGNode", "DetailScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadItem(itemId)
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.favoritesGrid <> invalid then
        m.favoritesGrid.UnObserveField("itemSelected")
        m.favoritesGrid.UnObserveField("itemFocused")
        m.favoritesGrid.UnObserveField("visibleRect")
    end if
    if m.apiTask <> invalid then
        m.apiTask.UnObserveField("response")
    end if
    if m.retryButton <> invalid then
        m.retryButton.UnObserveField("buttonSelected")
    end if
    m.top.UnObserveField("visible")
end sub

' R5.4: Refetch favorites when scene becomes visible again after a child
' scene (e.g., DetailScene) was used to remove a favorite.
sub OnVisibilityChanged(event as Object)
    if event.getData() = true then
        ' Scene became visible — refetch to reflect any removals made in child scenes.
        RefetchFavorites()
    end if
end sub

' R5.4: Reset paging state and fire a fresh getFavorites request.
sub RefetchFavorites()
    m.offset = 0
    m.hasMore = true
    m.loadingPage = false
    m.results = []
    m.contentNode = invalid

    if m.favoritesGrid <> invalid then
        m.favoritesGrid.content = CreateObject("roSGNode", "ContentNode")
    end if

    if m.statusLabel <> invalid then
        m.statusLabel.text = Translate("common_loading")
    end if

    m.apiTask.request = {
        op: "getFavorites"
        options: { limit: m.limit, offset: m.offset }
    }
    m.apiTask.control = "run"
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
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    if press then
        if key = "back" then
            Teardown()
            m.top.requestClose = true
            handled = true
        end if
    end if

    return handled
end function

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("headerLabel")
    if n <> invalid then n.text = Translate("common_favorites")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("retryButton")
    if n <> invalid then n.text = Translate("common_retry")
end sub

' ROK-3: windowed lazy poster activation via the shared Utilities leaf.
sub OnGridVisibleRectChange(event as Object)
    vr = event.getData()
    if vr = invalid then return
    if m.favoritesGrid = invalid then return
    content = m.favoritesGrid.content
    if content = invalid then return
    ActivateVisibleRange(content, vr, 5, 230, 285)
end sub
