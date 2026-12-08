' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/SeriesScene.brs

' copyright 2026 Joe Huss
'

'
' Seasons (or, for flat shows, episodes) grid for a single series. Mirrors
' LibraryScene's PosterGrid + ApiTask pattern. Fires getLibraryItems with
' options.parentId=<seriesId> (direct-children mode, omits topLevel), re-sorts the
' children client-side (the API returns ORDER BY name), and routes:
'   season  -> SeasonScene (episodes)
'   episode -> DetailScene (flat-show case; episode plays via the existing detail)

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Poster grid for the children.
    m.posterGrid = m.top.FindNode("itemsGrid")
    m.posterGrid.ObserveField("itemSelected", "OnItemSelected")
    m.posterGrid.ObserveField("itemFocused", "OnItemFocused")
    m.posterGrid.ObserveField("visibleRect", "OnGridVisibleRectChange")

    ' [S-roku-04 phlix-roku-004] Focus doctrine: hand focus to the grid so
    ' itemSelected/itemFocused fire - m.top alone receives no list events.
    if m.posterGrid <> invalid then
        m.posterGrid.SetFocus(true)
    end if

    ' UI nodes.
    m.backButton = m.top.FindNode("backButton")
    m.titleLabel = m.top.FindNode("titleLabel")
    m.descriptionLabel = m.top.FindNode("descriptionLabel")
    m.loadingLabel = m.top.FindNode("loadingLabel")
    m.fetchSpinner = m.top.FindNode("fetchSpinner")

    if m.backButton <> invalid then
        m.backButton.ObserveField("buttonSelected", "OnBackPressed")
    end if

    ' Route all data access through the EpisodeListTask node (off the render thread).
    ' This handles both the API call AND ContentNode building off the render thread.
    m.listTask = CreateObject("roSGNode", "EpisodeListTask")
    m.listTask.ObserveField("content", "OnListContent")

    m.seriesId = ""
    m.children = []

    ' Paging state for infinite scroll
    m.offset = 0
    m.limit = GetPageSize() ' ROK-S4: memory-tier page size (AppContext.GetPageSize)
    m.hasMore = true
    m.loadingPage = false
    m.contentNode = invalid
    m.prefetchThreshold = 15 ' one screen (5 cols x 3 rows = 15 visible)

    ' Observe our own requestClose so a child can ask us to close.
    m.top.ObserveField("requestClose", "OnChildRequestClose")
end sub

' Cross-component callable (declared in the <interface>). Loads the children of
' the given series.
sub LoadSeries(seriesId as String, seriesName as String)
    m.seriesId = seriesId

    if m.titleLabel <> invalid then
        m.titleLabel.text = seriesName
    end if

    if m.seriesId = "" then return

    ' Reset paging state for fresh series load
    m.offset = 0
    m.hasMore = true
    m.loadingPage = false
    m.children = []
    m.contentNode = invalid

    RefreshItems()
end sub

' Show loading indicator and run the EpisodeListTask with current offset.
sub RefreshItems()
    if m.seriesId = "" then return

    ' Show loading indicator while data loads off the render thread.
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = true
        if m.fetchSpinner <> invalid then m.fetchSpinner.visible = true
        if m.offset > 0 then
            m.loadingLabel.text = Translate("common_loading_more")
        else
            m.loadingLabel.text = Translate("common_loading")
        end if
    end if

    ' EpisodeListTask handles fetch + sort + ContentNode build off the render thread.
    m.listTask.libraryId = m.seriesId
    m.listTask.parentId = m.seriesId
    m.listTask.itemType = "series"
    m.listTask.offset = m.offset
    m.listTask.limit = m.limit
    m.listTask.control = "run"
end sub

' Load next page of items. Guard prevents concurrent page requests.
sub LoadMoreItems()
    ' Guard: do not run two page requests at once
    if m.loadingPage then return
    if not m.hasMore then return

    m.loadingPage = true
    RefreshItems()
end sub

' Handle EpisodeListTask response — content + items are both ready when
' m.top.content is set (task thread sets content, items, ok in sequence).
sub OnListContent(event as Object)
    content = event.getData()
    if content = invalid then return

    ' Hide loading indicator.
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = false
    end if
    if m.fetchSpinner <> invalid then m.fetchSpinner.visible = false

    ' m.listTask.items holds the raw sorted items for navigation (id, name, type).
    ' m.listTask.content holds the ready-to-assign ContentNode for display.
    if m.listTask.ok then
        newItems = m.listTask.items
        newContent = m.listTask.content
        itemCount = newItems.Count()

        ' First page: create ContentNode; subsequent pages: append to existing
        if m.offset = 0 then
            m.children = newItems
            m.contentNode = newContent
            m.posterGrid.content = m.contentNode
        else
            m.children.Append(newItems)
            ' Append children from newContent to existing ContentNode
            if newContent <> invalid and m.contentNode <> invalid then
                for each child in newContent.GetChildren(-1, 0)
                    m.contentNode.AppendChild(child)
                end for
            end if
        end if

        ' Update paging state
        m.offset = m.offset + itemCount
        m.hasMore = (itemCount = m.limit)
        m.loadingPage = false
    else
        m.loadingPage = false
        m.hasMore = false
    end if
end sub

' Caption per child type: seasons show their name (fallback "Season N"); the
' flat-show episode case shows the episode caption.
function BuildCaption(item as Object) as String
    if item = invalid then return ""

    if item.type = "season" then
        if item.DoesExist("name") and item.name <> invalid and item.name <> "" then
            return item.name
        else if item.DoesExist("season_number") and item.season_number <> invalid then
            return TranslateWithParams("common_season_number", { number: str(Int(item.season_number)).trim() })
        end if
        return ""
    end if

    ' Episode (flat show) or any other type: build the episode caption.
    return EpisodeCaption(item)
end function

sub OnItemSelected(event as Object)
    index = event.getData()

    if index < 0 or index >= m.children.Count() then return

    child = m.children[index]
    if child = invalid then return

    if child.type = "season" then
        ShowSeason(child.id, child.name)
    else
        ' Flat show: the child is an episode -> existing detail/play path.
        ShowItemDetail(child.id)
    end if
end sub

sub OnItemFocused(event as Object)
    index = event.getData()

    if index >= 0 and index < m.children.Count() then
        item = m.children[index]
        if item <> invalid and m.descriptionLabel <> invalid then
            if item.overview <> invalid then
                m.descriptionLabel.text = item.overview
            else
                m.descriptionLabel.text = BuildCaption(item)
            end if
        end if
    end if

    ' Prefetch: trigger LoadMoreItems when focus approaches end of loaded set
    ' (within one screen = 15 items for a 5x3 grid)
    if m.children.Count() > 0 and index >= m.children.Count() - m.prefetchThreshold then
        LoadMoreItems()
    end if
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

' requestClose contract (docs/navigation.md): the OBSERVING parent removes the
' child that raised the signal and takes focus back (mirror of PhlixApp.
' PopScreen). The old bubble-up died below HomeScene - Back was a silent no-op
' on every Home-opened screen [review roku__casualgamer C1]. Init also
' self-observes this handler on m.top: when our OWN requestClose fires, our
' parent owns the removal and we only tear down.
' PopScreen tolerates its pre-removal unobserve because its removal runs
' in the very arm doing the unobserving - pruning can never roll back an
' already-committed RemoveChild. These handlers run INSIDE the child's
' requestClose dispatch, and a scene must never unobserve the field from
' an arm registered before its parent's (its own Teardown): the parent's
' removal arm could be pruned mid-dispatch (C03-r2; CHECK27 R6). A
' detached child's observers are freed with its subtree anyway.
sub OnChildRequestClose(event as Object)
    child = event.GetNode()
    if child = invalid then return
    if child = m.top then
        Teardown()
        return
    end if
    if child.GetParent() <> m.top then return
    m.top.RemoveChild(child)
    m.top.SetFocus(true)
    ' [S-roku-04 phlix-roku-004] With the detail child gone, hand focus back to
    ' the live grid so navigation and selection work again.
    if m.posterGrid <> invalid then
        m.posterGrid.SetFocus(true)
    end if
end sub

sub OnBackPressed()
    Teardown()
    m.top.requestClose = true
end sub

' ROK-S3: windowed lazy poster activation via the shared Utilities leaf (the
' EpisodeListTask now stores _lazyPosterUrl instead of assigning HDPosterUrl).
sub OnGridVisibleRectChange(event as Object)
    vr = event.getData()
    if vr = invalid then return
    if m.posterGrid = invalid then return
    content = m.posterGrid.content
    if content = invalid then return
    ActivateVisibleRange(content, vr, 5, 230, 345)
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.posterGrid <> invalid then
        m.posterGrid.UnObserveField("itemSelected")
        m.posterGrid.UnObserveField("itemFocused")
        m.posterGrid.UnObserveField("visibleRect")
    end if
    if m.backButton <> invalid then
        m.backButton.UnObserveField("buttonSelected")
    end if
    if m.listTask <> invalid then
        m.listTask.UnObserveField("content")
    end if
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
    n = m.top.findNode("backButton")
    if n <> invalid then n.text = Translate("common_back")
    n = m.top.findNode("titleLabel")
    if n <> invalid then n.text = Translate("common_series")
    n = m.top.findNode("loadingLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("descriptionLabel")
    if n <> invalid then n.text = Translate("series_select_season")
end sub
