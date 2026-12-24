' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/ProfilesScene.brs

' copyright 2026 Joe Huss
'

'
' Read-only per-user profile list: a one-shot LabelList of one user's profiles.
' Mirrors UserAdminScene's LabelList + ApiTask + OnApiResponse idiom, but is
' parameterized by userId - the load fires from LoadProfiles (the interface fn)
' once the userId is known, NOT from Init. Selecting a row opens that profile's
' per-profile actions (Set Rating / Clear PIN / Refresh) in a ProfileActionsScene.
'
' UserAdminActionsScene self-creates + appends + focuses this scene and calls
' LoadProfiles(userId,userName) across the component boundary, so LoadProfiles is
' declared in the XML <interface>.
'
' NOTE: getUserProfiles() returns the WHOLE envelope {profiles:[...]} (admin
' getters do not unwrap), so OnApiResponse reads resp.data.profiles and checks
' resp.data.DoesExist("profiles") AND type(resp.data.profiles) = "roArray".
'
' LANDMINES: rating / is_admin / is_active / pin_required_for_admin are
' bool-or-TINYINT - NEVER compare them with <> "" (Integer<>String CRASH). Read
' bools via IsAdminUser / IsTruthyFlag; map the rating int via RatingLabel. A
' profile id may arrive as a JSON number, so it is stringified (type-guarded)
' before crossing the LoadProfile interface (typed String) - "/admin/profiles/"
' + an Integer would CRASH.
'
' [S-roku-10 phlix-roku-010] SELF-SERVICE MODE. LoadSelfService() (the other
' interface fn) lists the SIGNED-IN user's own profiles via GET /profiles and
' switches the session through a PIN ceremony: every non-active row press opens
' the panel; the server's pin/verify route gates the switch (the switch route
' itself NEVER verifies, and the list carries no has-PIN flag - the ceremony
' guards UX only; a 409 profile.no_pin verdict means "nothing to verify" and
' proceeds). A confirmed switch RE-MINTS the token pair, persisted inside
' ApiClient.switchProfile() the same way login() persists - then the list is
' RE-FETCHED, because the rows the scene shows are always the server's, never a
' locally-patched guess. A failed switch leaves the session exactly where it
' was: no optimistic flip. The attempt throttle is the server's limiter
' (profile-pin:{id}, 5/300s) - this scene never counts attempts locally.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list of profiles.
    m.profileList = m.top.FindNode("profileList")
    if m.profileList <> invalid then
        m.profileList.ObserveField("itemSelected", "OnRowSelected")
        m.profileList.ObserveField("itemFocused", "OnRowFocused")
        m.profileList.SetFocus(true)
    end if

    m.titleLabel = m.top.FindNode("titleLabel")
    m.statusLabel = m.top.FindNode("statusLabel")

    ' [S-roku-10] PIN ceremony panel (self-service mode only). Buttons ride the
    ' repo Button + buttonSelected idiom (ProfileActionsScene precedent); the
    ' panel ships hidden and ApplyXmlChrome localizes every literal on it.
    m.pinCeremony = m.top.FindNode("pinCeremony")
    m.pinInput = m.top.FindNode("pinInput")
    m.pinVerifyButton = m.top.FindNode("pinVerifyButton")
    m.pinSetButton = m.top.FindNode("pinSetButton")
    m.pinCancelButton = m.top.FindNode("pinCancelButton")
    if m.pinCeremony <> invalid then m.pinCeremony.visible = false
    if m.pinVerifyButton <> invalid then m.pinVerifyButton.ObserveField("buttonSelected", "OnVerifyPin")
    ' [S-roku-031 phlix-roku-035] SET/CHANGE PIN arm: the shipped op had no
    ' dispatch site - the kid-profile gate was undebuggable from the TV. Same
    ' digits entry (m.pinInput) and same shape law as verify; the response
    ' verdict table is ProfileSwitchLaws.ProfilePinSetOutcome.
    if m.pinSetButton <> invalid then m.pinSetButton.ObserveField("buttonSelected", "OnSetPin")
    if m.pinCancelButton <> invalid then m.pinCancelButton.ObserveField("buttonSelected", "OnCancelCeremony")

    ' Route all data access through a SINGLE observed ApiTask node (off the
    ' render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.profiles = []
    m.userId = ""
    m.userName = ""

    ' [S-roku-10] Mode state: "admin" (per-user list, LoadProfiles) or
    ' "selfservice" (own list + switch ceremony, LoadSelfService). The
    ' ceremony trio tracks the open panel; pendingOp belts the chained
    ' switch so a late or foreign response can never drive a second switch;
    ' holdStatus lets the switch-success copy survive exactly one re-list.
    m.mode = "admin"
    m.verifyingId = ""
    m.verifyingName = ""
    m.pendingOp = ""
    m.holdStatus = false

    ' Observe our own requestClose so a child can ask us to close.
    m.top.ObserveField("requestClose", "OnChildRequestClose")

    ' Do NOT fire the load here - userId is not known until LoadProfiles().
end sub

' Interface fn: called by UserAdminActionsScene with the selected user's id+name.
sub LoadProfiles(userId as String, userName as String)
    m.userId = userId

    name = userName
    if name = invalid then name = ""
    m.userName = name
    if m.titleLabel <> invalid then m.titleLabel.text = TranslateWithParams("profiles_title_with_name", { profile: name })

    if m.userId = "" then return

    SetStatus(Translate("common_loading"))
    m.apiTask.request = { op: "getUserProfiles", userId: m.userId }
    m.apiTask.control = "run"
end sub

' [S-roku-10 phlix-roku-010] Interface fn: self-service mode. No userId -
' GET /profiles is AuthMiddleware-scoped to the CALLER, so the envelope
' carries exactly the signed-in user's rows, and is_active marks the profile
' the CURRENT token is bound to. Row select opens the PIN ceremony (local
' no-op on the already-active row); confirmed verdicts chain into switchProfile.
sub LoadSelfService()
    m.mode = "selfservice"

    SetStatus(Translate("common_loading"))
    m.apiTask.request = { op: "listUserProfiles" }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getUserProfiles" or resp.op = "listUserProfiles" then
        ' getUserProfiles() / listUserProfiles() both return the WHOLE
        ' envelope {profiles:[...]} - unwrap law applies equally (CHECK26).
        RenderProfileRows(resp)
    end if

    if resp.op = "verifyProfilePin" then
        OnPinVerifyResponse(resp)
    end if

    if resp.op = "switchProfile" then
        OnSwitchResponse(resp)
    end if

    ' [S-roku-031 phlix-roku-035] The SET leg of the PIN lifecycle rides the
    ' same single observed ApiTask; its verdict table is ProfilePinSetOutcome.
    if resp.op = "setProfilePin" then
        OnPinSetResponse(resp)
    end if
end sub

' Shared row renderer for BOTH modes: the shapes are identical, so one code
' path renders them and the caption rules stay single-sourced.
sub RenderProfileRows(resp as Object)
    m.profiles = []
    if resp.ok and resp.data <> invalid and resp.data.DoesExist("profiles") and type(resp.data.profiles) = "roArray" then
        m.profiles = resp.data.profiles
    end if

    content = CreateObject("roSGNode", "ContentNode")
    for each profile in m.profiles
        if profile <> invalid then
            content.AddChild({ title: ProfileRowCaption(profile) })
        end if
    end for

    if m.profileList <> invalid then m.profileList.content = content

    ' [S-roku-10 fix1] The render latch decision is law (ProfileSwitchLaws):
    ' EVERY completed render - empty included - consumes an armed latch, so
    ' a failed re-list can never replay stale switch copy later. "hold"
    ' keeps the switch-success copy for exactly this one refresh.
    action = ProfileSwitchRenderStatusAction({ hold: m.holdStatus }, m.profiles.Count())
    if action.consume then
        m.holdStatus = false
    end if
    if action.speak = "empty" then
        SetStatus(Translate("profiles_empty"))
    else if action.speak = "clear" then
        SetStatus("")
    end if
end sub

' The verify verdict table (ProfileSwitchLaws.ProfileVerifyOutcome) reads
' result.status + the STRUCTURAL data.code, never the human prose; the message
' here is advisory copy only. Estate parity with ui useProfileStore: mismatch
' keeps the ceremony open and simply reports (server owns throttling); no-pin
' means there is nothing to verify and proceeds to the switch; transport
' errors close the ceremony because the session never moved.
sub OnPinVerifyResponse(resp as Object)
    ' Belt: only an OPEN ceremony may consume a verdict - a late response
    ' after Cancel must not fire a switch.
    if m.verifyingId = "" then return

    outcome = ProfileVerifyOutcome(resp.status, resp.data)

    if outcome.kind = "verified" or outcome.kind = "no-pin" then
        FireSwitch()
        return
    end if

    if outcome.kind = "mismatch" then
        if m.pinInput <> invalid then m.pinInput.text = ""
        SetStatus(SafeErrorMessage(outcome.message, Translate("profiles_verify_failed")))
        return
    end if

    if outcome.kind = "throttled" then
        SetStatus(SafeErrorMessage(outcome.message, Translate("profiles_throttled")))
        return
    end if

    CloseCeremony()
    SetStatus(SafeErrorMessage(outcome.message, Translate("profiles_switch_failed")))
end sub

sub FireSwitch()
    profileId = m.verifyingId
    m.pendingOp = "switchProfile"
    SetStatus(Translate("common_working"))
    m.apiTask.request = { op: "switchProfile", profileId: profileId }
    m.apiTask.control = "run"
end sub

' The success envelope's token pair was already adopted + persisted inside
' ApiClient.switchProfile() (login law); ProfileSwitchAdoptable is the belt
' that refuses to announce a switch the payload cannot actually back. On any
' failure the session stays on the old profile - the re-mint either landed
' wholly or not at all, and we never show an unconfirmed success. A 403
' PasswordChangeRequired CAN arrive after the switch committed; it rides here
' as the server's word and the user can retry - honest, never hidden.
sub OnSwitchResponse(resp as Object)
    if m.pendingOp <> "switchProfile" then return
    m.pendingOp = ""

    profileName = m.verifyingName

    if resp.ok and ProfileSwitchAdoptable(resp.data) then
        CloseCeremony()
        m.holdStatus = true
        SetStatus(TranslateWithParams("profiles_switched", { profile: profileName }))
        ' Server-truth law (ui mutations parity): is_active moved on the
        ' server the moment the pair re-minted - RE-FETCH the rows rather
        ' than patching a local guess.
        m.apiTask.request = { op: "listUserProfiles" }
        m.apiTask.control = "run"
        return
    end if

    CloseCeremony()
    ' Server word when it is a sane one, catalog copy otherwise - one choke,
    ' both shapes (CHECK43: the former raw roString-gate lift read
    ' `message = resp.error` is the convicted arm (e) shape).
    SetStatus(SafeErrorMessage(resp.error, Translate("profiles_switch_failed")))
end sub

' Caption for a profile row: "<name>  (<rating>, admin, active, PIN)" - the tags
' are only appended when present. name = profile.name (fallback "(profile)").
' rating = settings.content_rating (label string) if present, else the computed
' rating int via RatingLabel. is_admin via IsAdminUser; is_active and the
' settings PIN flag via IsTruthyFlag (NEVER a numeric <> "" compare).
function ProfileRowCaption(profile as Object) as String
    if profile = invalid then return ""

    name = ""
    if profile.DoesExist("name") and profile.name <> invalid and profile.name <> "" then
        name = profile.name
    else
        name = "(profile)"
    end if

    tags = []

    rating = ProfileRatingLabel(profile)
    if rating <> "" then tags.Push(rating)

    if IsAdminUser(profile) then tags.Push("admin")
    if IsTruthyFlag(profile, "is_active") then tags.Push("active")

    settings = invalid
    if profile.DoesExist("settings") and profile.settings <> invalid then settings = profile.settings
    if settings <> invalid and IsTruthyFlag(settings, "pin_required_for_admin") then tags.Push("PIN")

    if tags.Count() = 0 then return name

    suffix = ""
    for i = 0 to tags.Count() - 1
        if i > 0 then suffix = suffix + ", "
        suffix = suffix + tags[i]
    end for

    return name + "  (" + suffix + ")"
end function

' Resolve a profile's rating label: prefer settings.content_rating (already a
' label string), else map the computed rating int via RatingLabel. Returns "" if
' neither is present. NEVER compares the numeric rating with <> "".
function ProfileRatingLabel(profile as Object) as String
    if profile = invalid then return ""

    settings = invalid
    if profile.DoesExist("settings") and profile.settings <> invalid then settings = profile.settings
    if settings <> invalid and type(settings) = "roAssociativeArray" then
        if settings.DoesExist("content_rating") and settings.content_rating <> invalid then
            cr = settings.content_rating
            if type(cr) = "roString" and cr <> "" then return cr
        end if
    end if

    if profile.DoesExist("rating") and profile.rating <> invalid then
        v = profile.rating
        t = type(v)
        if t = "String" or t = "roString" then
            return v
        else if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
            return RatingLabel(Int(v))
        end if
    end if

    return ""
end function

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.profiles.Count() then return

    profile = m.profiles[index]
    if profile = invalid then return

    SetStatus(ProfileRowCaption(profile))
end sub

sub OnRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.profiles.Count() then return

    profile = m.profiles[index]
    if profile = invalid then return

    ' Stringify the id BEFORE crossing any interface / request path concat (typed
    ' String legs) - a profile id may arrive as a JSON number, and
    ' "/admin/profiles/" + an Integer would CRASH. The law lives in
    ' ProfileSwitchLaws.ProfileRowIdText (String as-is; numeric via str(Int())).
    id = ProfileRowIdText(profile)

    name = ""
    if profile.DoesExist("name") and profile.name <> invalid and profile.name <> "" then
        name = profile.name
    end if

    if id = "" then return

    if m.mode = "selfservice" then
        ' [S-roku-10] Local no-op law (ui useProfileStore parity): switching to
        ' the already-current profile opens nothing and fires no round-trip.
        if ProfileRowIsActive(profile) then
            SetStatus(Translate("profiles_already_active"))
            return
        end if
        OpenCeremony(id, name)
        return
    end if

    ShowProfileActions(id, name)
end sub

' Open the per-profile actions surface (Set Rating / Clear PIN / Refresh). Coerce
' an invalid name to "" before crossing the interface (LoadProfile is typed String).
sub ShowProfileActions(profileId as String, profileName as String)
    name = profileName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "ProfileActionsScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadProfile(profileId, name)
end sub

' [S-roku-10] ---- PIN ceremony (self-service switching) ----

' Open the ceremony for one non-active profile. Focus lands in the box so the
' on-screen keyboard is one key away; the field starts empty every time.
sub OpenCeremony(profileId as String, profileName as String)
    m.verifyingId = profileId
    m.verifyingName = profileName
    if m.pinInput <> invalid then m.pinInput.text = ""
    if m.pinCeremony <> invalid then m.pinCeremony.visible = true
    if m.pinInput <> invalid then m.pinInput.SetFocus(true)
    SetStatus(Translate("profiles_verify_title"))
end sub

sub CloseCeremony()
    m.verifyingId = ""
    m.verifyingName = ""
    if m.pinInput <> invalid then m.pinInput.text = ""
    if m.pinCeremony <> invalid then m.pinCeremony.visible = false
    if m.profileList <> invalid then m.profileList.SetFocus(true)
end sub

' Verify press. The local shape law (ProfilePinShapeReason mirrors the
' server's 4- or 6-digit policy IN ORDER) refuses a mistyped PIN with no
' round-trip and, importantly, no wasted limiter tick on the server's side.
sub OnVerifyPin(event as Object)
    if m.verifyingId = "" then return
    ' [S-roku-031 fix1] The pendingOp mutex is now symmetric: SET presses
    ' already refuse while an op is in flight; VERIFY must too, or a Verify
    ' press landing mid-SET dispatches on the same single ApiTask and the
    ' verified/no-pin verdict's FireSwitch() overwrites m.pendingOp, silently
    ' dropping the set response in OnPinSetResponse's belt. The write itself
    ' is idempotent server-side, but a lost verdict strands the ceremony on
    ' common_working copy.
    if m.pendingOp <> "" then return

    pin = ""
    if m.pinInput <> invalid and m.pinInput.text <> invalid then pin = m.pinInput.text

    reason = ProfilePinShapeReason(pin)
    if reason = "missing" then
        SetStatus(Translate("profiles_pin_missing"))
        return
    end if
    if reason = "length" then
        SetStatus(Translate("profiles_pin_length"))
        return
    end if
    if reason = "digits" then
        SetStatus(Translate("profiles_pin_digits"))
        return
    end if

    SetStatus(Translate("common_working"))
    m.apiTask.request = { op: "verifyProfilePin", profileId: m.verifyingId, pin: pin }
    m.apiTask.control = "run"
end sub

sub OnCancelCeremony(event as Object)
    if m.verifyingId = "" then return
    CloseCeremony()
    SetStatus("")
end sub

' [S-roku-031 phlix-roku-035] Set/Change PIN press. The SAME shape law as
' verify (ProfilePinShapeReason, server order) refuses an impossible PIN
' before the wire, and additionally refuses the EMPTY string here: the
' task-thread guard admits "" as the server's documented REMOVE payload,
' but removing a PIN belongs to the admin arm's confirm dialog
' (ProfileActionsScene OnClearPin), never to a mistyped keystroke in a
' self-service ceremony.
sub OnSetPin(event as Object)
    if m.verifyingId = "" then return
    if m.pendingOp <> "" then return

    pin = ""
    if m.pinInput <> invalid and m.pinInput.text <> invalid then pin = m.pinInput.text

    reason = ProfilePinShapeReason(pin)
    if reason = "missing" then
        SetStatus(Translate("profiles_pin_missing"))
        return
    end if
    if reason = "length" then
        SetStatus(Translate("profiles_pin_length"))
        return
    end if
    if reason = "digits" then
        SetStatus(Translate("profiles_pin_digits"))
        return
    end if

    m.pendingOp = "setProfilePin"
    SetStatus(Translate("common_working"))
    m.apiTask.request = { op: "setProfilePin", profileId: m.verifyingId, pin: pin }
    m.apiTask.control = "run"
end sub

' The set verdict (ProfilePinSetOutcome: 2xx = "set", everything else =
' "error" — the route answers {message} prose on success and carries no
' structural token, unlike verify). The write never touches the session:
' no re-mint, no re-list. Success closes the ceremony and speaks the
' saved copy; a failure keeps the panel open so the user can correct the
' PIN or cancel — the server's word when it is a sane one, catalog copy
' otherwise (the same SafeErrorMessage choke as the verify arm).
sub OnPinSetResponse(resp as Object)
    if m.pendingOp <> "setProfilePin" then return
    m.pendingOp = ""

    outcome = ProfilePinSetOutcome(resp.status, resp.data)

    if outcome.kind = "set" then
        CloseCeremony()
        SetStatus(Translate("profiles_pin_set"))
        return
    end if

    SetStatus(SafeErrorMessage(outcome.message, Translate("profiles_pin_set_failed")))
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.profileList <> invalid then
        m.profileList.UnObserveField("itemSelected")
        m.profileList.UnObserveField("itemFocused")
    end if
    if m.pinVerifyButton <> invalid then m.pinVerifyButton.UnObserveField("buttonSelected")
    if m.pinSetButton <> invalid then m.pinSetButton.UnObserveField("buttonSelected")
    if m.pinCancelButton <> invalid then m.pinCancelButton.UnObserveField("buttonSelected")
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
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
            if m.verifyingId <> "" then
                ' Hierarchical handling: back CANCELS an open PIN ceremony and
                ' stays on the list; it never leaves the scene from inside the
                ' ceremony.
                CloseCeremony()
                SetStatus("")
                return true
            end if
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
    if n <> invalid then n.text = Translate("common_profiles")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
    ' [S-roku-10] Ceremony chrome. Every literal above in the XML byte-matches
    ' these catalog values (CHECK25); the TextEditBox hint rides hintText
    ' (CHECK74 R2 - the bare hint= attribute never rendered anywhere).
    n = m.top.findNode("pinCeremonyLabel")
    if n <> invalid then n.text = Translate("profiles_verify_title")
    n = m.top.findNode("pinInput")
    if n <> invalid then n.hintText = Translate("profiles_pin_hint")
    n = m.top.findNode("pinVerifyButton")
    if n <> invalid then n.text = Translate("profiles_verify")
    ' [S-roku-031 phlix-roku-035] SET/CHANGE PIN button — the XML literal
    ' byte-matches the en_US catalog value (CHECK25).
    n = m.top.findNode("pinSetButton")
    if n <> invalid then n.text = Translate("profiles_set_pin")
    n = m.top.findNode("pinCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
end sub
