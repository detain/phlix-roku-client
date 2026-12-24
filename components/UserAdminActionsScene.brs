'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/UserAdminActionsScene.brs

' copyright 2026 Joe Huss
'

'
' Per-user admin actions: Approve / Disable / Make-or-Remove Admin / Reset
' Password / Refresh buttons plus a detail line summarizing the user's state.
' Mirrors LibraryAdminActionsScene's Button + buttonSelected idiom and the
' resident-memory serialization rule: a SINGLE ApiTask, with m.pendingOp
' guarding so a button press while a request is outstanding is ignored (never
' two control="run").
'
' UserAdminScene creates + appends this scene and calls LoadUser(id,name) across
' the component boundary, so LoadUser is declared in the XML <interface>. State
' refresh is MANUAL (the Refresh button); after an approve/disable/set-admin
' action the OnApiResponse branch chains a RefreshUser() so the new state shows.
' reset-password does NOT chain (it keeps the one-time password visible). No
' auto-poll (would need a Timer node) - future work.
'
' LANDMINES: is_admin is a TINYINT (0/1) - read it ONLY via IsAdminUser (a
' numeric <> "" compare would CRASH). Error responses carry an {error} body but
' result.ok stays TRUE, so MessageOf() reads message-or-error explicitly.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Action buttons.
    m.approveButton = m.top.FindNode("approveButton")
    if m.approveButton <> invalid then
        m.approveButton.ObserveField("buttonSelected", "OnApprove")
    end if
    m.disableButton = m.top.FindNode("disableButton")
    if m.disableButton <> invalid then
        m.disableButton.ObserveField("buttonSelected", "OnDisable")
    end if
    m.adminButton = m.top.FindNode("adminButton")
    if m.adminButton <> invalid then
        m.adminButton.ObserveField("buttonSelected", "OnToggleAdmin")
    end if
    m.resetPasswordButton = m.top.FindNode("resetPasswordButton")
    if m.resetPasswordButton <> invalid then
        m.resetPasswordButton.ObserveField("buttonSelected", "OnResetPassword")
    end if
    m.profilesButton = m.top.FindNode("profilesButton")
    if m.profilesButton <> invalid then
        m.profilesButton.ObserveField("buttonSelected", "OnProfiles")
    end if
    m.refreshButton = m.top.FindNode("refreshButton")
    if m.refreshButton <> invalid then
        m.refreshButton.ObserveField("buttonSelected", "OnRefresh")
    end if

    m.titleLabel = m.top.FindNode("titleLabel")
    m.detailLabel = m.top.FindNode("detailLabel")
    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through a SINGLE observed ApiTask node (off the
    ' render thread). Every op is serialized through this one task.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    ' State. m.pendingOp tracks the one outstanding op (invalid = idle) so a
    ' button press while a request is in flight is ignored. m.currentIsAdmin
    ' drives the admin-toggle button title + the set-admin payload.
    m.userId = ""
    m.userName = ""
    m.currentIsAdmin = false
    m.pendingOp = invalid
    ' [minors W-min95 M-ROKU-27] the confirm-dialog intent stash (roBoolean
    ' while a dialog is open, invalid otherwise). Never a press guard — it is
    ' re-armed on every OnToggleAdmin — so a Back-dismissed dialog strands
    ' nothing. Callback-only channel from dialog button index to request.
    m.pendingAdminToggle = invalid

    ' ROK-37: bounded one-time-password display. One Timer node, created once
    ' and re-armed by stop/start (never destroyed/recreated per reset), clears
    ' the revealed password from the status label after 30s.
    m.pwClearTimer = m.top.CreateChild("Timer")
    if m.pwClearTimer <> invalid then
        m.pwClearTimer.duration = 30
        m.pwClearTimer.repeat = false
        m.pwClearTimer.ObserveField("fire", "OnPwClearFire")
    end if
    m.pwShown = false

    ' Focus the first action button.
    if m.approveButton <> invalid then m.approveButton.SetFocus(true)

    ' Observe our own requestClose so a child can ask us to close.
    m.top.ObserveField("requestClose", "OnChildRequestClose")
end sub

' Interface fn: called by UserAdminScene with the selected user's id+name.
sub LoadUser(userId as String, userName as String)
    m.userId = userId

    name = userName
    if name = invalid then name = ""
    m.userName = name
    if m.titleLabel <> invalid then m.titleLabel.text = name

    if m.userId = "" then return

    ' Fire the initial state read.
    RefreshUser()
end sub

' Read the current user (serialized, guarded). Skipped while another op is in
' flight so two control="run" are never outstanding on the single task.
sub RefreshUser()
    if m.pendingOp <> invalid then return
    if m.userId = "" then return

    m.pendingOp = "getAdminUser"
    SetStatus(Translate("common_loading"))
    m.apiTask.request = { op: "getAdminUser", userId: m.userId }
    m.apiTask.control = "run"
end sub

sub OnApprove(event as Object)
    QueueAction("approveUser")
end sub

sub OnDisable(event as Object)
    QueueAction("disableUser")
end sub

' Toggle admin: send the OPPOSITE of the current flag. Serialized + guarded.
' [minors W-min95 M-ROKU-27, review roku__exploiter m6] flipping admin rights is
' a one-press privilege change on a button that repeats-on-hold, sitting between
' Disable and Reset Password with the target's name nowhere in the gesture. The
' in-flight serialization the review asked for was already shipped (m.pendingOp,
' W-min93 era); the live half was the MISSING confirmation step. Adopt the
' ConnectScene cleartext-consent idiom: stash the intent, render a named dialog
' (TranslateWithParams {name}), proceed only on the affirmative button.
' Default-deny: Cancel or Back writes nothing. The stash is re-armed on every
' press and is never a guard, so a Back-dismissed dialog leaves no lockout.
sub OnToggleAdmin(event as Object)
    if m.pendingOp <> invalid then return
    if m.userId = "" then return

    granting = not m.currentIsAdmin
    m.pendingAdminToggle = granting
    if granting then
        messageText = TranslateWithParams("useradminactions_confirm_make_message", { name: m.userName })
    else
        messageText = TranslateWithParams("useradminactions_confirm_remove_message", { name: m.userName })
    end if
    ShowErrorDialog(m.top, Translate("useradminactions_confirm_title"), messageText, [Translate("common_confirm"), Translate("common_cancel")], OnSetAdminChoice)
end sub

' ShowErrorDialog two-button callback (OnCleartextConsentChoice precedent:
' component-scope top-level subs share `m`). 0 = confirmed grant/revoke;
' anything else sent no request. The op direction comes from the stash re-armed
' at press time, so a held-button repeat can never act on a stale intent.
' Single-task serialization law: never two control="run" outstanding — the
' m.pendingOp guard below holds the same one-op-at-a-time law as every sender.
sub OnSetAdminChoice(index as Integer)
    if index <> 0 then return
    granting = m.pendingAdminToggle
    m.pendingAdminToggle = invalid
    if granting = invalid then return
    if m.pendingOp <> invalid then return
    if m.userId = "" then return

    m.pendingOp = "setUserAdmin"
    SetStatus(Translate("common_working"))
    m.apiTask.request = { op: "setUserAdmin", userId: m.userId, isAdmin: granting }
    m.apiTask.control = "run"
end sub

sub OnResetPassword(event as Object)
    QueueAction("resetUserPassword")
end sub

sub OnRefresh(event as Object)
    RefreshUser()
end sub

' Open this user's profiles list. Opening a child scene is NOT an API op on this
' scene's task, so it is NOT guarded by m.pendingOp. ProfilesScene is
' self-created + focused and reads the user via the LoadProfiles interface fn.
sub OnProfiles(event as Object)
    if m.userId = "" then return

    scene = CreateObject("roSGNode", "ProfilesScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadProfiles(m.userId, m.userName)
end sub

' Enqueue a no-arg action (approve / disable / reset-password). A press while an
' op is in flight is ignored (one op at a time - never two control="run").
sub QueueAction(op as String)
    if m.pendingOp <> invalid then return
    if m.userId = "" then return

    m.pendingOp = op
    SetStatus(Translate("common_working"))
    m.apiTask.request = { op: op, userId: m.userId }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    ' The single outstanding op completed - clear the guard FIRST so a chained
    ' RefreshUser() is a fresh serialized request.
    m.pendingOp = invalid

    if resp.op = "getAdminUser" then
        user = invalid
        if resp.ok and resp.data <> invalid and resp.data.DoesExist("user") then
            user = resp.data.user
        end if

        ' is_admin is a TINYINT -> read ONLY via IsAdminUser (no numeric compare).
        m.currentIsAdmin = IsAdminUser(user)

        if m.adminButton <> invalid then
            if m.currentIsAdmin then
                m.adminButton.text = Translate("useradminactions_remove_admin")
            else
                m.adminButton.text = Translate("useradminactions_make_admin")
            end if
        end if

        if m.detailLabel <> invalid then
            if user = invalid then
                m.detailLabel.text = Translate("useradmin_not_found")
            else
                m.detailLabel.text = UserDetailSummary(user)
            end if
        end if

        SetStatus("")
    else if resp.op = "approveUser" or resp.op = "disableUser" or resp.op = "setUserAdmin" then
        SetStatus(MessageOf(resp))
        ' State changed -> re-render (m.pendingOp is already cleared above, so
        ' this is a fresh serialized call).
        RefreshUser()
    else if resp.op = "resetUserPassword" then
        pw = ""
        if resp.ok and resp.data <> invalid and resp.data.DoesExist("new_password") and resp.data.new_password <> invalid then
            pw = resp.data.new_password
        end if

        ' Show the one-time password for a bounded window (30s, then
        ' OnPwClearFire wipes it); do NOT chain RefreshUser - the rest of
        ' the user state is unchanged.
        if pw <> "" then
            SetStatus(TranslateWithParams("useradminactions_new_password", { password: pw }))
            m.pwShown = true
            if m.pwClearTimer <> invalid then
                m.pwClearTimer.control = "stop"
                m.pwClearTimer.control = "start"
            end if
        else
            SetStatus(MessageOf(resp))
        end if
    end if
end sub

' Read the message-or-error key from an action response (LANDMINE: an {error}
' body still arrives with result.ok = TRUE). Prefer message (success), else
' error (failure), else resp.error (transport/API error), else a generic
' depending on resp.ok.
function MessageOf(resp as Object) as String
    if resp <> invalid and resp.data <> invalid then
        ' M-ROKU-12 (review roku__exploiter M1): the wire keys are typed
        ' candidates, not trusted text - the old `<> ""` compares + raw
        ' returns raised a type mismatch when a hostile server answered
        ' {"error":{...}} / {"message":123}. SafeErrorMessage gates type,
        ' control chars and length before anything reaches a String sink.
        messageText = SafeErrorMessage(resp.data.message, "")
        if messageText <> "" then
            return messageText
        end if
        errorText = SafeErrorMessage(resp.data.error, "")
        if errorText <> "" then
            return errorText
        end if
    end if

    if resp <> invalid and resp.ok then return Translate("admin_done")
    if resp <> invalid then
        transportError = SafeErrorMessage(resp.error, "")
        if transportError <> "" then return transportError
    end if
    return Translate("admin_request_failed")
end function

' Build a multi-line summary of a user row. String fields guard DoesExist +
' invalid + ""; the admin line comes from IsAdminUser (NOT a numeric compare).
' [S-roku-015 phlix-roku-016] every row composes through TranslateWithParams
' on a catalog field-label key; the status token maps the server wire enum
' (pending|active|disabled) through the AdminUserStatusLabelKey law in
' source/lib/AdminSummaryLaws.brs (the MarkerTypeLabelKey precedent — the law
' returns a catalog KEY, this scene owns the Translate step), and a value
' outside the enum stays the raw wire text: data, not copy, never an
' invented translation. The yes/no verdict speaks the shipped common.yes /
' common.no rows. The raw "Username: "/"Status: active"/"Admin: yes"
' concatenations this replaces shipped English wire vocabulary on the TV in
' every locale.
function UserDetailSummary(user as Object) as String
    if user = invalid then return ""

    lines = []

    if user.DoesExist("username") and user.username <> invalid and user.username <> "" then
        lines.Push(TranslateWithParams("useradminactions_label_username", { value: user.username }))
    end if
    if user.DoesExist("display_name") and user.display_name <> invalid and user.display_name <> "" then
        lines.Push(TranslateWithParams("useradminactions_label_name", { value: user.display_name }))
    end if
    if user.DoesExist("email") and user.email <> invalid and user.email <> "" then
        lines.Push(TranslateWithParams("useradminactions_label_email", { value: user.email }))
    end if
    if user.DoesExist("status") and user.status <> invalid and user.status <> "" then
        statusText = user.status
        statusKey = AdminUserStatusLabelKey(user.status)
        if statusKey <> "" then statusText = Translate(statusKey)
        lines.Push(TranslateWithParams("useradminactions_label_status", { value: statusText }))
    end if

    lines.Push(TranslateWithParams("useradminactions_label_admin", { value: Translate(AdminFlagLabelKey(IsAdminUser(user))) }))

    if user.DoesExist("last_login") and user.last_login <> invalid and user.last_login <> "" then
        lines.Push(TranslateWithParams("useradminactions_label_last_login", { value: user.last_login }))
    end if

    summary = ""
    for i = 0 to lines.Count() - 1
        if i > 0 then summary = summary + Chr(10)
        summary = summary + lines[i]
    end for

    return summary
end function

sub OnPwClearFire(event as Object)
    if m.pwShown then
        m.pwShown = false
        SetStatus(Translate("useradminactions_password_hidden"))
    end if
end sub

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.approveButton <> invalid then m.approveButton.UnObserveField("buttonSelected")
    if m.disableButton <> invalid then m.disableButton.UnObserveField("buttonSelected")
    if m.adminButton <> invalid then m.adminButton.UnObserveField("buttonSelected")
    if m.resetPasswordButton <> invalid then m.resetPasswordButton.UnObserveField("buttonSelected")
    if m.profilesButton <> invalid then m.profilesButton.UnObserveField("buttonSelected")
    if m.refreshButton <> invalid then m.refreshButton.UnObserveField("buttonSelected")
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
    if m.pwClearTimer <> invalid then
        m.pwClearTimer.control = "stop"
        m.pwClearTimer.UnObserveField("fire")
        m.top.RemoveChild(m.pwClearTimer)
        m.pwClearTimer = invalid
    end if
    m.pwShown = false
    SetStatus("")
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
    n = m.top.findNode("titleLabel")
    if n <> invalid then n.text = Translate("common_user")
    n = m.top.findNode("approveButton")
    if n <> invalid then n.text = Translate("useradminactions_approve")
    n = m.top.findNode("disableButton")
    if n <> invalid then n.text = Translate("useradminactions_disable")
    n = m.top.findNode("adminButton")
    if n <> invalid then n.text = Translate("useradminactions_set_admin")
    n = m.top.findNode("resetPasswordButton")
    if n <> invalid then n.text = Translate("useradminactions_reset_password")
    n = m.top.findNode("profilesButton")
    if n <> invalid then n.text = Translate("common_profiles")
    n = m.top.findNode("refreshButton")
    if n <> invalid then n.text = Translate("common_refresh")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
