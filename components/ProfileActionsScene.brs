'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/ProfileActionsScene.brs

' copyright 2026 Joe Huss
'

'
' Per-profile admin actions: 7 flat "Rating: X" buttons (PUT {rating:int 0-6}),
' Clear PIN (DELETE the pin), and Refresh, plus a detail line summarizing the
' profile's state. Mirrors UserAdminActionsScene's Button + buttonSelected idiom
' and the resident-memory serialization rule: a SINGLE ApiTask, with m.pendingOp
' guarding so a button press while a request is outstanding is ignored (never two
' control="run").
'
' ProfilesScene creates + appends this scene and calls LoadProfile(id,name)
' across the component boundary, so LoadProfile is declared in the XML
' <interface>. State refresh is MANUAL (Refresh button); after a rating / clear-
' PIN action the OnApiResponse branch chains a RefreshProfile() so the new state
' shows (exactly like F11c approve/disable).
'
' LANDMINES: rating / is_admin / is_active / pin_required_for_admin are
' bool-or-TINYINT - NEVER compare them with <> "" (Integer<>String CRASH). Read
' bools via IsAdminUser / IsTruthyFlag; map the rating int via RatingLabel. An
' {error} body (400/404) still arrives with result.ok = TRUE, so MessageOf()
' reads message-or-error explicitly. getProfile() returns the WHOLE envelope
' {profile} (admin getters do not unwrap).

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' The 7 flat rating buttons (each fires a thin handler -> QueueRating(n)).
    m.ratingGButton = m.top.FindNode("ratingGButton")
    if m.ratingGButton <> invalid then m.ratingGButton.ObserveField("buttonSelected", "OnRatingG")
    m.ratingPgButton = m.top.FindNode("ratingPgButton")
    if m.ratingPgButton <> invalid then m.ratingPgButton.ObserveField("buttonSelected", "OnRatingPg")
    m.ratingPg13Button = m.top.FindNode("ratingPg13Button")
    if m.ratingPg13Button <> invalid then m.ratingPg13Button.ObserveField("buttonSelected", "OnRatingPg13")
    m.ratingRButton = m.top.FindNode("ratingRButton")
    if m.ratingRButton <> invalid then m.ratingRButton.ObserveField("buttonSelected", "OnRatingR")
    m.ratingNc17Button = m.top.FindNode("ratingNc17Button")
    if m.ratingNc17Button <> invalid then m.ratingNc17Button.ObserveField("buttonSelected", "OnRatingNc17")
    m.ratingXButton = m.top.FindNode("ratingXButton")
    if m.ratingXButton <> invalid then m.ratingXButton.ObserveField("buttonSelected", "OnRatingX")
    m.ratingUnratedButton = m.top.FindNode("ratingUnratedButton")
    if m.ratingUnratedButton <> invalid then m.ratingUnratedButton.ObserveField("buttonSelected", "OnRatingUnrated")

    m.clearPinButton = m.top.FindNode("clearPinButton")
    if m.clearPinButton <> invalid then m.clearPinButton.ObserveField("buttonSelected", "OnClearPin")
    m.parentalControlsButton = m.top.FindNode("parentalControlsButton")
    if m.parentalControlsButton <> invalid then m.parentalControlsButton.ObserveField("buttonSelected", "OnParentalControls")
    m.refreshButton = m.top.FindNode("refreshButton")
    if m.refreshButton <> invalid then m.refreshButton.ObserveField("buttonSelected", "OnRefresh")

    m.titleLabel = m.top.FindNode("titleLabel")
    m.detailLabel = m.top.FindNode("detailLabel")
    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through a SINGLE observed ApiTask node (off the
    ' render thread). Every op is serialized through this one task.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    ' State. m.pendingOp tracks the one outstanding op (invalid = idle) so a
    ' button press while a request is in flight is ignored.
    m.profileId = ""
    m.profileName = ""
    m.pendingOp = invalid
    ' [minors W-min95 M-ROKU-27] confirm-dialog intent stash for Clear PIN —
    ' re-armed on every press, read by OnClearPinChoice; never a guard.
    m.pendingClearPin = false

    ' Focus the first rating button.
    if m.ratingGButton <> invalid then m.ratingGButton.SetFocus(true)

    ' Observe our own requestClose so a child can ask us to close.
    m.top.ObserveField("requestClose", "OnChildRequestClose")

    ' Do NOT load here - profileId is not known until LoadProfile().
end sub

' Interface fn: called by ProfilesScene with the selected profile's id+name.
sub LoadProfile(profileId as String, profileName as String)
    m.profileId = profileId

    name = profileName
    if name = invalid then name = ""
    m.profileName = name
    if m.titleLabel <> invalid then m.titleLabel.text = name

    if m.profileId = "" then return

    RefreshProfile()
end sub

' Read the current profile (serialized, guarded). Skipped while another op is in
' flight so two control="run" are never outstanding on the single task.
sub RefreshProfile()
    if m.pendingOp <> invalid then return
    if m.profileId = "" then return

    m.pendingOp = "getProfile"
    SetStatus(Translate("common_loading"))
    m.apiTask.request = { op: "getProfile", profileId: m.profileId }
    m.apiTask.control = "run"
end sub

' Thin rating handlers -> QueueRating with the int 0-6.
sub OnRatingG(event as Object)
    QueueRating(0)
end sub

sub OnRatingPg(event as Object)
    QueueRating(1)
end sub

sub OnRatingPg13(event as Object)
    QueueRating(2)
end sub

sub OnRatingR(event as Object)
    QueueRating(3)
end sub

sub OnRatingNc17(event as Object)
    QueueRating(4)
end sub

sub OnRatingX(event as Object)
    QueueRating(5)
end sub

sub OnRatingUnrated(event as Object)
    QueueRating(6)
end sub

' Enqueue a rating PUT (serialized + guarded). A press while an op is in flight
' is ignored (one op at a time - never two control="run").
sub QueueRating(rating as Integer)
    if m.pendingOp <> invalid then return
    if m.profileId = "" then return

    m.pendingOp = "setProfileRating"
    SetStatus(Translate("common_working"))
    m.apiTask.request = { op: "setProfileRating", profileId: m.profileId, rating: rating }
    m.apiTask.control = "run"
end sub

' [minors W-min95 M-ROKU-27, review roku__exploiter m6] clearing a parental PIN
' is a security-reducing op that used to DELETE on a single press of a
' repeats-on-hold button with no confirmation — the same 'person-with-the-remote'
' hazard as the admin toggle. Adopt the repo consent idiom: stash the intent,
' show a named dialog, DELETE only on the affirmative. Default-deny: Cancel or
' Back sends nothing. The stash is re-armed on every press and never guards, so
' a Back-dismissed dialog leaves no lockout.
sub OnClearPin(event as Object)
    if m.pendingOp <> invalid then return
    if m.profileId = "" then return

    m.pendingClearPin = true
    ShowErrorDialog(m.top, Translate("profileactions_confirm_title"), TranslateWithParams("profileactions_confirm_message", { name: m.profileName }), [Translate("common_confirm"), Translate("common_cancel")], OnClearPinChoice)
end sub

' ShowErrorDialog two-button callback (OnSetAdminChoice / OnCleartextConsentChoice
' precedent: component-scope top-level subs share `m`). 0 = confirmed; anything
' else fired no request.
sub OnClearPinChoice(index as Integer)
    if index <> 0 then return
    confirmed = m.pendingClearPin
    m.pendingClearPin = false
    if confirmed <> true then return
    if m.pendingOp <> invalid then return
    if m.profileId = "" then return

    m.pendingOp = "clearProfilePin"
    SetStatus(Translate("common_working"))
    m.apiTask.request = { op: "clearProfilePin", profileId: m.profileId }
    m.apiTask.control = "run"
end sub

sub OnRefresh(event as Object)
    RefreshProfile()
end sub

sub OnParentalControls(event as Object)
    ShowParentalControls(m.profileId, m.profileName)
end sub

' Open the parental controls surface (Schedules / Tags / Stream Limits).
sub ShowParentalControls(profileId as String, profileName as String)
    if profileId = "" then return

    name = profileName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "ParentalControlsScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadProfile(profileId, name)
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    ' The single outstanding op completed - clear the guard FIRST so a chained
    ' RefreshProfile() is a fresh serialized request.
    m.pendingOp = invalid

    if resp.op = "getProfile" then
        ' getProfile() returns the WHOLE envelope {profile}.
        profile = invalid
        if resp.ok and resp.data <> invalid and resp.data.DoesExist("profile") then
            profile = resp.data.profile
        end if

        if m.detailLabel <> invalid then
            if profile = invalid then
                m.detailLabel.text = Translate("profileactions_not_found")
            else
                m.detailLabel.text = ProfileDetailSummary(profile)
            end if
        end if

        SetStatus("")
    else if resp.op = "setProfileRating" or resp.op = "clearProfilePin" then
        SetStatus(MessageOf(resp))
        ' State changed -> re-render (m.pendingOp is already cleared above, so
        ' this is a fresh serialized call - brief message flash then re-render,
        ' exactly like F11c approve/disable).
        RefreshProfile()
    end if
end sub

' Read the message-or-error key from an action response (LANDMINE: an {error}
' body still arrives with result.ok = TRUE). Prefer message (success), else
' error (failure), else a generic depending on resp.ok.
function MessageOf(resp as Object) as String
    if resp <> invalid and resp.data <> invalid then
        ' M-ROKU-12 (review roku__exploiter M1): type-guard the wire keys -
        ' raw non-String {"error":{...}} used to raise on the `<> ""` compare
        ' and the `as String` return of this helper.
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
    return Translate("admin_request_failed")
end function

' Build a multi-line summary of a profile row. name guards DoesExist + invalid +
' ""; the rating line prefers settings.content_rating (label string) else the
' computed rating int via RatingLabel; the admin/active/PIN lines come from
' IsAdminUser / IsTruthyFlag (NEVER a numeric <> "" compare). [S-roku-015
' phlix-roku-016] every row is composed through TranslateWithParams on a
' catalog field-label key and the yes/no verdict through the shipped
' common.yes / common.no rows (AdminFlagLabelKey, the source/lib/
' AdminSummaryLaws.brs law) — the raw "Name: "/"Admin: yes" concatenations
' this replaces shipped English wire vocabulary on the TV in every locale.
function ProfileDetailSummary(profile as Object) as String
    if profile = invalid then return ""

    lines = []

    name = ""
    if profile.DoesExist("name") and profile.name <> invalid and profile.name <> "" then name = profile.name
    lines.Push(TranslateWithParams("profileactions_label_name", { value: name }))

    lines.Push(TranslateWithParams("profileactions_rating_prefix", { rating: ProfileRatingLabel(profile) }))

    lines.Push(TranslateWithParams("profileactions_label_admin", { value: Translate(AdminFlagLabelKey(IsAdminUser(profile))) }))

    lines.Push(TranslateWithParams("profileactions_label_active", { value: Translate(AdminFlagLabelKey(IsTruthyFlag(profile, "is_active"))) }))

    pinRequired = false
    if profile.DoesExist("settings") and profile.settings <> invalid then
        pinRequired = IsTruthyFlag(profile.settings, "pin_required_for_admin")
    end if
    lines.Push(TranslateWithParams("profileactions_label_pin_required", { value: Translate(AdminFlagLabelKey(pinRequired)) }))

    summary = ""
    for i = 0 to lines.Count() - 1
        if i > 0 then summary = summary + Chr(10)
        summary = summary + lines[i]
    end for

    return summary
end function

' Resolve a profile's rating label: prefer settings.content_rating (already a
' label string), else map the computed rating int via RatingLabel. Returns the
' cataloged utilities_rating_unrated copy if neither is present. NEVER
' compares the numeric rating with <> "". [S-roku-015] the raw "UNRATED"
' fallback words now speak the shipped catalog row.
function ProfileRatingLabel(profile as Object) as String
    if profile = invalid then return Translate("utilities_rating_unrated")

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

    return Translate("utilities_rating_unrated")
end function

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.ratingGButton <> invalid then m.ratingGButton.UnObserveField("buttonSelected")
    if m.ratingPgButton <> invalid then m.ratingPgButton.UnObserveField("buttonSelected")
    if m.ratingPg13Button <> invalid then m.ratingPg13Button.UnObserveField("buttonSelected")
    if m.ratingRButton <> invalid then m.ratingRButton.UnObserveField("buttonSelected")
    if m.ratingNc17Button <> invalid then m.ratingNc17Button.UnObserveField("buttonSelected")
    if m.ratingXButton <> invalid then m.ratingXButton.UnObserveField("buttonSelected")
    if m.ratingUnratedButton <> invalid then m.ratingUnratedButton.UnObserveField("buttonSelected")
    if m.clearPinButton <> invalid then m.clearPinButton.UnObserveField("buttonSelected")
    if m.parentalControlsButton <> invalid then m.parentalControlsButton.UnObserveField("buttonSelected")
    if m.refreshButton <> invalid then m.refreshButton.UnObserveField("buttonSelected")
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
    if n <> invalid then n.text = Translate("common_profile")
    n = m.top.findNode("ratingGButton")
    if n <> invalid then n.text = TranslateWithParams("profileactions_rating_prefix", { rating: Translate("utilities_rating_g") })
    n = m.top.findNode("ratingPgButton")
    if n <> invalid then n.text = TranslateWithParams("profileactions_rating_prefix", { rating: Translate("utilities_rating_pg") })
    n = m.top.findNode("ratingPg13Button")
    if n <> invalid then n.text = TranslateWithParams("profileactions_rating_prefix", { rating: Translate("utilities_rating_pg13") })
    n = m.top.findNode("ratingRButton")
    if n <> invalid then n.text = TranslateWithParams("profileactions_rating_prefix", { rating: Translate("utilities_rating_r") })
    n = m.top.findNode("ratingNc17Button")
    if n <> invalid then n.text = TranslateWithParams("profileactions_rating_prefix", { rating: Translate("utilities_rating_nc17") })
    n = m.top.findNode("ratingXButton")
    if n <> invalid then n.text = TranslateWithParams("profileactions_rating_prefix", { rating: Translate("utilities_rating_x") })
    n = m.top.findNode("ratingUnratedButton")
    if n <> invalid then n.text = TranslateWithParams("profileactions_rating_prefix", { rating: Translate("utilities_rating_unrated") })
    n = m.top.findNode("clearPinButton")
    if n <> invalid then n.text = Translate("profileactions_clear_pin")
    n = m.top.findNode("parentalControlsButton")
    if n <> invalid then n.text = Translate("common_parental_controls")
    n = m.top.findNode("refreshButton")
    if n <> invalid then n.text = Translate("common_refresh")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
