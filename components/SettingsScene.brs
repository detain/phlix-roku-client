' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/SettingsScene.brs
' R7.1: Settings scene with 7 sections (Account, Server, Playback, Captions, Watch History, Notifications, About)

sub Init()
    ApplyXmlChrome()
    m.top.isSubcomponent = false

    ' Define settings items with section headers and menu entries.
    ' [MJ-20, review roku__casualgamer + writer] Every title/description rides
    ' the catalog: the 27 section_*/item_*/desc_* keys were minted in all
    ' seven locales at the R7.12 baseline but the builder kept shipping raw
    ' English (docs/i18n.md's SettingsScene coverage claim was fiction until
    ' this rewire). en_US values are byte-identical to the retired literals —
    ' a translation rewire, not a copy rewrite. Check 78 pins the shape.
    m.settingsItems = [
        { title: Translate("settings_section_account"), type: "header" },
        { title: Translate("settings_item_user_email"), type: "info", description: Translate("settings_desc_user_email") },
        ' [S-roku-10b phlix-roku-010 part 2] The user-facing entry to the
        ' self-service profile switcher (finding: the client shipped only the
        ' ADMIN halves of the profile API while the server has always carried
        ' GET /profiles + POST /profiles/{id}/switch). Opens ProfilesScene in
        ' self-service mode under Account; CHECK110 pins row position, both
        ' catalog keys and the index table.
        { title: Translate("settings_item_profiles"), type: "action", description: Translate("settings_desc_profiles") },
        ' [S-roku-45b phlix-roku-075] The user-facing entry to the TV
        ' device-session surface (finding: the estate's session-revocation
        ' crown feature shipped server-side and hub-side with NO TV half).
        ' Opens DeviceSessionsScene (list + confirm-revoke, current row
        ' locally blocked) under Account; CHECK114 pins row position, both
        ' catalog keys and the rotated index table.
        { title: Translate("settings_item_sessions"), type: "action", description: Translate("settings_desc_sessions") },
        { title: Translate("settings_section_server"), type: "header" },
        { title: Translate("settings_item_server_url"), type: "info", description: Translate("settings_desc_server_url") },
        { title: Translate("settings_section_playback"), type: "header" },
        ' [S-roku-058 phlix-roku-058] The playback row stops being a display
        ' shell: it was "info" over a dialog that rendered client defaults
        ' dressed as server truth (the /me/playback/preferences payload
        ' carries ONLY crossfade fields - finding roku-067). Pressing it now
        ' toggles the one playback knob the server settings contract really
        ' admits (max_bitrate, phlix-server UserRepository::updateSettings
        ' whitelist) through the proven updateUserSettings leg, and re-reads
        ' server truth. The notification pair above keeps its S-roku-38
        ' honest-static posture (that contract admits no notification key).
        { title: Translate("settings_item_playback_preferences"), type: "toggle", description: Translate("settings_desc_playback_preferences") },
        { title: Translate("settings_section_captions"), type: "header" },
        { title: Translate("settings_item_caption_mode"), type: "info", description: Translate("settings_desc_caption_mode") },
        { title: Translate("settings_item_picture_in_picture"), type: "toggle", description: Translate("settings_desc_picture_in_picture") },
        ' [S-roku-41 phlix-roku-038 part 1] The user-facing theme picker
        ' between Picture-in-Picture and Watch history: server truth via
        ' GET /users/me/settings, catalogue via GET /themes, save via
        ' PUT /users/me/settings (flat {theme}). CHECK110 pins the row
        ' position and the law table; part 2 (S-roku-41b) applies the
        ' adopted id at boot.
        { title: Translate("settings_section_appearance"), type: "header" },
        { title: Translate("settings_item_theme"), type: "action", description: Translate("settings_desc_theme") },
        { title: Translate("settings_section_watch_history"), type: "header" },
        { title: Translate("settings_item_clear_history"), type: "action", description: Translate("settings_desc_clear_history") },
        { title: Translate("settings_item_view_history"), type: "action", description: Translate("settings_desc_view_history") },
        { title: Translate("settings_section_notifications"), type: "header" },
        ' S-roku-38 (phlix-roku-042): these two used to be toggles that
        ' flipped a local notification_prefs string nothing ever read and
        ' then promised a server sync that cannot exist - ApiClient lost its
        ' get/update notification-preferences pair at S280 because that
        ' route lives on neither registry, and the server user-settings
        ' contract admits no notification key. A control that changes
        ' nothing observable is a fake affordance; the rows now render as
        ' static info with honest copy from the catalog.
        { title: Translate("settings_item_push_notifications"), type: "info", description: Translate("settings_desc_push_notifications") },
        { title: Translate("settings_item_email_notifications"), type: "info", description: Translate("settings_desc_email_notifications") },
        { title: Translate("settings_section_about"), type: "header" },
        { title: Translate("settings_item_version"), type: "info", description: Translate("settings_desc_version") }
    ]

    m.settingsList = m.top.findNode("settingsList")
    m.detailLabel = m.top.findNode("detailLabel")
    m.statusLabel = m.top.findNode("statusLabel")

    ' R1 (render-thread unblock): all server I/O for this scene runs on a
    ' dedicated ApiTask node, never on the render thread (ApiClient.sendRaw ends
    ' in a bounded wait(35000)). One reusable task, HomeScene semantics: set
    ' `request` then control="run" behind a busy guard.
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    ' M-ROKU-11 (review roku__crossfe): the account line used to read
    ' GetApiClient().user.email - the ApiClient is rebuilt bare on every boot
    ' (AppContext.GetApiClient never restores the login-time user object), so
    ' the dialog said "Logged in as " forever. Fetch the address where
    ' HomeScene gets it: the auth-gated getMe op over this scene's own task.
    ' Deliberately NOT a new Storage key - CHECK33's six-key wipe law stays
    ' whole and nothing new leaks into plaintext storage.
    m.userEmail = ""
    ' [S-roku-10b] Live child handle for the ShowProfiles idempotence guard -
    ' cleared when the child raises requestClose (OnChildRequestClose).
    m.profilesScene = invalid
    ' [S-roku-45b] Live child handle for the ShowSessions idempotence guard -
    ' cleared when the child raises requestClose (OnChildRequestClose).
    m.deviceSessionsScene = invalid
    ' [S-roku-41 phlix-roku-038 part 1] Server-adopted theme id ("" while
    ' never chosen or unread). The adopt-read chains behind getMe in
    ' OnApiResponse, never from Init - Check 11's busy-guard census saw
    ' exactly this function's dispatch shape and that stays true. A plain
    ' scene member, NOT a Storage key: CHECK33's six-key wipe law stays
    ' whole; only the saved-theme mirror ("theme_id", written on an ok
    ' PUT verdict like pip_enabled's local toggle precedent) persists for
    ' part 2 (S-roku-41b) to apply at boot.
    m.serverTheme = ""
    m.themeOptions = invalid
    m.pendingTheme = invalid
    ' [S-roku-058 phlix-roku-058] The playback row's server truth and save
    ' custody: m.serverBitrate is the max_bitrate lifted from the boot
    ' getUserSettings chain (invalid = never read - the ladder treats it as
    ' the server default); m.pendingBitrate marks a playback save in flight
    ' (the pendingTheme idiom, same single-task custody law). Plain scene
    ' members, NOT Storage keys - CHECK33's six-key wipe law stays whole.
    m.serverBitrate = invalid
    m.pendingBitrate = invalid
    m.apiTask.request = { op: "getMe" }
    ' M-ROKU-16: a dead no-op field write used to sit here and was the only
    ' shape Check 11's busy-guard census saw in this function. Init runs
    ' exactly once per scene instantiation, so the truthful marker is the
    ' documented negative-state guard — a firmware READ, not an ignored write.
    if m.apiTask.state <> "run" then
        m.apiTask.control = "run"
    end if

    m.settingsList.observeField("itemSelected", "OnItemSelected")
    m.settingsList.observeField("itemFocused", "OnItemFocused")

    BuildLabelList()

    ' [S-roku-04 phlix-roku-004] Focus doctrine: hand focus to the settings
    ' LabelList so itemSelected/itemFocused fire - a scene with no focused
    ' child never gets list selection.
    if m.settingsList <> invalid then
        m.settingsList.SetFocus(true)
    end if
end sub

sub BuildLabelList()
    items = []

    for each item in m.settingsItems
        listItem = {
            Title: item.title
        }
        if item.type = "header"
            listItem.Title = item.title
        else
            listItem.Title = "  " + item.title
        end if
        items.push(listItem)
    end for

    m.settingsList.content = CreateObject("roSGNode", "ContentNode")
    for each item in items
        itemNode = CreateObject("roSGNode", "ContentNode")
        itemNode.title = item.Title
        m.settingsList.content.appendChild(itemNode)
    end for
end sub

sub OnItemSelected(event as Object)
    index = event.getData()
    item = m.settingsItems[index]

    if item = invalid then return

    if item.type = "header" then return

    ' [S-roku-10b phlix-roku-010 part 2] The magic-int comparison chain is
    ' gone: inserting the profile row shifted every index behind it, and a
    ' stale table would have kept compiling, linting and drawing the menu
    ' fine, then opened the wrong dialog on TV. The index->action mapping
    ' now lives in ProfileSwitchLaws.SettingsMenuActionForIndex, where the
    ' headless harness convicts every row (CHECK110); the scene dispatches
    ' on the returned token and "" means "this row does not act".
    action = SettingsMenuActionForIndex(index)
    if action = "account" then
        ShowAccount()
    else if action = "profiles" then
        ShowProfiles()
    else if action = "sessions" then
        ' [S-roku-45b phlix-roku-075] Device-session list/revoke child scene.
        ShowSessions()
    else if action = "server" then
        ShowServer()
    else if action = "playback" then
        ' [S-roku-058 phlix-roku-058] The theater dialog is gone: the row is
        ' now a writable toggle over the server's max_bitrate. CHECK110's
        ' ratified table keeps its 7->playback token untouched - only the
        ' handler behind it moved.
        TogglePlaybackPrefs()
    else if action = "captions" then
        ShowCaptions()
    else if action = "pip" then
        TogglePip()
    else if action = "theme" then
        ' [S-roku-41 phlix-roku-038 part 1] Theme picker dialog (catalogue
        ' read fresh, save through the flat PUT; server-wins posture).
        ShowTheme()
    else if action = "clearHistory" then
        ShowWatchHistory()
    else if action = "about" then
        ShowAbout()
    end if
end sub

sub OnItemFocused(event as Object)
    index = event.getData()
    item = m.settingsItems[index]

    if item = invalid then return

    if item.description <> invalid then
        m.detailLabel.text = item.description
    else
        m.detailLabel.text = ""
    end if
end sub

function CurrentAccountLabel() as String
    ' M-ROKU-11 label law: fresh getMe value first; then the username
    ' LoginScene persists for the connect prefill; then the honest "Unknown"
    ' (settings.about_device_id_unknown, cataloged x7). Never an empty hole.
    if type(m.userEmail) = "String" and m.userEmail <> "" then return m.userEmail
    stored = GetStorage().get("username")
    if type(stored) = "String" and stored <> "" then return stored
    return Translate("settings_about_device_id_unknown")
end function

sub ShowAccount()
    userEmail = CurrentAccountLabel()
    m.statusLabel.text = TranslateWithParams("settings_status_logged_in_as", { email: userEmail })

    dialog = CreateObject("roSGNode", "Dialog")
    dialog.title = Translate("settings_dialog_account_title")
    dialog.message = TranslateWithParams("settings_dialog_account_message", { email: userEmail })
    dialog.buttons = [Translate("settings_button_cancel"), Translate("settings_button_log_out")]
    dialog.observeField("buttonSelected", "OnLogoutConfirmed")
    m.accountDialog = dialog
    m.top.dialog = dialog
end sub

sub OnLogoutConfirmed(index as Integer)
    if m.top.dialog = invalid then return
    m.top.dialog = invalid
    m.accountDialog = invalid

    if index = 1 then
        ' R1.3: Route through PhlixApp.OnLogout — it wipes the six
        ' auth/session keys (auth_token, refresh_token, session_id,
        ' connection_kind, active_server_id, active_server_name) and KEEPS
        ' server_url, so login returns on the same hub/server (README law).
        ' ApiClient.logout() alone (3 keys) is not enough.
        m.top.GetParent().GetParent().OnLogout()
    end if
end sub

' [S-roku-10b phlix-roku-010 part 2] Open the SELF-SERVICE profile switcher.
' The UserAdminActionsScene.OnProfiles idiom (child scene create + Append +
' requestClose observe + interface-fn kick), with one addition: the child
' handle is kept so a double-press cannot stack a second ProfilesScene over a
' live one - opening a child scene is NOT an API op on this scene's task, so
' the task busy guard does not cover it. The difference from the admin opener
' is the mode: LoadSelfService() takes NO userId - ProfilesScene drives the
' caller-scoped GET /profiles list and the verify-then-switch ceremony
' itself (re-minted token pair persisted by ApiClient on success). CHECK110
' pins this wiring.
sub ShowProfiles()
    if m.profilesScene <> invalid then return

    scene = CreateObject("roSGNode", "ProfilesScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    m.profilesScene = scene
    scene.LoadSelfService()
end sub

sub ShowSessions()
    ' [S-roku-45b phlix-roku-075] Append + focus the device-session child
    ' (the ShowProfiles idiom verbatim): idempotence via the live handle,
    ' requestClose observed by the shared OnChildRequestClose, self-service
    ' list driven across the component boundary (the XML interface fn is
    ' what makes it callable).
    if m.deviceSessionsScene <> invalid then return

    scene = CreateObject("roSGNode", "DeviceSessionsScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    m.deviceSessionsScene = scene
    scene.LoadSessions()
end sub

sub ShowServer()
    serverUrl = GetServerUrl()
    m.statusLabel.text = TranslateWithParams("settings_status_server", { url: serverUrl })

    dialog = CreateObject("roSGNode", "Dialog")
    dialog.title = Translate("settings_dialog_server_title")
    dialog.message = TranslateWithParams("settings_dialog_server_message", { url: serverUrl })
    dialog.buttons = [Translate("settings_button_cancel"), Translate("settings_button_switch")]
    dialog.observeField("buttonSelected", "OnSwitchServerConfirmed")
    m.top.dialog = dialog
end sub

sub OnSwitchServerConfirmed(index as Integer)
    if m.top.dialog = invalid then return
    m.top.dialog = invalid

    if index = 1 then
        ' M-ROKU-04: this arm used to print "not implemented" on a SHIPPED
        ' button - the review's dead-end exhibit. Route through PhlixApp.
        ' OnSwitchServer (sign-out from the old server, fresh ConnectScene
        ' with the saved address prefilled for editing). Same parent chain
        ' as OnLogoutConfirmed above; same reason it works.
        m.top.GetParent().GetParent().OnSwitchServer()
    end if
end sub

' [S-roku-058 phlix-roku-058] ShowPlayback (the R1-era theater dialog) is
' gone here. Its read was real - GET /me/playback/preferences - but that
' route carries ONLY the crossfade fields (phlix-server
' WebPortalRouter::getPlaybackPreferences), so the "Quality:" and
' "Autoplay:" lines it rendered were always the client's own defaults
' dressed as server truth (finding roku-067). The honest cure is the server
' contract's real playback knob: PUT /users/me/settings {max_bitrate} on
' the proven theme-arm leg, with a fresh getUserSettings re-read settling
' the truth - the same server-wins posture S-roku-41 ratified for themes.
sub TogglePlaybackPrefs()
    ' ShowTheme's ceremony shape, same single-task custody: the saving line
    ' first, then the busy guard (a press during another caller's in-flight
    ' op changes nothing server-side - the RT-091 arm-after-guard law),
    ' then custody and the guarded dispatch.
    m.statusLabel.text = SettingsCopyText("settings_status_saving_playback")
    if m.apiTask.state = "run" then return
    m.pendingBitrate = NextPlaybackBitrate(m.serverBitrate)
    m.apiTask.request = { op: "updateUserSettings", settings: { max_bitrate: m.pendingBitrate } }
    m.apiTask.control = "run"
end sub

function NextPlaybackBitrate(current as Object) as Integer
    ' The two-stop ladder over the server's writable max_bitrate:
    ' 100000000 is the server default (GET /users/me/settings - auto, no
    ' practical cap), 5000000 the 5 Mbps data-saver ceiling. Unknown,
    ' unread or boxed-junk truth starts at the server default, so the
    ' first press engages the saver; any cap below auto releases it.
    if current = invalid then return 5000000
    t = type(current)
    if t <> "roInt" and t <> "roInteger" and t <> "Integer" and t <> "roLong" and t <> "Long" and t <> "roFloat" and t <> "Float" and t <> "Double" and t <> "roDouble" then
        return 5000000
    end if
    if Int(current) >= 100000000 then return 5000000
    return 100000000
end function

function SettingsCopyText(key as String) as String
    ' Copy seam (the PlayerCopyText precedent, PlayerScene.brs): the global
    ' override map lets the headless door convict this scene's save/copy
    ' arms without LoadLocaleStrings' function-object state (the documented
    ' brs gap in run-headless-unit.mjs EXCLUDED_TESTS). On device the map
    ' is absent and the catalog answers every key directly.
    overrides = GetGlobalAA().phlixSettingsCopy
    if overrides <> invalid then
        if overrides.doesExist(key) then
            return overrides[key]
        end if
    end if
    return Translate(key)
end function

' Task-thread responses for this scene (clearWatchHistory, getMe,
' getUserSettings, getThemes, updateUserSettings). Envelope: {op, ok, data,
' error} with data unwrapped to the server payload by the ApiTask branch.
' [S-roku-058] The getPlaybackPreferences arm retired with the theater -
' the transport op itself stays shipped (ApiClient/ApiTask keep the leg;
' the server route is real and carries the crossfade fields).
sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "clearWatchHistory" then
        ' Server DELETE /api/v1/users/me/history -> {message} on success,
        ' {error} / 401 / 503 otherwise (WebPortalRouter::clearHistory).
        if resp.ok then
            m.statusLabel.text = Translate("settings_status_history_cleared")
        else
            RecordDiagnosticsError("settingsHistory", "reason=" + DiagnosticText(resp.error))
            m.statusLabel.text = Translate("settings_status_history_clear_failed")
        end if
    else if resp.op = "getMe" then
        ' M-ROKU-11: /auth/me answers with the unwrapped user object (the same
        ' payload HomeScene gates admin on). email labels the account row,
        ' username is the server-side fallback; both are WIRE text and ride the
        ' type-guarded path (CHECK43 law). A silent failure is fine here - the
        ' label falls back through CurrentAccountLabel - but it is recorded.
        if resp.ok and resp.data <> invalid then
            if resp.data.DoesExist("email") and type(resp.data.email) = "String" and resp.data.email <> "" then
                m.userEmail = resp.data.email
            else if resp.data.DoesExist("username") and type(resp.data.username) = "String" and resp.data.username <> "" then
                m.userEmail = resp.data.username
            end if
        else
            RecordDiagnosticsError("settingsMe", "reason=" + DiagnosticText(resp.error))
        end if
        ' If Account was opened before the answer landed, refresh the live
        ' dialog so the placeholder never strands on screen.
        if m.accountDialog <> invalid then
            m.accountDialog.message = TranslateWithParams("settings_dialog_account_message", { email: CurrentAccountLabel() })
        end if
        ' [S-roku-41 phlix-roku-038 part 1] Chain the per-user settings
        ' adopt-read behind getMe on the same guarded task, so the theme
        ' row knows the server's truth while the scene is open.
        if m.apiTask.state <> "run" then
            m.apiTask.request = { op: "getUserSettings" }
            m.apiTask.control = "run"
        end if
    else if resp.op = "getUserSettings" then
        ' [S-roku-41] Server GET /api/v1/users/me/settings -> {settings:
        ' {...}}; the theme rides the map, omitted while never chosen. Wire
        ' text rides the type-guarded path (CHECK43 law). A failure is
        ' recorded, not shouted: the picker still offers the full server
        ' catalogue and the row copy stays the truth.
        ' Type-spelling both ways (the PhlixApp BootThemeAdoptVerdict twin
        ' reads this same envelope, S-roku-41b): a device JSON-decoded map
        ' reports type()="roAssociative"; the headless brs interpreter
        ' reports its literal maps "roAssociativeArray" (probe-measured).
        ' The second arm never fires on device, so the door convicts the
        ' real shape instead of faking one the device would reject.
        if resp.ok and resp.data <> invalid and resp.data.DoesExist("settings") and (type(resp.data.settings) = "roAssociative" or type(resp.data.settings) = "roAssociativeArray") then
            if resp.data.settings.DoesExist("theme") and type(resp.data.settings.theme) = "String" and resp.data.settings.theme <> "" then
                m.serverTheme = resp.data.settings.theme
            else
                m.serverTheme = ""
            end if
            ' [S-roku-058 phlix-roku-058] max_bitrate is the playback row's
            ' writable truth (server default 100000000 = auto). Numeric wire
            ' read with the boxed-shape law (RT-093 family): integers and
            ' floats adopt, anything else leaves the truth UNREAD (invalid)
            ' and the ladder starts from the server default.
            m.serverBitrate = invalid
            if resp.data.settings.DoesExist("max_bitrate") then
                br = resp.data.settings.max_bitrate
                bt = type(br)
                if bt = "roInt" or bt = "roInteger" or bt = "Integer" or bt = "roLong" or bt = "Long" or bt = "roFloat" or bt = "Float" or bt = "Double" or bt = "roDouble" then
                    m.serverBitrate = Int(br)
                end if
            end if
        else
            RecordDiagnosticsError("settingsUserPrefs", "reason=" + DiagnosticText(resp.error))
        end if
    else if resp.op = "getThemes" then
        ' [S-roku-41] Catalogue answer -> the picker. The dialog is built
        ' ONLY from this fresh read (the op is never cached upstream).
        ShowThemeDialog(resp)
    else if resp.op = "updateUserSettings" then
        ' [S-roku-41] PUT /api/v1/users/me/settings -> {message} on
        ' success. Server-wins posture (the estate's theme-persist
        ' precedent): the local mirror moves ONLY on an ok verdict, so a
        ' rejected theme leaves the picker on the old truth.
        if m.pendingBitrate <> invalid then
            ' [S-roku-058 phlix-roku-058] While a playback save owns the
            ' custody, the verdict is its arm (one op rides the task at a
            ' time; last-write-wins is ApiTask's ratified cache law).
            ' Server-wins posture, the same law the theme mirror below
            ' obeys: the local truth moves ONLY on an ok verdict, and the
            ' ok verdict then chains a fresh getUserSettings re-read on the
            ' guarded task, so the settled value is the wire's, never the
            ' press's. A rejected save keeps the stale truth for the next
            ' ladder step. No RecordDiagnosticsError on this branch: the
            ' settingsUserPrefs record already convicts a dead read, and
            ' this verdict runs headless (the documented function-object
            ' gap in run-headless-unit.mjs EXCLUDED_TESTS).
            if resp.ok then
                m.serverBitrate = m.pendingBitrate
                m.pendingBitrate = invalid
                m.statusLabel.text = SettingsCopyText("settings_status_playback_saved")
                if m.apiTask.state <> "run" then
                    m.apiTask.request = { op: "getUserSettings" }
                    m.apiTask.control = "run"
                end if
            else
                m.pendingBitrate = invalid
                m.statusLabel.text = SettingsCopyText("settings_status_playback_save_failed")
            end if
        else if resp.ok then
            if type(m.pendingTheme) = "String" and m.pendingTheme <> "" then
                GetStorage().set("theme_id", m.pendingTheme)
                GetStorage().flush()
                m.serverTheme = m.pendingTheme
            end if
            m.pendingTheme = invalid
            m.statusLabel.text = Translate("settings_status_theme_saved")
        else
            m.pendingTheme = invalid
            RecordDiagnosticsError("settingsTheme", "reason=" + DiagnosticText(resp.error))
            m.statusLabel.text = Translate("settings_status_theme_save_failed")
        end if
    end if
end sub

sub ShowCaptions()
    deviceInfo = CreateObject("roDeviceInfo")
    ' GetCaptionsMode() answers in platform WIRE values - localize for display.
    currentMode = CaptionsModeLabel(deviceInfo.GetCaptionsMode())

    m.statusLabel.text = TranslateWithParams("settings_caption_mode_label", { mode: currentMode })

    dialog = CreateObject("roSGNode", "Dialog")
    dialog.title = Translate("settings_dialog_captions_title")
    dialog.message = TranslateWithParams("settings_dialog_captions_message", { mode: currentMode })
    ' Display labels only; the machine values these buttons stand for are
    ' applied by index in OnCaptionsModeSelected (GetCaptionsModeWireValues).
    dialog.buttons = CaptionsModeLabels()
    dialog.observeField("buttonSelected", "OnCaptionsModeSelected")
    m.top.dialog = dialog
end sub

sub OnCaptionsModeSelected(index as Integer)
    if m.top.dialog = invalid then return
    m.top.dialog = invalid

    ' SetCaptionsMode() is a platform API: it wants the WIRE value
    ' ("On"/"Off"/"Instant replay"/"When mute"), never the translated button
    ' label - localized text silently mis-sets captions on non-English
    ' locales. Wire and labels are index-parallel (Utilities.brs).
    wireModes = GetCaptionsModeWireValues()
    if index >= 0 and index < wireModes.count() then
        deviceInfo = CreateObject("roDeviceInfo")
        deviceInfo.SetCaptionsMode(wireModes[index])
        m.statusLabel.text = TranslateWithParams("settings_caption_mode_set_to", { mode: CaptionsModeLabel(wireModes[index]) })
    end if
end sub

sub ShowTheme()
    ' [S-roku-41 phlix-roku-038 part 1] Ceremony: read the server theme
    ' catalogue fresh (getThemes is never cached - CacheShouldSkip), then
    ' offer it as a dialog. The flat PUT is the only write path.
    m.statusLabel.text = Translate("settings_status_loading_themes")

    if m.apiTask.state = "run" then return
    m.apiTask.request = { op: "getThemes" }
    m.apiTask.control = "run"
end sub

sub ShowThemeDialog(resp as Object)
    ' Build the picker from the fresh {themes:[...]} payload. Button 0 is
    ' cancel; a Roku Dialog caps at twelve buttons, so the honest
    ' truncation at nine catalogue rows keeps the cancel slot and never
    ' overflows the surface. Only String id+name pairs survive (CHECK43
    ' wire-text law); m.themeOptions indexes parallel buttons[1..].
    themes = invalid
    if resp.ok and resp.data <> invalid and resp.data.DoesExist("themes") then
        if type(resp.data.themes) = "roArray" then themes = resp.data.themes
    end if
    if themes = invalid then
        if not resp.ok then
            RecordDiagnosticsError("settingsThemes", "reason=" + DiagnosticText(resp.error))
        end if
        m.statusLabel.text = Translate("settings_status_themes_failed")
        return
    end if

    buttons = [Translate("settings_button_cancel")]
    options = []
    currentLabel = invalid
    for each theme in themes
        if type(theme) = "roAssociative" then
            if theme.DoesExist("id") and theme.DoesExist("name") then
                if type(theme.id) = "String" and theme.id <> "" and type(theme.name) = "String" and theme.name <> "" then
                    if theme.id = m.serverTheme then currentLabel = theme.name
                    if options.Count() < 9 then
                        buttons.Push(theme.name)
                        options.Push(theme.id)
                    end if
                end if
            end if
        end if
    end for

    if options.Count() = 0 then
        m.statusLabel.text = Translate("settings_status_themes_failed")
        return
    end if
    m.themeOptions = options

    ' An adopted-but-vanished id (uninstalled plugin theme) shows its raw
    ' id honestly; never-chosen shows the cataloged empty state.
    if currentLabel = invalid then
        if type(m.serverTheme) = "String" and m.serverTheme <> "" then
            currentLabel = m.serverTheme
        else
            currentLabel = Translate("settings_theme_none_label")
        end if
    end if

    dialog = CreateObject("roSGNode", "Dialog")
    dialog.title = Translate("settings_theme_dialog_title")
    dialog.message = TranslateWithParams("settings_theme_dialog_message", { theme: currentLabel })
    dialog.buttons = buttons
    dialog.observeField("buttonSelected", "OnThemeSelected")
    m.top.dialog = dialog
end sub

sub OnThemeSelected(index as Integer)
    ' [S-roku-41] Same single-fire dialog idiom as OnCaptionsModeSelected:
    ' button 0 cancels; the rest map to the catalogue ids captured when
    ' the dialog opened. The PUT body is the flat {theme} map the server
    ' admits; the local mirror rides ONLY the ok verdict (OnApiResponse).
    if m.top.dialog = invalid then return
    m.top.dialog = invalid

    if index < 1 then return
    if type(m.themeOptions) <> "roArray" then return
    if index > m.themeOptions.Count() then return
    themeId = m.themeOptions[index - 1]

    m.pendingTheme = themeId
    m.statusLabel.text = Translate("settings_status_theme_saving")

    if m.apiTask.state = "run" then return
    m.apiTask.request = { op: "updateUserSettings", settings: { theme: themeId } }
    m.apiTask.control = "run"
end sub

sub ShowWatchHistory()
    m.statusLabel.text = Translate("settings_status_watch_history_options")

    dialog = CreateObject("roSGNode", "Dialog")
    dialog.title = Translate("settings_dialog_watch_history_title")
    dialog.message = Translate("settings_dialog_watch_history_message")
    dialog.buttons = [Translate("settings_button_cancel"), Translate("settings_button_clear")]
    dialog.observeField("buttonSelected", "OnClearHistoryConfirmed")
    m.top.dialog = dialog
end sub

sub OnClearHistoryConfirmed(index as Integer)
    if m.top.dialog = invalid then return
    m.top.dialog = invalid

    if index = 1 then
        ' R1 (render-thread unblock): the DELETE rides the scene's ApiTask so
        ' the 35s-bounded transport wait never runs on the render thread. The
        ' 'clearing' -> 'cleared' label transition is now two real UI states
        ' (it used to flash by only after the UI froze mid-request).
        m.statusLabel.text = Translate("settings_status_clearing_history")

        if m.apiTask.state = "run" then return
        m.apiTask.request = { op: "clearWatchHistory" }
        m.apiTask.control = "run"
    end if
end sub

sub TogglePip()
    ' R7.4b: Toggle Picture-in-Picture setting
    current = GetStorage().get("pip_enabled")
    ' Default to true if not set
    if current = invalid or current = "" or current = "true" then
        newValue = "false"
    else
        newValue = "true"
    end if
    GetStorage().set("pip_enabled", newValue)
    GetStorage().flush()
    if newValue = "true" then
        m.statusLabel.text = Translate("settings_status_pip_enabled")
    else
        m.statusLabel.text = Translate("settings_status_pip_disabled")
    end if
end sub

' S-roku-38 (phlix-roku-042): ShowNotifications, TogglePushNotifications and
' ToggleEmailNotifications removed here. They only ever wrote a local
' notification_prefs string that no consumer in the estate reads - the
' client API lost the matching get and update users/me/notifications pair at
' S280 because that route exists on neither hub nor server registry, and the
' server user-settings contract carries no notification key at all. The
' status copy promised a sync that was never possible; the settings rows
' now show honest static info text instead of dead toggles.

sub ShowAbout()
    ' M-ROKU-11: the version used to be a hardcoded "1.0.1" literal, so every
    ' build since R6.1 reported a number unrelated to what was installed. It
    ' now reads roAppInfo.GetVersion() (the stamped manifest major.minor.build
    ' via ChannelInfo in AppContext.brs) - the SAME source the
    ' X-Phlix-Client-Version header carries, so screen and wire can never
    ' disagree, and neither can ever drift from package.json.
    version = GetChannelVersion()
    channel = ChannelInfo()
    deviceModel = GetDeviceModel()
    deviceId = GetStorage().get("device_id")
    videoMode = GetDeviceVideoMode()
    totalMemoryMB = DeviceInfoData().totalMemoryMB

    ' The about_* catalog values already carry their label colon and the
    ' {token} ("Version: {version}"), so the code must append NOTHING but the
    ' line break - the old `+ ": " + value` shape rendered literal braces
    ' plus a doubled colon. video_mode/total_memory are colon-free label
    ' keys, so they keep ": ".
    '
    ' RENDER SURFACE (M-ROKU-11): the status bar Label is height 40 with wrap
    ' unset - per the vendored LabelBase typing, width/height bound a single
    ' clipped line, so the old five-line Chr(10) block could never actually be
    ' read there. The headline stays in the status bar; the full block goes to
    ' detailLabel (width 400, height 540, wrap=true, vertAlign=top), which is
    ' the screen's existing multi-line surface. Focusing another row restores
    ' that row's description - the panel's normal semantics.
    m.statusLabel.text = TranslateWithParams("settings_about_version", { version: version })

    info = TranslateWithParams("settings_about_version", { version: version }) + Chr(10)
    info = info + TranslateWithParams("settings_about_device_model", { model: deviceModel }) + Chr(10)
    info = info + TranslateWithParams("settings_about_device_id", { id: IIF(deviceId <> invalid, deviceId, Translate("settings_about_device_id_unknown")) }) + Chr(10)
    info = info + TranslateWithParams("settings_about_channel_id", { id: channel.channelId }) + Chr(10)
    info = info + TranslateWithParams("settings_about_os_version", { version: GetOSVersionString() }) + Chr(10)
    info = info + Translate("settings_about_video_mode") + ": " + videoMode + Chr(10)
    info = info + Translate("settings_about_total_memory") + ": " + str(totalMemoryMB).trim() + " MB"

    ' Crash surface (Roku's own mechanism, nothing invented): the OS-side
    ' record of why the PREVIOUS run ended. invalid on OS < 13.0 or when the
    ' firmware recorded nothing. console_log is NOT part of this - it only
    ' exists for run_as_process=1 channels and Phlix is not one (docs/
    ' debugging.md carries the honest story).
    info = info + Chr(10) + Translate("settings_about_crash_heading")
    exitInfo = GetLastExitInfo()
    if exitInfo <> invalid and exitInfo.DoesExist("exit_code") then
        info = info + Chr(10) + TranslateWithParams("settings_about_last_exit", {
            code: DiagnosticText(exitInfo.exit_code)
            timestamp: DiagnosticText(exitInfo.timestamp)
        })
    else
        info = info + Chr(10) + Translate("settings_about_last_exit_none")
    end if

    ' Last-N errors recorded on this run's render thread (empty right after a
    ' fresh launch by design - the ring is memory, not a log file; the
    ' cross-run story is the exit record above).
    info = info + Chr(10) + Translate("settings_about_recent_errors")
    ring = GetDiagnosticsRing()
    if ring.Count() = 0 then
        info = info + Chr(10) + Translate("settings_about_no_errors")
    else
        shown = ring.Count()
        cap = DiagnosticsShownCount()
        if shown > cap then shown = cap
        start = ring.Count() - shown
        for n = start to ring.Count() - 1
            entry = ring[n]
            info = info + Chr(10) + TranslateWithParams("settings_about_error_entry", {
                index: DiagnosticText(entry.seq)
                kind: DiagnosticText(entry.kind)
                detail: DiagnosticText(entry.detail)
                elapsed: DiagnosticText(entry.elapsedSec)
            })
        end for
    end if

    m.detailLabel.text = info
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    if not press then return false

    if key = "back" then
        if m.top.dialog <> invalid then
            m.top.dialog = invalid
            return true
        else
            Teardown()
            m.top.requestClose = true
            return true
        end if
    end if

    return false
end function

sub Teardown()
    if m.settingsList <> invalid then
        m.settingsList.unobserveField("itemSelected")
        m.settingsList.unobserveField("itemFocused")
    end if
    ' Paired unobserve for the one-shot ApiTask dispatches (house rule: every
' ObserveField gets an UnObserveField so callbacks cannot outlive the scene).
    if m.apiTask <> invalid then
        m.apiTask.UnObserveField("response")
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
    ' [S-roku-10b] Retire the ShowProfiles handle with its child so the
    ' switcher can be opened again after closing (plain state, no unobserve -
    ' the removal-arm rules above are about observers, not about fields).
    if child = m.profilesScene then m.profilesScene = invalid
    ' [S-roku-45b] Same handle-retire law for the device-session child.
    if child = m.deviceSessionsScene then m.deviceSessionsScene = invalid
    m.top.RemoveChild(child)
    m.top.SetFocus(true)
    ' [S-roku-04 phlix-roku-004] With the dialog child gone, hand focus back to
    ' a live interactive child (the settings list) so selection works again.
    if m.settingsList <> invalid then
        m.settingsList.SetFocus(true)
    end if
end sub

' Helper function to handle conditional values
function IIF(condition as Boolean, trueValue as String, falseValue as String) as String
    if condition then
        return trueValue
    else
        return falseValue
    end if
end function

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("headerLabel")
    if n <> invalid then n.text = Translate("common_settings")
end sub
