' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/DashboardScene.brs

' copyright 2026 Joe Huss
'

'
' Read-only admin dashboard: five serialized admin reads (now-playing -> storage
' -> activity -> top-media -> top-users) through ONE ApiTask, rendered into a
' single combined LabelList of
' section-header rows + data rows. Mirrors CollectionsScene/MusicScene's ApiTask +
' OnApiResponse + SetStatus + Teardown idiom. AdminScene self-creates + focuses
' this scene (only when the user is_admin), so it has NO <interface>.
'
' All /admin/* reads require is_admin+active (AdminMiddleware -> 401/403). A 403
' returns an {error,code} body (resp.ok=true but no .data key); a cleared-token 401
' yields invalid. Either way ExtractData yields INVALID - never [] - and the
' section renders localized failure copy + a focusable Retry button instead of
' the honest-empty "(none)" row [review roku__gameux M6]. "You have nothing" and
' "the fetch failed" are distinguishable states here. Selection is a no-op
' (read-only rows).
'
' Numeric JSON fields (progress_percent, item_count) are coerced via str(Int(...))
' - NEVER compared with "" (Integer<>String raises a runtime type-mismatch).
' String fields (formatted_total, occurred_at, username, ...) are used directly,
' each guarded with DoesExist + invalid.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Single combined read-only list.
    m.dashboardList = m.top.FindNode("dashboardList")
    if m.dashboardList <> invalid then
        ' Read-only: only itemFocused is observed (no itemSelected handler - rows
        ' are not individually actionable).
        m.dashboardList.ObserveField("itemFocused", "OnRowFocused")
        m.dashboardList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Recovery control (M-ROKU-21): hidden until a read fails, then revealed +
    ' focused - the M16 boot-retry idiom (Check 47), a pressable control rather
    ' than prose.
    m.retryButton = m.top.FindNode("retryButton")
    if m.retryButton <> invalid then
        m.retryButton.ObserveField("buttonSelected", "OnRetryPressed")
    end if

    ' Route all data access through a SINGLE observed ApiTask node (off the render
    ' thread). The five reads are serialized strictly: each fires the next from
    ' OnApiResponse, so two control="run" are never outstanding at once.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    StartLoadChain()
end sub

' Boot AND retry share one entry point: clear every section value + failure
' flag, retract the recovery control, and fire the first read. Extracting it is
' what makes the Retry button honest - pressing it re-runs the very chain that
' booted the scene [review roku__gameux M6].
sub StartLoadChain()
    m.nowPlaying = []
    m.storage = []
    m.activity = []
    m.topMedia = []
    m.topUsers = []
    m.nowPlayingFailed = false
    m.storageFailed = false
    m.activityFailed = false
    m.topMediaFailed = false
    m.topUsersFailed = false

    if m.retryButton <> invalid then m.retryButton.visible = false
    SetStatus(Translate("common_loading"))

    ' Fire the FIRST read of the serialized chain: each read fires the next from
    ' OnApiResponse, so two control="run" are never outstanding at once (the
    ' same boot shape the Retry press replays).
    m.apiTask.request = { op: "getAdminNowPlaying" }
    m.apiTask.control = "run"
end sub

' OK press on the revealed Retry control: restart the whole serialized chain.
sub OnRetryPressed(event as Object)
    StartLoadChain()
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getAdminNowPlaying" then
        data = ExtractData(resp)
        m.nowPlayingFailed = (data = invalid)
        if data = invalid then
            m.nowPlaying = []
        else
            m.nowPlaying = data
        end if
        m.apiTask.request = { op: "getAdminStorage" }
        m.apiTask.control = "run"
    else if resp.op = "getAdminStorage" then
        data = ExtractData(resp)
        m.storageFailed = (data = invalid)
        if data = invalid then
            m.storage = []
        else
            m.storage = data
        end if
        m.apiTask.request = { op: "getAdminActivity", limit: 20 }
        m.apiTask.control = "run"
    else if resp.op = "getAdminActivity" then
        data = ExtractData(resp)
        m.activityFailed = (data = invalid)
        if data = invalid then
            m.activity = []
        else
            m.activity = data
        end if
        ' serialized chain - one op at a time: never two control="run" outstanding.
        m.apiTask.request = { op: "getAdminTopMedia", limit: 10 }
        m.apiTask.control = "run"
    else if resp.op = "getAdminTopMedia" then
        data = ExtractData(resp)
        m.topMediaFailed = (data = invalid)
        if data = invalid then
            m.topMedia = []
        else
            m.topMedia = data
        end if
        ' serialized chain - one op at a time: never two control="run" outstanding.
        m.apiTask.request = { op: "getAdminTopUsers", limit: 10 }
        m.apiTask.control = "run"
    else if resp.op = "getAdminTopUsers" then
        data = ExtractData(resp)
        m.topUsersFailed = (data = invalid)
        if data = invalid then
            m.topUsers = []
        else
            m.topUsers = data
        end if
        RenderDashboard()
    end if
end sub

' Pull the `.data` array out of an admin envelope ({success,data,count}). Returns
' resp.data.data ONLY when present and an roArray - an honest empty [] means "no
' rows". Every failure (invalid resp / !ok / 401 / 403 shape / malformed body)
' yields INVALID, never []: RenderDashboard must be able to tell "you have
' nothing" from "the fetch failed" [review roku__gameux M6]. Never raises.
function ExtractData(resp as Object) as Object
    if resp = invalid then return invalid
    if not resp.ok then return invalid
    if resp.data = invalid then return invalid
    if resp.data.data = invalid then return invalid
    if type(resp.data.data) <> "roArray" then return invalid
    return resp.data.data
end function

' Build ONE ContentNode: each section header is always emitted, followed by its
' data rows, a localized failure row when that read FAILED, or a single "(none)"
' row only when the section is honestly empty. Any failure additionally swaps
' the status copy and reveals the focusable Retry control.
sub RenderDashboard()
    content = CreateObject("roSGNode", "ContentNode")

    ' --- Now Playing ---
    content.AddChild({ title: Translate("dashboard_header_now_playing") })
    if m.nowPlayingFailed then
        content.AddChild({ title: Translate("dashboard_failed_row") })
    else if m.nowPlaying.Count() = 0 then
        content.AddChild({ title: Translate("dashboard_none") })
    else
        for each row in m.nowPlaying
            if row <> invalid then
                content.AddChild({ title: NowPlayingCaption(row) })
            end if
        end for
    end if

    ' --- Storage ---
    content.AddChild({ title: Translate("dashboard_header_storage") })
    if m.storageFailed then
        content.AddChild({ title: Translate("dashboard_failed_row") })
    else if m.storage.Count() = 0 then
        content.AddChild({ title: Translate("dashboard_none") })
    else
        for each row in m.storage
            if row <> invalid then
                content.AddChild({ title: StorageCaption(row) })
            end if
        end for
    end if

    ' --- Recent Activity ---
    content.AddChild({ title: Translate("dashboard_header_recent_activity") })
    if m.activityFailed then
        content.AddChild({ title: Translate("dashboard_failed_row") })
    else if m.activity.Count() = 0 then
        content.AddChild({ title: Translate("dashboard_none") })
    else
        for each row in m.activity
            if row <> invalid then
                content.AddChild({ title: ActivityCaption(row) })
            end if
        end for
    end if

    ' --- Top Media ---
    content.AddChild({ title: Translate("dashboard_header_top_media") })
    if m.topMediaFailed then
        content.AddChild({ title: Translate("dashboard_failed_row") })
    else if m.topMedia.Count() = 0 then
        content.AddChild({ title: Translate("dashboard_none") })
    else
        for each row in m.topMedia
            if row <> invalid then
                content.AddChild({ title: TopMediaCaption(row) })
            end if
        end for
    end if

    ' --- Top Users ---
    content.AddChild({ title: Translate("dashboard_header_top_users") })
    if m.topUsersFailed then
        content.AddChild({ title: Translate("dashboard_failed_row") })
    else if m.topUsers.Count() = 0 then
        content.AddChild({ title: Translate("dashboard_none") })
    else
        for each row in m.topUsers
            if row <> invalid then
                content.AddChild({ title: TopUsersCaption(row) })
            end if
        end for
    end if

    if m.dashboardList <> invalid then m.dashboardList.content = content

    if m.nowPlayingFailed or m.storageFailed or m.activityFailed or m.topMediaFailed or m.topUsersFailed then
        SetStatus(Translate("dashboard_failed_status"))
        if m.retryButton <> invalid then
            m.retryButton.visible = true
            m.retryButton.SetFocus(true)
        end if
    else
        SetStatus(Translate("dashboard_admin_data"))
    end if
end sub

' "<username> — <media_title> (<progress_percent>%)". progress_percent is numeric
' -> str(Int(...)); username/media_title are Strings (guarded).
function NowPlayingCaption(row as Object) as String
    if row = invalid then return ""

    username = ""
    if row.DoesExist("username") and row.username <> invalid then username = row.username
    title = ""
    if row.DoesExist("media_title") and row.media_title <> invalid then title = row.media_title

    caption = username
    if title <> "" then
        if caption <> "" then
            caption = caption + " — " + title
        else
            caption = title
        end if
    end if

    if row.DoesExist("progress_percent") and row.progress_percent <> invalid then
        caption = caption + " (" + str(Int(row.progress_percent)).trim() + "%)"
    end if

    return caption
end function

' "<media_type>: <item_count> items, <formatted_total>". item_count is numeric ->
' str(Int(...)); media_type/formatted_total are Strings (guarded). formatted_total
' is a server-preformatted string -> used directly.
function StorageCaption(row as Object) as String
    if row = invalid then return ""

    mediaType = ""
    if row.DoesExist("media_type") and row.media_type <> invalid then mediaType = row.media_type

    countStr = "0"
    if row.DoesExist("item_count") and row.item_count <> invalid then countStr = str(Int(row.item_count)).trim()

    caption = mediaType + ": " + countStr + " items"

    if row.DoesExist("formatted_total") and row.formatted_total <> invalid and row.formatted_total <> "" then
        caption = caption + ", " + row.formatted_total
    end if

    return caption
end function

' "<occurred_at>  <username>  <event_type>". All three are Strings (guarded); the
' `details` sub-object is intentionally NOT read in F11a (shape varies by category).
function ActivityCaption(row as Object) as String
    if row = invalid then return ""

    parts = []
    if row.DoesExist("occurred_at") and row.occurred_at <> invalid and row.occurred_at <> "" then
        parts.Push(row.occurred_at)
    end if
    if row.DoesExist("username") and row.username <> invalid and row.username <> "" then
        parts.Push(row.username)
    end if
    if row.DoesExist("event_type") and row.event_type <> invalid and row.event_type <> "" then
        parts.Push(row.event_type)
    end if

    return JoinStrings(parts, "  ")
end function

' "<count> play" / "<count> plays", localized via the dashboard row keys. The
' shape mirrors the console client's dashboard tiles (AdminDashboardScreen
' renders 'label — N plays' for both leaderboards), so the TV row matches the
' sibling presentation instead of inventing a third.
function PlaysLabel(count as Integer) as String
    if count = 1 then
        return str(count).trim() + " " + Translate("dashboard_row_play")
    end if
    return str(count).trim() + " " + Translate("dashboard_row_plays")
end function

' "<title> — <play_count> plays" (top-media rows: media_item_id, title, type,
' poster_url, play_count, total_duration; only title + play_count carry here,
' per the finding's caption shape). play_count is numeric -> str(Int(...));
' title is a String (guarded). Never raises.
function TopMediaCaption(row as Object) as String
    if row = invalid then return ""

    parts = []
    if row.DoesExist("title") and row.title <> invalid and row.title <> "" then
        parts.Push(row.title)
    end if
    if row.DoesExist("play_count") and row.play_count <> invalid then
        parts.Push(PlaysLabel(Int(row.play_count)))
    end if

    return JoinStrings(parts, " — ")
end function

' "<username> — <play_count> plays" (top-users rows: user_id, username,
' total_watch_time, play_count, avatar_url; the activity metric shown is
' play_count, the same field the console leaderboard renders; total_watch_time
' is raw seconds and is left un-summarized rather than given a fabricated
' unit format). play_count is numeric -> str(Int(...)); username is a String
' (guarded). Never raises.
function TopUsersCaption(row as Object) as String
    if row = invalid then return ""

    parts = []
    if row.DoesExist("username") and row.username <> invalid and row.username <> "" then
        parts.Push(row.username)
    end if
    if row.DoesExist("play_count") and row.play_count <> invalid then
        parts.Push(PlaysLabel(Int(row.play_count)))
    end if

    return JoinStrings(parts, " — ")
end function

sub OnRowFocused(event as Object)
    ' Read-only: rows are not individually meaningful. Index-guarded no-op (leave
    ' the status label as-is).
    index = event.getData()
    if index = invalid then return
end sub

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.dashboardList <> invalid then m.dashboardList.UnObserveField("itemFocused")
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
    if m.retryButton <> invalid then m.retryButton.UnObserveField("buttonSelected")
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
    if n <> invalid then n.text = Translate("common_dashboard")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("retryButton")
    if n <> invalid then n.text = Translate("common_retry")
end sub
