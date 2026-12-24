' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/EpisodeListTask.brs

' ===========================================
' EpisodeListTask — loads episode/season list data off the render thread.
'
' The problem: SeriesScene and SeasonScene use ApiTask for the HTTP call, but
' OnApiResponse processes the result (sort + ContentNode build) on the render
' thread. With large lists this causes visible UI blocking.
'
' The fix: this dedicated Task fetches AND builds the ContentNode on its own
' thread, then ships a ready-to-assign ContentNode and raw items array to the
' scene. The scene uses the raw items for navigation (id/name/type) and the
' ContentNode for display.
'
' Thread rule: this function runs on the task thread; it may ONLY read its own
' m.top.* fields and write m.top.content/items/ok. It must NOT touch UI/parent
' nodes. Only assocarray/string/number/node data crosses the thread boundary.
' ===========================================

sub Init()
    m.top.functionName = "LoadList"
end sub

sub LoadList()
    ' R1.6: Invalidate the Storage read cache so we re-read the freshest values
    ' from the registry.
    ResetCachedStorage(false)

    libraryId = m.top.libraryId
    parentId = m.top.parentId
    itemType = m.top.itemType
    offset = 0
    limit = 50
    if m.top.offset <> invalid then offset = m.top.offset
    if m.top.limit <> invalid then limit = m.top.limit

    if libraryId = invalid or parentId = invalid or libraryId = "" or parentId = "" then
        m.top.content = invalid
        m.top.items = []
        m.top.ok = false
        return
    end if

    api = GetApiClient()
    if api = invalid then
        m.top.content = invalid
        m.top.items = []
        m.top.ok = false
        return
    end if

    ' Fetch children via getLibraryItems (direct-children mode via parentId).
    ' offset and limit support paging — limit=50 per page to manage memory on 512 MB Roku Express.
    ' Envelope law: getLibraryItems returns the transport envelope; unwrap once
    ' here and fail loudly on !ok (see the law block in source/lib/ApiClient.brs).
    env = api.getLibraryItems(libraryId, { parentId: parentId, offset: offset, limit: limit })
    if env = invalid or not env.ok then
        m.top.content = invalid
        m.top.items = []
        m.top.ok = false
        return
    end if

    payload = UnwrapApiEnvelope(env)
    if payload = invalid or payload.items = invalid then
        m.top.content = invalid
        m.top.items = []
        m.top.ok = false
        return
    end if

    ' Sort by season then episode order (same logic as SeriesScene/SeasonScene).
    sortedItems = SortByEpisodeOrder(payload.items)

    ' Build the ContentNode tree off the render thread.
    content = CreateObject("roSGNode", "ContentNode")

    for each item in sortedItems
        ' RT-092 [finding roku-005]: item.type/id cross typed String sinks and a
        ' boxed shape met the `= "season"` compare — every raw read below rides
        ' TextOrEmpty / IsBoxedNumber, the same lift law NormalizeCollectionItem
        ' carries for id/name/type.
        rowType = TextOrEmpty(item.type)
        if itemType = "season" then
            caption = EpisodeCaption(item)
        else
            ' For series, show season name or "Season N" for seasons,
            ' episode caption for episodes (flat-show case).
            if rowType = "season" then
                caption = SeasonRowCaption(item)
            else
                caption = EpisodeCaption(item)
            end if
        end if

        contentItem = content.AddChild({
            Title: caption
            accessibleLabel: caption
            ShortDescriptionLine1: caption
            Type: rowType
            id: TextOrEmpty(item.id)
        })

        ' ROK-S23 / ROK-24: per-user watched/progress cue on the tile's second
        ' description line (the same ShortDescriptionLine2 the other PosterGrid
        ' scenes use). "" when the server row carries no user_data block.
        if item.DoesExist("user_data") then
            stateCaption = WatchStateCaption(item.user_data, Translate("common_watched"))
            if stateCaption <> "" then contentItem.ShortDescriptionLine2 = stateCaption
        end if

        overviewText = TextOrEmpty(item.overview)
        if overviewText <> "" then
            contentItem.Description = overviewText
        end if

        ' poster_url is an absolute URL (TMDB or local) or null.
        ' ROK-S3: lazy poster - URL stored now, HDPosterUrl set by the shared
        ' windowed activator (Season/Series visibleRect handlers).
        ' RT-092 [review roku-005 r1 minor]: the row is CONFORMED before it
        ' reaches the helper — SetLazyPosterUrl gates `item.lookup(urlField)`
        ' with a `<> ""` String compare and writes the typed _lazyPosterUrl
        ' String field, so a boxed-number poster_url aborted this task thread
        ' on the old raw hand-off. Same lift law RecommendationsScene carries
        ' for `posterUrl` (components/RecommendationsScene.brs); a dropped URL
        ' lands on the helper's own placeholder arm, not on a lie.
        SetLazyPosterUrl(contentItem, { poster_url: TextOrEmpty(item.poster_url) }, "poster_url")
    end for

    m.top.content = content
    m.top.items = sortedItems
    m.top.ok = true
end sub

' Caption for a season row: the server name when it is a real string, else
' "Season N" from a boxed-number season_number, else "". RT-092 [finding
' roku-005] belt, extracted so the headless door can run hostile shapes
' through it (the old DoesExist + `<> invalid` gate waved a quoted
' season_number into str(Int(...)) and a boxed number name into the typed
' Title write — both task-thread Type Mismatch aborts). Pure: no node, no m
' state; TranslateWithParams resolves through the task's Utilities closure.
' @param item Object - a raw season row (may be invalid / malformed shape)
' @return String - the caption ("" when neither field answers its shape)
function SeasonRowCaption(item as Object) as String
    if item = invalid then return ""

    caption = TextOrEmpty(item.name)
    if caption = "" and IsBoxedNumber(item.season_number) then
        caption = TranslateWithParams("common_season_number", { number: str(Int(item.season_number)).trim() })
    end if
    return caption
end function
