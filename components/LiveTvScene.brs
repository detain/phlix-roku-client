' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/LiveTvScene.brs

' copyright 2026 Joe Huss
'

'
' Live TV channels list: a one-shot LabelList of the server's live-TV channels.
' Mirrors UserAdminScene's LabelList + ApiTask + OnApiResponse idiom - the load
' fires once on Init via the `getChannels` op. Selecting a row opens the action
' dialog [S-roku-39c phlix-roku-043]: Play fires `getChannelStreamUrl` to resolve
' that channel's stream and opens a dedicated LivePlayerScene; Record now rides a
' windowed guide read and schedules the program the EPG says is airing, on that
' row's OWN window (no invented duration - see LiveTvLaws). All ops are serialized
' through ONE ApiTask guarded by m.pendingOp (mirrors LibraryAdminActionsScene),
' so two control="run" are never outstanding. AdminScene self-creates + focuses
' this scene, so it has NO <interface>.
'
' NOTE: getChannels() returns the WHOLE envelope {success,channels:[...]} (admin
' getters do not unwrap), so OnApiResponse reads resp.data.channels and checks
' resp.data.DoesExist("channels") AND type(resp.data.channels) = "roArray"; the
' key's absence = Live TV unavailable / not configured (routes 404 / non-admin).
'
' DEVICE-UNVERIFIABLE: channel playback depends on resolving a Bearer-gated 302
' to an unauthenticated tuner/HLS url (ApiClient.resolveLocation) - roUrlTransfer
' redirect-follow behavior is firmware-dependent. If resolution fails the row
' select shows a friendly status and never opens the player. See the worklog.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list of channels.
    m.channelList = m.top.FindNode("channelList")
    if m.channelList <> invalid then
        m.channelList.ObserveField("itemSelected", "OnRowSelected")
        m.channelList.ObserveField("itemFocused", "OnRowFocused")
        m.channelList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Channel list loads through a dedicated Task (off the render thread) to
    ' avoid UI blocking on large lists. ContentNode + raw channels array arrive
    ' ready-built.
    m.channelListTask = CreateObject("roSGNode", "ListTask")
    m.channelListTask.ObserveField("content", "OnChannelListContent")
    m.channelListTask.ObserveField("ok", "OnChannelListOk")

    ' ApiTask carries getChannelStreamUrl (tune) and the record-now chain
    ' (getGuideWindow -> createLiveTvRecording). One op at a time is enforced
    ' by m.pendingOp guard so a select while a request is in flight is ignored.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    ' State. m.pendingOp tracks the one outstanding op (invalid = idle) so a row
    ' select while a request is in flight is ignored. m.pendingTitle carries the
    ' display name across the getChannelStreamUrl round-trip. m.pendingAction
    ' carries the dialog choice's payload across the modal callback; m.pendingChannel
    ' carries the channel id across record-now's TWO hops (guide-window fetch ->
    ' createLiveTvRecording). [S-roku-39c phlix-roku-043]
    '
    ' [S-roku-046 phlix-roku-053] The affordance state: m.playerScene is the
    ' LIVE child handle (the re-tune target and the answer sink for INFO),
    ' m.playingIndex is the roster row ACTUALLY on screen (-1 = nothing
    ' tuned/known), m.stepTarget parks the zap's target row across the
    ' getChannelStreamUrl hop so a FAILED tune never moves the cursor, and
    ' m.infoPending routes a guide-window verdict to the player's info line
    ' instead of the record-now chain.
    m.channels = []
    m.pendingOp = invalid
    m.pendingTitle = ""
    m.pendingAction = invalid
    m.pendingChannel = ""
    m.playerScene = invalid
    m.playingIndex = -1
    m.stepTarget = -1
    m.stepChannel = ""
    m.playingChannel = ""
    m.infoPending = false

    SetStatus(Translate("common_loading"))

    ' One-shot channel list load on Init.
    m.channelListTask.op = "getChannels"
    if m.channelListTask.state = "run" then return
    m.channelListTask.control = "run"
end sub

' R2.8: Channel list loads through ListTask — this handler carries the
' tune op and the [S-roku-39c] record-now chain (windowed guide read ->
' recording create), classified by the response's op echo.
sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    ' The single outstanding op completed - clear the guard FIRST so any chained
    ' call (or a later row select) is a fresh serialized request.
    m.pendingOp = invalid

    if resp.op = "getChannelStreamUrl" then
        streamUrl = ""
        if resp.ok and resp.data <> invalid and resp.data.DoesExist("stream_url") and resp.data.stream_url <> invalid then
            streamUrl = resp.data.stream_url
        end if

        if streamUrl <> "" then
            ' [S-roku-046] The tune answered: this is the row on screen now.
            ' A tune with no known row (-1 - e.g. an old payload shape) keeps
            ' the cursor unknown rather than guessing.
            if m.stepTarget >= 0 then m.playingIndex = m.stepTarget
            m.stepTarget = -1
            ShowPlayer(streamUrl, m.pendingTitle, m.stepChannel)
            SetStatus("")
        else
            m.stepTarget = -1
            m.stepChannel = ""
            SetStatus(Translate("livetv_start_failed"))
        end if
    else if resp.op = "getGuideWindow" then
        ' [S-roku-39c phlix-roku-043] Record-now hop two: the EPG answered.
        ' The payload shape is verified through the SAME guards the channel
        ' list uses (DoesExist + roArray); a malformed answer is the honest
        ' "unavailable" verdict, never a blind POST. The airing pick re-reads
        ' the clock NOW (not at window-build time) so a slow response cannot
        ' schedule a program that ended mid-flight; nothing airing is a
        ' truthful stop with zero wire.
        programs = invalid
        if resp.ok and resp.data <> invalid and resp.data.DoesExist("programs") and type(resp.data.programs) = "roArray" then
            programs = resp.data.programs
        end if

        ' [S-roku-046 phlix-roku-053] INFO rides the SAME windowed guide read
        ' Record-now invented (LiveTvGuideWindow radius, LiveTvAiringProgram
        ' end-exclusive bracket) - the verdict is composed for the player's
        ' label and the record chain never fires. A malformed answer is the
        ' honest unavailable line; nothing airing is the honest no-program
        ' line; either way the player stays on the channel it was showing.
        if m.infoPending then
            m.infoPending = false
            if m.playerScene = invalid then return
            if programs = invalid then
                m.playerScene.ShowProgramInfo(Translate("livetv_unavailable"))
                return
            end if
            nowI = CreateObject("roDateTime").Seconds()
            airingI = LiveTvAiringProgram(programs, nowI, m.playingChannel)
            if airingI = invalid then
                m.playerScene.ShowProgramInfo(Translate("livetv_record_now_no_program"))
                return
            end if
            detail = LiveTvProgramDetailText(airingI)
            ' The belt answers "" for a row with no speakable title (the
            ' S-roku-005 class) and ShowProgramInfo reads "" as "clear the
            ' label" — so the scene speaks the honest no-program line it
            ' already ships above rather than blanking the label in silence,
            ' the guard the LiveTvProgramDetailText docblock promises.
            if detail = "" then detail = Translate("livetv_record_now_no_program")
            m.playerScene.ShowProgramInfo(detail)
            return
        end if

        if programs = invalid then
            SetStatus(Translate("livetv_unavailable"))
            return
        end if

        now = CreateObject("roDateTime").Seconds()
        airing = LiveTvAiringProgram(programs, now, m.pendingChannel)
        if airing = invalid then
            SetStatus(Translate("livetv_record_now_no_program"))
            return
        end if

        body = LiveTvRecordingBody(airing)
        if body = invalid then
            SetStatus(Translate("livetv_record_now_failed"))
            return
        end if

        m.pendingOp = "createLiveTvRecording"
        ' Chain hop two re-arms the SAME single ApiTask: the pendingOp
        ' serialization above still holds, so two control="run" are never
        ' outstanding on this screen (mirrors the Init guard on the task).
        SetStatus(Translate("common_loading"))
        m.apiTask.request = { op: "createLiveTvRecording", body: body }
        m.apiTask.control = "run"
    else if resp.op = "createLiveTvRecording" then
        ' [S-roku-39c] Terminal hop: the server either owns the scheduled row
        ' now (it blind-inserted the EPG's own window) or refused; the guide
        ' list on this screen never showed recordings, so there is nothing to
        ' re-fetch - the status copy is the whole verdict.
        if resp.ok and resp.data <> invalid then
            SetStatus(Translate("livetv_record_now_scheduled"))
        else
            SetStatus(Translate("livetv_record_now_failed"))
        end if
    end if
end sub

' R2.8: Handle async channel list load from ListTask.
' The task builds the ContentNode and ships it ready-to-assign; we only
' need to plumb it into the LabelList and update status.
sub OnChannelListContent(event as Object)
    content = event.getData()
    if content = invalid then return

    m.channels = m.channelListTask.items
    if m.channelList <> invalid then m.channelList.content = content

    if m.channelListTask.ok = true then
        if m.channels.Count() = 0 then
            SetStatus(Translate("livetv_no_channels"))
        else
            SetStatus("")
        end if
    end if
end sub

sub OnChannelListOk(event as Object)
    ok = event.getData()
    if ok = false then
        ' ok=false -> Live TV not configured or unavailable
        ' (routes 404, or a non-admin 403/JSON {error} body).
        SetStatus(Translate("livetv_unavailable"))
    end if
end sub

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

' Caption for a channel row: "<number>  <name>". number is an INTEGER -> guard
' DoesExist + invalid only (NEVER an Integer<>String compare), then stringify via
' str(Int(...)).trim(). name guards DoesExist + invalid + "". If no number, just
' the name; if no name, just the number.
function ChannelRowCaption(channel as Object) as String
    if channel = invalid then return ""

    number = ""
    if channel.DoesExist("number") and channel.number <> invalid then
        number = str(Int(channel.number)).trim()
    end if

    name = ""
    if channel.DoesExist("name") and channel.name <> invalid and channel.name <> "" then
        name = channel.name
    end if

    if number <> "" and name <> "" then return number + "  " + name
    if number <> "" then return number
    return name
end function

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.channels.Count() then return

    channel = m.channels[index]
    if channel = invalid then return

    SetStatus(ChannelRowCaption(channel))
end sub

sub OnRowSelected(event as Object)
    ' [S-roku-39c phlix-roku-043] One op at a time: a select while a tune or a
    ' record-now chain is in flight is ignored (mirrors GuideScene's guard).
    if m.pendingOp <> invalid then return

    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.channels.Count() then return

    channel = m.channels[index]
    if channel = invalid then return

    ' id is the channel UUID (== channel_id) -> the /stream path segment.
    id = ""
    if channel.DoesExist("id") and channel.id <> invalid and channel.id <> "" then
        id = channel.id
    else if channel.DoesExist("channel_id") and channel.channel_id <> invalid and channel.channel_id <> "" then
        id = channel.channel_id
    end if

    name = ChannelRowCaption(channel)

    ' [S-roku-39c phlix-roku-043] Selecting a channel now opens the action
    ' dialog (Play / Record now / Cancel) - the GuideScene dialog idiom.
    ' Play is the untouched S-roku-39 tune path; Record now rides the
    ' LiveTvLaws airing chain (zero invented duration: the EPG row's own
    ' window schedules it, or nothing airs and the scene says so).
    if id = "" then return
    ' [S-roku-046 phlix-roku-053] The row index rides the payload so the
    ' tune's success arm can stamp m.playingIndex - the zap cursor. Without
    ' it the player would know a channel was on screen but not which row of
    ' the roster it was, and a step from an unknown row must refuse.
    m.pendingAction = { channelId: id, title: name, index: index }
    buttons = [Translate("common_play"), Translate("livetv_record_now"), Translate("common_cancel")]
    ShowErrorDialog(m.top, Translate("livetv_actions_title"), name, buttons, OnLiveTvActionChoice)
end sub

' [S-roku-39c phlix-roku-043] Dialog choice: 0 Play (S-roku-39 chain), 1 Record
' now, 2 Cancel (no arm - the dialog closing is the answer). Payload cleared
' first so a late second callback can never double-fire an op.
sub OnLiveTvActionChoice(index as Integer)
    pa = m.pendingAction
    m.pendingAction = invalid
    if pa = invalid then return

    if index = 0 then
        PlayChannel(pa.channelId, pa.title, pa.index)
    else if index = 1 then
        RecordNow(pa.channelId)
    end if
end sub

' Resolve + tune a channel (serialized, guarded). A select while an op is in
' flight is ignored (one op at a time - never two control="run"). The display
' title is parked on m.pendingTitle for the getChannelStreamUrl round-trip.
sub PlayChannel(channelId as String, title as String, index as Integer)
    if m.pendingOp <> invalid then return
    if channelId = "" then return

    m.pendingOp = "getChannelStreamUrl"
    m.pendingTitle = title
    ' [S-roku-046] The row this tune was asked for. The success arm moves it
    ' onto m.playingIndex; a failure leaves the cursor where it was, because
    ' the screen still shows the old channel.
    m.stepTarget = index
    ' [S-roku-046] And its id: the success arm hands it to the player so INFO
    ' asks the guide about the channel ON SCREEN, never about whatever id a
    ' previous record-now hop left parked.
    m.stepChannel = channelId
    SetStatus(Translate("livetv_tuning"))
    m.apiTask.request = { op: "getChannelStreamUrl", channelId: channelId }
    m.apiTask.control = "run"
end sub

' [S-roku-39c phlix-roku-043] Record-now, hop one: ask the SERVER what this
' channel's EPG says around this second (windowed guide read, never cached -
' an airing verdict must not ride a stale TTL window). The LiveTvGuideWindow
' radius is a QUERY bound, never a recording duration: S-roku-39 deferred
' this arm precisely because the server derives NO length (createRecording
' 400s without an explicit window and blind-inserts whatever it is given),
' and inventing one TV-side was policy invention. The answer comes back and
' LiveTvAiringProgram picks the row whose own start/end brackets now - that
' row's real window rides the POST. Nothing airing -> honest status, zero
' wire. A window-law refusal (bad clock) reports as a failed schedule.
sub RecordNow(channelId as String)
    if m.pendingOp <> invalid then return
    if channelId = "" then return

    now = CreateObject("roDateTime").Seconds()
    window = LiveTvGuideWindow(now)
    if window = invalid then
        SetStatus(Translate("livetv_record_now_failed"))
        return
    end if

    m.pendingOp = "getGuideWindow"
    m.pendingChannel = channelId
    m.infoPending = false
    SetStatus(Translate("common_loading"))
    m.apiTask.request = { op: "getGuideWindow", channelId: channelId, from: window.from, to: window.to }
    m.apiTask.control = "run"
end sub

' Open (or re-tune) the dedicated live player with the resolved
' (unauthenticated) stream url. Coerce an invalid title to "" before crossing
' the interface (LoadStream is typed String). [S-roku-046 phlix-roku-053]
' The player is created ONCE and held by handle: a channel step re-arms the
' SAME node through its declared LoadStream interface rather than stacking a
' second Scene - the SettingsScene.ShowProfiles live-handle idiom. The two
' affordance fields are observed here (the player only ever RAISES them; the
' key handler that arms them lives in the player's own file), and the
' requestClose observation is untouched.
sub ShowPlayer(streamUrl as String, title as String, channelId as String)
    name = title
    if name = invalid then name = ""

    if m.playerScene = invalid then
        scene = CreateObject("roSGNode", "LivePlayerScene")
        m.top.Append(scene)
        scene.ObserveField("requestClose", "OnChildRequestClose")
        scene.ObserveField("requestChannelStep", "OnPlayerStepRequest")
        scene.ObserveField("requestProgramInfo", "OnPlayerInfoRequest")
        m.playerScene = scene
    end if

    m.playerScene.LoadStream(streamUrl, name)
    ' The id of the row ON SCREEN is what INFO queries the guide about. It is
    ' its own custody (m.playingChannel), NOT the record-now chain's
    ' m.pendingChannel: an info press must never read a channel the viewer
    ' only selected for recording.
    m.playingChannel = channelId
end sub

' [S-roku-046 phlix-roku-053] A channel step raised by the player. The zap
' arithmetic is LivePlayerChannelStep (headless-pinned): the roster index
' moves by the delta, WRAPPING at both ends, and the target row re-tunes
' through the same serialized getChannelStreamUrl hop a row select drives -
' one op at a time, so a step while a tune/record chain is in flight is
' dropped rather than queued (a queued zap is a stale channel arriving late).
' An unknown cursor (-1: the list re-loaded under the player, or a tune that
' never stamped a row) and an empty roster each step to nothing.
sub OnPlayerStepRequest(event as Object)
    delta = event.getData()
    if m.playerScene = invalid then return
    if m.pendingOp <> invalid then return

    count = m.channels.Count()
    ' `zap`, not `step`: `step` is a BrightScript reserved word (the
    ' `for ... step` clause) and bslint convicts it as an unexpected token.
    zap = LivePlayerChannelStep(m.playingIndex, delta, count)
    if zap = invalid then return
    target = zap.index

    channel = m.channels[target]
    if channel = invalid then return

    ' Same id-extraction law the row select runs: id is the channel UUID
    ' (== channel_id) -> the /stream path segment.
    id = ""
    if channel.DoesExist("id") and channel.id <> invalid and channel.id <> "" then
        id = channel.id
    else if channel.DoesExist("channel_id") and channel.channel_id <> invalid and channel.channel_id <> "" then
        id = channel.channel_id
    end if
    if id = "" then return

    PlayChannel(id, ChannelRowCaption(channel), target)
end sub

' [S-roku-046 phlix-roku-053] INFO raised by the player: ask the SERVER what
' this channel's EPG says around this second - the windowed read Record-now
' minted, never cached (an airing verdict must not ride a stale TTL window).
' The answer composes through LiveTvProgramDetailText and lands on the
' player's own status line (the verdict branch in OnApiResponse). Serialized
' like every other op on this screen (one op at a time): a press while a
' tune/record/info chain is in flight is dropped, and a player with no channel
' id on record answers nothing.
sub OnPlayerInfoRequest(event as Object)
    if m.playerScene = invalid then return
    if m.pendingOp <> invalid then return
    if m.playingChannel = "" then return

    now = CreateObject("roDateTime").Seconds()
    window = LiveTvGuideWindow(now)
    if window = invalid then
        ' The viewer pressed INFO, not Record-now, and nothing was ever
        ' scheduled: the honest verdict for an uncomputable guide window is
        ' the unavailable line this scene already speaks on the malformed
        ' answer (OnApiResponse), not the recording-failure copy.
        m.playerScene.ShowProgramInfo(Translate("livetv_unavailable"))
        return
    end if

    m.pendingOp = "getGuideWindow"
    m.infoPending = true
    m.apiTask.request = { op: "getGuideWindow", channelId: m.playingChannel, from: window.from, to: window.to }
    m.apiTask.control = "run"
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.channelList <> invalid then
        m.channelList.UnObserveField("itemSelected")
        m.channelList.UnObserveField("itemFocused")
    end if
    if m.channelListTask <> invalid then
        m.channelListTask.UnObserveField("content")
        m.channelListTask.UnObserveField("ok")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
    ' [S-roku-046] The player's affordance observers pair here too - but NOT
    ' requestClose: this scene is itself a child whose parent's removal arm
    ' may be mid-dispatch (the C03-r2/CHECK27 R6 law: never unobserve the
    ' field from an arm registered before its parent's). The player's own
    ' observers ride the same rule only on its CHILD fields, which no parent
    ' dispatch owns.
    if m.playerScene <> invalid then
        m.playerScene.UnObserveField("requestChannelStep")
        m.playerScene.UnObserveField("requestProgramInfo")
    end if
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
    ' [S-roku-046] Retire the live player handle with its child so the next
    ' row select (or a later zap) can create it again - the ShowProfiles
    ' handle-retire law. The cursor goes too: with the player gone there is
    ' no channel on screen to step from.
    if child = m.playerScene then
        m.playerScene = invalid
        m.playingIndex = -1
        m.stepTarget = -1
        m.stepChannel = ""
        m.playingChannel = ""
        m.infoPending = false
    end if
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
    if n <> invalid then n.text = Translate("common_live_tv")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
