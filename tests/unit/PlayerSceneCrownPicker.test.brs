' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneCrownPicker.test.brs

' ===============================================================
' S-roku-049 [phlix-roku-056] MED - the crown handoff needs a
' keyless entry. components/PlayerScene.brs rides the
' EXTRA_SOURCES door (thirteenth PlayerScene door entry,
' one-component-per-suite law; the S-roku-27 ProgressBaseline,
' S-roku-56 SessionClassification, S-roku-07 FinalizeOrder,
' S-roku-12 Trickplay, S-roku-06 UpNext, S-roku-36b/c SyncPlay,
' S-roku-018 QualitySwitchGuard, S-roku-019 DurationGuard,
' S-roku-023 ChapterBelt, S-roku-051 TranscodePollExit and
' S-roku-002 UpNextStopCustody suites own the other twelve
' entries - this file never touches them).
'
' The bug class: S-roku-36b shipped the host_transfer crown relay
' behind two crown keys - "list" cycled the transfer target, "info"
' confirmed it. Streamliner-era Roku voice remotes ship neither key
' visibly, so the whole handoff affordance was unreachable there,
' with no on-screen hint and no alternative entry.
'
' The cure is the panel's own picker: the Hand Off Hosting row (the
' trigger, visible exactly while this device is the host of a joined
' group) opens an in-panel swap whose Next/Confirm/Cancel buttons
' drive the SAME m.syncTransferTargetId cursor and the SAME
' SendSyncHostTransfer egress the keys drove. The wire shape is
' untouched - these legs pin it.
'
' Observation seams (brs-safe per the measured gap families):
'   - the refusal/hint copy rides PlayerCopyText (the S-roku-57
'     seam): device-identical, since the override map exists only
'     under the harness and the device falls through to the real
'     Translate catalog; CHECK20 existence-pins the literal keys.
'   - the confirm leg's party caption sits behind its node-presence
'     guard (era notice discipline), so with partyNotice +
'     syncStatusLabel invalid the TranslateWithParams argument is
'     never evaluated - the wire write happens FIRST and
'     unconditionally, which is exactly what the crown leg reads.
'   - SyncCrownModeOpen() is the flag reader that survives an
'     unseeded door; this suite seeds it anyway and asserts through
'     it, mirroring what OnKeyEvent tests.
' ===============================================================

sub seedCrownDoor(g as Object)
    ' Every sync field the crown legs touch, mirrored from Init.
    ' NEVER touches hdr_fails.
    g.syncTask = invalid
    g.syncActive = false
    g.syncPanelOpen = true
    g.syncFollowing = false
    g.syncIsHost = false
    g.syncGroupId = ""
    g.yourId = ""
    g.applyingRemote = false
    g.lastReportedPosition = invalid
    g.userSeekInteractMs = 0&
    g.itemId = ""
    g.isPlaying = false
    g.partyNotice = invalid
    g.partyNoticeLabel = invalid
    g.syncStatusLabel = invalid
    ' S-roku-36b state (the crown cursor pair lives here)
    g.syncRoster = {}
    g.syncTyping = {}
    g.syncTypingTimer = invalid
    g.syncQueue = []
    g.syncNudgeApplyMs = invalid
    g.syncTransferTargetId = ""
    g.syncTransferIdx = 0
    g.syncPbsMismatchNotified = false
    ' S-roku-36c state
    g.syncChatMode = false
    g.syncTypingSent = false
    g.syncTypingIdleTimer = invalid
    g.syncCodeMode = false
    ' [S-roku-049] crown picker state
    g.syncCrownMode = false
    ' Chrome nodes: the full panel shape, fakes per the outbound door.
    g.syncGroupList = fakeCrownNode(true)
    g.syncJoinCodeButton = fakeCrownNode(true)
    g.syncCreateButton = fakeCrownNode(true)
    g.syncLeaveButton = fakeCrownNode(true)
    g.syncChatButton = fakeCrownNode(false)
    g.syncChatGroup = fakeCrownNode(false)
    g.syncChatInput = fakeCrownNode(true)
    g.syncCodeInput = fakeCrownNode(true)
    g.syncCodePasswordInput = fakeCrownNode(true)
    g.syncCodeGroup = fakeCrownNode(false)
    g.syncCrownButton = fakeCrownNode(false)
    g.syncCrownGroup = fakeCrownNode(false)
    g.syncCrownPickLabel = { text: "", focus: "", SetFocus: sub(on as Boolean)
        m.focus = on
    end sub }
    g.syncCrownNextButton = fakeCrownNode(true)
    g.syncCrownConfirmButton = fakeCrownNode(true)
    g.syncCrownCancelButton = fakeCrownNode(true)
    ' PlayerCopyText seam (S-roku-57): answers the crown refusal line
    ' without the LoadLocaleStrings function-object read.
    g.playerWarningCopy = {
        player_sync_crown_no_member: "No other members to hand hosting to",
        player_sync_crown_hint: "Choose a member to hand hosting to"
    }
end sub

function fakeCrownNode(visible as Boolean) as Object
    return {
        visible: visible
        focus: ""
        SetFocus: sub(on as Boolean)
            m.focus = on
        end sub
    }
end function

' Seed a joined session where THIS device holds the crown, with two
' peers on the roster.
sub seedCrownHostSession(g as Object)
    seedCrownDoor(g)
    g.syncTask = { command: invalid }
    g.syncGroupId = "g1"
    g.yourId = "me"
    g.syncIsHost = true
    g.syncRoster = { me: "Self", m1: "Ann", m2: "Bo" }
end sub

sub sceneCrownFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + note
end sub

' --- Legs -------------------------------------------------------------------

sub TestCrownTriggerRefusesWhenNotHost()
    ' A member who owns nothing to hand over never opens the form - the
    ' structural gate mirrors the crown-key arm's own precondition.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    g.syncIsHost = false
    OnSyncCrownPressed()
    if not (SyncCrownModeOpen() = false and g.syncCrownGroup.visible = false and g.syncTask.command = invalid) then sceneCrownFail("non-host refusal")
    assertTrue(SyncCrownModeOpen() = false, "a guest must not open the crown picker")
    assertTrue(g.syncCrownGroup.visible = false, "the picker form stays folded for a guest")
    assertTrue(g.syncTask.command = invalid, "a guest press spends no frame")
    print "TestCrownTriggerRefusesWhenNotHost passed"
end sub

sub TestCrownTriggerRefusesWhenNotJoined()
    ' The other half of the structural gate: no task / no learned group id.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    g.syncGroupId = ""
    OnSyncCrownPressed()
    assertTrue(SyncCrownModeOpen() = false, "an unjoined session must not open the picker")
    assertTrue(g.syncCrownGroup.visible = false)
    print "TestCrownTriggerRefusesWhenNotJoined passed"
end sub

sub TestCrownPressOpensPickerWithFirstPick()
    ' THE ACCEPTANCE LEG: the picker sets the scrub (transfer) target with
    ' no list/info dependency - the first press IS the first pick, and the
    ' form lands on the roster name.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    OnSyncCrownPressed()
    assertTrue(SyncCrownModeOpen() = true, "the host press opens the picker")
    assertTrue(g.syncCrownGroup.visible = true, "the form swaps in")
    assertTrue(g.syncGroupList.visible = false, "the list folds behind the form")
    assertTrue(g.syncTransferTargetId = "m1" or g.syncTransferTargetId = "m2", "the press cycles the first pick (the same cursor the list key drove)")
    assertTrue(g.syncCrownPickLabel.text = "Ann" or g.syncCrownPickLabel.text = "Bo", "the form renders the picked member's roster name")
    assertTrue(g.syncCrownNextButton.focus = true, "focus lands on the walkable controls")
    print "TestCrownPressOpensPickerWithFirstPick passed"
end sub

sub TestCrownNextAdvancesTheSameCursor()
    ' Next drives exactly CycleSyncTransferTarget - the list key's own
    ' function - so the two entries cannot diverge.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    OnSyncCrownPressed()
    first = g.syncTransferTargetId
    OnSyncCrownNextPressed()
    second = g.syncTransferTargetId
    assertTrue(first <> second, "Next advances the cursor")
    assertTrue(second = "m1" or second = "m2", "the cursor stays on the roster minus ourselves")
    assertTrue(g.syncCrownPickLabel.text = SyncRosterName(second), "the label follows the fresh pick")
    print "TestCrownNextAdvancesTheSameCursor passed"
end sub

sub TestCrownConfirmWritesTheWireAndFolds()
    ' THE CROWN LEG: the handoff wire shape is byte-identical to the part-1
    ' contract (kind/group_id/current_host_id/new_host_id), the egress is
    ' the same SendSyncHostTransfer the info key calls, and the pick
    ' custody dies with the fold.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    OnSyncCrownPressed()
    target = g.syncTransferTargetId
    OnSyncCrownConfirmPressed()
    cmd = g.syncTask.command
    if cmd = invalid then sceneCrownFail("confirm wrote nothing")
    if type(cmd) = "roAssociativeArray" or type(cmd) = "AssociativeArray" then
        assertTrue(cmd.kind = "host_transfer", "the wire kind is the part-1 arm")
        assertTrue(cmd.group_id = "g1")
        assertTrue(cmd.current_host_id = "me", "the crown leaves from us")
        assertTrue(cmd.new_host_id = target, "the crown lands on the picker's target")
    end if
    assertTrue(SyncCrownModeOpen() = false, "confirm folds the form")
    assertTrue(g.syncCrownGroup.visible = false)
    assertTrue(g.syncTransferTargetId = "", "the pick custody dies with the fold")
    print "TestCrownConfirmWritesTheWireAndFolds passed"
end sub

sub TestCrownCancelNeverTouchesTheWire()
    ' Folding without handing over: no command, custody cleared, list back.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    OnSyncCrownPressed()
    OnSyncCrownCancelPressed()
    assertTrue(g.syncTask.command = invalid, "cancel spends no frame")
    assertTrue(SyncCrownModeOpen() = false, "cancel folds the form")
    assertTrue(g.syncTransferTargetId = "", "a half-picked target must not survive the fold")
    assertTrue(g.syncGroupList.visible = true, "the list returns")
    print "TestCrownCancelNeverTouchesTheWire passed"
end sub

sub TestCrownEmptyRosterRefusesWithHonestLine()
    ' The finding's hint half: a host with nobody to hand to is ANSWERED on
    ' the status line, not shown a form it cannot complete.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    g.syncRoster = { me: "Self" }
    g.syncStatusLabel = { text: "", visible: true }
    OnSyncCrownPressed()
    assertTrue(SyncCrownModeOpen() = false, "no peers, no picker")
    assertEqual(g.syncStatusLabel.text, "No other members to hand hosting to", "the refusal speaks the shipped line")
    print "TestCrownEmptyRosterRefusesWithHonestLine passed"
end sub

sub TestCrownChromeRestingVisibility()
    ' UpdateSyncCrownChrome recomputes the trigger row from join state,
    ' exactly like the chat trigger: host+joined in list mode shows it, a
    ' guest hides it, and an open form hides the row that opened it.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    UpdateSyncCrownChrome()
    assertTrue(g.syncCrownButton.visible = true, "a host in a joined group sees the row")
    g.syncIsHost = false
    UpdateSyncCrownChrome()
    assertTrue(g.syncCrownButton.visible = false, "a guest never sees the row")
    g.syncIsHost = true
    g.syncCrownMode = true
    UpdateSyncCrownChrome()
    assertTrue(g.syncCrownButton.visible = false, "the resting row hides while the form is open")
    print "TestCrownChromeRestingVisibility passed"
end sub

sub TestCrownListModeFoldClearsCustody()
    ' The panel-wide fold (CloseSyncPanel / back / leave all run it) wipes
    ' the crown swap: flag, form, and a half-picked target - the same
    ' stranded-input law MJ-2 bound to the code form.
    g = GetGlobalAA()
    seedCrownHostSession(g)
    OnSyncCrownPressed()
    assertTrue(g.syncTransferTargetId <> "", "pick armed before the fold")
    ShowSyncListMode()
    assertTrue(SyncCrownModeOpen() = false, "the fold retires the crown mode")
    assertTrue(g.syncCrownGroup.visible = false, "the form retracts")
    assertTrue(g.syncTransferTargetId = "", "the half-pick never survives into list mode")
    assertTrue(g.syncCrownButton.visible = true, "the host's trigger row re-derives visible")
    print "TestCrownListModeFoldClearsCustody passed"
end sub
