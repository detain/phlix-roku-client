' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/RecordingsScene.brs

' copyright 2026 Joe Huss
'
'
' Recordings list: a one-shot LabelList of the server's live-TV recordings.
' Uses ListTask (extends Task) to fetch AND build the ContentNode off the render
' thread, so the UI never blocks while loading. The Task fires once on Init via
' ListTask.op = "getRecordings" : ListTask.control = "run".
' Selecting a row opens the recording action dialog [S-roku-39
' phlix-roku-043]: Play (a COMPLETED recording is registered server-side as a
' media_items row — RecordingMediaRegistrar — so playback rides the ordinary
' library chain getItem -> getItemPlaybackInfo -> PlayerScene.Show, the
' HomeScene/DetailScene launch law), Delete (scheduled/completed/failed/
' cancelled rows; the DELETE is keyed by the recording_id UUID per the
' Recorder contract), and Cancel. All judgement lives in
' source/lib/LiveTvLaws.brs. An in-flight capture ("recording") honestly
' reports not-ready — timeshift stays upstream-deferred. AdminScene
' self-creates + focuses this scene, so it has NO <interface>.
'
' NOTE: getRecordings() returns the WHOLE envelope {success,recordings:[...]}
' (admin getters do not unwrap). ListTask checks data.recordings DoesExist AND
' type = "roArray"; the key's absence = Live TV unavailable / not configured
' (routes 404, or a non-admin 403/JSON {error} body).

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list of recordings.
    m.recordingList = m.top.FindNode("recordingList")
    if m.recordingList <> invalid then
        m.recordingList.ObserveField("itemSelected", "OnRowSelected")
        m.recordingList.ObserveField("itemFocused", "OnRowFocused")
        m.recordingList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ListTask node (off the render thread).
    ' This Task fetches AND builds the ContentNode on its own thread, so the
    ' render thread never blocks while loading.
    m.recordingsTask = CreateObject("roSGNode", "ListTask")
    m.recordingsTask.ObserveField("content", "OnRecordingsContentChanged")
    m.recordingsTask.ObserveField("items", "OnRecordingsDataChanged")
    m.recordingsTask.ObserveField("ok", "OnRecordingsDataChanged")

    m.recordings = []

    ' [S-roku-39 phlix-roku-043] Mutations and the chained playback open ride a
    ' dedicated ApiTask (the LiveTvScene one-op-at-a-time law): m.pendingOp
    ' tracks the single outstanding op (invalid = idle) so a select while a
    ' request is in flight is ignored; m.pendingAction carries the dialog
    ' choice across the button callback.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)
    m.pendingOp = invalid
    m.pendingAction = invalid

    SetStatus(Translate("common_loading"))

    ' One-shot load on Init (no status filter = all recordings).
    m.recordingsTask.op = "getRecordings"
    m.recordingsTask.control = "run"
end sub

' ContentNode built by the Task - assign directly to the LabelList.
sub OnRecordingsContentChanged(event as Object)
    content = event.getData()
    if content <> invalid and m.recordingList <> invalid then
        m.recordingList.content = content
    end if
end sub

' Raw recordings array from the Task + ok flag - update state and status.
sub OnRecordingsDataChanged(event as Object)
    if event.getField() = "items" then
        recordings = event.getData()
        if recordings <> invalid then
            m.recordings = recordings
        end if
    end if

    ' Check ok to determine final status (ok is set last by the Task).
    if m.recordingsTask.ok = true then
        if m.recordings.Count() = 0 then
            SetStatus(Translate("recordings_no_recordings"))
        else
            SetStatus("")
        end if
    else if m.recordingsTask.ok = false then
        ' Task completed but ok=false means Live TV unavailable / not configured.
        SetStatus(Translate("livetv_unavailable"))
    end if
end sub

' Caption for a recording row: "<title>  (<status>) — <M/D H:MM>". title and
' status guard DoesExist + invalid + ""; start_time is a UNIX-seconds INTEGER ->
' guard DoesExist + invalid only (NEVER an Integer<>String compare), then hand to
' FormatUnixTime (which guards <=0). If no title, fall back to status, then
' "(recording)". The time suffix is appended only when present.
function RecordingRowCaption(recording as Object) as String
    if recording = invalid then return ""

    title = ""
    if recording.DoesExist("title") and recording.title <> invalid and recording.title <> "" then
        title = recording.title
    end if

    status = ""
    if recording.DoesExist("status") and recording.status <> invalid and recording.status <> "" then
        status = recording.status
    end if

    caption = title
    if caption = "" then
        if status <> "" then
            caption = status
        else
            caption = "(recording)"
        end if
    else if status <> "" then
        caption = caption + "  (" + status + ")"
    end if

    timeText = ""
    if recording.DoesExist("start_time") and recording.start_time <> invalid then
        timeText = FormatUnixTime(recording.start_time)
    end if
    if timeText <> "" then caption = caption + " — " + timeText

    return caption
end function

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.recordings.Count() then return

    recording = m.recordings[index]
    if recording = invalid then return

    SetStatus(RecordingRowCaption(recording))
end sub

' [S-roku-39 phlix-roku-043] A row select opens the action dialog. The law
' functions judge the row (playable target, deletable verdict, the id a DELETE
' carries); the dialog offers Play/Delete/Cancel unconditionally and an
' unusable choice reports its honest status instead of silently no-opping.
sub OnRowSelected(event as Object)
    if m.pendingOp <> invalid then return

    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.recordings.Count() then return

    recording = m.recordings[index]
    if recording = invalid then return

    m.pendingAction = {
        target: LiveTvPlaybackTarget(recording)
        deleteId: RecordingDeleteIdText(recording)
        deletable: LiveTvRecordingDeletable(recording)
    }

    buttons = [Translate("common_play"), Translate("recordings_delete"), Translate("common_cancel")]
    ShowErrorDialog(m.top, Translate("recordings_actions_title"), RecordingRowCaption(recording), buttons, OnRecordingActionChoice)
end sub

' Dialog button verdict (0=Play, 1=Delete, 2=Cancel). A law-refused choice
' reports honestly; an admissible one arms the single task request.
sub OnRecordingActionChoice(index as Integer)
    pa = m.pendingAction
    m.pendingAction = invalid
    if pa = invalid then return

    if index = 0 then
        if pa.target = invalid then
            SetStatus(Translate("recordings_not_playable"))
            return
        end if
        m.pendingOp = { op: "getItem", itemId: pa.target.itemId }
        SetStatus(Translate("common_loading"))
        m.apiTask.request = { op: "getItem", itemId: pa.target.itemId }
        m.apiTask.control = "run"
    else if index = 1 then
        if not pa.deletable or pa.deleteId = "" then
            SetStatus(Translate("recordings_not_playable"))
            return
        end if
        m.pendingOp = { op: "deleteLiveTvRecording" }
        SetStatus(Translate("common_loading"))
        m.apiTask.request = { op: "deleteLiveTvRecording", id: pa.deleteId }
        m.apiTask.control = "run"
    end if
end sub

' One response per outstanding op. The playback chain is getItem ->
' getItemPlaybackInfo -> PlayerScene.Show (the HomeScene/DetailScene launch
' law - PlayerScene never self-fetches). A delete re-runs the list task
' either way: the server truth is what the row list must show, whether the
' row vanished or did not.
sub OnApiResponse(resp as Object)
    po = m.pendingOp
    m.pendingOp = invalid
    if po = invalid then return

    if po.op = "getItem" then
        if resp.ok and resp.data <> invalid then
            m.pendingOp = { op: "getItemPlaybackInfo", itemId: po.itemId, item: resp.data }
            m.apiTask.request = { op: "getItemPlaybackInfo", itemId: po.itemId }
            m.apiTask.control = "run"
        else
            SetStatus(Translate("recordings_play_failed"))
        end if
        return
    end if

    if po.op = "getItemPlaybackInfo" then
        if resp.ok and resp.data <> invalid and po.item <> invalid then
            scene = CreateObject("roSGNode", "PlayerScene")
            m.top.Append(scene)
            scene.ObserveField("requestClose", "OnChildRequestClose")
            scene.Show(po.itemId, {
                item: po.item
                playbackInfo: resp.data
                resumeSeconds: 0
            })
        else
            SetStatus(Translate("recordings_play_failed"))
        end if
        return
    end if

    if po.op = "deleteLiveTvRecording" then
        if resp.ok and resp.data <> invalid then
            SetStatus(Translate("recordings_deleted"))
        else
            SetStatus(Translate("recordings_delete_failed"))
        end if
        if m.recordingsTask <> invalid then m.recordingsTask.control = "run"
    end if
end sub

' requestClose contract (docs/navigation.md, CHECK27 R6): the OBSERVING parent
' removes the child that raised the signal and takes focus back. The handler
' must NOT unobserve from inside an arm registered before the parent's (its
' own Teardown) - the parent's removal arm could be pruned mid-dispatch. A
' detached child's observers are freed with its subtree anyway.
sub OnChildRequestClose(event as Object)
    child = event.GetNode()
    if child = invalid or child.GetParent() <> m.top then return
    m.top.RemoveChild(child)
    m.top.SetFocus(true)
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.recordingList <> invalid then
        m.recordingList.UnObserveField("itemSelected")
        m.recordingList.UnObserveField("itemFocused")
    end if
    if m.recordingsTask <> invalid then
        m.recordingsTask.UnObserveField("content")
        m.recordingsTask.UnObserveField("items")
        m.recordingsTask.UnObserveField("ok")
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
    if n <> invalid then n.text = Translate("common_recordings")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
