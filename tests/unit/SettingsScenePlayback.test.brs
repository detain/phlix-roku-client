' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/SettingsScenePlayback.test.brs

' ===============================================================
' S-roku-058 [phlix-roku-067] - the Settings playback row is a
' WRITABLE toggle over the server's real playback knob, and the
' display-only theater is pinned away. components/SettingsScene.brs
' rides the EXTRA_SOURCES door. The bug class: the row was "info"
' over a dialog that read GET /me/playback/preferences - a route
' that carries ONLY crossfade fields - and rendered the client's
' own defaults ("Auto", autoplay on) dressed as server truth, with
' no write path at all. The cure: press -> PUT /users/me/settings
' {max_bitrate} on the proven theme-arm leg (the server settings
' whitelist's real playback key, phlix-server
' UserRepository::updateSettings), the local mirror moves ONLY on
' an ok verdict, and the ok verdict chains a fresh getUserSettings
' re-read - server wins, the S-roku-41 posture.
' ===============================================================

sub seedSettings(g)
    ' The Init-time scene state the legs drive, minus the node factory
    ' (roSGNode CreateObject is the documented device-only surface).
    g.settingsItems = []
    g.statusLabel = { text: "" }
    g.detailLabel = { text: "" }
    g.apiTask = {
        state: ""
        control: ""
        request: invalid
    }
    g.userEmail = ""
    g.accountDialog = invalid
    g.profilesScene = invalid
    g.deviceSessionsScene = invalid
    g.serverTheme = ""
    g.themeOptions = invalid
    g.pendingTheme = invalid
    ' [S-roku-058] The playback truth + save custody, seeded bare.
    g.serverBitrate = invalid
    g.pendingBitrate = invalid
    ' The copy seam (PlayerCopyText precedent): the map answers the
    ' legs' assertions without LoadLocaleStrings' function-object state.
    g.phlixSettingsCopy = {
        settings_status_saving_playback: "Saving playback settings…",
        settings_status_playback_saved: "Playback settings saved to your account",
        settings_status_playback_save_failed: "Unable to save the playback settings"
    }
end sub

function playbackEvent(payload as Object) as Object
    return {
        payload: payload
        getData: function() as Object
            return m.payload
        end function
    }
end function

sub TestPlaybackLadderTruthTable()
    ' The two-stop ladder over max_bitrate: 100000000 is the server
    ' default (auto), 5000000 the 5 Mbps saver. Unknown/unread/junk
    ' truth starts at the server default, so the FIRST press engages
    ' the saver; any cap below auto releases it. Boxed numerics
    ' (Double/Float) follow the same law; boxed junk never reaches Int.
    assertEqual(NextPlaybackBitrate(invalid), 5000000)
    assertEqual(NextPlaybackBitrate(100000000), 5000000)
    assertEqual(NextPlaybackBitrate(5000000), 100000000)
    assertEqual(NextPlaybackBitrate(7000000), 100000000)
    assertEqual(NextPlaybackBitrate(200000000), 5000000)
    assertEqual(NextPlaybackBitrate(100000000.0), 5000000)
    assertEqual(NextPlaybackBitrate(5000000.0), 100000000)
    assertEqual(NextPlaybackBitrate("100000000"), 5000000)
    assertEqual(NextPlaybackBitrate({}), 5000000)
    print "TestPlaybackLadderTruthTable passed"
end sub

sub TestPlaybackToggleArmsAndIssues()
    ' THE RED-AT-BASE LEG: at base the row was "info" and this sub did
    ' not exist. The press arms custody from the ladder and issues the
    ' updateUserSettings request in the theme arm's proven shape -
    ' settings:{max_bitrate:N}, the flat map the server whitelist admits.
    g = GetGlobalAA()
    seedSettings(g)
    TogglePlaybackPrefs()
    assertEqual(g.apiTask.request.op, "updateUserSettings")
    assertEqual(g.apiTask.request.settings.max_bitrate, 5000000)
    assertEqual(g.apiTask.control, "run")
    assertEqual(g.pendingBitrate, 5000000)
    assertEqual(g.statusLabel.text, "Saving playback settings…")
    print "TestPlaybackToggleArmsAndIssues passed"
end sub

sub TestPlaybackToggleBusyTaskNeverArms()
    ' CHECK11/RT-091 law on the new dispatch: with another caller's op
    ' in flight the press changes NOTHING server-side - no custody, no
    ' request, no control. The saving line still lands (ShowTheme's
    ' ceremony shape: label first, then the guard).
    g = GetGlobalAA()
    seedSettings(g)
    g.apiTask.state = "run"
    TogglePlaybackPrefs()
    assertEqual(g.apiTask.request, invalid)
    assertEqual(g.apiTask.control, "")
    assertEqual(g.pendingBitrate, invalid)
    assertEqual(g.statusLabel.text, "Saving playback settings…")
    print "TestPlaybackToggleBusyTaskNeverArms passed"
end sub

sub TestPlaybackSavedVerdictMirrorsAndChainsReread()
    ' The acceptance leg: an ok verdict settles the local truth (mirror
    ' moves ONLY on ok - the S-roku-41 server-wins posture), clears
    ' custody, speaks the saved copy, and chains the fresh
    ' getUserSettings re-read on the guarded task.
    g = GetGlobalAA()
    seedSettings(g)
    g.serverBitrate = 100000000
    g.pendingBitrate = 5000000
    OnApiResponse(playbackEvent({
        op: "updateUserSettings"
        ok: true
        data: { message: "Settings updated." }
        error: invalid
    }))
    assertEqual(g.serverBitrate, 5000000)
    assertEqual(g.pendingBitrate, invalid)
    assertEqual(g.statusLabel.text, "Playback settings saved to your account")
    assertEqual(g.apiTask.request.op, "getUserSettings")
    assertEqual(g.apiTask.control, "run")
    print "TestPlaybackSavedVerdictMirrorsAndChainsReread passed"
end sub

sub TestPlaybackRejectedVerdictKeepsStaleTruth()
    ' A rejected save says so: the stale truth survives for the next
    ' ladder step, custody clears, the failure copy speaks, and NOTHING
    ' is chained - the server never took the write, so there is no new
    ' truth to read.
    g = GetGlobalAA()
    seedSettings(g)
    g.serverBitrate = 5000000
    g.pendingBitrate = 100000000
    OnApiResponse(playbackEvent({
        op: "updateUserSettings"
        ok: false
        data: invalid
        error: "nope"
    }))
    assertEqual(g.serverBitrate, 5000000)
    assertEqual(g.pendingBitrate, invalid)
    assertEqual(g.statusLabel.text, "Unable to save the playback settings")
    assertEqual(g.apiTask.request, invalid)
    assertEqual(g.apiTask.control, "")
    print "TestPlaybackRejectedVerdictKeepsStaleTruth passed"
end sub

sub TestPlaybackTruthAdoptReadsMaxBitrate()
    ' The getUserSettings arm adopts max_bitrate with the boxed-shape
    ' law: integers and JSON-decoder doubles adopt, boxed junk and an
    ' absent key leave the truth UNREAD (invalid - the ladder starts
    ' from the server default). The theme mirror keeps its own ladder
    ' in the same envelope, and the dual type-spelling
    ' (roAssociative|roAssociativeArray) is what lets this leg convict
    ' the real shape instead of faking one the device rejects.
    g = GetGlobalAA()
    seedSettings(g)
    OnApiResponse(playbackEvent({
        op: "getUserSettings"
        ok: true
        data: { settings: { max_bitrate: 7000000, theme: "jade" } }
        error: invalid
    }))
    assertEqual(g.serverBitrate, 7000000)
    assertEqual(g.serverTheme, "jade")

    OnApiResponse(playbackEvent({
        op: "getUserSettings"
        ok: true
        data: { settings: { max_bitrate: 100000000.0 } }
        error: invalid
    }))
    assertEqual(g.serverBitrate, 100000000)
    ' theme absent from an ok map: the row goes never-chosen, as shipped.
    assertEqual(g.serverTheme, "")

    OnApiResponse(playbackEvent({
        op: "getUserSettings"
        ok: true
        data: { settings: { max_bitrate: "abc" } }
        error: invalid
    }))
    assertEqual(g.serverBitrate, invalid)

    OnApiResponse(playbackEvent({
        op: "getUserSettings"
        ok: true
        data: { settings: { theme: "x" } }
        error: invalid
    }))
    assertEqual(g.serverBitrate, invalid)
    ' An ok truth-land never touches the status line (the saved copy
    ' belongs to the save verdict, not to every read).
    assertEqual(g.statusLabel.text, "")
    print "TestPlaybackTruthAdoptReadsMaxBitrate passed"
end sub

sub TestPlaybackTheaterPinnedAwayHeadless()
    ' THE DISPLAY-ONLY THEATER, PINNED: the getPlaybackPreferences
    ' response arm is gone from this scene, so a stray answer - failure
    ' or the old "prefs" shape - changes NOTHING observable. At base the
    ' ok shape rendered "Quality: Auto"/"Autoplay: On" from a payload
    ' that never carries those fields (the roku-067 fiction), and the
    ' !ok shape called RecordDiagnosticsError before writing the label.
    ' Both are now inert: no label, no custody, no dispatch.
    g = GetGlobalAA()
    seedSettings(g)
    g.statusLabel.text = "before"
    g.serverBitrate = 5000000
    OnApiResponse(playbackEvent({
        op: "getPlaybackPreferences"
        ok: false
        data: invalid
        error: "dead"
    }))
    assertEqual(g.statusLabel.text, "before")
    assertEqual(g.pendingBitrate, invalid)
    assertEqual(g.apiTask.request, invalid)
    assertEqual(g.apiTask.control, "")
    OnApiResponse(playbackEvent({
        op: "getPlaybackPreferences"
        ok: true
        data: { preferences: { quality: "1080p", autoplay: true } }
        error: invalid
    }))
    assertEqual(g.statusLabel.text, "before")
    assertEqual(g.serverBitrate, 5000000)
    assertEqual(g.apiTask.request, invalid)
    print "TestPlaybackTheaterPinnedAwayHeadless passed"
end sub
