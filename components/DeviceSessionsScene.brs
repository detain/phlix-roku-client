' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/DeviceSessionsScene.brs

' [S-roku-45b phlix-roku-075] The TV surface for the estate's
' session-revocation crown feature. Lists the caller's live auth sessions
' (GET /api/v1/auth/sessions) and revokes a chosen one
' (DELETE /api/v1/auth/sessions/{id}). The server answers 204 for BOTH a
' fresh revoke and the caller's own already-gone row, and 404 "Session not
' found" for unknown OR foreign ids alike (no probe oracle) - the client
' treats 204 as "gone" and re-lists for server truth. device_name/
' device_type are NULL on every server-minted row today, so captions fall
' back to the catalog's generic device label plus an id tail (the law
' module); this scene NEVER fabricates a friendly name the wire never sent.
' The current row is a LOCAL no-op: revoking it would silently sign this
' very TV out behind a success toast.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    m.deviceSessionsList = m.top.FindNode("deviceSessionsList")
    if m.deviceSessionsList <> invalid then
        m.deviceSessionsList.ObserveField("itemSelected", "OnRowSelected")
        m.deviceSessionsList.ObserveField("itemFocused", "OnRowFocused")
        m.deviceSessionsList.SetFocus(true)
    end if

    m.titleLabel = m.top.FindNode("titleLabel")
    m.statusLabel = m.top.FindNode("statusLabel")

    ' One reusable ApiTask child, observing the SAME response field the
    ' SettingsScene/ProfilesScene pattern uses. The list request rides
    ' op="listAuthSessions"; each revoke rides op="revokeAuthSession" with
    ' the id pre-stringified by the law module (the ApiTask shape law
    ' refuses a malformed id BEFORE any URL concat).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.sessions = []
    m.pendingOp = ""
    m.holdStatus = false
    m.revokeId = ""

    ' The parent observes our requestClose to remove us; we ALSO self-observe
    ' so Back through our OWN requestClose tears our observers down before
    ' the subtree is detached (the ProfilesScene requestClose contract).
    m.top.ObserveField("requestClose", "OnChildRequestClose")
end sub

' ------------------------------------------------------------------
' Interface (driven by SettingsScene.ShowSessions after appending us)
' ------------------------------------------------------------------

' Self-service entry: lists the CURRENT caller's sessions. There is no
' admin-mode shape on this surface - the route is AuthMiddleware-scoped
' to the token's own family, and nothing on the estate exposes another
' user's sessions to a TV.
sub LoadSessions()
    ' [S-roku-45b fix1 phlix-roku-075] task-state busy-guard (the CHECK11 law,
    ' PlayerScene.brs:753 precedent): a refresh while a run is outstanding is
    ' REFUSED at this site, never stacked - stacked control="run" on a busy
    ' Task is the silent-drop class, and the dropped request here is a list
    ' the user is staring at an empty status line for.
    if m.apiTask.state = "run" then return
    SetStatus(Translate("common_loading"))
    m.apiTask.request = { op: "listAuthSessions" }
    m.apiTask.control = "run"
end sub

' ------------------------------------------------------------------
' Wire responses
' ------------------------------------------------------------------
sub OnApiResponse(event as Object)
    resp = event.GetData()
    if resp = invalid then return

    if resp.op = "listAuthSessions" then
        RenderSessionRows(resp)
    else if resp.op = "revokeAuthSession" then
        OnRevokeResponse(resp)
    end if
end sub

sub RenderSessionRows(resp as Object)
    m.sessions = []

    if resp.ok and type(resp.data) = "roAssociativeArray" and resp.data.DoesExist("sessions") and type(resp.data.sessions) = "roArray" then
        rows = resp.data.sessions
        content = CreateObject("roSGNode", "ContentNode")
        for i = 0 to rows.Count() - 1
            row = rows[i]
            if type(row) = "roAssociativeArray" then
                m.sessions.Push(row)
                caption = DeviceSessionRowCaption(row, Translate("devicesessions_current"), Translate("devicesessions_unknown"))
                node = CreateObject("roSGNode", "ContentNode")
                node.AddField("title", "string")
                node.title = caption
                content.AddChild(node)
            end if
        end for
        m.deviceSessionsList.content = content
    end if

    ' Latch law (the ProfileSwitchRenderStatusAction shape): a successful
    ' revoke arms m.holdStatus so the "Session revoked" copy survives exactly
    ' ONE refresh; an empty-or-malformed refresh must fail VISIBLE (speak
    ' "empty"), never silently hold the stale success copy.
    action = DeviceSessionsRenderStatusAction({ hold: m.holdStatus }, m.sessions.Count())
    if action.consume then m.holdStatus = false
    if action.speak = "empty" then
        SetStatus(Translate("devicesessions_empty"))
    else if action.speak = "clear" then
        SetStatus("")
    end if

    if not resp.ok then
        SetStatus(SafeErrorMessage(resp.error, Translate("devicesessions_list_failed")))
        RecordDiagnosticsError("settingsSessions", "reason=" + DiagnosticText(resp.error))
    end if
end sub

' The revoke verdict rides the task-thread envelope the same way every
' other mutation's does. On success the ONLY sound move is to RE-FETCH the
' list - the server is the truth about which rows survive (and the 204 on an
' already-gone own row means the list, not the toast, carries the state).
' On failure the wire error surfaces via SafeErrorMessage (a foreign 404
' "Session not found" is a legitimate answer when a session was revoked
' from another device, so the copy must never claim a success shape the
' server did not send).
sub OnRevokeResponse(resp as Object)
    if m.pendingOp <> "revokeAuthSession" then return
    m.pendingOp = ""

    if resp.ok then
        m.holdStatus = true
        SetStatus(Translate("devicesessions_revoked"))
        ' [S-roku-45b fix1 phlix-roku-075] drop the stale rows BEFORE the
        ' refresh re-run (the CHECK11 race the review named: old rows stay
        ' selectable while a new run is outstanding, and a second confirm
        ' firing control="run" on a busy Task is the silent-drop class -
        ' here it would silently NOT revoke after a 'revoked' status). The
        ' empty list cannot be clicked, and the task-state busy-guard below
        ' refuses any stacked run outright.
        m.sessions = []
        m.deviceSessionsList.content = CreateObject("roSGNode", "ContentNode")
        if m.apiTask.state = "run" then return
        m.apiTask.request = { op: "listAuthSessions" }
        m.apiTask.control = "run"
    else
        SetStatus(SafeErrorMessage(resp.error, Translate("devicesessions_revoke_failed")))
        RecordDiagnosticsError("settingsSessions", "reason=" + DiagnosticText(resp.error))
    end if
end sub

' ------------------------------------------------------------------
' Row interaction
' ------------------------------------------------------------------
sub OnRowFocused(event as Object)
    index = event.GetData()
    if m.sessions = invalid or index < 0 or index >= m.sessions.Count() then
        SetStatus("")
        return
    end if
    row = m.sessions[index]
    SetStatus(DeviceSessionRowCaption(row, Translate("devicesessions_current"), Translate("devicesessions_unknown")))
end sub

sub OnRowSelected(event as Object)
    index = event.GetData()
    if m.sessions = invalid or index < 0 or index >= m.sessions.Count() then return
    row = m.sessions[index]

    if DeviceSessionIsCurrent(row) then
        ' Never sign THIS device out. The server's 204 would make the
        ' revocation of your own live session look like an ordinary success
        ' while dropping this very TV mid-list; the crown feature's power
        ' belongs to the OTHER seats.
        SetStatus(Translate("devicesessions_current_blocked"))
        return
    end if

    id = DeviceSessionIdText(row)
    if id = "" then
        SetStatus(Translate("devicesessions_revoke_failed"))
        RecordDiagnosticsError("settingsSessions", "reason=session_row_id_unreadable")
        return
    end if

    dialog = CreateObject("roSGNode", "Dialog")
    dialog.title = Translate("devicesessions_confirm_title")
    dialog.message = Translate("devicesessions_confirm_message")
    dialog.buttons = [Translate("common_cancel"), Translate("devicesessions_revoke")]
    dialog.observeField("buttonSelected", "OnRevokeConfirmed")
    m.revokeId = id
    m.top.dialog = dialog
end sub

sub OnRevokeConfirmed(event as Object)
    if m.top.dialog = invalid then return
    index = event.GetData()
    m.top.dialog = invalid
    id = m.revokeId
    m.revokeId = ""
    if index <> 1 then
        SetStatus("")
        return
    end if

    ' [S-roku-45b fix1 phlix-roku-075] CHECK11 busy-guard: a confirm landing
    ' while the re-list (or any run) is still outstanding is REFUSED, never
    ' stacked - the dialog is already dismissed above, so returning here is
    ' clean, and the row set the user sees next is the server-truth refresh.
    if m.apiTask.state = "run" then return

    SetStatus(Translate("common_working"))
    m.pendingOp = "revokeAuthSession"
    m.apiTask.request = { op: "revokeAuthSession", sessionId: id }
    m.apiTask.control = "run"
end sub

' ------------------------------------------------------------------
' Lifecycle
' ------------------------------------------------------------------

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.deviceSessionsList <> invalid then
        m.deviceSessionsList.UnObserveField("itemSelected")
        m.deviceSessionsList.UnObserveField("itemFocused")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
end sub

' requestClose contract (docs/navigation.md): the OBSERVING parent removes
' the child that raised the signal and takes focus back (mirror of
' PhlixApp.PopScreen). Init also self-observes this handler on m.top: when
' our OWN requestClose fires, our parent owns the removal and we only tear
' down. A scene must never unobserve the field from an arm registered
' before its parent's (its own Teardown): the parent's removal arm could be
' pruned mid-dispatch (C03-r2; CHECK27 R6). A detached child's observers
' are freed with its subtree anyway.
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

' ApplyXmlChrome - localize the XML chrome literals at scene init. CHECK25
' in scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is that
' path. The XML keeps English values as the en-fallback default, mirroring
' the ProfilesScene precedent (the confirm dialog's copy is programmatic,
' not markup, so it needs no chrome leg).
sub ApplyXmlChrome()
    n = m.top.findNode("titleLabel")
    if n <> invalid then n.text = Translate("devicesessions_title")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub
