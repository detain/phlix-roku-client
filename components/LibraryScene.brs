' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' source/components/LibraryScene.brs

' copyright 2026 Joe Huss
'
'
'

sub Init()
    ApplyXmlChrome()
    ' Supported sort field values (must match server-side ItemRepository values).
    ' These are local to Init() but copied to m.* for access by other subs.
    m.sortName = "name"
    m.sortYear = "year"
    m.sortRating = "rating"
    m.sortDateAdded = "date_added"
    m.sortRuntime = "runtime"

    ' Sort field display labels live in the locale catalog (library_sortby_*);
    ' TranslateSortLabel() resolves the localized display label for a field.

    m.top.SetFocus(true)

    ' Create poster grid for items
    m.posterGrid = m.top.FindNode("itemsGrid")
    m.posterGrid.ObserveField("itemSelected", "OnItemSelected")
    m.posterGrid.ObserveField("itemFocused", "OnItemFocused")
    m.posterGrid.ObserveField("visibleRect", "OnVisibleRectChange")

    ' UI nodes
    m.backButton = m.top.FindNode("backButton")
    m.titleLabel = m.top.FindNode("titleLabel")
    m.descriptionLabel = m.top.FindNode("descriptionLabel")
    m.loadingLabel = m.top.FindNode("loadingLabel")
    m.optionsButton = m.top.FindNode("optionsButton")
    m.sortLabel = m.top.FindNode("sortLabel")
    m.filterLabel = m.top.FindNode("filterLabel")
    m.azBar = m.top.FindNode("azBar")

    if m.backButton <> invalid then
        m.backButton.ObserveField("buttonSelected", "OnBackPressed")
    end if

    if m.optionsButton <> invalid then
        m.optionsButton.ObserveField("buttonSelected", "OnOptionsPressed")
    end if

    ' RT-094: focusable retry for the failure arm (HomeScene exemplar);
    ' its title localizes through ApplyXmlChrome via common_retry (CHECK25).
    m.retryButton = m.top.FindNode("retryButton")
    if m.retryButton <> invalid then
        m.retryButton.ObserveField("buttonSelected", "OnLibraryRetryPressed")
    end if

    ' Route all data access through one-shot ApiTask nodes (off the render
    ' thread). A SINGLE task node cannot accept a new request while its old run
    ' is in flight (control="run" is ignored mid-run, HomeScene comment R1.4),
    ' and facets + letter-index + items fire near-simultaneously on entry - so
    ' every call gets its own task, and getLibraryItems responses are matched
    ' by requestId to drop stale pages. (Precedent: HomeScene
    ' LoadLibrariesAsync.)
    m.requestSeq = 0
    m.activeItemsReqId = 0

    m.libraryId = ""
    m.items = []

    ' Paging state for infinite scroll
    m.offset = 0
    m.limit = 50
    m.hasMore = true
    m.loadingPage = false
    m.contentNode = invalid
    m.prefetchThreshold = 15 ' one screen (5 cols x 3 rows = 15 visible)
    m.teardownOnClose = true
    ' S-roku-54 [review roku__perf phlix-roku-081]: declared ceiling for ONE
    ' browse window. The append arm below used to grow the grid ContentNode
    ' without bound - memory-bound on very large libraries. Pages now stop at
    ' this count and the final request is clamped to the room left, so the
    ' node total can never pass the cap. The rest of a larger library stays
    ' reachable through the shipped A-Z jump / sort / genre filter: each one
    ' starts a fresh window (honest paging - nothing becomes unreachable and
    ' no copy claims the library ended). 12 pages of 50 on a 5-column grid.
    m.maxGridItems = 600

    ' Sort/filter state
    m.sortField = m.sortName
    m.sortOrder = "asc"
    m.selectedGenre = ""
    m.selectedLetter = ""
    m.availableGenres = []
    m.letterIndex = []
    ' True when the next getLibraryItems response REPLACES the grid (fresh
    ' load / filter change / letter jump) instead of appending a page. The
    ' old 'offset = 0' test could not express a letter jump (offset > 0 but
    ' still a fresh window), so the replace decision is tracked explicitly.
    m.replaceOnResponse = true
    ' Cumulative /media offset of the selected A-Z bucket (see OnLetterSelected);
    ' 0 = plain pagination from the start.
    m.jumpOffset = 0

    ' Observe our own requestClose so a child can ask us to close.
    m.top.ObserveField("requestClose", "OnChildRequestClose")
end sub

sub LoadLibrary(libraryId as String, libraryName as String)
    m.libraryId = libraryId

    ' Load persisted sort preference for this library
    LoadSortPreference(libraryId)

    ' Reset paging + filter state for fresh library load (a stale genre or
    ' letter-jump from the previous library must not leak into this one).
    m.offset = 0
    m.hasMore = true
    m.loadingPage = false
    m.items = []
    m.contentNode = invalid
    m.selectedGenre = ""
    m.selectedLetter = ""
    m.jumpOffset = 0
    m.replaceOnResponse = true

    if m.titleLabel <> invalid then
        m.titleLabel.text = libraryName
    end if

    ' Update sort/filter labels
    UpdateSortFilterLabels()

    ' Fetch facets and letter index, then load the first window. The grid's
    ' own visibleRect prefetch (-> LoadMoreItems) only APPENDS; the initial
    ' page must be requested here so entry does not depend on layout timing.
    FetchFacets()
    FetchLetterIndex()
    RefreshItems()
end sub

sub LoadSortPreference(libraryId as String)
    key = "sort_" + libraryId
    stored = GetStorage().get(key)
    if stored <> "" and stored <> invalid then
        ' Parse JSON stored preference
        json = ParseJson(stored)
        if json <> invalid then
            if json.DoesExist("sort") then m.sortField = json.sort
            if json.DoesExist("order") then m.sortOrder = json.order
            ' Validate sortField against known values
            validFields = [m.sortName, m.sortYear, m.sortRating, m.sortDateAdded, m.sortRuntime]
            if validFields.find(m.sortField) = -1 then
                m.sortField = m.sortName
            end if
            if m.sortOrder <> "asc" and m.sortOrder <> "desc" then
                m.sortOrder = "asc"
            end if
        end if
    else
        m.sortField = m.sortName
        m.sortOrder = "asc"
    end if
end sub

sub SaveSortPreference(libraryId as String)
    key = "sort_" + libraryId
    json = {
        sort: m.sortField
        order: m.sortOrder
    }
    GetStorage().set(key, FormatJson(json))
end sub

' Fire one API operation on a dedicated task node (never blocks the render
' thread; response lands in OnApiResponse). Fresh node per call so the
' several ops this scene stacks can overlap. The node is APPENDED to m.top
' [S-roku-21] — an unattached task node never runs on device. The old copy
' cited HomeScene LoadLibrariesAsync's "busy marker" shape, but a
' just-created node cannot be busy: the `state = "run"` check here read
' fresh-node state and always passed, so it is dropped as vacuous.
sub FireApiRequest(request as Object)
    task = CreateObject("roSGNode", "ApiTask")
    task.ObserveField("response", "OnApiResponse")
    m.top.Append(task)
    task.request = request
    task.control = "run"
end sub

sub FetchFacets()
    ' Fetch available genres from server
    FireApiRequest({
        op: "getMediaFacets"
        libraryId: m.libraryId
    })
end sub

sub FetchLetterIndex()
    ' Fetch the A-Z index from server. GET /media/letter-index takes the SAME
    ' filters as GET /media (phlix-server WebPortalRouter::getLetterIndex) - so
    ' when a genre filter is active the index is re-fetched scoped to it and
    ' the cumulative offsets stay valid for the filtered window. There is no
    ' `letter` parameter: the response's per-bucket `offset` values ARE the
    ' jump targets (see OnLetterSelected).
    request = {
        op: "getLetterIndex"
        libraryId: m.libraryId
    }
    if m.selectedGenre <> "" then
        request.genres = [m.selectedGenre]
    end if
    FireApiRequest(request)
end sub

sub UpdateSortFilterLabels()
    if m.sortLabel <> invalid then
        ' Localized "Sort: <label>" via catalog token template.
        ' RT-048: the catalog labels bake the ASCENDING walk ("Name (A-Z)"),
        ' so the descending leg gets a non-lexical caret — chrome, not copy,
        ' in the class of the retired " *" selection marker. Minting new
        ' catalog keys is forbidden this lane (the flattened key SET is
        ' pinned by Checks 48/87/93/94); " v" states the direction without
        ' lying, and the letter-jump's forced asc leg removes it again.
        m.sortLabel.text = TranslateWithParams("library_sort_label", { sort: TranslateSortLabel(m.sortField) }) + SortOrderMarker(m.sortOrder)
    end if

    if m.filterLabel <> invalid then
        if m.selectedGenre <> "" then
            ' Genre names are server data - pass through unmodified.
            m.filterLabel.text = TranslateWithParams("library_filter_label", { filter: m.selectedGenre })
        else
            m.filterLabel.text = TranslateWithParams("library_filter_label", { filter: Translate("common_all") })
        end if
    end if
end sub

sub OnOptionsPressed()
    ' Show sort options dialog
    ShowSortOptions()
end sub

sub ShowSortOptions()
    ' [W13L3 era cleanup, RT-048] A dead sortList build (labels marked with
    ' " *" for a dialog that was never constructed) used to sit here; the
    ' cycle-on-press path below is the shipped surface and the picker-surface
    ' ambition stays a note, not a phantom list: the old text promised
    ' roListDialog - a Native UI (canvas-era) dialog that cannot join a
    ' SceneGraph node tree; a future real picker is a LabelList/RowList fed
    ' by a ContentNode, or a dedicated roSGNode panel.
    '
    ' RT-048 [W14L1, review roku__gameux #3] cures the INERT ORDER: the
    ' sort order was persisted, validated on load (incl "desc") and even
    ' sent to the server - but every press rode m.sortOrder forward, so
    ' "desc" was unreachable through any UI path. The cycle now flips
    ' asc<->desc when it wraps back to the first field (see NextSortStep):
    ' pressing Options walks Name -> Year -> Rating -> Added -> Runtime and
    ' re-enters at Name in the opposite direction. Every state is reachable.
    ' (nxt, not step: STEP is a BrightScript reserved word - the parser
    ' convicts the name at load, measured at this lane's battery.)
    nxt = NextSortStep(m.sortField, m.sortOrder)
    ApplySort(nxt.field, nxt.order)
end sub

' RT-048: the sort fields in cycle order. Rebuilt fresh per call - callers
' must not mutate module state through it (mirrors the census-return law).
function SortFields() as Object
    return [m.sortName, m.sortYear, m.sortRating, m.sortDateAdded, m.sortRuntime]
end function

' RT-048: PURE next-step law of the Options cycle - {field, order}. Wrapping
' to the first field flips the direction; mid-list steps keep it. Unknown
' current field starts at the first step (the old find()<0 arm, kept).
function NextSortStep(currentField as String, currentOrder as String) as Object
    fields = SortFields()
    ' Explicit index scan, not fields.find(): the headless carrier convicts
    ' .find as "not a function" (measured at this battery), while the
    ' firmware's roArray does carry Find (LoadSortPreference has called it
    ' on every LibraryScene open since that lane shipped without crash
    ' reports). The scan below is total on BOTH carriers, which is the
    ' whole point: the pure law is now headless-testable - exactly what
    ' let the inert-order bug hide for this long.
    idx = -1
    for i = 0 to fields.Count() - 1
        if fields[i] = currentField then
            idx = i
            exit for
        end if
    end for
    if idx < 0 then idx = 0
    nextIdx = (idx + 1) mod fields.Count()
    order = currentOrder
    if nextIdx = 0 then
        order = ToggleSortOrder(currentOrder)
    end if
    return { field: fields[nextIdx], order: order }
end function

' RT-048: direction toggle. Anything not "desc" is ascending, so a garbage
' stored order self-heals to desc on its first flip (and to itself otherwise).
function ToggleSortOrder(order as String) as String
    if LCase(order + "") = "desc" then return "asc"
    return "desc"
end function

' RT-048: PURE label marker - "" ascending (the labels already read that
' way), " v" descending. ASCII-only chrome; never localized, never a key.
function SortOrderMarker(order as String) as String
    if LCase(order + "") = "desc" then return " v"
    return ""
end function

sub ApplySort(sortField as String, sortOrder as String)
    if sortField <> m.sortField or sortOrder <> m.sortOrder then
        m.sortField = sortField
        m.sortOrder = sortOrder
        SaveSortPreference(m.libraryId)
        UpdateSortFilterLabels()
        ' A new sort invalidates any A-Z jump: the letter-index offsets are
        ' computed for a name-ascending ordering only (server contract), so the
        ' letter selection (and its jump window) resets with the sort change.
        m.selectedLetter = ""
        m.jumpOffset = 0
        ' Reset window and reload from its start
        ResetAndRefresh()
    end if
end sub

sub OnGenreSelected(genre as String)
    if genre <> m.selectedGenre then
        m.selectedGenre = genre
        UpdateSortFilterLabels()
        ' The A-Z jump window is scoped to the active genre too - re-fetch the
        ' letter index (offsets change with the filter) and drop any stale
        ' letter selection before resetting the grid.
        m.selectedLetter = ""
        m.jumpOffset = 0
        FetchLetterIndex()
        ' Reset window and reload from its start
        ResetAndRefresh()
    end if
end sub

' Resolve the cumulative /media offset for a letter bucket from the
' {letter,offset,count} rows returned by GET /media/letter-index. Unknown or
' empty buckets answer -1 so callers can ignore the press.
function LetterBucketOffset(letter as String) as Integer
    ' RT-092 [review roku__exploiter #1]: /media/letter-index rows are boxed
    ' DecodeJson shape. `bucket.letter = letter` is a String compare and
    ' `bucket.count <= 0` is an ORDERED numeric compare — a wrong-shaped boxed
    ' value crashed both, and CInt(offset) on a non-numeric raised the same way.
    ' Gate the bucket to an AA, then gate each member's SHAPE before touching
    ' the NATIVE (separate arms — BrightScript `or` is not guaranteed to
    ' short-circuit, so a crash-guard must never share an expression with the
    ' compare it protects).
    for each bucket in m.letterIndex
        if bucket <> invalid and type(bucket) = "roAssociativeArray" then
            if TextOrEmpty(bucket.letter) = letter then
                if not IsBoxedNumber(bucket.count) then return -1
                if bucket.count <= 0 then return -1
                if not IsBoxedNumber(bucket.offset) then return 0
                return CInt(bucket.offset)
            end if
        end if
    end for
    return -1
end function

sub OnLetterSelected(letter as String)
    if letter = m.selectedLetter then return

    ' GET /media has NO letter filter (WebPortalRouter::extractMediaQueryParams);
    ' the contract-correct A-Z jump reads /media at the bucket's cumulative
    ' OFFSET. Offsets are computed for a name-ascending sort, so the jump
    ' forces that sort for the window (persisted user preference untouched).
    jump = LetterBucketOffset(letter)
    if jump < 0 then return

    m.selectedLetter = letter
    m.jumpOffset = jump
    if m.sortField <> m.sortName or m.sortOrder <> "asc" then
        m.sortField = m.sortName
        m.sortOrder = "asc"
        UpdateSortFilterLabels()
    end if
    ' Replace the grid with the bucket window.
    ResetAndRefresh()
end sub

sub ResetAndRefresh()
    ' Restart the window at the active jump offset (0 unless a letter is selected)
    m.offset = m.jumpOffset
    m.hasMore = true
    m.loadingPage = false
    m.items = []
    m.contentNode = invalid
    m.replaceOnResponse = true
    RefreshItems()
end sub

sub RefreshItems()
    if m.libraryId = "" then return

    ' S-roku-54 [phlix-roku-081]: clamp the request to the room left under the
    ' declared window ceiling; room 0 terminates the window honestly (never a
    ' doomed request, never a node total above the cap). The loadingPage reset
    ' in this arm is the belt for the LoadMoreItems caller, which sets the
    ' stick before delegating here and would otherwise strand it.
    requestLimit = LibraryWindowRequestLimit(m.items.Count(), m.limit, m.maxGridItems)
    if requestLimit = 0 then
        m.hasMore = false
        m.loadingPage = false
        return
    end if

    ' Show loading indicator while data loads off the render thread.
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = true
        if m.offset > 0 then
            m.loadingLabel.text = Translate("common_loading_more")
        else
            m.loadingLabel.text = Translate("common_loading")
        end if
    end if

    ' Build options with sort + filter. NOTE: no `letter` param - GET /media
    ' does not accept one (WebPortalRouter::extractMediaQueryParams); the A-Z
    ' jump is already encoded in the offset below (m.jumpOffset seeds m.offset).
    options = {
        topLevel: 1
        offset: m.offset
        limit: requestLimit
        sort: m.sortField
        order: m.sortOrder
    }

    ' Add genre filter if selected - serialized as repeated genres[]= entries
    ' by the getLibraryItems op (server law: is_array($query['genres'])).
    if m.selectedGenre <> "" then
        options.genres = [m.selectedGenre]
    end if

    m.requestSeq = m.requestSeq + 1
    m.activeItemsReqId = m.requestSeq
    FireApiRequest({
        op: "getLibraryItems"
        libraryId: m.libraryId
        options: options
        requestId: m.activeItemsReqId
    })
end sub

' Load next page of items. Guard prevents concurrent page requests (R1.4 Task pattern).
sub LoadMoreItems()
    ' Guard: do not run two page requests at once
    if m.loadingPage then return
    if not m.hasMore then return
    ' S-roku-54 [phlix-roku-081]: window full - stop here, before sticking the
    ' busy flag (the busy-check-precedes-stick order is the RT-049 law).
    if LibraryWindowRequestLimit(m.items.Count(), m.limit, m.maxGridItems) = 0 then return

    m.loadingPage = true
    RefreshItems()
end sub

' S-roku-54 [review roku__perf phlix-roku-081]: the one-window ceiling law -
' how much of the next page fits under the cap (0 = window is full). Pure so
' the headless suite can pin the arithmetic; the node-count pin simulates the
' shipped page loop and convicts the invariant "grid count never exceeds the
' cap" for every page of an arbitrarily long window (the device memory
' ceiling itself needs a huge library on device to observe). Mid-window legs
' answer the full page size; a final partial page answers the room left;
' loaded >= cap answers 0 (honest stop, never negative).
function LibraryWindowRequestLimit(loaded as Integer, pageSize as Integer, cap as Integer) as Integer
    if loaded >= cap then return 0
    room = cap - loaded
    if room < pageSize then return room
    return pageSize
end function

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getLibraryItems" then
        ' Drop stale windows: if a sort/genre/letter change (or a newer page)
        ' was issued after this request, its rows belong to another window.
        if resp.requestId <> m.activeItemsReqId then return
        ' Hide loading indicator.
        if m.loadingLabel <> invalid then
            m.loadingLabel.visible = false
        end if

        ' [W-min93 M-ROKU-10, review roku__crossfe m2] Shape law, CollectionScene
        ' idiom: an invalid-only check lets a dict-shaped `items` (PHP preserved-
        ' key drift) through, and roArray.Append(roAssociativeArray) is a runtime
        ' error that crashes the channel. Type-guard the array explicitly.
        ' RT-094 [w15L9 R-B]: this arm used to be SILENT - a failed page-0
        ' browse just stopped filling the grid. The pure choke (headless-
        ' pinned by tests/unit/LibrarySceneRoutines.test.brs; routing
        ' custody CHECK101) turns it into an honest failure disclosure
        ' with a focusable retry; the usable-payload verdict keeps the
        ' W-min93 M-ROKU-10 roArray shape law above folded in.
        browseOutcome = LibraryBrowseOutcome(resp.ok = true, resp.data <> invalid and resp.data.items <> invalid and type(resp.data.items) = "roArray")
        if browseOutcome = "library_failed" then
            m.loadingPage = false
            if m.descriptionLabel <> invalid then
                m.descriptionLabel.text = Translate("library_failed")
            end if
            if m.retryButton <> invalid then
                m.retryButton.visible = true
                m.retryButton.SetFocus(true)
            end if
            return
        end if

        newItems = resp.data.items
        itemCount = newItems.count()

        ' Fresh window (first load, filter/sort change, letter jump): create the
        ' ContentNode. Later pages of the same window: append to the existing one.
        if m.replaceOnResponse then
            m.items = newItems
            m.replaceOnResponse = false
            m.contentNode = CreateObject("roSGNode", "ContentNode")
            m.posterGrid.content = m.contentNode
        else
            m.items.append(newItems)
        end if

        ' Build ContentNode children for the new items
        for each item in newItems
            ' RT-092 [review roku__exploiter #1]: grid ContentNode String fields
            ' (Title/Description/ShortDescriptionLine1) crossed from boxed wire
            ' shape unlifted — the same class the description handler cures.
            gridName = TextOrEmpty(item.name)
            gridOverview = TextOrEmpty(item.overview)
            contentItem = m.contentNode.AddChild({
                Title: gridName
                accessibleLabel: gridName
                Description: gridOverview
                ShortDescriptionLine1: gridName
                Type: item.type
                id: item.id
            })

            if item.year <> invalid then
                ' [W-min93 M-ROKU-10] str() type-errors if the wire ever carries
                ' year as a String; the sibling CollectionScene ships
                ' str(Int(item.year)) for exactly this. Accept both carriers.
                if type(item.year) = "roString" then
                    yearText = item.year.trim()
                    if yearText <> "" then
                        contentItem.ShortDescriptionLine2 = yearText
                    end if
                else
                    contentItem.ShortDescriptionLine2 = str(Int(item.year)).trim()
                end if
            end if

            ' R5: Lazy image loading — defer HDPosterUrl assignment until visible
            SetLazyPosterUrl(contentItem, item, "poster_url")
        end for

        ' Update paging state
        m.offset = m.offset + itemCount
        m.hasMore = (itemCount = m.limit)
        ' S-roku-54 [phlix-roku-081]: a page that lands the window at the
        ' declared ceiling ends pagination even though the server answered a
        ' full page (exact-reach arm; the clamped-reach arm dies naturally one
        ' line above because a clamped request can never return a full page).
        if m.items.count() >= m.maxGridItems then m.hasMore = false
        m.loadingPage = false

        ' RT-094: a healthy response stands the failure chrome down and
        ' restores the resting description copy.
        if m.retryButton <> invalid then m.retryButton.visible = false
        if m.descriptionLabel <> invalid and m.descriptionLabel.text = Translate("library_failed") then
            m.descriptionLabel.text = Translate("common_select_item")
        end if

    else if resp.op = "getMediaFacets" then
        ' Store available genres for filtering
        if resp.ok and resp.data <> invalid and resp.data.genres <> invalid then
            m.availableGenres = resp.data.genres
        else
            m.availableGenres = []
        end if

    else if resp.op = "getLetterIndex" then
        ' Store letter index for A-Z jump
        ' [W-min93 M-ROKU-10] dict-shaped `letters` makes the BuildAzBar for-each
        ' yield Strings whose .count is invalid — invalid > 0 is a runtime error.
        ' Only a real roArray may land in m.letterIndex.
        if resp.ok and resp.data <> invalid and resp.data.letters <> invalid and type(resp.data.letters) = "roArray" then
            m.letterIndex = resp.data.letters
        else
            m.letterIndex = []
        end if
        ' Build A-Z buttons from the letter index
        BuildAzBar()
    end if
end sub

sub BuildAzBar()
    if m.azBar = invalid then return

    ' Clear existing buttons
    m.azBar.removeChildren()

    ' Create buttons for each letter with items (count > 0)
    letterButtons = []
    for each letterData in m.letterIndex
        ' [W-min93 M-ROKU-10] row-shape guard: only an AA carrying an integer
        ' count participates; any other member is skipped, never compared.
        if type(letterData) = "roAssociativeArray" and letterData.DoesExist("count") and type(letterData.count) = "roInt" and letterData.count > 0 then
            letter = letterData.letter
            button = CreateObject("roSGNode", "Button")
            button.id = letter
            button.text = letter
            button.height = 35
            button.width = 40
            button.font = "font:MediumSystemFont"
            ' buttonSelected is an integer event field - the old
            ' setField("buttonSelected", "OnAzButtonPressed") assigned a STRING
            ' into it instead of wiring the callback, so rail presses were dead.
            ' ObserveField is the correct hook (fires OnAzButtonPressed with the
            ' selected index).
            button.ObserveField("buttonSelected", "OnAzButtonPressed")
            letterButtons.push(button)
        end if
    end for

    ' Add buttons to azBar
    for each btn in letterButtons
        m.azBar.appendChild(btn)
    end for
end sub

sub OnAzButtonPressed(event as Object)
    node = event.getNode()
    letter = node.id
    if letter <> invalid and letter <> "" then
        OnLetterSelected(letter)
    end if
end sub

sub ShowFilterOptions()
    ' Show genre filter dialog - cycle through available genres
    if m.availableGenres.count() = 0 then return

    ' Cycle to next genre: All -> first genre -> second -> ... -> All
    if m.selectedGenre = "" then
        ' No filter active, apply first genre
        OnGenreSelected(m.availableGenres[0])
    else
        ' Find current genre index and move to next
        idx = m.availableGenres.find(m.selectedGenre)
        if idx = -1 or idx >= m.availableGenres.count() - 1 then
            ' Last genre or not found, reset to all
            OnGenreSelected("")
        else
            OnGenreSelected(m.availableGenres[idx + 1])
        end if
    end if
end sub

sub OnItemSelected(event as Object)
    index = event.getData()

    if index < 0 or index >= m.items.Count() then return

    item = m.items[index]
    if item = invalid then return

    ' [RT-093 W16L5, review roku__exploiter #2] Server-returned row ids are
    ' routed to typed scene parameters below; the shape law judges the raw
    ' Dynamic before that boundary (full note: CollectionScene's matching
    ' OnItemSelected gate). Ignore-posture on refusal.
    if not IsSafeContentId(item.id) then
        print "LibraryScene: ignoring a grid item with a malformed id"
        return
    end if

    ' F2: a series drills into its seasons (SeriesScene); every other top-level
    ' type (movie/audio/photo/...) opens the detail scene directly, which decides
    ' for itself whether the item is playable (see IsPlayableItem).
    if item.type = "series" then
        ShowSeries(item.id, item.name)
    else
        ShowItemDetail(item.id)
    end if
end sub

sub OnItemFocused(event as Object)
    index = event.getData()

    if index >= 0 and index < m.items.Count() then
        item = m.items[index]
        if m.descriptionLabel <> invalid then
            ' RT-092 [review roku__exploiter #1]: overview/name boxed into a String
            ' field write; the lift keeps good rows byte-identical and renders the
            ' sentinel for a malformed shape instead of crashing.
            if item.overview <> invalid then
                m.descriptionLabel.text = TextOrEmpty(item.overview)
            else
                m.descriptionLabel.text = TextOrEmpty(item.name)
            end if
        end if

        ' Prefetch: trigger LoadMoreItems when focus approaches end of loaded set
        ' (within one screen = 15 items for a 5x3 grid)
        if m.items.Count() > 0 and index >= m.items.Count() - m.prefetchThreshold then
            LoadMoreItems()
        end if
    end if
end sub

' R5: visibleRect lazy loading — load images when items come into visible range
sub OnVisibleRectChange(event as Object)
    vr = event.getData()
    if vr = invalid then return

    if m.contentNode = invalid then return

    ' ROK-3: shared clamped activator (numColumns=5, row pitch ~350). The old O(N)
    ' walker and its out-of-band unload arm are retired: nothing outside the
    ' window is visited; a content rebuild replaces the tree wholesale.
    ActivateVisibleRange(m.contentNode, vr, 5, 230, 350)
end sub

sub ShowSeries(seriesId as String, seriesName as String)
    name = seriesName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "SeriesScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadSeries(seriesId, name)
end sub

sub ShowItemDetail(itemId as String)
    scene = CreateObject("roSGNode", "DetailScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadItem(itemId)
end sub

' requestClose contract (docs/navigation.md): the OBSERVING parent removes the
' child that raised the signal and takes focus back (mirror of PhlixApp.
' PopScreen). The old bubble-up died below HomeScene — Back was a no-op on
' every Home-opened screen [review roku__casualgamer C1]. Init also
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
end sub

sub OnBackPressed()
    m.top.requestClose = true
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    if press then
        if key = "back" then
            m.top.requestClose = true
            handled = true
        end if
    end if

    return handled
end function

sub Teardown()
    if m.posterGrid <> invalid
        m.posterGrid.UnObserveField("itemSelected")
        m.posterGrid.UnObserveField("itemFocused")
        m.posterGrid.UnObserveField("visibleRect")
    end if
    if m.backButton <> invalid
        m.backButton.UnObserveField("buttonSelected")
    end if
    if m.optionsButton <> invalid
        m.optionsButton.UnObserveField("buttonSelected")
    end if
    if m.retryButton <> invalid then
        m.retryButton.UnObserveField("buttonSelected")
    end if
    ' C03-r2: deliberately NO m.top.UnObserveField("requestClose") here.
    ' This Teardown is reached from our self-observe arm INSIDE the
    ' requestClose dispatch, registered BEFORE our parent's arm; unobserving
    ' the notifying field from here can prune the parent's pending
    ' RemoveChild arm and leave Back dead again (CHECK27 R6 pins the law).
    ' PopScreen tolerates its own unobserve because its removal runs in the
    ' very arm doing the unobserving - pruning cannot roll back a committed
    ' RemoveChild.
    ' The detached child's observers die with its subtree on removal, so
    ' nothing leaks without this line.
end sub

' TranslateSortLabel - localized display label for a library sort field.
' Literal Translate() calls (never a dynamic key) so CHECK20 can verify every
' sort label against the en_US catalog.
Function TranslateSortLabel(field as String) as String
    if field = m.sortYear then return Translate("library_sortby_year")
    if field = m.sortRating then return Translate("library_sortby_rating")
    if field = m.sortDateAdded then return Translate("library_sortby_date_added")
    if field = m.sortRuntime then return Translate("library_sortby_runtime")
    return Translate("library_sortby_name")
End Function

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
    if n <> invalid then n.text = Translate("common_library")
    n = m.top.findNode("optionsButton")
    if n <> invalid then n.text = Translate("common_sort")
    n = m.top.findNode("jumpToLabel")
    if n <> invalid then n.text = Translate("library_jump_to")
    n = m.top.findNode("descriptionLabel")
    if n <> invalid then n.text = Translate("common_select_item")
    n = m.top.findNode("loadingLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("retryButton")
    if n <> invalid then n.text = Translate("common_retry")
end sub

' RT-094: browse failure-vs-usable verdict, pure so the headless suite can
' convict it (same shape law as FavoritesBrowseOutcome; the literal-key
' dispatch keeps CHECK20's single dynamic exemption untouched).
function LibraryBrowseOutcome(ok as Boolean, hasItems as Boolean) as String
    if not ok or not hasItems then return "library_failed"
    return ""
end function

sub OnLibraryRetryPressed()
    if m.retryButton <> invalid then m.retryButton.visible = false
    RefreshItems()
end sub
