' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' source/components/HomeScene.brs

' copyright 2026 Joe Huss
'


sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Libraries grid (multi-row).
    m.libraryGrid = m.top.FindNode("libraryGrid")
    m.libraryGrid.ObserveField("itemSelected", "OnLibraryItemSelected")
    m.libraryGrid.ObserveField("itemFocused", "OnLibraryItemFocused")
    m.libraryGrid.ObserveField("visibleRect", "OnLibraryVisibleRectChange")

    ' Continue Watching rail (single row, hidden until populated).
    m.continueGrid = m.top.FindNode("continueGrid")
    m.continueLabel = m.top.FindNode("continueLabel")
    m.continueGrid.ObserveField("itemSelected", "OnContinueItemSelected")
    m.continueGrid.ObserveField("itemFocused", "OnContinueItemFocused")
    m.continueGrid.ObserveField("visibleRect", "OnContinueVisibleRectChange")

    ' R7.2: Up Next rail (single row, hidden until populated).
    m.upNextGrid = m.top.FindNode("upNextGrid")
    m.upNextLabel = m.top.FindNode("upNextLabel")
    m.upNextItems = []
    if m.upNextGrid <> invalid then
        m.upNextGrid.ObserveField("itemSelected", "OnUpNextItemSelected")
        m.upNextGrid.ObserveField("itemFocused", "OnUpNextItemFocused")
        m.upNextGrid.ObserveField("visibleRect", "OnUpNextVisibleRectChange")
    end if

    ' [S-roku-44] The two global Home rails: Most Watched (server trending
    ' list, GET /media/most-watched) and Recently Added (all-libraries
    ' date-added feed, GET /media?sort=date_added&order=desc). Built in code
    ' with the SAME slot geometry as the XML continue rail because the 720p
    ' layout keeps exactly one rail row on screen (the shared-slot law under
    ' OnContinueWatchingResponse): they join the slot as its lowest-priority
    ' members and are reachable through the horizontal carousel below.
    m.mostWatchedItems = []
    m.recentlyAddedItems = []
    m.mostWatchedContent = invalid
    m.recentlyAddedContent = invalid
    BuildSlotRail("mostWatched")
    BuildSlotRail("recentlyAdded")

    ' Search entry (header). Opens the SearchScene.
    m.searchButton = m.top.FindNode("searchButton")
    if m.searchButton <> invalid then
        m.searchButton.ObserveField("buttonSelected", "OnSearchPressed")
    end if

    ' Favorites entry (header, beside Search). Opens the FavoritesScene.
    m.favoritesButton = m.top.FindNode("favoritesButton")
    if m.favoritesButton <> invalid then
        m.favoritesButton.ObserveField("buttonSelected", "OnFavoritesPressed")
    end if

    ' Collections entry (header, beside Favorites). Opens the CollectionsScene.
    m.collectionsButton = m.top.FindNode("collectionsButton")
    if m.collectionsButton <> invalid then
        m.collectionsButton.ObserveField("buttonSelected", "OnCollectionsPressed")
    end if

    ' Playlists entry (header, beside Collections) - S-roku-40c. Opens the
    ' PlaylistScene manager (S-roku-40): browse playlists and create/rename/
    ' delete them from Home, no detail-page hop required.
    m.playlistsButton = m.top.FindNode("playlistsButton")
    if m.playlistsButton <> invalid then
        m.playlistsButton.ObserveField("buttonSelected", "OnPlaylistsPressed")
    end if

    ' For You entry (header). Opens the RecommendationsScene.
    m.forYouButton = m.top.FindNode("forYouButton")
    if m.forYouButton <> invalid then
        m.forYouButton.ObserveField("buttonSelected", "OnForYouPressed")
    end if

    ' Admin entry (header, beside Collections). Hidden by default (visible="false"
    ' in XML); revealed only when the current user is_admin (see OnMeResponse).
    ' Opens the AdminScene menu.
    m.adminButton = m.top.FindNode("adminButton")
    if m.adminButton <> invalid then
        m.adminButton.ObserveField("buttonSelected", "OnAdminPressed")
    end if

    ' Live TV entry (header, beside Admin) - MN-3, member-posture by S-roku-012.
    ' Hidden by XML default and shown on proof of an authenticated profile
    ' (OnMeResponse's ok arm) - NOT on proof of is_admin: the owner ruling for
    ' phlix-roku-012 ratifies that Live TV / Guide / Recordings / Series Rules
    ' reach members, and the server owns every entitlement behind them. Press
    ' opens the live-family menu (channels / guide / recordings / series rules)
    ' so a member reaches all four surfaces; the Admin menu keeps its rows as
    ' the longer route for admins.
    m.tvButton = m.top.FindNode("tvButton")
    if m.tvButton <> invalid then
        m.tvButton.ObserveField("buttonSelected", "OnTvPressed")
    end if

    ' Settings entry (header, beside Collections). Opens the SettingsScene.
    m.settingsButton = m.top.FindNode("settingsButton")
    if m.settingsButton <> invalid then
        m.settingsButton.ObserveField("buttonSelected", "OnSettingsPressed")
    end if

    m.descriptionLabel = m.top.FindNode("descriptionLabel")
    m.loadingLabel = m.top.FindNode("loadingLabel")
    m.fetchSpinner = m.top.FindNode("fetchSpinner")

    ' M-ROKU-21 [review roku__gameux M6]: failure and emptiness must be distinct
    ' states. Each parallel home-rail load records whether its read FAILED (as
    ' opposed to coming back honestly empty); any failure shows localized copy in
    ' the description strip + reveals the focusable Retry button riding the
    ' strip's right end (the M16 boot-retry idiom, Check 47). The two flags and
    ' the sub pair below are the single source of that truth.
    m.librariesFailed = false
    m.continueFailed = false
    m.mostWatchedFailed = false
    m.recentlyAddedFailed = false
    m.retryButton = m.top.FindNode("retryButton")
    if m.retryButton <> invalid then
        m.retryButton.ObserveField("buttonSelected", "OnRetryPressed")
    end if

    ' Route all data access through a SINGLE observed ApiTask node (off the
    ' render thread). Every op is serialized through this one task so two
    ' control="run" are never outstanding at once.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.libraries = []
    m.continueItems = []
    m.currentRail = "library"
    ' Which header button is focused while m.currentRail = "search":
    ' "search", "forYou", "favorites", "collections", "settings" or "admin"
    ' (default "search"). The walk follows the XML header row's x-order;
    ' Settings sits between Collections and Admin [review roku__gameux C2].
    ' "admin" is only ever reached when m.isAdmin (the button is otherwise
    ' hidden); "tv" is reached whenever the Live TV entry is shown, which since
    ' S-roku-012 is every profile whose session the server confirmed.
    m.headerCol = "search"
    m.isAdmin = false
    m.pendingResume = invalid
    ' R7.2: Pending up-next item while fetching its playback info.
    m.pendingUpNext = invalid
    ' [S-roku-059 phlix-roku-068] Dismissal custody, two slots by law:
    ' m.dismissChoice is the row an OPEN options dialog is about (armed at
    ' every open, released by the button answer) and m.pendingDismiss is the
    ' DELETE in flight (armed only by the confirmed choice, released by
    ' whichever answer comes back).
    m.dismissChoice = invalid
    m.pendingDismiss = invalid
    ' The row the rail's selection rests on, tracked from the grid's own
    ' itemFocused signal (-1 = unknown). ArrayGrid exposes no focusedIndex,
    ' so this observer is the only honest source for the Options key.
    m.continueFocusIndex = -1
    ' Guards against the async continue-watching response stealing focus when the
    ' user has already moved focus away from the continue rail (line 208). Only
    ' set focus on the FIRST successful load; subsequent refreshes skip the focus
    ' move so an async response never yanks focus mid-interaction.
    m.continueGridFirstLoaded = false

    ' [S-roku-075 phlix-roku-087] The currentRail/headerCol caches above are
    ' bookkeeping: every explicit SetFocus site in this file writes them, but
    ' RSG's built-in spatial search can move focus WITHOUT our key handlers
    ' ever running, which left the caches lagging one jump behind reality. One
    ' observer on the scene's own focus chain makes the bookkeeping
    ' non-stale-by-construction: every movement - ours or the platform's -
    ' restamps the caches from where focus actually is (the repo's
    ' anti-stale-cache stance, taken through the observer arm the acceptance
    ' allows; the explicit writes stay, so the cache is right even between
    ' dispatches).
    m.top.ObserveField("focusedChild", "OnTopFocusedChild")

    ' Init load chain (serialized through the single task): getMe FIRST (gates the
    ' admin button), which then chains libraries -> continue-watching from the
    ' getMe branch of OnApiResponse.
    LoadMe()
end sub

' Fetch the current user (GET /auth/me). The response gates the admin button and
' then continues the original chain (libraries -> continue-watching).
sub LoadMe()
    ' Show loading indicator while data loads off the render thread.
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = true
    end if
    if m.fetchSpinner <> invalid then m.fetchSpinner.visible = true

    ' serialized chain - one op at a time: never two control="run" outstanding.
    m.apiTask.request = { op: "getMe" }
    m.apiTask.control = "run"
end sub

sub LoadLibraries()
    ' serialized chain - one op at a time: never two control="run" outstanding.
    m.apiTask.request = { op: "getLibraries" }
    m.apiTask.control = "run"
end sub

sub LoadContinueWatching()
    ' serialized chain - one op at a time: never two control="run" outstanding.
    m.apiTask.request = { op: "getContinueWatching" }
    m.apiTask.control = "run"
end sub

' ===========================================
' Async row loaders — three parallel rails (GET /libraries,
' GET /history/continue, GET /next-up), all launched from OnMeResponse once
' getMe completes. Each rail is a HELD, ATTACHED node [S-roku-21]: the era
' created a fresh node per call that was never appended to m.top (an
' unattached node never runs on device), so its `state = "run"` check only
' ever read a brand-new node — always false — and a retry landing mid-flight
' stacked a second parallel run. Held + attached keeps the rails parallel
' (separate nodes = separate task threads) while the skip-if-busy guard
' becomes real. m.apiTask stays reserved for serialized resume ops
' (getItem + playbackInfo).
' ===========================================
sub LoadLibrariesAsync()
    if m.librariesTask = invalid then
        m.librariesTask = CreateObject("roSGNode", "ApiTask")
        m.librariesTask.ObserveField("response", "OnLibrariesResponse")
        m.top.Append(m.librariesTask)
    end if
    if m.librariesTask.state = "run" then return
    m.librariesTask.request = { op: "getLibraries" }
    m.librariesTask.control = "run"
end sub

sub LoadContinueWatchingAsync()
    if m.continueTask = invalid then
        m.continueTask = CreateObject("roSGNode", "ApiTask")
        m.continueTask.ObserveField("response", "OnContinueWatchingResponse")
        m.top.Append(m.continueTask)
    end if
    if m.continueTask.state = "run" then return
    m.continueTask.request = { op: "getContinueWatching" }
    m.continueTask.control = "run"
end sub

' R7.2: Load Up Next item (single row, hidden until populated).
sub LoadUpNextAsync()
    if m.upNextTask = invalid then
        m.upNextTask = CreateObject("roSGNode", "ApiTask")
        m.upNextTask.ObserveField("response", "OnUpNextResponse")
        m.top.Append(m.upNextTask)
    end if
    if m.upNextTask.state = "run" then return
    m.upNextTask.request = { op: "getNextUp" }
    m.upNextTask.control = "run"
end sub

' [S-roku-44] Rail loads: the same held/attached task-node law as the trio
' above (S-roku-21) - lazy-create once, never re-fire while running, one
' dedicated observer per rail so the serialized resume chain on m.apiTask
' stays untouched. Uncached on purpose: these are boot-time global feeds.
sub LoadMostWatchedAsync()
    m.mostWatchedFailed = false
    if m.mostWatchedTask = invalid then
        m.mostWatchedTask = CreateObject("roSGNode", "ApiTask")
        m.mostWatchedTask.ObserveField("response", "OnMostWatchedResponse")
        m.top.Append(m.mostWatchedTask)
    end if
    if m.mostWatchedTask.state = "run" then return
    m.mostWatchedTask.request = { op: "getMostWatched" }
    m.mostWatchedTask.control = "run"
end sub

sub LoadRecentlyAddedAsync()
    m.recentlyAddedFailed = false
    if m.recentlyAddedTask = invalid then
        m.recentlyAddedTask = CreateObject("roSGNode", "ApiTask")
        m.recentlyAddedTask.ObserveField("response", "OnRecentlyAddedResponse")
        m.top.Append(m.recentlyAddedTask)
    end if
    if m.recentlyAddedTask.state = "run" then return
    m.recentlyAddedTask.request = { op: "getRecentlyAdded" }
    m.recentlyAddedTask.control = "run"
end sub

' Build one code-created slot rail: heading Label + PosterGrid carrying the
' exact XML continue-rail geometry (label [40,104], grid [0,144] 5x1 with
' [220,280] posters), hidden until its load answers. Observers point at the
' rail's explicit subs (BrightScript observers address global subs by name).
sub BuildSlotRail(which as String)
    label = CreateObject("roSGNode", "Label")
    label.id = which + "Label"
    label.width = 1200
    label.height = 36
    label.translation = [40, 104]
    label.font = "font:MediumBoldSystemFont"
    label.color = "#FFFFFF"
    label.visible = false
    m.top.Append(label)

    grid = CreateObject("roSGNode", "PosterGrid")
    grid.id = which + "Grid"
    grid.width = 1280
    grid.height = 300
    grid.translation = [0, 144]
    grid.numColumns = 5
    grid.numRows = 1
    grid.itemSpacing = [20, 15]
    grid.basePosterSize = [220, 280]
    grid.visible = false
    m.top.Append(grid)

    if which = "mostWatched" then
        m.mostWatchedLabel = label
        m.mostWatchedGrid = grid
        grid.ObserveField("itemSelected", "OnMostWatchedItemSelected")
        grid.ObserveField("itemFocused", "OnMostWatchedItemFocused")
        grid.ObserveField("visibleRect", "OnMostWatchedVisibleRectChange")
    else
        m.recentlyAddedLabel = label
        m.recentlyAddedGrid = grid
        grid.ObserveField("itemSelected", "OnRecentlyAddedItemSelected")
        grid.ObserveField("itemFocused", "OnRecentlyAddedItemFocused")
        grid.ObserveField("visibleRect", "OnRecentlyAddedVisibleRectChange")
    end if
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getMe" then
        OnMeResponse(resp)
    else if resp.op = "getLibraries" then
        OnLibrariesResponse(resp)
    else if resp.op = "getContinueWatching" then
        OnContinueWatchingResponse(resp)
    else if resp.op = "getNextUp" then
        OnUpNextResponse(resp)
    else if resp.op = "getItem" then
        ' R7.2: Distinguish up-next getItem from resume getItem
        if m.pendingUpNext <> invalid then
            OnUpNextItemLoaded(resp)
        else
            OnResumeItemResponse(resp)
        end if
    else if resp.op = "getItemPlaybackInfo" then
        ' R7.2: Distinguish up-next playback info from resume
        if m.pendingUpNext <> invalid then
            OnUpNextPlaybackInfoLoaded(resp)
        else
            OnResumePlaybackInfoResponse(resp)
        end if
    else if resp.op = "markUnwatched" then
        ' [S-roku-059 phlix-roku-068] The continue-rail dismissal's DELETE.
        ' It rides this scene's single serialized task (the resume chain's
        ' door), so it dispatches here rather than on a task of its own.
        OnContinueDismissResponse(resp)
    end if
end sub

' getMe response: gate the admin button via IsAdminUser, then continue the
' original load chain (libraries -> continue-watching) regardless of admin state.
sub OnMeResponse(resp as Object)
    ' Hide loading indicator.
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = false
    end if
    if m.fetchSpinner <> invalid then m.fetchSpinner.visible = false

    if resp.ok and resp.data <> invalid then
        m.isAdmin = IsAdminUser(resp.data)
        ' R7.9: Persist admin state for AdminScene menu filtering
        SetIsAdmin(m.isAdmin)
        if m.isAdmin and m.adminButton <> invalid then m.adminButton.visible = true
        ' [S-roku-012 phlix-roku-012] MN-3's original law rode the tv hop on the
        ' SAME proof of is_admin as the Admin entry; the owner ruling ratifies
        ' the opposite posture - the live family reaches MEMBERS. The reveal now
        ' rides the getMe PROOF OF SESSION only: any profile the server answered
        ' for may open the live surfaces, and each one's own read/write routes
        ' meet whatever the server enforces (the refusal envelope is the gate).
        if m.tvButton <> invalid then m.tvButton.visible = true
    else
        ' R4 (fail closed): a failed/!ok getMe must NOT leave a previous
        ' SetIsAdmin(true) standing - without proof of is_admin the profile is
        ' treated as non-admin and the entry point stays hidden.
        m.isAdmin = false
        SetIsAdmin(false)
        if m.adminButton <> invalid then m.adminButton.visible = false
        if m.tvButton <> invalid then m.tvButton.visible = false
    end if

    ' getMe is done - launch BOTH row loads in parallel (not chained anymore).
    ' This cuts row population latency roughly in half vs the old sequential chain.
    ' m.apiTask is now free for resume ops (getItem/getItemPlaybackInfo) which
    ' MUST stay serialized through the original single-task instance.
    LoadLibrariesAsync()
    LoadContinueWatchingAsync()
    ' R7.2: Also fetch the Up Next item for the rail.
    LoadUpNextAsync()
    ' [S-roku-44] The two global rails join the same parallel boot fan-out;
    ' each owns its task node, so m.apiTask stays free for the resume chain.
    LoadMostWatchedAsync()
    LoadRecentlyAddedAsync()
end sub

sub OnLibrariesResponse(resp as Object)
    ' [S-roku-21] Dual path: the attached node's observer delivers the raw
    ' roSGNodeEvent; the OnApiResponse dispatcher passes the unwrapped frame.
    if type(resp) = "roSGNodeEvent" then resp = resp.getData()
    if resp.ok and resp.data <> invalid then
        m.librariesFailed = false
        m.libraries = resp.data

        ' Build the grid from each library's canonical name/id.
        content = CreateObject("roSGNode", "ContentNode")
        for each library in m.libraries
            ' RT-092: library.name crossed unlifted into three ContentNode String
            ' fields here (the card's HomeScene site); lifted once for the cluster.
            libName = TextOrEmpty(library.name)
            contentItem = content.AddChild({
                Title: libName
                accessibleLabel: libName
                Description: "Library"
                ShortDescriptionLine1: libName
                Type: "library"
                id: library.id
            })
            ' R5: Lazy image loading — store placeholder URL for later activation
            normalizedItem = { poster_url: "pkg:/images/placeholder.png" }
            SetLazyPosterUrl(contentItem, normalizedItem, "poster_url")
        end for
        m.libraryContent = content
        m.libraryGrid.content = content

        HideHomeRailFailureIfHealthy()
    else
        ' M-ROKU-21 [review roku__gameux M6]: the failure branch the era lacked.
        ' A wiped token / unreachable server must NOT read as "you have no
        ' libraries": show localized failure copy + the focusable Retry control
        ' instead of leaving an empty grid under "Select a library".
        m.librariesFailed = true
        ShowHomeRailFailure()
    end if
    ' NOTE: no chain to continue-watching here - it's now launched in parallel
    ' from OnMeResponse via LoadContinueWatchingAsync()
end sub

' One choke for the failure state of the parallel home rails: localized copy in
' the description strip (never raw English - Checks 20/21 keep it speakable) and
' the Retry button revealed + focused (the M16 boot-retry idiom: a pressable
' control, not prose [Check 47's lesson]).
sub ShowHomeRailFailure()
    if m.loadingLabel <> invalid then m.loadingLabel.visible = false
    if m.fetchSpinner <> invalid then m.fetchSpinner.visible = false
    if m.descriptionLabel <> invalid then m.descriptionLabel.text = Translate("home_rail_failed")
    if m.retryButton <> invalid then
        m.retryButton.visible = true
        m.retryButton.SetFocus(true)
    end if
end sub

' Retract the failure state only when BOTH rails are healthy again: on a partial
' recovery the other rail's failure copy legitimately stands. When it does
' stand down, hand the strip back to its default chrome only if it still shows
' transient chrome this choke owns — the failure copy OR the loading copy a
' Retry press wrote (M-ROKU-21f [review roku__gameux M21 r2 MINOR-1]: the guard
' used to recognize only the failure copy, so a successful Retry left the strip
' stranded on "Loading..." over a healthy app until the next item focus
' self-healed it). The recognition is safe because OnRetryPressed is the ONLY
' writer that puts common_loading on the description strip (Check 58 R2 proves
' it; boot loading rides the separate loadingLabel and ApplyXmlChrome's default
' is the same copy the restore writes) — so a live boot load and an item
' caption the user focused meanwhile both stand untouched.
sub HideHomeRailFailureIfHealthy()
    if m.librariesFailed or m.continueFailed then return
    if m.mostWatchedFailed or m.recentlyAddedFailed then return
    if m.retryButton <> invalid then m.retryButton.visible = false
    if m.descriptionLabel = invalid then return
    strip = m.descriptionLabel.text
    if strip = Translate("home_rail_failed") or strip = Translate("common_loading") then
        m.descriptionLabel.text = Translate("home_select_library")
    end if
end sub

' OK press on the revealed Retry control: re-fire EXACTLY the failed loads and
' show an honest loading state until they answer.
sub OnRetryPressed(event as Object)
    if m.retryButton <> invalid then m.retryButton.visible = false
    if m.descriptionLabel <> invalid then m.descriptionLabel.text = Translate("common_loading")
    if m.librariesFailed then LoadLibrariesAsync()
    if m.continueFailed then LoadContinueWatchingAsync()
    if m.mostWatchedFailed then LoadMostWatchedAsync()
    if m.recentlyAddedFailed then LoadRecentlyAddedAsync()
end sub

' Shared-slot law (review roku__casualgamer M6): the Continue Watching and
' Up Next rails occupy the SAME screen slot — label [40,104] / grid [0,144].
' The 720p home layout (header to y=100, Libraries at y=448, description bar
' at y=680) has room for exactly one rail row; there is no honest placement
' that stacks a third. Continue Watching wins whenever it is on screen;
' Up Next only surfaces when the slot is empty. Both response handlers
' enforce the exclusion, whichever parallel load answers first.
function ContinueRailVisible() as Boolean
    return m.continueGrid <> invalid and m.continueGrid.visible
end function

' [S-roku-44 fix1 review r1 MAJOR] The shared-slot exclusion must be
' symmetric: the pre-existing continue/upNext reveal paths only ever knew
' about each other, so a late continue could stack ON TOP of a new global
' rail that had claimed the slot (same translation, two visible grids), and
' a late upNext only yielded to continue. This is the retract-half of the
' M6 law for every slot member: hide every OTHER rail's pair. No focus is
' touched (the W-min93 first-load focus custody stays where it was - only
' continue's guarded first-load arm ever calls SetFocus), so calling this
' from a response handler cannot yank focus from the user.
sub HideSlotRailSiblings(name as String)
    for each other in SlotRailOrder()
        if other <> name then
            ogrid = SlotRailGrid(other)
            olabel = SlotRailLabelNode(other)
            if ogrid <> invalid then ogrid.visible = false
            if olabel <> invalid then olabel.visible = false
        end if
    end for
end sub

' --- [S-roku-44] shared-slot rail machinery -------------------------------
' The slot members in priority order, highest first: Continue Watching wins
' the row, Up Next surfaces only when it is absent, and the two global rails
' (which never steal focus) fill the slot when neither owner is on screen.
function SlotRailOrder() as Object
    return ["continue", "upnext", "mostwatched", "recentlyadded"]
end function

function SlotRailGrid(name as String) as Object
    if name = "continue" then return m.continueGrid
    if name = "upnext" then return m.upNextGrid
    if name = "mostwatched" then return m.mostWatchedGrid
    if name = "recentlyadded" then return m.recentlyAddedGrid
    return invalid
end function

function SlotRailLabelNode(name as String) as Object
    if name = "continue" then return m.continueLabel
    if name = "upnext" then return m.upNextLabel
    if name = "mostwatched" then return m.mostWatchedLabel
    if name = "recentlyadded" then return m.recentlyAddedLabel
    return invalid
end function

function SlotRailItemCount(name as String) as Integer
    items = invalid
    if name = "continue" then items = m.continueItems
    if name = "upnext" then items = m.upNextItems
    if name = "mostwatched" then items = m.mostWatchedItems
    if name = "recentlyadded" then items = m.recentlyAddedItems
    if items = invalid then return 0
    return items.Count()
end function

function SlotRailIsVisible(name as String) as Boolean
    grid = SlotRailGrid(name)
    return grid <> invalid and grid.visible
end function

' True when focus sits on one of the slot rails (not the header zone, not
' the library grid) - the carousel arms below key on this.
function IsSlotRailFocus() as Boolean
    return m.currentRail = "continue" or m.currentRail = "upnext" or m.currentRail = "mostwatched" or m.currentRail = "recentlyadded"
end function

' Horizontal carousel: from the focused rail, walk the slot order in the
' pressed direction and land on the NEXT rail that actually has items;
' empty rails stay invisible so the cycle skips them. Returns "" when there
' is nowhere to go (single-rail homes) - the caller then leaves the key
' unhandled, which is identical to pre-S-roku-44 behavior.
function NextSlotRail(current as String, forward as Boolean) as String
    order = SlotRailOrder()
    n = order.Count()
    start = -1
    for i = 0 to n - 1
        if order[i] = current then start = i
    end for
    if start < 0 then return ""
    for d = 1 to n - 1
        idx = start + d
        if not forward then idx = start - d
        if idx < 0 then idx = idx + n
        if idx >= n then idx = idx - n
        name = order[idx]
        if SlotRailItemCount(name) > 0 then return name
    end for
    return ""
end function

' Claim the slot for one rail: retract every sibling pair, reveal this
' rail's pair, and focus its first tile. Caption chrome stays the focused
' item's own handler's job (the first-load focus yank law belongs to
' Continue Watching alone; the carousel is user-driven).
sub ShowSlotRail(name as String)
    grid = SlotRailGrid(name)
    if grid = invalid then return
    for each other in SlotRailOrder()
        if other <> name then
            ogrid = SlotRailGrid(other)
            olabel = SlotRailLabelNode(other)
            if ogrid <> invalid then ogrid.visible = false
            if olabel <> invalid then olabel.visible = false
        end if
    end for
    label = SlotRailLabelNode(name)
    if label <> invalid then label.visible = true
    grid.visible = true
    grid.SetFocus(true)
    m.currentRail = name
end sub

' Shaped-media tiles (both rails answer the GET /media list envelope; the
' server's most-watched controller docblock proves its rows are shaped
' exactly like GET /media, so top-level name/poster_url are the truth).
' The name triple mirrors the Continue rail's RT-092 lift law: one
' TextOrEmpty read, fed to Title/accessibleLabel/ShortDescriptionLine1.
function RailTileFields(item as Object, railType as String) as Object
    nm = TextOrEmpty(item.name)
    return { Title: nm, accessibleLabel: nm, ShortDescriptionLine1: nm, Type: railType }
end function

' Selection custody (ContentIdGuard family): only a shape-legal top-level
' id may start a detail launch; a missing/boxed/non-string id is refused.
function DetailLaunchId(item as Object) as String
    if item = invalid then return ""
    if not IsSafeContentId(item.id) then return ""
    return item.id
end function

' Detail launch mirrors SearchScene.ShowItemDetail: a child DetailScene
' observed through the existing OnChildRequestClose teardown.
sub ShowItemDetail(itemId as String)
    scene = CreateObject("roSGNode", "DetailScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadItem(itemId)
end sub

sub OnMostWatchedResponse(resp as Object)
    ' [S-roku-21] Dual path: the attached node's observer delivers the raw
    ' roSGNodeEvent; unwrapped frames would arrive via a dispatcher.
    if type(resp) = "roSGNodeEvent" then resp = resp.getData()
    if resp = invalid or not resp.ok or resp.data = invalid then
        m.mostWatchedFailed = true
        ShowHomeRailFailure()
        return
    end if
    m.mostWatchedFailed = false

    items = resp.data.items
    if items = invalid or items.Count() = 0 then
        ' A young library genuinely has no trending list: emptiness is this
        ' rail's designed hidden state (the M6 failure-vs-emptiness law),
        ' retracting the pair only if this rail had claimed the slot.
        m.mostWatchedItems = []
        if m.mostWatchedGrid <> invalid and m.mostWatchedGrid.visible then
            m.mostWatchedGrid.visible = false
            if m.mostWatchedLabel <> invalid then m.mostWatchedLabel.visible = false
        end if
        HideHomeRailFailureIfHealthy()
        return
    end if

    m.mostWatchedItems = items
    content = CreateObject("roSGNode", "ContentNode")
    for each item in items
        contentItem = content.AddChild(RailTileFields(item, "mostwatched"))
        SetLazyPosterUrl(contentItem, item, "poster_url")
    end for
    m.mostWatchedContent = content
    if m.mostWatchedGrid <> invalid then m.mostWatchedGrid.content = content

    ' Slot custody: never stack on a visible owner (Continue, else Up Next)
    ' and never yank a rail the user cycled to. Loaded-but-hidden is honest:
    ' the carousel still counts this rail as populated and will surface it.
    ' [S-roku-44 fix1 review r1 MINOR] A custody bail is a HEALTHY exit:
    ' the old early-returns skipped HideHomeRailFailureIfHealthy(), so a
    ' boot-failed rail that retried successfully behind a visible owner
    ' stranded the strip on "Loading..." (the M-ROKU-21f class the continue
    ' handler's every-healthy-exit Hide avoids). Compute custody, reveal
    ' only when the slot is free, and always hand the strip back healthy.
    claims = true
    if ContinueRailVisible() then claims = false
    if SlotRailIsVisible("upnext") then claims = false
    if SlotRailIsVisible("mostwatched") then claims = false
    if SlotRailIsVisible("recentlyadded") then claims = false
    if claims then
        if m.mostWatchedLabel <> invalid then m.mostWatchedLabel.visible = true
        if m.mostWatchedGrid <> invalid then m.mostWatchedGrid.visible = true
    end if
    HideHomeRailFailureIfHealthy()
end sub

sub OnRecentlyAddedResponse(resp as Object)
    if type(resp) = "roSGNodeEvent" then resp = resp.getData()
    if resp = invalid or not resp.ok or resp.data = invalid then
        m.recentlyAddedFailed = true
        ShowHomeRailFailure()
        return
    end if
    m.recentlyAddedFailed = false

    items = resp.data.items
    if items = invalid or items.Count() = 0 then
        m.recentlyAddedItems = []
        if m.recentlyAddedGrid <> invalid and m.recentlyAddedGrid.visible then
            m.recentlyAddedGrid.visible = false
            if m.recentlyAddedLabel <> invalid then m.recentlyAddedLabel.visible = false
        end if
        HideHomeRailFailureIfHealthy()
        return
    end if

    m.recentlyAddedItems = items
    content = CreateObject("roSGNode", "ContentNode")
    for each item in items
        contentItem = content.AddChild(RailTileFields(item, "recentlyadded"))
        SetLazyPosterUrl(contentItem, item, "poster_url")
    end for
    m.recentlyAddedContent = content
    if m.recentlyAddedGrid <> invalid then m.recentlyAddedGrid.content = content

    ' Lowest slot priority: any visible rail wins the row over this one.
    ' [S-roku-44 fix1 review r1 MINOR] Bail-then-Hide like the sibling
    ' handler above: healthy-but-displaced still retracts the failure
    ' chrome once every read is healthy again.
    claims = true
    for each other in SlotRailOrder()
        if other <> "recentlyadded" and SlotRailIsVisible(other) then claims = false
    end for
    if claims then
        if m.recentlyAddedLabel <> invalid then m.recentlyAddedLabel.visible = true
        if m.recentlyAddedGrid <> invalid then m.recentlyAddedGrid.visible = true
    end if
    HideHomeRailFailureIfHealthy()
end sub

sub OnMostWatchedItemFocused(event as Object)
    m.currentRail = "mostwatched"

    index = event.getData()
    if index < 0 or index >= m.mostWatchedItems.Count() then return

    item = m.mostWatchedItems[index]
    if item = invalid then return

    if m.descriptionLabel <> invalid then
        nm = TextOrEmpty(item.name)
        if nm <> "" then m.descriptionLabel.text = nm
    end if
end sub

sub OnRecentlyAddedItemFocused(event as Object)
    m.currentRail = "recentlyadded"

    index = event.getData()
    if index < 0 or index >= m.recentlyAddedItems.Count() then return

    item = m.recentlyAddedItems[index]
    if item = invalid then return

    if m.descriptionLabel <> invalid then
        nm = TextOrEmpty(item.name)
        if nm <> "" then m.descriptionLabel.text = nm
    end if
end sub

sub OnMostWatchedItemSelected(event as Object)
    index = event.getData()
    if index < 0 or index >= m.mostWatchedItems.Count() then return

    itemId = DetailLaunchId(m.mostWatchedItems[index])
    if itemId = "" then
        print "[HomeScene] most-watched selection refused: missing or unsafe item id"
        return
    end if
    ShowItemDetail(itemId)
end sub

sub OnRecentlyAddedItemSelected(event as Object)
    index = event.getData()
    if index < 0 or index >= m.recentlyAddedItems.Count() then return

    itemId = DetailLaunchId(m.recentlyAddedItems[index])
    if itemId = "" then
        print "[HomeScene] recently-added selection refused: missing or unsafe item id"
        return
    end if
    ShowItemDetail(itemId)
end sub

sub OnMostWatchedVisibleRectChange(event as Object)
    if m.mostWatchedContent = invalid then return
    vr = event.getData()
    ActivateVisibleRange(m.mostWatchedContent, vr, 5, 230, 280)
end sub

sub OnRecentlyAddedVisibleRectChange(event as Object)
    if m.recentlyAddedContent = invalid then return
    vr = event.getData()
    ActivateVisibleRange(m.recentlyAddedContent, vr, 5, 230, 280)
end sub

sub OnContinueWatchingResponse(resp as Object)
    ' [S-roku-21] Dual path: the attached node's observer delivers the raw
    ' roSGNodeEvent; the OnApiResponse dispatcher passes the unwrapped frame.
    if type(resp) = "roSGNodeEvent" then resp = resp.getData()
    if not resp.ok or resp.data = invalid then
        ' M-ROKU-21 [review roku__gameux M6]: the era silently returned here -
        ' a failed read and a healthy app looked identical. Failure now owns a
        ' branch; hiding stays reserved for the honest-empty case below (the
        ' rail is optional chrome, emptiness is its designed hidden state).
        m.continueFailed = true
        ShowHomeRailFailure()
        return
    end if

    m.continueFailed = false

    items = resp.data.items
    if items = invalid or items.Count() = 0 then
        HideHomeRailFailureIfHealthy()
        return
    end if

    m.continueItems = items
    ' [S-roku-059 phlix-roku-068] The fresh rail starts standing on row 0, so
    ' the Options key has an honest stamp to read even before the grid's own
    ' itemFocused signal arrives (a stamp left at -1 would make the very first
    ' (*) on a freshly loaded rail inert).
    m.continueFocusIndex = 0

    content = CreateObject("roSGNode", "ContentNode")
    for each item in items
        ' RT-092 [review roku__exploiter #1]: item.name is boxed DecodeJson shape
        ' crossing into ContentNode typed String fields; lift once, feed all three.
        nm = TextOrEmpty(item.name)
        contentItem = content.AddChild({
            Title: nm
            accessibleLabel: nm
            ShortDescriptionLine1: nm
            ' MN-2: the honest "where you left off" cue - a whole-percent
            ' string on the tile's second description line (the SAME
            ' ShortDescriptionLine2 the Library/Photos/Collection/Audiobook
            ' grids already render through this PosterGrid family), or ""
            ' - which draws nothing - when the row carries no usable
            ' numbers. Numeric chrome: crosses all seven locales untouched.
            ShortDescriptionLine2: ContinueWatchPercent(item)
            Type: "continue"
        })
        ' R5: Lazy image loading — resolve URL first, then store for later activation
        normalizedItem = { poster_url: ContinuePosterUrl(item) }
        SetLazyPosterUrl(contentItem, normalizedItem, "poster_url")
    end for
    m.continueContent = content
    m.continueGrid.content = content

    ' Continue Watching claims the shared top slot - retract an Up Next rail
    ' that answered the parallel load first (focus falls back to the scene;
    ' the up/down chain arms still navigate from there) [review M6].
    if m.upNextLabel <> invalid then m.upNextLabel.visible = false
    if m.upNextGrid <> invalid then m.upNextGrid.visible = false
    ' [S-roku-44 fix1 review r1 MAJOR] Highest priority means retract ALL
    ' other slot members, not just Up Next: a most-watched/recently-added
    ' rail that answered first and claimed the free slot must step aside
    ' here exactly like upNext does (the pair retracts are idempotent).
    HideSlotRailSiblings("continue")

    m.continueLabel.visible = true
    m.continueGrid.visible = true

    ' Surface the rail. Only move focus on first load — and only while the
    ' scene itself still holds focus with NO child claimed yet
    ' (focusedChild = invalid is the boot state; once the user has moved to a
    ' header button or another rail, focusedChild names that chain, so a late
    ' arriving row must NOT teleport focus down [W-min93 M-ROKU-07, review
    ' roku__casualgamer m7: the first-load get-yank].).
    if not m.continueGridFirstLoaded then
        if m.top.focusedChild = invalid then
            m.continueGrid.SetFocus(true)
            m.currentRail = "continue"
        end if
        m.continueGridFirstLoaded = true
    end if

    ' This rail answered healthy: if it was the last failed read, retract the
    ' failure chrome (a still-broken libraries read keeps its copy standing).
    HideHomeRailFailureIfHealthy()
end sub

' R7.2: Handle getNextUp response — populate the Up Next rail.
' [RT-090 review roku__gameux C1] The endpoint answers with the WRAPPER
' {items: [...]} (rows carry media_item_id — the same envelope law as
' /me/continue-watching, whose handler above reads resp.data.items). The
' pre-fix code read resp.data as the item itself: the type check passed on
' the envelope, a phantom chrome-less tile rendered, and selecting it was a
' dead key (no id/media_item_id exists on the wrapper).
sub OnUpNextResponse(resp as Object)
    ' [S-roku-21] Dual path: the attached node's observer delivers the raw
    ' roSGNodeEvent; the OnApiResponse dispatcher passes the unwrapped frame.
    if type(resp) = "roSGNodeEvent" then resp = resp.getData()
    if not resp.ok or resp.data = invalid then return

    if type(resp.data) <> "roAssociativeArray" then return
    items = resp.data.items
    if type(items) <> "roArray" or items.Count() = 0 then return
    item = items[0]
    if type(item) <> "roAssociativeArray" then return

    m.upNextItems = [item]

    content = CreateObject("roSGNode", "ContentNode")
    ' RT-092: up-next tile name lifted before its ContentNode String fields.
    nm = TextOrEmpty(item.name)
    contentItem = content.AddChild({
        Title: nm
        accessibleLabel: nm
        ShortDescriptionLine1: nm
        Type: "upnext"
    })
    ' R5: Lazy image loading — resolve URL first, then store for later activation
    normalizedItem = { poster_url: UpNextPosterUrl(item) }
    SetLazyPosterUrl(contentItem, normalizedItem, "poster_url")
    m.upNextContent = content
    if m.upNextGrid <> invalid then m.upNextGrid.content = content

    ' Shared-slot law: stay loaded-but-hidden while Continue Watching owns
    ' the rail slot - rendering here would stack on a visible rail
    ' [review roku__casualgamer M6].
    if ContinueRailVisible() then return
    ' [S-roku-44 fix1 review r1 MAJOR] Second priority: yield to continue
    ' above (unchanged law), then displace the two global rails if either
    ' had taken the free slot - exclusion holds in both directions now.
    HideSlotRailSiblings("upnext")
    if m.upNextLabel <> invalid then m.upNextLabel.visible = true
    if m.upNextGrid <> invalid then m.upNextGrid.visible = true
end sub

' R7.2: Best-effort poster for an up-next tile.
function UpNextPosterUrl(item as Object) as String
    if item <> invalid then
        ' Try metadata.poster_url or metadata.poster
        if item.DoesExist("metadata") and type(item.metadata) = "roAssociativeArray" then
            meta = item.metadata
            if meta.DoesExist("poster_url") and meta.poster_url <> invalid and meta.poster_url <> "" then
                return SafeImageUrl(GetServerUrl(), meta.poster_url)
            end if
            if meta.DoesExist("poster") and meta.poster <> invalid and meta.poster <> "" then
                return SafeImageUrl(GetServerUrl(), meta.poster)
            end if
        end if
        ' Direct poster field
        if item.DoesExist("poster_url") and item.poster_url <> invalid and item.poster_url <> "" then
            return SafeImageUrl(GetServerUrl(), item.poster_url)
        end if
        if item.DoesExist("poster") and item.poster <> invalid and item.poster <> "" then
            return SafeImageUrl(GetServerUrl(), item.poster)
        end if
    end if
    return "pkg:/images/placeholder.png"
end function

' R7.2: Handle Up Next item selection — fetch playback info and launch PlayerScene.
sub OnUpNextItemSelected(event as Object)
    index = event.getData()
    if index < 0 or index >= m.upNextItems.Count() then return

    item = m.upNextItems[index]
    if item = invalid then return

    mediaItemId = ""
    if item.DoesExist("id") then
        mediaItemId = item.id
    else if item.DoesExist("media_item_id") then
        mediaItemId = item.media_item_id
    end if

    ' [RT-093 W16L5, review roku__exploiter #2] The old `= ""` probe judged
    ' only emptiness; numeric and delimiter-bearing server returns passed it
    ' straight into the pendingUpNext custody slot and the getItem request
    ' chain below. The shape law subsumes the dead arm BEFORE any arming,
    ' so the whole serialized chain inherits one judgment.
    if not IsSafeContentId(mediaItemId) then
        print "HomeScene: up-next selection refused a malformed id"
        return
    end if

    ' RT-091 [W14L1, review roku__exploiter #5]: the arm used to land BEFORE
    ' the busy check, so a press while the shared apiTask was running (e.g.
    ' a resume-chain getItem from OnContinueItemSelected) armed pendingUpNext
    ' with ZERO request of its own in flight. The response dispatcher keys
    ' on pendingUpNext <> invalid, so the NEXT getItem reply — belonging to
    ' the other caller — was mis-consumed as this chain's answer (a wrong
    ' title could launch), and the real press was swallowed. Busy now means
    ' "not armed": the user simply presses again, mirroring the pendingResume
    ' guard law above (guard precedes any state mutation).
    if m.apiTask.state = "run" then return

    ' Start the serialized launch chain: getItem -> getItemPlaybackInfo -> PlayerScene.Show
    m.pendingUpNext = {
        mediaItemId: mediaItemId
        item: invalid
    }
    m.apiTask.request = { op: "getItem", itemId: mediaItemId }
    m.apiTask.control = "run"
end sub

sub OnUpNextItemFocused(event as Object)
    m.currentRail = "upnext"

    index = event.getData()
    if index < 0 or index >= m.upNextItems.Count() then return

    item = m.upNextItems[index]
    if item = invalid then return

    if m.descriptionLabel <> invalid then
        ' RT-092 [review roku__exploiter #1]: a boxed name crossed the `<>invalid`
        ' twin-rail guard straight into this String field write. TextOrEmpty keeps
        ' a real string; every other decoded shape renders blank (no lie, no crash).
        nm = TextOrEmpty(item.name)
        if nm <> "" then m.descriptionLabel.text = nm
    end if
end sub

' R5: Lazy loading for Continue Watching grid
sub OnContinueVisibleRectChange(event as Object)
    if m.continueContent = invalid then return
    vr = event.getData()
    if vr = invalid then return
    ActivateVisibleRange(m.continueContent, vr, 5, 230, 280)
end sub

' R5: Lazy loading for Up Next grid
sub OnUpNextVisibleRectChange(event as Object)
    if m.upNextContent = invalid then return
    vr = event.getData()
    if vr = invalid then return
    ActivateVisibleRange(m.upNextContent, vr, 5, 230, 280)
end sub

' R5: Lazy loading for Library grid
sub OnLibraryVisibleRectChange(event as Object)
    if m.libraryContent = invalid then return
    vr = event.getData()
    if vr = invalid then return
    ActivateVisibleRange(m.libraryContent, vr, 5, 230, 280)
end sub

' Best-effort poster for a continue-watching tile. CW items are RAW JOIN rows
' with NO poster_url; try metadata.poster_url then metadata.poster, else the
' placeholder.
function ContinuePosterUrl(item as Object) as String
    if item <> invalid and item.metadata <> invalid then
        meta = item.metadata
        ' metadata may arrive as a raw string instead of a parsed object; only
        ' read poster keys when it is an assoc (else fall through to placeholder).
        if type(meta) = "roAssociativeArray" then
            if meta.DoesExist("poster_url") and meta.poster_url <> invalid and meta.poster_url <> "" then
                return SafeImageUrl(GetServerUrl(), meta.poster_url)
            end if
            if meta.DoesExist("poster") and meta.poster <> invalid and meta.poster <> "" then
                return SafeImageUrl(GetServerUrl(), meta.poster)
            end if
        end if
    end if
    return "pkg:/images/placeholder.png"
end function

' MN-2 [review roku__casualgamer + gameux]: a "where you left off" rail whose
' tiles look identical to fresh posters lies about the library. The continue-
' watching wire rows already carry position_ticks + duration_ticks (the server
' re-attaches both per row - the same 100ns ticks convention MJ-1's DetailScene
' resume read divides by 10_000_000 for); this computes the honest whole-percent
' string for the tile's second description line. Returns "" - no line, not a
' lie - when either number is missing, non-numeric, or the position/duration
' pair is degenerate (zero or negative either way is not a watchable row).
' Percent is clamped into 1..100: a row that started earns at least 1, and a
' corrupt ratio can never render "400%". Numeric chrome, not prose - it crosses
' all seven locales untouched and mints no catalog key (CHECK93 R3 holds the
' keyset law).
function ContinueWatchPercent(item as Object) as String
    if item = invalid or type(item) <> "roAssociativeArray" then return ""
    if not item.DoesExist("position_ticks") or not item.DoesExist("duration_ticks") then return ""
    ' Numeric lift per the repo's boxed-type idiom (JSON numbers arrive as
    ' roInteger/roLongInteger/roDouble; hand-built assocarrays in unit paths
    ' carry the intrinsic names) - the same law the MJ-1 read enforces.
    position = item.position_ticks
    duration = item.duration_ticks
    positionType = type(position)
    durationType = type(duration)
    if positionType <> "Integer" and positionType <> "roInt" and positionType <> "LongInteger" and positionType <> "roLongInteger" and positionType <> "Float" and positionType <> "roFloat" and positionType <> "Double" and positionType <> "roDouble" then return ""
    if durationType <> "Integer" and durationType <> "roInt" and durationType <> "LongInteger" and durationType <> "roLongInteger" and durationType <> "Float" and durationType <> "roFloat" and durationType <> "Double" and durationType <> "roDouble" then return ""
    if duration <= 0 or position <= 0 then return ""
    percent = Int(position / duration * 100.0)
    if percent < 1 then percent = 1
    if percent > 100 then percent = 100
    return Str(percent).trim() + "%"
end function

sub OnLibraryItemSelected(event as Object)
    index = event.getData()
    if index < 0 or index >= m.libraries.Count() then return

    library = m.libraries[index]
    if library = invalid then return

    ' Music libraries have no artwork -> route to the text-list MusicScene
    ' (music aggregates server-side, so MusicScene needs no library id).
    ' Photo libraries -> the date-album PosterGrid PhotosScene (F7).
    if library.DoesExist("type") and library.type = "music" then
        ShowMusic()
    else if library.DoesExist("type") and library.type = "photo" then
        ShowPhotos(library.id, library.name)
    else
        ShowLibrary(library.id, library.name)
    end if
end sub

sub OnLibraryItemFocused(event as Object)
    m.currentRail = "library"

    index = event.getData()
    if index < 0 or index >= m.libraries.Count() then return

    library = m.libraries[index]
    if library = invalid then return

    if m.descriptionLabel <> invalid then
        ' RT-092: library.name is raw DecodeJson shape; a non-string crashed the
        ' String-field write (this handler had no guard at all before the lift).
        nm = TextOrEmpty(library.name)
        if nm <> "" then m.descriptionLabel.text = nm
    end if
end sub

sub OnContinueItemSelected(event as Object)
    ' A resume launch is already in flight (its getItem/getItemPlaybackInfo is
    ' outstanding on the single task) - ignore a rapid second select so two
    ' control="run" are never outstanding. Cleared when the launch completes.
    if m.pendingResume <> invalid then return

    index = event.getData()
    if index < 0 or index >= m.continueItems.Count() then return

    cw = m.continueItems[index]
    if cw = invalid then return

    mediaItemId = cw.media_item_id
    ' [RT-093 W16L5] Shape law replaces the invalid/"" probe BEFORE the
    ' pendingResume custody arming below — the whole resume-launch chain
    ' (getItem, getItemPlaybackInfo, scene.Show) inherits one judgment.
    if not IsSafeContentId(mediaItemId) then
        print "HomeScene: resume selection refused a malformed id"
        return
    end if

    resumeSeconds = 0.0
    ' RT-092 [review roku__exploiter #1]: position_ticks is a boxed wire value and
    ' the `<>invalid` guard waved a String/Boolean straight into the `/ 1e7`
    ' arithmetic (crash). The ContinueWatchPercent exemplar 60 lines up gates the
    ' same field's shape then consumes the NATIVE member; this Play-path read
    ' now shares that law.
    if IsBoxedNumber(cw.position_ticks) then
        resumeSeconds = cw.position_ticks / 10000000.0
    end if

    ' Start the serialized resume-launch chain: getItem -> getItemPlaybackInfo
    ' -> PlayerScene.Show. Tracked through m.pendingResume.
    m.pendingResume = {
        mediaItemId: mediaItemId
        resumeSeconds: resumeSeconds
        item: invalid
    }
    m.apiTask.request = { op: "getItem", itemId: mediaItemId }
    m.apiTask.control = "run"
end sub

sub OnContinueItemFocused(event as Object)
    m.currentRail = "continue"

    index = event.getData()
    if index < 0 or index >= m.continueItems.Count() then return

    ' [S-roku-059 phlix-roku-068] The stamp the Options key reads. PosterGrid
    ' exposes no readable focusedIndex, so this signal — the same payload the
    ' selection handler already trusts — is the only honest source of "the row
    ' the remote is standing on" for the dismissal menu.
    m.continueFocusIndex = index

    cw = m.continueItems[index]
    if cw = invalid then return

    if m.descriptionLabel <> invalid then
        ' RT-092: cw.name twin-rail focus handler — boxed shape crossed the
        ' `<>invalid` guard into the String write (see the item.name twin above).
        nm = TextOrEmpty(cw.name)
        if nm <> "" then m.descriptionLabel.text = nm
    end if
end sub

' ---------------------------------------------------------------------
' [S-roku-059 phlix-roku-068] CONTINUE-WATCHING DISMISSAL. The rail had no
' way OUT: a finished or abandoned title stayed on the shelf until the
' server's own feed dropped it, and the remote's Options (*) key - the
' convention the sibling clients' "remove from Continue Watching" rides -
' did nothing at all on Home. The wire was never the gap:
' source/lib/ApiClient.brs markUnwatched() already DELETEs
' /users/me/history/{mediaItemId} (the route the console client's
' removeFromHistory() calls and the server registers), and
' components/ApiTask.brs dispatches that op through the RT-093 content-id
' choke with a cache invalidation behind it. What was missing is the UI
' wiring: the (*) key over a focused rail row opens this scene's options
' dialog, the confirmed choice arms the DELETE through the ONE serialized
' m.apiTask (never a second task, never two control="run" outstanding), and
' the answer either drops the row from both halves of the rail or speaks a
' failure line. HomeScene never branches on "back" (CHECK47 R1): the dialog
' node owns its own exit through Utilities.brs' OnDialogClosed.
' ---------------------------------------------------------------------

' Pure (headless-pinned): the row the menu is about, judged from the rail's
' own array. Answers invalid for an out-of-range stamp, a missing row or a
' media_item_id the shape law refuses, so the caller leaves the key inert
' rather than arming a DELETE against a path-shaped id (RT-093's
' producer-gate law, the OnContinueItemSelected twin). The id rides its own
' local name on purpose: CHECK102 R1 counts the resume chain's shape-gate
' calls by exact text, and a dismissal that borrowed that local name would
' move the census without moving any law.
function ContinueDismissTarget(items as Object, index as Integer) as Object
    if items = invalid then return invalid
    if index < 0 or index >= items.Count() then return invalid
    cw = items[index]
    if cw = invalid then return invalid
    dismissId = cw.media_item_id
    if not IsSafeContentId(dismissId) then return invalid
    return { index: index, itemId: dismissId, name: TextOrEmpty(cw.name) }
end function

' Pure (headless-pinned): which copy a FAILED dismissal speaks. An answered
' 401/403 is a verdict on the SESSION and the catalog's own unauthorized
' line is the honest words for it; everything else - a 5xx, a transport
' bucket, or the task's own shape refusal, which never sent HTTP and so
' carries no status at all (the S-roku-56 absent-by-default law) - leaves
' the row on the shelf, which is exactly what home_remove_failed says.
' Nested guards: BrightScript `and` is not short-circuit, so a field probe
' never shares a condition line with its own existence test (the
' PlayerScene IsAuthStatusVerdict law this mirrors).
function ContinueDismissSpeaksSession(resp as Object) as Boolean
    if type(resp) = "roAssociativeArray"
        if resp.DoesExist("status")
            status = resp.status
            if status = 401 or status = 403 then return true
        end if
    end if
    return false
end function

' The (*) key's menu. The dialog is the OnTvPressed idiom this scene already
' ships (ShowErrorDialog over Utilities.brs: a Dialog node the Scene owns,
' focus restored by OnDialogClosed), so no new chrome joins HomeScene.xml -
' nothing for CHECK25 to override and nothing for CHECK32 R2's slot
' arithmetic to measure. The title is the ROW ITSELF: lifted data, never
' catalog copy, so the menu always names the poster the remote stood on, and
' a row with no name leaves the title empty while the message still reads
' whole. Cancel is the shipped common_cancel row, not a minted twin
' (CHECK25's byte-match law).
sub ShowContinueOptions()
    if m.currentRail <> "continue" then return
    if m.continueGrid = invalid or not m.continueGrid.visible then return
    target = ContinueDismissTarget(m.continueItems, m.continueFocusIndex)
    if target = invalid then return
    m.dismissChoice = target
    buttons = [Translate("home_remove_progress"), Translate("common_cancel")]
    ShowErrorDialog(m.top, target.name, Translate("home_remove_message"), buttons, OnContinueDismissChoice)
end sub

' The dialog's answer. The custody slot is cleared FIRST - the
' OnTvFamilyChoice law: a late second callback can never re-arm a DELETE for
' a row the user has since moved off. Only button 0 dismisses; Cancel, and
' any index the two-button roster does not carry, arms nothing. The state
' check is CHECK11's busy guard on this scene's single serialized task: a
' resume chain already in flight owns the door, and this press is refused
' rather than stacked behind it (the dialog is already gone by the time this
' runs, so refusing is clean).
sub OnContinueDismissChoice(index as Integer)
    target = m.dismissChoice
    m.dismissChoice = invalid
    if target = invalid then return
    if index <> 0 then return
    if m.apiTask.state = "run" then return
    m.pendingDismiss = target
    ' serialized chain - one op at a time: never two control="run" outstanding.
    m.apiTask.request = { op: "markUnwatched", itemId: target.itemId }
    m.apiTask.control = "run"
end sub

' The DELETE's answer. Every arm releases m.pendingDismiss (a latched
' custody slot would strand the serialized door for the resume chain) and
' only the drop arm touches the rail. The dual-path unwrap is the
' OnContinueWatchingResponse idiom: the held task's observer hands the raw
' roSGNodeEvent, a dispatcher hands the frame. The judgment is the pure
' ContinueDismissOutcome below; what stays here is the sink trio this file's
' own [S-roku-44] note documents as device-only (GetToastManager lives in
' source/lib/ToastManager.brs, which HomeScene.xml includes per-component and
' the headless door therefore does not carry, and Translate rides the
' LoadLocaleStrings function-object gap) - CHECK49's drain law is honored by
' attaching the scene before the line is shown, the RaiseLaunchFailedToast
' idiom this scene already ships.
sub OnContinueDismissResponse(resp as Object)
    if type(resp) = "roSGNodeEvent" then resp = resp.getData()
    target = m.pendingDismiss
    m.pendingDismiss = invalid
    outcome = ContinueDismissOutcome(resp, target)
    if outcome = "" then return

    toast = GetToastManager()
    toast.setScene(m.top)
    if outcome = "drop" then
        DropContinueRow(target.index)
        toast.showInfo(Translate("home_removed"))
    else if outcome = "session" then
        ' MJ-4's lesson, kept: a failed mutation must speak, and an answered
        ' 401/403 is a verdict on the SESSION - the catalog's own line says
        ' so instead of minting a session twin (CHECK25's byte-match law).
        toast.showWarning(Translate("utilities_err_unauthorized"))
    else
        ' Nothing on the rail changes - the row the user tried to dismiss is
        ' still there, which is exactly what home_remove_failed says.
        toast.showWarning(Translate("home_remove_failed"))
    end if
end sub

' Pure (headless-pinned): what an answer MEANS, decided from the frame and
' the custody slot the DELETE was armed with. "" = nothing owed (a replayed
' or late frame for a dismissal nobody armed - the rail must not move twice);
' "drop" = the server confirmed the row is gone; "session" = an answered
' 401/403; "failed" = every other no, including the task's own shape refusal
' and any frame that is not a transport envelope at all. The boxed-shape law
' is honored by the type probe, so a foreign payload judges failed rather
' than aborting the render thread on a member access.
function ContinueDismissOutcome(resp as Object, armed as Object) as String
    if armed = invalid then return ""
    if type(resp) <> "roAssociativeArray" then return "failed"
    if resp.ok then return "drop"
    if ContinueDismissSpeaksSession(resp) then return "session"
    return "failed"
end function

' Drop one row from BOTH halves of the rail: the array every handler indexes
' and the ContentNode the grid renders, which OnContinueWatchingResponse
' filled in the same order. The removal rides the two node APIs this channel
' already uses everywhere (GetChild + RemoveChild) rather than an indexed
' variant, and the index is re-judged instead of trusted - the DELETE was
' armed against a snapshot. An emptied rail retracts to the hidden state the
' XML ships it in and hands the shared top slot to the next populated rail
' (the same exclusion OnContinueWatchingResponse enforces in the other
' direction); with nothing left to show, focus falls to Libraries below.
sub DropContinueRow(index as Integer)
    if m.continueItems = invalid then return
    if index < 0 or index >= m.continueItems.Count() then return
    m.continueItems.Delete(index)
    if m.continueContent <> invalid then
        row = m.continueContent.GetChild(index)
        if row <> invalid then m.continueContent.RemoveChild(row)
    end if

    remaining = m.continueItems.Count()
    if remaining = 0 then
        m.continueFocusIndex = -1
        if m.continueGrid <> invalid then m.continueGrid.visible = false
        if m.continueLabel <> invalid then m.continueLabel.visible = false
        nxt = NextSlotRail("continue", true)
        if nxt <> "" then
            ShowSlotRail(nxt)
        else if m.libraryGrid <> invalid then
            m.libraryGrid.SetFocus(true)
            m.currentRail = "library"
        end if
        return
    end if

    ' The grid keeps its selection at the same cell when the row under it
    ' disappears, so the stamp follows whatever slid into that position -
    ' clamped to the last survivor, because an index past the end would make
    ' the next Options press inert.
    if index > remaining - 1 then index = remaining - 1
    m.continueFocusIndex = index
end sub

sub OnResumeItemResponse(resp as Object)
    if m.pendingResume = invalid then return

    if not resp.ok or resp.data = invalid then
        m.pendingResume = invalid
        RaiseLaunchFailedToast()
        return
    end if

    m.pendingResume.item = resp.data
    m.apiTask.request = { op: "getItemPlaybackInfo", itemId: m.pendingResume.mediaItemId }
    m.apiTask.control = "run"
end sub

sub OnResumePlaybackInfoResponse(resp as Object)
    if m.pendingResume = invalid then return

    if not resp.ok or resp.data = invalid then
        m.pendingResume = invalid
        RaiseLaunchFailedToast()
        return
    end if

    scene = CreateObject("roSGNode", "PlayerScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.Show(m.pendingResume.mediaItemId, {
        item: m.pendingResume.item
        playbackInfo: resp.data
        resumeSeconds: m.pendingResume.resumeSeconds
    })

    m.pendingResume = invalid
end sub

' R7.2: Handle getItem response for an up-next item.
sub OnUpNextItemLoaded(resp as Object)
    if m.pendingUpNext = invalid then return

    if not resp.ok or resp.data = invalid then
        m.pendingUpNext = invalid
        RaiseLaunchFailedToast()
        return
    end if

    m.pendingUpNext.item = resp.data
    m.apiTask.request = { op: "getItemPlaybackInfo", itemId: m.pendingUpNext.mediaItemId }
    m.apiTask.control = "run"
end sub

' R7.2: Handle getItemPlaybackInfo response — launch PlayerScene for the up-next item.
sub OnUpNextPlaybackInfoLoaded(resp as Object)
    if m.pendingUpNext = invalid then return

    if not resp.ok or resp.data = invalid then
        m.pendingUpNext = invalid
        RaiseLaunchFailedToast()
        return
    end if

    scene = CreateObject("roSGNode", "PlayerScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")

    scene.Show(m.pendingUpNext.mediaItemId, {
        item: m.pendingUpNext.item
        playbackInfo: resp.data
        resumeSeconds: 0!
    })

    m.pendingUpNext = invalid
end sub

' [review roku__casualgamer MJ-4] A failed resume/up-next launch after OK must
' speak. All four !resp.ok arms used to clear the pending chain and return with
' zero feedback — the tile read as a dead button. Toast pattern per PlayerScene
' R3.4: this scope attaches its scene before showWarning, because the lib
' singleton starts scene-less and pre-attach notices queue rather than drop
' (CHECK49's drain law).
sub RaiseLaunchFailedToast()
    toast = GetToastManager()
    toast.setScene(m.top)
    toast.showWarning(Translate("home_start_failed"))
end sub

sub ShowLibrary(libraryId as String, libraryName as String)
    scene = CreateObject("roSGNode", "LibraryScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadLibrary(libraryId, libraryName)
end sub

' Open the music browser (Artists/Albums/Tracks). Reached by selecting a
' type="music" library tile; mirrors OnSearchPressed's create + focus.
sub ShowMusic()
    scene = CreateObject("roSGNode", "MusicScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

' Open the photos browser (date-album PosterGrid). Reached by selecting a
' type="photo" library tile; mirrors ShowLibrary's create + LoadLibrary.
sub ShowPhotos(libraryId as String, libraryName as String)
    name = libraryName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "PhotosScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadLibrary(libraryId, name)
end sub

sub OnSearchPressed(event as Object)
    scene = CreateObject("roSGNode", "SearchScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

sub OnFavoritesPressed(event as Object)
    scene = CreateObject("roSGNode", "FavoritesScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

sub OnCollectionsPressed(event as Object)
    scene = CreateObject("roSGNode", "CollectionsScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

' Open the playlist manager (PlaylistScene) from the home header - the third
' entry of the S-roku-40 playlist-surface family [phlix-roku-037, S-roku-40c].
' Available to all users (no isAdmin gate - the hidden family stays {tv,
' admin}). The launch mirrors the OnTvPressed scene-launch pattern - create,
' append, wire the close, focus - so the child rides HomeScene's existing
' OnChildRequestClose removal custody (a scene must never unobserve the field
' from an arm registered before its own Teardown - the CHECK27 R6 law that
' very custody docblock states). CHECK115 pins the whole entry chain.
sub OnPlaylistsPressed(event as Object)
    scene = CreateObject("roSGNode", "PlaylistScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

sub OnForYouPressed(event as Object)
    scene = CreateObject("roSGNode", "RecommendationsScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

' Open the admin menu (AdminScene). Only reachable via the admin header button,
' which is shown only when m.isAdmin. Mirrors OnCollectionsPressed.
sub OnAdminPressed(event as Object)
    scene = CreateObject("roSGNode", "AdminScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

' Open the Live TV family (MN-3 entry, member-posture by [S-roku-012
' phlix-roku-012]). Reachable via the tv header button, which ships hidden and
' is revealed on the getMe proof of an authenticated session - since the owner
' ruling ratifies that the live surfaces reach members, not just admins, this
' hop is the member's ONLY door to Guide / Recordings / Series Rules (until
' this commit the Admin menu was their sole creator, so a non-admin could not
' reach them at any depth). The four surfaces come from the pure roster in
' source/lib/LiveTvLaws.brs (LiveTvFamilyMenu) and the dialog speaks the keys
' that catalog already ships - nothing is minted. The launch mirrors the
' AdminScene scene-launch pattern - create, append, wire the close, focus - so
' the child rides HomeScene's existing OnChildRequestClose removal custody (a
' scene must never unobserve the field from an arm registered before its own
' Teardown - the CHECK27 R6 law that very custody docblock states).
sub OnTvPressed(event as Object)
    m.tvFamily = LiveTvFamilyMenu()
    if m.tvFamily = invalid or m.tvFamily.Count() = 0 then return
    buttons = []
    for each entry in m.tvFamily
        buttons.Push(Translate(entry.key))
    end for
    ShowErrorDialog(m.top, Translate("common_live_tv"), Translate("common_select_item"), buttons, OnTvFamilyChoice)
end sub

' The dialog's answer: index the roster, launch that scene through the four-
' shape pattern. Payload cleared first so a late second callback can never
' double-open a child (the LiveTvScene dialog-choice idiom).
sub OnTvFamilyChoice(index as Integer)
    family = m.tvFamily
    m.tvFamily = invalid
    if family = invalid then return
    if index < 0 or index >= family.Count() then return
    entry = family[index]
    if entry = invalid then return
    if not entry.DoesExist("scene") or entry.scene = invalid then return
    if entry.scene = "" then return

    scene = CreateObject("roSGNode", entry.scene)
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

' Open the settings menu (SettingsScene). Available to all users.
sub OnSettingsPressed(event as Object)
    scene = CreateObject("roSGNode", "SettingsScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.SetFocus(true)
end sub

' Move focus into the header (search) zone, onto whichever header button
' m.headerCol currently points at (default "search"). Sets m.currentRail.
sub FocusHeaderZone()
    if m.headerCol = "forYou" and m.forYouButton <> invalid then
        m.forYouButton.SetFocus(true)
    else if m.headerCol = "favorites" and m.favoritesButton <> invalid then
        m.favoritesButton.SetFocus(true)
    else if m.headerCol = "collections" and m.collectionsButton <> invalid then
        m.collectionsButton.SetFocus(true)
    else if m.headerCol = "playlists" and m.playlistsButton <> invalid then
        m.playlistsButton.SetFocus(true)
    else if m.headerCol = "settings" and m.settingsButton <> invalid then
        m.settingsButton.SetFocus(true)
    ' MN-3: the tv arm carries the SAME post-demotion .visible gate as the
    ' admin arm below (both entries ship hidden and are revealed only on
    ' proof of is_admin; CHECK29 R5's guard family is {admin, tv} - restoring
    ' onto either hidden node would strand the header in the void).
    else if m.headerCol = "tv" and m.tvButton <> invalid and m.tvButton.visible then
        m.tvButton.SetFocus(true)
    ' The .visible gate on the admin arm is the post-demotion edge: if a later
    ' getMe round flips isAdmin false while m.headerCol still says "admin"
    ' (OnMeResponse hides the button in that branch), restoring focus to a
    ' hidden node strands it in the void - fall through to Search and resync
    ' m.headerCol instead [review roku__casualgamer M3 re-audit, CHECK32 R1].
    else if m.headerCol = "admin" and m.adminButton <> invalid and m.adminButton.visible then
        m.adminButton.SetFocus(true)
    else if m.searchButton <> invalid then
        m.searchButton.SetFocus(true)
        m.headerCol = "search"
    else if m.forYouButton <> invalid then
        m.forYouButton.SetFocus(true)
        m.headerCol = "forYou"
    else if m.favoritesButton <> invalid then
        m.favoritesButton.SetFocus(true)
        m.headerCol = "favorites"
    end if
    m.currentRail = "search"
end sub

' [S-roku-075 phlix-roku-087] Spatial-nav resync. Roku's built-in focus search
' can move the cursor without any of this file's key handlers ever running,
' which left the m.currentRail / m.headerCol bookkeeping lagging reality by a
' jump. The observer registered in Init fires on EVERY focus movement - ours
' or the platform's - and restamps the caches from where focus actually sits,
' making the bookkeeping non-stale by construction (the repo's anti-stale-cache
' stance, taken through the observer arm the acceptance allows). The judgment
' is the pure ZoneStampForId below, headless-pinned; this sub is only the
' descent and the sink.
sub OnTopFocusedChild(event as Object)
    node = DeepestFocusedNode(m.top.focusedChild)
    stamp = ZoneStampForId(node)
    if stamp = invalid then return
    m.currentRail = stamp.rail
    if stamp.headerCol <> invalid then m.headerCol = stamp.headerCol
end sub

' Walk the focus chain to the node the remote is really standing on. A Scene's
' focusedChild names its DIRECT child in the chain (the header Rectangle when a
' header button holds focus), so the last link is the focusable leaf; a grid
' never goes deeper, because PosterGrid holds focus itself and manages its
' cells internally. The hop cap is a hard bail for a pathological
' self-reference - a legitimate chain is two or three deep, so 32 can never
' truncate one.
function DeepestFocusedNode(start as Object) as Object
    node = start
    if node = invalid then return invalid
    for hop = 0 to 31
        child = node.focusedChild
        if child = invalid then return node
        node = child
    end for
    return node
end function

' Pure (headless-pinned): the zone a focused node belongs to, read off the tree
' by its id - the same ids the XML ships and BuildSlotRail mints. An id outside
' the bookkeeping's vocabulary (retryButton, a dialog this scene owns, a pushed
' child scene) answers invalid: the caches describe the header and the rails
' and nothing reads them while another surface holds focus, so an unknown
' cursor must not write a lie into them. A header button carries its headerCol
' too, so a spatial move onto - say - Settings restamps BOTH halves the key
' walk writes together (CHECK29's walk law reads headerCol; leaving it stale
' would resume the walk from the wrong column).
function ZoneStampForId(node as Object) as Object
    if node = invalid then return invalid
    id = node.id
    if id = "continueGrid" then return { rail: "continue" }
    if id = "upNextGrid" then return { rail: "upnext" }
    if id = "mostWatchedGrid" then return { rail: "mostwatched" }
    if id = "recentlyAddedGrid" then return { rail: "recentlyadded" }
    if id = "libraryGrid" then return { rail: "library" }
    if id = "searchButton" then return { rail: "search", headerCol: "search" }
    if id = "forYouButton" then return { rail: "search", headerCol: "forYou" }
    if id = "favoritesButton" then return { rail: "search", headerCol: "favorites" }
    if id = "collectionsButton" then return { rail: "search", headerCol: "collections" }
    if id = "playlistsButton" then return { rail: "search", headerCol: "playlists" }
    if id = "settingsButton" then return { rail: "search", headerCol: "settings" }
    if id = "tvButton" then return { rail: "search", headerCol: "tv" }
    if id = "adminButton" then return { rail: "search", headerCol: "admin" }
    return invalid
end function

' requestClose contract (docs/navigation.md): the OBSERVING parent removes the
' child scene that raised the signal and takes focus back — the Home-level
' mirror of PhlixApp.PopScreen (which only manages stack-pushed deep-link
' screens). The previous one-line bubble re-set HomeScene's own requestClose:
' a field HomeScene.xml does not declare and PhlixApp.ShowHome does not
' observe, so the signal died mid-chain and Back was a silent no-op on every
' screen opened from Home [review roku__casualgamer C1].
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
        ' Horizontal header nav: while in the "search" (header) zone, Left/Right
        ' walk the header buttons in visual x-order (Search <-> For You <->
        ' Favorites <-> Collections <-> Settings <-> Live TV <-> Admin), stopping
        ' at the ends (never wrapping). Settings reaches every user, not just
        ' admins — the era chain skipped it, and because these steps return
        ' handled=true the platform spatial fallback never fired to rescue it
        ' [review roku__gameux C2]. The Admin entry is admin-only and is only
        ' entered when m.isAdmin; the Live TV entry is member-visible since
        ' [S-roku-012 phlix-roku-012] and is entered whenever it is SHOWN -
        ' both edges gate on the node's own .visible, so focus never lands on a
        ' hidden button whichever way the reveal has swung.
        ' The header buttons never consume left/right themselves, so they bubble.
        if key = "left" and m.currentRail = "search" then
            ' The tv step is gated on both sides (MN-3): a demotion round can
            ' flip isAdmin false WHILE the user stands on adminButton, and an
            ' ungated left step would move that stranded focus from one hidden
            ' node to another. Failing the gate leaves the key unhandled - the
            ' same posture CHECK29 R4's gated right step into admin already
            ' ships toward.
            if m.headerCol = "admin" and m.tvButton <> invalid and m.tvButton.visible then
                m.tvButton.SetFocus(true)
                m.headerCol = "tv"
                handled = true
            else if m.headerCol = "tv" and m.settingsButton <> invalid then
                m.settingsButton.SetFocus(true)
                m.headerCol = "settings"
                handled = true
            else if m.headerCol = "settings" and m.playlistsButton <> invalid then
                m.playlistsButton.SetFocus(true)
                m.headerCol = "playlists"
                handled = true
            else if m.headerCol = "playlists" and m.collectionsButton <> invalid then
                m.collectionsButton.SetFocus(true)
                m.headerCol = "collections"
                handled = true
            else if m.headerCol = "collections" and m.favoritesButton <> invalid then
                m.favoritesButton.SetFocus(true)
                m.headerCol = "favorites"
                handled = true
            else if m.headerCol = "favorites" and m.forYouButton <> invalid then
                m.forYouButton.SetFocus(true)
                m.headerCol = "forYou"
                handled = true
            else if m.headerCol = "forYou" and m.searchButton <> invalid then
                m.searchButton.SetFocus(true)
                m.headerCol = "search"
                handled = true
            end if
        else if key = "right" and m.currentRail = "search" then
            if m.headerCol = "search" and m.forYouButton <> invalid then
                m.forYouButton.SetFocus(true)
                m.headerCol = "forYou"
                handled = true
            else if m.headerCol = "forYou" and m.favoritesButton <> invalid then
                m.favoritesButton.SetFocus(true)
                m.headerCol = "favorites"
                handled = true
            else if m.headerCol = "favorites" and m.collectionsButton <> invalid then
                m.collectionsButton.SetFocus(true)
                m.headerCol = "collections"
                handled = true
            else if m.headerCol = "collections" and m.playlistsButton <> invalid then
                m.playlistsButton.SetFocus(true)
                m.headerCol = "playlists"
                handled = true
            else if m.headerCol = "playlists" and m.settingsButton <> invalid then
                m.settingsButton.SetFocus(true)
                m.headerCol = "settings"
                handled = true
            else if m.headerCol = "settings" and m.tvButton <> invalid and m.tvButton.visible then
                m.tvButton.SetFocus(true)
                m.headerCol = "tv"
                handled = true
            else if m.headerCol = "tv" and m.isAdmin and m.adminButton <> invalid then
                m.adminButton.SetFocus(true)
                m.headerCol = "admin"
                handled = true
            end if
        else if key = "down" then
            ' 4-zone vertical chain: search (top) <-> the rail slot (continue,
            ' else upnext, else none - both rails share one slot and at most
            ' one is visible, review M6) <-> library (bottom). Focus
            ' switching relies on PosterGrid/Button key bubbling: the header
            ' buttons never consume "down", the single-row continueGrid and
            ' upNextGrid never consume "up"/"down", and a multi-row
            ' libraryGrid never consumes "up" on its top row, so they bubble.
            if m.currentRail = "search" then
                if m.continueGrid.visible then
                    m.continueGrid.SetFocus(true)
                    m.currentRail = "continue"
                else if m.upNextGrid <> invalid and m.upNextGrid.visible then
                    m.upNextGrid.SetFocus(true)
                    m.currentRail = "upnext"
                else if m.mostWatchedGrid <> invalid and m.mostWatchedGrid.visible then
                    m.mostWatchedGrid.SetFocus(true)
                    m.currentRail = "mostwatched"
                else if m.recentlyAddedGrid <> invalid and m.recentlyAddedGrid.visible then
                    m.recentlyAddedGrid.SetFocus(true)
                    m.currentRail = "recentlyadded"
                else
                    m.libraryGrid.SetFocus(true)
                    m.currentRail = "library"
                end if
                handled = true
            else if m.currentRail = "continue" then
                m.libraryGrid.SetFocus(true)
                m.currentRail = "library"
                handled = true
            else if m.currentRail = "upnext" then
                m.libraryGrid.SetFocus(true)
                m.currentRail = "library"
                handled = true
            else if m.currentRail = "mostwatched" then
                m.libraryGrid.SetFocus(true)
                m.currentRail = "library"
                handled = true
            else if m.currentRail = "recentlyadded" then
                m.libraryGrid.SetFocus(true)
                m.currentRail = "library"
                handled = true
            end if
        else if key = "up" then
            if m.currentRail = "library" then
                if m.continueGrid.visible then
                    m.continueGrid.SetFocus(true)
                    m.currentRail = "continue"
                else if m.upNextGrid <> invalid and m.upNextGrid.visible then
                    m.upNextGrid.SetFocus(true)
                    m.currentRail = "upnext"
                else if m.mostWatchedGrid <> invalid and m.mostWatchedGrid.visible then
                    m.mostWatchedGrid.SetFocus(true)
                    m.currentRail = "mostwatched"
                else if m.recentlyAddedGrid <> invalid and m.recentlyAddedGrid.visible then
                    m.recentlyAddedGrid.SetFocus(true)
                    m.currentRail = "recentlyadded"
                else
                    FocusHeaderZone()
                end if
                handled = true
            else if m.currentRail = "continue" then
                FocusHeaderZone()
                handled = true
            else if m.currentRail = "upnext" then
                FocusHeaderZone()
                handled = true
            else if m.currentRail = "mostwatched" then
                FocusHeaderZone()
                handled = true
            else if m.currentRail = "recentlyadded" then
                FocusHeaderZone()
                handled = true
            end if
        else if key = "options" then
            ' [S-roku-059 phlix-roku-068] The (*) key over a Continue Watching
            ' row opens the dismissal menu — the Roku convention the finding
            ' names, and the arm DetailScene already ships for its own
            ' options menu. Claimed ONLY while that rail holds focus: every
            ' other surface leaves the key unhandled, because an inert (*) is
            ' honest and a dialog on the wrong rail is the dead-end chrome
            ' CHECK47's trap era is named for. Back is never touched here —
            ' the dialog's own wasClosed handler (Utilities.brs OnDialogClosed)
            ' closes it and restores focus to the row it came from.
            if m.currentRail = "continue" then
                ShowContinueOptions()
                handled = true
            end if
        else if (key = "right" or key = "left") and IsSlotRailFocus() then
            ' [S-roku-44] slot carousel: a rail grid consumes LEFT/RIGHT only
            ' while it can move its selection, so at the horizontal edge the
            ' key bubbles (the very law the down/up chain already rides). The
            ' bubbled edge key cycles to the next populated rail.
            nxt = NextSlotRail(m.currentRail, key = "right")
            if nxt <> "" then
                ShowSlotRail(nxt)
                handled = true
            end if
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
    n = m.top.findNode("searchButton")
    if n <> invalid then n.text = Translate("common_search")
    n = m.top.findNode("forYouButton")
    if n <> invalid then n.text = Translate("common_for_you")
    n = m.top.findNode("favoritesButton")
    if n <> invalid then n.text = Translate("common_favorites")
    n = m.top.findNode("collectionsButton")
    if n <> invalid then n.text = Translate("common_collections")
    n = m.top.findNode("playlistsButton")
    if n <> invalid then n.text = Translate("common_playlists")
    n = m.top.findNode("settingsButton")
    if n <> invalid then n.text = Translate("common_settings")
    n = m.top.findNode("adminButton")
    if n <> invalid then n.text = Translate("common_admin")
    n = m.top.findNode("tvButton")
    if n <> invalid then n.text = Translate("common_live_tv")
    n = m.top.findNode("continueLabel")
    if n <> invalid then n.text = Translate("home_continue_watching")
    n = m.top.findNode("upNextLabel")
    if n <> invalid then n.text = Translate("common_up_next")
    n = m.top.findNode("libraryLabel")
    if n <> invalid then n.text = Translate("common_libraries")
    n = m.top.findNode("descriptionLabel")
    if n <> invalid then n.text = Translate("home_select_library")
    n = m.top.findNode("loadingLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("retryButton")
    if n <> invalid then n.text = Translate("common_retry")
    ' MJ-13: the rails themselves carry the spoken label of the heading
    ' they already render — same catalog keys, mirrored, never minted.
    n = m.top.findNode("continueGrid")
    if n <> invalid then n.accessibleLabel = Translate("home_continue_watching")
    n = m.top.findNode("upNextGrid")
    if n <> invalid then n.accessibleLabel = Translate("common_up_next")
    n = m.top.findNode("libraryGrid")
    if n <> invalid then n.accessibleLabel = Translate("common_libraries")
    ' [S-roku-44] code-created rails: same law (findNode reaches the appended
    ' nodes; the MJ-13 mirror keeps spoken and visible labels identical).
    n = m.top.findNode("mostWatchedLabel")
    if n <> invalid then n.text = Translate("home_most_watched")
    n = m.top.findNode("recentlyAddedLabel")
    if n <> invalid then n.text = Translate("home_recently_added")
    n = m.top.findNode("mostWatchedGrid")
    if n <> invalid then n.accessibleLabel = Translate("home_most_watched")
    n = m.top.findNode("recentlyAddedGrid")
    if n <> invalid then n.accessibleLabel = Translate("home_recently_added")
end sub
