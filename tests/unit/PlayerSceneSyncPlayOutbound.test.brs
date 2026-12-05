' ============================================================================
' Headless unit suite: the SPEC §3 OUTBOUND composer half in components/
' PlayerScene.brs — [S-roku-36c] (finding phlix-roku-040, part 3/3).
' [S-roku-36b] landed the CONSUMER side (chat caption, typing banner with a
' 4 s TTL, queue notice, sync-follow); this suite proves the SENDER side:
' the Send Message row while joined, the edge-latched typing flip, the
' 4 s idle self-retract, and the custody folds (send/cancel/fold/reset)
' that must retract the announcement and wipe the draft.
'
' Door: components/PlayerScene.brs ONLY. Fakes are plain assoc stand-ins;
' every leg is Translate-free by design (the composer paths are silent-
' conformant drops and command writes — no caption/status sinks), so no
' locale catalogs load on this path. Era law (S-roku-16 discovery): every
' leg prints its own 'Name passed' trailer and NEVER resets the global
' hdr_fails counter, so a silently aborted leg reddens the runner instead
' of vacuously passing.
'
' Ordering note carried as a code-review claim, not a harness conviction:
' OnSyncChatSendPressed retracts the typing announcement BEFORE writing the
' chat command (StopSelfTyping precedes the chat write), so peers clear
' "is typing…" then render the echo. Both writes land on the same assoc
' field in the harness, so the legs prove the FINAL custody (chat wins)
' and prove the retract write separately (idle/fold legs).
'
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' ============================================================================

function seedOutboundDoor(g as Object) as void
    ' Every sync field the outbound legs touch, mirrored from Init
    ' (S-roku-36b block + the S-roku-36c trio). NEVER touches hdr_fails.
    g.proto = invalid
    g.syncTask = invalid
    g.syncActive = false
    g.syncPanelOpen = false
    g.syncFollowing = false
    g.syncIsHost = false
    g.syncGroupId = ""
    g.yourId = ""
    g.applyingRemote = false
    g.lastReportedPosition = invalid
    g.lastRemoteSeekSec = invalid
    g.pendingRemoteSeekSec = invalid
    g.userSeekInteractMs = 0&
    g.syncSeekRetryTimer = invalid
    g.itemId = ""
    g.isPlaying = false
    g.partyNotice = invalid
    g.partyNoticeLabel = invalid
    g.syncStatusLabel = invalid
    ' S-roku-36b state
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
    ' Init also owns m.syncCodeMode (PlayerScene.brs:260); the chrome law
    ' reads it with `not`, and brs aborts on NOT of a non-Boolean, so the
    ' door mirrors the Init default exactly.
    g.syncCodeMode = false
    ' Chrome nodes: absent until a leg needs them (guards make that safe).
    g.syncGroupList = invalid
    g.syncJoinCodeButton = invalid
    g.syncCreateButton = invalid
    g.syncLeaveButton = invalid
    g.syncChatButton = invalid
    g.syncChatGroup = invalid
    g.syncChatInput = invalid
    g.syncCodeInput = invalid
    g.syncCodePasswordInput = invalid
    g.syncCodeGroup = invalid
end function

function fakeOutNode(visible as Boolean) as Object
    return {
        visible: visible
        focus: ""
        SetFocus: sub(on as Boolean)
            m.focus = on
        end sub
    }
end function

function fakeOutTimer() as Object
    return {
        control: ""
        duration: 0.0
        repeat: false
        ObserveField: sub(field as String, callback as String)
        end sub
        UnObserveField: sub(field as String)
        end sub
    }
end function

' Seed a joined, panel-open session with all chrome fakes present.
function seedOutboundSession(g as Object) as void
    seedOutboundDoor(g)
    g.syncTask = { command: invalid }
    g.syncGroupId = "g1"
    g.syncPanelOpen = true
    g.syncGroupList = fakeOutNode(true)
    g.syncJoinCodeButton = fakeOutNode(true)
    g.syncCreateButton = fakeOutNode(true)
    g.syncLeaveButton = fakeOutNode(true)
    g.syncChatButton = fakeOutNode(true)
    g.syncChatGroup = fakeOutNode(false)
    g.syncChatInput = fakeOutNode(true)
    g.syncCodeInput = fakeOutNode(true)
    g.syncCodePasswordInput = fakeOutNode(true)
    g.syncCodeGroup = fakeOutNode(false)
end function

sub sceneOutboundFail(note as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + note
end sub

' Assoc-presence guard. brs evaluates `and` eagerly (no short-circuit), so
' reading fields off a captured command needs a real gate, not a chained
' `<> invalid and ...` (invalid field access aborts the leg mid-body —
' the vacuous-trailer class the era law defends against).
function outboundIsAA(v as Object) as Boolean
    tp = type(v)
    return tp = "roAssociativeArray" or tp = "AssociativeArray"
end function

' --- Legs -------------------------------------------------------------------

' Structural gate: no task / no learned group id = no composer. A session
' that outlives its connection idles instead of misfiring frames.
sub TestChatTriggerRefusesWhenNotJoined()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncTask = invalid
    OnSyncChatPressed()
    if not (g.syncChatMode = false and g.syncGroupList.visible = true and g.syncChatGroup.visible = false and g.syncChatInput.focus = "") then sceneOutboundFail("not-joined refusal")
    if GetGlobalAA().hdr_fails = 0 then print "TestChatTriggerRefusesWhenNotJoined passed"
end sub

' Joined: the trigger swaps list widgets out and the composer in, and the
' system keyboard rides the focus (join-code TextEditBox precedent).
sub TestChatTriggerOpensComposer()
    g = GetGlobalAA()
    seedOutboundSession(g)
    OnSyncChatPressed()
    if not (g.syncChatMode = true and g.syncGroupList.visible = false and g.syncJoinCodeButton.visible = false and g.syncCreateButton.visible = false and g.syncLeaveButton.visible = false and g.syncChatButton.visible = false and g.syncChatGroup.visible = true and g.syncChatInput.focus = true) then sceneOutboundFail("composer opens")
    if GetGlobalAA().hdr_fails = 0 then print "TestChatTriggerOpensComposer passed"
end sub

' Edge latch: false->true rides the FIRST non-blank change only — further
' keystrokes re-arm the idle timer without spending duplicate frames; a
' blank edit retracts; re-blank is silent.
sub TestTypingEdgeLatchAndRetract()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncChatMode = true
    g.syncTypingIdleTimer = fakeOutTimer()
    g.syncChatInput.text = "a"
    OnSyncChatTextChanged(invalid)
    c1 = g.syncTask.command
    if not (outboundIsAA(c1) and c1.kind = "typing" and c1.is_typing = true and c1.group_id = "g1" and g.syncTypingSent = true and g.syncTypingIdleTimer.control = "start") then sceneOutboundFail("first keystroke announces")
    ' second keystroke: NO new frame, idle re-armed
    g.syncTask.command = invalid
    g.syncChatInput.text = "ab"
    OnSyncChatTextChanged(invalid)
    if not (g.syncTask.command = invalid and g.syncTypingSent = true and g.syncTypingIdleTimer.control = "start") then sceneOutboundFail("duplicate announce spent a frame")
    ' blank edit: retract frame + latch off
    g.syncTask.command = invalid
    g.syncChatInput.text = ""
    OnSyncChatTextChanged(invalid)
    c2 = g.syncTask.command
    if not (outboundIsAA(c2) and c2.kind = "typing" and c2.is_typing = false and g.syncTypingSent = false) then sceneOutboundFail("blank did not retract")
    ' further blank changes: silent
    g.syncTask.command = invalid
    OnSyncChatTextChanged(invalid)
    if not (g.syncTask.command = invalid and g.syncTypingSent = false) then sceneOutboundFail("re-blank spent a frame")
    if GetGlobalAA().hdr_fails = 0 then print "TestTypingEdgeLatchAndRetract passed"
end sub

' Idle fire: the 4 s window mirrors the consumer TTL — a member who stops
' typing without submitting retracts their own banner; a second fire into
' a cleared latch writes nothing.
sub TestTypingIdleFireRetracts()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncChatMode = true
    g.syncTypingSent = true
    g.syncTypingIdleTimer = fakeOutTimer()
    g.syncTypingIdleTimer.control = "start"
    OnSyncTypingIdleFired(invalid)
    c = g.syncTask.command
    if not (outboundIsAA(c) and c.kind = "typing" and c.is_typing = false and g.syncTypingSent = false and g.syncTypingIdleTimer.control = "stop") then sceneOutboundFail("idle fire retracts")
    g.syncTask.command = invalid
    OnSyncTypingIdleFired(invalid)
    if not g.syncTask.command = invalid then sceneOutboundFail("double-fire spent a frame")
    if GetGlobalAA().hdr_fails = 0 then print "TestTypingIdleFireRetracts passed"
end sub

' Send: trimmed text rides a chat command while the group id stays scene-
' learned custody; the draft wipes (the server echo, rendered by 36b's
' caption, is the receipt — no optimistic local push). The composer stays
' open for the next line. Final write custody is chat; the retract-before-
' message order is proven piece-by-piece by the idle/fold legs.
sub TestSendWritesChatAndWipesDraft()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncChatMode = true
    g.syncTypingSent = true
    g.syncTypingIdleTimer = fakeOutTimer()
    g.syncChatInput.text = "hey"
    OnSyncChatSendPressed()
    c = g.syncTask.command
    if not (outboundIsAA(c) and c.kind = "chat" and c.group_id = "g1" and c.message = "hey" and g.syncChatInput.text = "" and g.syncTypingSent = false and g.syncChatMode = true and g.syncTypingIdleTimer.control = "stop") then sceneOutboundFail("send writes chat + wipes")
    if GetGlobalAA().hdr_fails = 0 then print "TestSendWritesChatAndWipesDraft passed"
end sub

' Blank send: the conformant silent drop — nothing written, composer stays
' open with its draft (no focus theatre, no status copy, no frame).
sub TestBlankSendSpendsNothing()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncChatMode = true
    g.syncChatInput.text = "   "
    OnSyncChatSendPressed()
    if not (g.syncTask.command = invalid and g.syncChatMode = true and g.syncChatInput.text = "   ") then sceneOutboundFail("blank send spent something")
    if GetGlobalAA().hdr_fails = 0 then print "TestBlankSendSpendsNothing passed"
end sub

' Cancel folds through ShowSyncListMode — the SAME custody path the back-
' key unwind, leave and close all share: retract announcement, wipe draft,
' restore list chrome, recompute the resting trigger row, focus the row.
sub TestCancelFoldsThroughListMode()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncChatMode = true
    g.syncTypingSent = true
    g.syncTypingIdleTimer = fakeOutTimer()
    g.syncGroupList.visible = false
    g.syncJoinCodeButton.visible = false
    g.syncCreateButton.visible = false
    g.syncLeaveButton.visible = false
    g.syncChatButton.visible = false
    g.syncChatGroup.visible = true
    g.syncChatInput.text = "draft"
    OnSyncChatCancelPressed()
    c = g.syncTask.command
    if not (outboundIsAA(c) and c.kind = "typing" and c.is_typing = false) then sceneOutboundFail("cancel did not retract")
    if not (g.syncChatMode = false and g.syncTypingSent = false and g.syncChatInput.text = "" and g.syncChatGroup.visible = false and g.syncGroupList.visible = true and g.syncJoinCodeButton.visible = true and g.syncCreateButton.visible = true and g.syncLeaveButton.visible = true and g.syncChatButton.visible = true and g.syncJoinCodeButton.focus = true) then sceneOutboundFail("cancel fold")
    if GetGlobalAA().hdr_fails = 0 then print "TestCancelFoldsThroughListMode passed"
end sub

' Trigger row resting state: joined + list mode shows it; chat mode, code
' mode, or a dead join hide it.
sub TestChromeRestingVisibility()
    g = GetGlobalAA()
    seedOutboundSession(g)
    UpdateSyncChatChrome()
    if not g.syncChatButton.visible = true then sceneOutboundFail("chrome: joined list mode shows")
    g.syncChatMode = true
    UpdateSyncChatChrome()
    if not g.syncChatButton.visible = false then sceneOutboundFail("chrome: chat mode hides")
    g.syncChatMode = false
    g.syncCodeMode = true
    UpdateSyncChatChrome()
    if not g.syncChatButton.visible = false then sceneOutboundFail("chrome: code mode hides")
    g.syncCodeMode = false
    g.syncGroupId = ""
    UpdateSyncChatChrome()
    if not g.syncChatButton.visible = false then sceneOutboundFail("chrome: dead join hides")
    if GetGlobalAA().hdr_fails = 0 then print "TestChromeRestingVisibility passed"
end sub

' Text-change feed is composer-only: panel closed, chat mode off, or a dead
' join never spend a typing frame or flip the latch.
sub TestTextChangedGuardedOutsideComposer()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncChatMode = true
    g.syncPanelOpen = false
    g.syncChatInput.text = "a"
    OnSyncChatTextChanged(invalid)
    if not (g.syncTask.command = invalid and g.syncTypingSent = false) then sceneOutboundFail("feed ran with panel closed")
    g.syncPanelOpen = true
    g.syncChatMode = false
    OnSyncChatTextChanged(invalid)
    if not (g.syncTask.command = invalid and g.syncTypingSent = false) then sceneOutboundFail("feed ran outside chat mode")
    g.syncChatMode = true
    g.syncGroupId = ""
    OnSyncChatTextChanged(invalid)
    if not (g.syncTask.command = invalid and g.syncTypingSent = false) then sceneOutboundFail("feed ran on a dead join")
    if GetGlobalAA().hdr_fails = 0 then print "TestTextChangedGuardedOutsideComposer passed"
end sub

' Connection death: the latch clears WITHOUT spending a (doomed) retract
' frame and without disarming the node — the idle timer self-fires into a
' cleared latch, mirroring the inbound prune's discipline.
sub TestResetClearsLatchWithoutWrite()
    g = GetGlobalAA()
    seedOutboundSession(g)
    g.syncTypingSent = true
    g.syncTypingIdleTimer = fakeOutTimer()
    ResetSyncInboundState()
    if not (g.syncTypingSent = false and g.syncTask.command = invalid and g.syncTypingIdleTimer.control = "") then sceneOutboundFail("reset latch silent + timer untouched")
    if GetGlobalAA().hdr_fails = 0 then print "TestResetClearsLatchWithoutWrite passed"
end sub
