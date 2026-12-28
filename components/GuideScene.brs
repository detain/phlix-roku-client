'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/GuideScene.brs

' copyright 2026 Joe Huss
'

'
' TV Guide list: a one-shot LabelList of upcoming live-TV programs. Uses
' ListTask (extends Task) which fetches AND builds the ContentNode on its own
' thread — the scene receives a ready-to-assign ContentNode plus the raw
' programs array for navigation. This keeps the render thread free.
'
' Data flow:
'   Init() -> ListTask.op = "getGuide" : ListTask.control = "run"
'   ListTask (task thread) -> api.getGuide() + ContentNode build
'   ListTask.content -> OnGuideContent() -> programList.content = content
'   ListTask.items -> OnGuidePrograms() -> m.items = programs
'   ListTask.ok -> OnGuideOk() -> SetStatus("")
'
' [S-roku-39 phlix-roku-073] Selecting a row opens the record dialog: a
' program window schedules a recording (POST /api/v1/admin/livetv/recordings,
' manifest-present) and, when the row carries a series_id, the same dialog
' offers a series rule (POST /api/v1/admin/livetv/series-rules). The programs
' themselves are NOT playable - the guide carries no media_item_id. All
' body/judgement maths lives in source/lib/LiveTvLaws.brs; the verdict lands
' in the status label (Translate keys, all seven catalogs).
'
' ROUTE POSTURE [S-roku-012 phlix-roku-012]: the WRITE routes above ride the
' admin group because that is what the server enforces — phlix-server's
' loadLiveTvAdminRoutes registers every livetv mutation behind
' AdminMiddleware, and its member group (loadLiveTvMemberRoutes) carries READS
' ONLY (no POST/DELETE at all). Rotating a write to a member path would put
' this client on the wire against a route the server does not register, so the
' admin URIs are the honest mirror and a member who schedules meets the server's
' own 403 refusal envelope, reported through the failure copy this scene already
' ships. Reaching THIS scene is no longer admin-gated: the Home Live TV hop
' reveals it to every signed-in profile (the ratified member posture), and
' entitlement is the server's answer at the route, never a client-side flag.
' AdminScene still self-creates + focuses this scene as the longer route for
' admins, so it has NO <interface>.

 sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list of programs.
    m.programList = m.top.FindNode("programList")
    if m.programList <> invalid then
        m.programList.ObserveField("itemSelected", "OnRowSelected")
        m.programList.ObserveField("itemFocused", "OnRowFocused")
        m.programList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ListTask node (off the render thread).
    ' ListTask fetches AND builds the ContentNode on its own thread, then
    ' ships the ready-to-assign content + raw programs array to this scene.
    m.guideTask = CreateObject("roSGNode", "ListTask")
    m.guideTask.ObserveField("content", "OnGuideContent")
    m.guideTask.ObserveField("items", "OnGuidePrograms")
    m.guideTask.ObserveField("ok", "OnGuideOk")

    m.items = []

    ' [S-roku-39 phlix-roku-073] The record dialog arms createLiveTvRecording/
    ' createLiveTvSeriesRule through this serialized task - one op at a time,
    ' guarded by m.pendingOp exactly like LiveTvScene's stream resolution.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)
    m.pendingOp = invalid
    m.pendingAction = invalid

    SetStatus(Translate("common_loading"))

    ' One-shot load on Init (no query params = upcoming across all channels).
    m.guideTask.op = "getGuide"
    m.guideTask.control = "run"
end sub

' ContentNode is ready — assign directly to the LabelList.
sub OnGuideContent(event as Object)
    content = event.getData()
    if m.programList <> invalid then
        m.programList.content = content
    end if
end sub

' Raw programs array arrived — store for navigation (itemFocused uses it).
sub OnGuidePrograms(event as Object)
    m.items = event.getData()
end sub

' Success flag arrived — update status text.
sub OnGuideOk(event as Object)
    ok = event.getData()
    if ok then
        if m.items.Count() = 0 then
            SetStatus(Translate("guide_no_programs"))
        else
            SetStatus("")
        end if
    else
        ' Guide load failed -> Live TV not configured or unavailable
        ' (routes 404, or a non-admin 403/JSON {error} body).
        SetStatus(Translate("livetv_unavailable"))
    end if
end sub

' Caption for a program row: "<M/D H:MM>  <title>". start_time is a UNIX-seconds
' INTEGER -> guard DoesExist + invalid only (NEVER an Integer<>String compare),
' then hand to FormatUnixTime (which guards <=0). title guards DoesExist + invalid
' + "". If no time, just the title; if no title, just the time.
function ProgramRowCaption(program as Object) as String
    if program = invalid then return ""

    timeText = ""
    if program.DoesExist("start_time") and program.start_time <> invalid then
        timeText = FormatUnixTime(program.start_time)
    end if

    title = ""
    if program.DoesExist("title") and program.title <> invalid and program.title <> "" then
        title = program.title
    end if

    if timeText <> "" and title <> "" then return timeText + "  " + title
    if timeText <> "" then return timeText
    return title
end function

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.items.Count() then return

    program = m.items[index]
    if program = invalid then return

    SetStatus(ProgramRowCaption(program))
end sub

' [S-roku-39 phlix-roku-073] Row select opens the record dialog: Record this
' program arms createLiveTvRecording with the row's own channel + window;
' Record the series arms createLiveTvSeriesRule when the row carries a
' series_id. Bodies are built (or refused) purely in LiveTvLaws; an
' inadmissible row never reaches the wire. A select while an op is in flight
' is ignored (one op at a time).
sub OnRowSelected(event as Object)
    if m.pendingOp <> invalid then return
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.items.Count() then return

    program = m.items[index]
    if program = invalid then return

    m.pendingAction = {
        rec: LiveTvRecordingBody(program)
        rule: LiveTvSeriesRuleBody(program)
    }
    buttons = [Translate("guide_record"), Translate("guide_record_series"), Translate("common_cancel")]
    ShowErrorDialog(m.top, Translate("guide_actions_title"), ProgramRowCaption(program), buttons, OnRecordActionChoice)
end sub

' Dialog callback: 0 = record this program, 1 = record the series, 2 = cancel.
' An invalid body means the row shape was inadmissible (no channel id, no
' window, missing series id) - honest status, zero wire. The op lands in
' m.pendingOp so OnApiResponse can classify the verdict by the SAME op.
sub OnRecordActionChoice(index as Integer)
    pa = m.pendingAction
    m.pendingAction = invalid
    if pa = invalid then return

    if index = 0 then
        if pa.rec = invalid then
            SetStatus(Translate("guide_record_failed"))
            return
        end if
        m.pendingOp = { op: "createLiveTvRecording" }
        SetStatus(Translate("common_loading"))
        m.apiTask.request = { op: "createLiveTvRecording", body: pa.rec }
        m.apiTask.control = "run"
    else if index = 1 then
        if pa.rule = invalid then
            SetStatus(Translate("guide_series_rule_failed"))
            return
        end if
        m.pendingOp = { op: "createLiveTvSeriesRule" }
        SetStatus(Translate("common_loading"))
        m.apiTask.request = { op: "createLiveTvSeriesRule", body: pa.rule }
        m.apiTask.control = "run"
    end if
end sub

' Envelope verdict ladder (the {ok, data} single-sink contract): the pending
' op names the ARM, so success/failure copy can never mix record and series
' rows. The guide's upcoming window does not change materially from either
' write, so the list is NOT re-fetched (honest - the program rows stand).
sub OnApiResponse(resp as Object)
    po = m.pendingOp
    m.pendingOp = invalid
    if po = invalid then return

    ok = resp.ok and resp.data <> invalid

    if po.op = "createLiveTvRecording" then
        if ok then
            SetStatus(Translate("guide_record_scheduled"))
        else
            SetStatus(Translate("guide_record_failed"))
        end if
    else if po.op = "createLiveTvSeriesRule" then
        if ok then
            SetStatus(Translate("guide_series_rule_added"))
        else
            SetStatus(Translate("guide_series_rule_failed"))
        end if
    end if
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.programList <> invalid then
        m.programList.UnObserveField("itemSelected")
        m.programList.UnObserveField("itemFocused")
    end if
    if m.guideTask <> invalid then
        m.guideTask.UnObserveField("content")
        m.guideTask.UnObserveField("items")
        m.guideTask.UnObserveField("ok")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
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
    if n <> invalid then n.text = Translate("common_tv_guide")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
