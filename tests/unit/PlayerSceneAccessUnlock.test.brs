' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneAccessUnlock.test.brs

' ===============================================================
' S-roku-032 [phlix-roku-036] MEDIUM - an access-schedule block or
' a stream-limit refusal must not be a terminal dead end.
' components/PlayerScene.brs rides the EXTRA_SOURCES door
' (sixteenth PlayerScene door entry, one-component-per-suite law;
' the S-roku-27 ProgressBaseline, S-roku-56 SessionClassification,
' S-roku-07 FinalizeOrder, S-roku-12 Trickplay, S-roku-06 UpNext,
' S-roku-36b SyncPlayInbound, S-roku-36c SyncPlayOutbound, S-roku-018
' QualitySwitchGuard, S-roku-019 DurationGuard, S-roku-023
' ChapterBelt, S-roku-051 TranscodePollExit, S-roku-002
' UpNextStopCustody, S-roku-049 CrownPicker, S-roku-001
' BoxedMasterUrl and S-roku-003 RungMiniMaster suites own the other
' fifteen entries - this file never touches them).
'
' The bug class: both P5-S5 arms were full stops. ShowAccessError
' (the 403 AccessSchedule marker) and ShowStreamLimitError (the 429
' StreamLimitExceeded marker) stopped playback, wrote one catalog
' sentence into the overlay and offered a single OK button whose only
' routing was ClosePlayer. A schedule block is a PROFILE verdict -
' the estate's own unlock ceremony is a PIN - and a 429 is a
' TRANSIENT verdict - another stream ends, the limiter window rolls -
' so on both shapes the user's only door was leaving the player.
'
' The cure reuses what the estate already ships instead of inventing
' a second wire:
'   - the 403 arm opens a PIN ceremony on the overlay and asks the
'     WIRE for the active profile (nothing client-side persists the
'     id - the switchProfile re-mint embeds the claim in the token
'     and stops there), refuses a mistyped PIN through the shipped
'     ProfilePinShapeReason BEFORE the round-trip (no wasted limiter
'     tick; the server owns 5/300s outright), classifies the answer
'     through ProfileVerifyOutcome and re-enters playback through the
'     single custody point RequestStartTranscode on a verified /
'     no-pin verdict;
'   - the 429 arm drives a bounded retry-with-backoff - a one-shot
'     Timer at the named StreamLimitRetryDelay() cadence for at most
'     StreamLimitRetryBudget() arms, then the honest give-up line -
'     while the OK button stays the visible exit.
'
' Observation seams (brs-safe per the measured gap families):
'   - ShowAccessError/ShowStreamLimitError themselves are DEVICE-ONLY
'     legs: CHECK51 R1 pins their message writes to a bare
'     Translate("player_err_*") and Translate faults under brs (the
'     LoadLocaleStrings function-object read - the gap every other
'     PlayerScene suite documents). The WIRING of those two bodies
'     (each now calls OpenAccessUnlock / ArmStreamLimitRetry beside
'     its pinned needle) is what CHECK122 R1/R2 convict statically;
'     this file drives the ceremony and the driver directly, which is
'     where the behavior lives.
'   - every copy sink in the new code reads PlayerCopyText (the
'     S-roku-57 seam), so the legs answer it through the seeded
'     playerWarningCopy AA and never touch Translate.
'   - the Dialog/Timer node gap: ArmStreamLimitRetry builds its timer
'     through m.top.CreateChild("Timer") - the plain-AA root below
'     answers with the same handle shape the S-roku-051 suite seeds.
'     EnsureUnlockTask's CreateObject("roSGNode","ApiTask") is NOT
'     exercised: the legs seed m.unlockTask, so the ceremony's lazy
'     node is never asked for (brs answers invalid for it - the
'     ComponentFactory roster gap).
'   - the ceremony dispatches on its OWN ApiTask node; the playback
'     custody point dispatches on m.apiTask. The legs assert both
'     handles separately, which is what pins the separation.
'   - ProfileSwitchLaws / SafeErrorMessage live outside the door file
'     and the walker does not chase the door's outbound refs, so the
'     seed names them to load their files (the TranscodePollExit
'     GetToastManager precedent).
' ===============================================================

sub seedUnlock(g as Object)
    ' Mid-block state: playback stopped behind the error overlay, the
    ' ceremony's Init handles present. Every field the legs evaluate is
    ' seeded - including the operands behind `and` chains, which
    ' BrightScript evaluates even when the left side is false.
    g.itemId = "media-uuid-s032"

    ' The playback lane (the single custody point's task) - idle, so a
    ' re-dispatch is observable as a request write + control="run".
    g.apiTask = { state: "", control: "", request: invalid }
    ' The ceremony's DEDICATED task - seeded so the brs CreateObject gap
    ' is never reached.
    g.unlockTask = { state: "", control: "", request: invalid }

    ' The overlay trio + the ceremony chrome, as the plain-AA node shape.
    g.errorOverlay = { visible: false }
    g.errorMessageLabel = { text: "" }
    g.errorHeaderLabel = { text: "" }
    g.errorOkButton = { visible: true, focused: false
        SetFocus: sub(f as Boolean)
            m.focused = f
        end sub
    }
    g.unlockPanel = { visible: false }
    g.unlockStatusLabel = { text: "" }
    g.unlockPinInput = { text: "", focused: false
        SetFocus: sub(f as Boolean)
            m.focused = f
        end sub
    }
    g.unlockVerifyButton = { visible: true }
    g.unlockCancelButton = { visible: true }

    ' Ceremony custody (Init declares all of these; the legs read them).
    g.unlockOpen = false
    g.unlockPending = false
    g.unlockProfileId = ""

    ' Retry-driver custody.
    g.streamRetryArms = 0
    g.streamRetryTimer = invalid
    ' The S-roku-26 deferred hook the custody point shares: idle.
    g.transcodeStartTimer = invalid
    g.transcodeStartArms = 0
    g.transcodePollTimer = invalid
    g.transcodePollTask = invalid
    g.trickplayTask = invalid
    g.syncListTask = invalid
    g.upNextRetryTimer = invalid
    g.sessionCompleteWanted = false

    ' Copy seam: the shipped catalog lines (values byte-match the seven
    ' catalogs; CHECK20 existence-pins every PlayerCopyText key).
    g.playerWarningCopy = {
        player_unlock_prompt: "Enter this profile's PIN to watch"
        player_unlock_title: "Unlock Playback"
        player_playback_error: "Playback Error"
        player_unlock_working: "Checking PIN…"
        player_unlock_failed: "That PIN was not accepted. Try again."
        player_unlock_error: "Couldn't check the PIN. Try again later."
        player_stream_retry_wait: "Retrying for a free stream…"
        player_stream_retry_gave_up: "Still no free stream. Choose OK to return."
        profiles_pin_missing: "Enter the PIN for this profile."
        profiles_pin_length: "The PIN must be 4 or 6 digits."
        profiles_pin_digits: "The PIN must contain only digits."
        profiles_throttled: "Too many PIN attempts. Try again in a few minutes."
    }

    ' Outside-the-door loaders (the walker does not chase outbound refs).
    ProfilePinShapeReason("")
    ProfileVerifyOutcome(0, invalid)
    ProfileRowIsActive(invalid)
    ProfileRowIdText(invalid)
    SafeErrorMessage("", "")

    ' Scene root: the plain-AA precedent, widened with exactly the
    ' members the legs call - the timer build (CreateChild), the timer
    ' teardown walk (RemoveChild) and the close custody (requestClose).
    g.top = {
        RemoveChild: sub(child as Object)
        end sub
        Append: sub(child as Object)
        end sub
        CreateChild: function(childType as String) as Object
            return {
                control: ""
                duration: 0.0
                repeat: false
                ObserveField: sub(f as String, cb as String)
                end sub
                UnObserveField: sub(f as String)
                end sub
            }
        end function
        requestClose: false
    }
end sub

function unlockEvent(data as Object) as Object
    return {
        getData: function() as Object
            return m.respBox
        end function
        respBox: data
    }
end function

function listResp(profiles as Object) as Object
    return { op: "listUserProfiles", ok: true, status: 200, data: { profiles: profiles } }
end function

function verifyResp(status as Integer, data as Object) as Object
    return { op: "verifyProfilePin", ok: status >= 200 and status <= 299, status: status, data: data }
end function

sub openCeremonyIdle(g as Object)
    ' The state the 403 arm leaves behind: ceremony open, list answered
    ' with the active row at id 7 (a JSON-number id on purpose - the
    ' ProfileRowIdText stringify law rides leg 2).
    OpenAccessUnlock()
    g.unlockTask.control = ""
    g.unlockTask.request = invalid
    OnUnlockApiResponse(unlockEvent(listResp([
        { id: 3, name: "Kids", is_active: false },
        { id: 7, name: "Joe", is_active: true }
    ])))
end sub

sub TestUnlockOpensTheCeremonyAndAsksTheWire()
    ' THE CURE, first leg: the 403 surface offers the unlock and goes
    ' looking for the active profile on the WIRE. RED AT BASE: none of
    ' this state exists - the overlay's whole answer was the OK button.
    g = GetGlobalAA()
    seedUnlock(g)
    g.errorOverlay.visible = true
    OpenAccessUnlock()
    assertTrue(g.unlockPanel.visible, "the schedule block must offer the PIN ceremony")
    assertEqual(g.errorHeaderLabel.text, "Unlock Playback", "the surface re-titles to the ceremony's own word")
    assertEqual(g.errorOkButton.visible, false, "the quit arm steps aside while the unlock owns the surface")
    assertEqual(g.unlockTask.request.op, "listUserProfiles", "the active profile id is not persisted client-side, so the ceremony asks the wire")
    assertEqual(g.unlockTask.control, "run", "the list ask must go out on the ceremony's own task")
    print "TestUnlockOpensTheCeremonyAndAsksTheWire passed"
end sub

sub TestUnlockListPicksTheActiveRowOffTheWire()
    ' The row resolution: exactly the is_active row, id STRINGIFIED
    ' (ProfileRowIdText - a JSON-number id would crash the URL concat).
    g = GetGlobalAA()
    seedUnlock(g)
    OpenAccessUnlock()
    OnUnlockApiResponse(unlockEvent(listResp([
        { id: 3, name: "Kids", is_active: false },
        { id: 7, name: "Joe", is_active: true }
    ])))
    assertEqual(g.unlockProfileId, "7", "the ceremony adopts the active row's id, stringified")
    assertEqual(g.unlockStatusLabel.text, "", "a resolved row speaks nothing")
    print "TestUnlockListPicksTheActiveRowOffTheWire passed"
end sub

sub TestUnlockListRefusesJunkShapes()
    ' The CHECK26 drill-your-own-reads contract: a refused envelope, a
    ' payload with no profiles key and a boxed-non-array all speak the
    ' honest error and adopt NO id (a garbage row must never reach the
    ' verify concat).
    g = GetGlobalAA()
    seedUnlock(g)
    OpenAccessUnlock()
    OnUnlockApiResponse(unlockEvent({ op: "listUserProfiles", ok: false, status: 500, data: invalid }))
    assertEqual(g.unlockProfileId, "", "a refused list adopts no id")
    assertEqual(g.unlockStatusLabel.text, "Couldn't check the PIN. Try again later.", "the failure speaks")
    OnUnlockApiResponse(unlockEvent({ op: "listUserProfiles", ok: true, status: 200, data: {} }))
    assertEqual(g.unlockProfileId, "", "a payload without a profiles key adopts no id")
    OnUnlockApiResponse(unlockEvent({ op: "listUserProfiles", ok: true, status: 200, data: { profiles: "not-an-array" } }))
    assertEqual(g.unlockProfileId, "", "a boxed-non-array profiles value adopts no id")
    ' A well-shaped list with no active row is its own honest refusal.
    OnUnlockApiResponse(unlockEvent(listResp([{ id: 3, is_active: false }])))
    assertEqual(g.unlockProfileId, "", "no active row means no id to verify")
    assertEqual(g.unlockStatusLabel.text, "Couldn't check the PIN. Try again later.", "the no-row case speaks too")
    print "TestUnlockListRefusesJunkShapes passed"
end sub

sub TestUnlockVerifyRefusesBadPinShapesWithoutTheWire()
    ' THE LIMITER-PRESERVING LAW (the ProfilesScene ceremony's own):
    ' ProfilePinShapeReason refuses missing / wrong-length / non-digit
    ' input with NO round-trip, so a fumble never burns one of the
    ' server's 5 strikes. RED AT BASE: there is no dispatch to refuse.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.unlockPinInput.text = ""
    OnUnlockVerifyPressed(0)
    assertEqual(g.unlockStatusLabel.text, "Enter the PIN for this profile.", "the missing-PIN word speaks")
    assertEqual(g.unlockTask.control, "", "a shape refusal must never touch the wire (no wasted limiter tick)")
    g.unlockPinInput.text = "12"
    OnUnlockVerifyPressed(0)
    assertEqual(g.unlockStatusLabel.text, "The PIN must be 4 or 6 digits.", "the length refusal speaks")
    assertEqual(g.unlockTask.control, "", "the length refusal stays off the wire too")
    g.unlockPinInput.text = "12a4"
    OnUnlockVerifyPressed(0)
    assertEqual(g.unlockStatusLabel.text, "The PIN must contain only digits.", "the digit refusal speaks")
    assertEqual(g.unlockTask.control, "", "the digit refusal stays off the wire")
    print "TestUnlockVerifyRefusesBadPinShapesWithoutTheWire passed"
end sub

sub TestUnlockVerifyDispatchesOnTheDedicatedTask()
    ' A wire-legal PIN dispatches verifyProfilePin ON THE CEREMONY'S OWN
    ' node (never the playback lane) carrying the resolved id, and the
    ' ceremony mutex refuses a second in-flight verify.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.unlockPinInput.text = "1234"
    OnUnlockVerifyPressed(0)
    assertEqual(g.unlockTask.request.op, "verifyProfilePin", "the ceremony rides the estate's verify op")
    assertEqual(g.unlockTask.request.profileId, "7", "the verify names the active row")
    assertEqual(g.unlockTask.request.pin, "1234", "the digits ride the wire")
    assertEqual(g.unlockTask.control, "run", "the verify goes out")
    assertEqual(g.apiTask.control, "", "the ceremony never dispatches on the playback lane")
    assertTrue(g.unlockPending, "the mutex is armed while the verdict is in flight")
    ' A second press must not re-dispatch over the live one.
    g.unlockTask.request = invalid
    OnUnlockVerifyPressed(0)
    assertEqual(g.unlockTask.request, invalid, "one verify in flight - a second press is refused")
    print "TestUnlockVerifyDispatchesOnTheDedicatedTask passed"
end sub

sub TestUnlockMismatchKeepsCeremonyOpenAndWipesDigits()
    ' The verdict table's mismatch arm: the ceremony STAYS OPEN (the
    ' viewer may simply mistype), the digits wipe, the server's own word
    ' wins and the catalog floor speaks when it has none. No teardown,
    ' no re-dispatch.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.unlockPinInput.text = "1234"
    OnUnlockVerifyPressed(0)
    OnUnlockApiResponse(unlockEvent(verifyResp(403, { code: "profile.pin_mismatch", error: "Wrong PIN." })))
    assertTrue(g.unlockPanel.visible, "a mismatch keeps the ceremony open")
    assertEqual(g.unlockPinInput.text, "", "the wrong digits are wiped")
    assertEqual(g.unlockStatusLabel.text, "Wrong PIN.", "the server word rides first")
    assertEqual(g.apiTask.control, "", "a mismatch never re-enters playback")
    assertFalse(g.unlockPending, "the mutex is released with the verdict")
    ' A wordless mismatch falls to the catalog copy, not a blank label.
    OnUnlockApiResponse(unlockEvent(verifyResp(403, { code: "profile.pin_mismatch" })))
    assertEqual(g.unlockStatusLabel.text, "That PIN was not accepted. Try again.", "the catalog floor speaks when the wire is silent")
    print "TestUnlockMismatchKeepsCeremonyOpenAndWipesDigits passed"
end sub

sub TestUnlockThrottleSpeaksTheLimiterWord()
    ' The 429 arm of the table: the SERVER owns attempt policy (5/300s),
    ' so the ceremony reports and counts NOTHING locally - and above all
    ' dispatches nothing further.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.unlockPinInput.text = "1234"
    OnUnlockVerifyPressed(0)
    OnUnlockApiResponse(unlockEvent(verifyResp(429, { code: "rate_limited" })))
    assertEqual(g.unlockStatusLabel.text, "Too many PIN attempts. Try again in a few minutes.", "the throttle speaks the shipped limiter line")
    assertTrue(g.unlockPanel.visible, "a throttle does not eject the viewer")
    assertFalse(g.unlockPending, "the throttle releases the mutex - the ceremony counts NO strikes locally")
    ' The verdict itself dispatched nothing: control still reads the single
    ' verify the press ran, never a second write behind the throttle.
    assertEqual(g.unlockTask.request.op, "verifyProfilePin", "the throttle arm dispatches nothing new")
    print "TestUnlockThrottleSpeaksTheLimiterWord passed"
end sub

sub TestUnlockVerifiedReDispatchesPlayback()
    ' THE ACCEPTANCE, crown leg: a verified PIN is not a message - it
    ' puts the blocked request back on the wire through the SINGLE
    ' custody point, folds the ceremony and takes the overlay down.
    ' RED AT BASE: the OK button's only routing was ClosePlayer.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.errorOverlay.visible = true
    g.unlockPinInput.text = "1234"
    OnUnlockVerifyPressed(0)
    OnUnlockApiResponse(unlockEvent(verifyResp(200, {})))
    assertFalse(g.unlockPanel.visible, "the ceremony folds on the grant")
    assertEqual(g.errorOverlay.visible, false, "the block's overlay comes down")
    assertEqual(g.apiTask.request.op, "startTranscode", "the blocked request goes out again through the one custody point")
    assertEqual(g.apiTask.control, "run", "the re-dispatch runs")
    assertEqual(g.apiTask.request.itemId, "media-uuid-s032", "the same item is what replays")
    print "TestUnlockVerifiedReDispatchesPlayback passed"
end sub

sub TestUnlockNoPinVerdictUnlocksToo()
    ' The asymmetry law (the estate's own): the profile list carries no
    ' has-PIN flag and 409 profile.no_pin means NOTHING to verify - so
    ' it PROCEEDS like a grant instead of stranding the viewer.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.errorOverlay.visible = true
    g.unlockPinInput.text = "1234"
    OnUnlockVerifyPressed(0)
    OnUnlockApiResponse(unlockEvent(verifyResp(409, { code: "profile.no_pin" })))
    assertEqual(g.apiTask.request.op, "startTranscode", "a no-pin verdict proceeds like a verified one")
    assertFalse(g.unlockPanel.visible, "and the ceremony folds with it")
    print "TestUnlockNoPinVerdictUnlocksToo passed"
end sub

sub TestLateAnswerAfterCancelIsDropped()
    ' The belt (the OnPinVerifyResponse posture): a verdict that lands
    ' after the viewer cancelled belongs to no ceremony - it must not
    ' replay playback behind them.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.errorOverlay.visible = true
    g.unlockPinInput.text = "1234"
    OnUnlockVerifyPressed(0)
    CloseAccessUnlock()
    OnUnlockApiResponse(unlockEvent(verifyResp(200, {})))
    assertEqual(g.apiTask.control, "", "a late grant never re-displays the blocked request")
    assertEqual(g.unlockProfileId, "", "the closed ceremony holds no id")
    print "TestLateAnswerAfterCancelIsDropped passed"
end sub

sub TestStreamLimitArmsTheNamedBackoffCadence()
    ' THE 429 CURE, first leg: a limit refusal arms ONE one-shot timer
    ' at the named cadence and says so on the surface the user is
    ' looking at. Single-flight: a re-entered 429 never stacks drivers.
    g = GetGlobalAA()
    seedUnlock(g)
    g.errorOverlay.visible = true
    ArmStreamLimitRetry()
    assertTrue(g.streamRetryTimer <> invalid, "the transient refusal arms a retry")
    assertEqual(g.streamRetryTimer.duration, StreamLimitRetryDelay(), "the timer rides the named cadence")
    assertEqual(g.streamRetryTimer.control, "start", "the timer is running")
    assertEqual(g.streamRetryArms, 1, "one arm spent")
    assertEqual(g.errorMessageLabel.text, "Retrying for a free stream…", "the wait is visible on the overlay the user sees")
    firstDuration = g.streamRetryTimer.duration
    firstArms = g.streamRetryArms
    ArmStreamLimitRetry()
    assertEqual(g.streamRetryTimer.duration, firstDuration, "a second 429 never stacks a second driver")
    assertEqual(g.streamRetryArms, firstArms, "and never double-spends the budget")
    print "TestStreamLimitArmsTheNamedBackoffCadence passed"
end sub

sub TestStreamLimitRetryThresholdsAreTheNamedConstants()
    ' THE PINNED CADENCE: 10 s x 3 arms (~30 s of patience). A cure that
    ' guessed a different ceiling or hammered a 429 every second reddens
    ' this leg - the limiter window is minutes, not ticks.
    g = GetGlobalAA()
    seedUnlock(g)
    assertEqual(StreamLimitRetryDelay(), 10.0#, "the retry cadence is pinned at 10 seconds")
    assertEqual(StreamLimitRetryBudget(), 3, "the patience budget is pinned at 3 arms")
    print "TestStreamLimitRetryThresholdsAreTheNamedConstants passed"
end sub

sub TestStreamLimitFireReEntersTheCustodyPoint()
    ' The fire clears its handle FIRST, then re-enters the single
    ' custody point - never dispatching over a busy task (CHECK11's busy
    ' guard lives inside RequestStartTranscode itself).
    g = GetGlobalAA()
    seedUnlock(g)
    ArmStreamLimitRetry()
    OnStreamLimitRetryFire()
    assertEqual(g.streamRetryTimer, invalid, "the handle is cleared at the fire, so the next 429 can re-arm")
    assertEqual(g.apiTask.request.op, "startTranscode", "the fire goes through the one custody point")
    assertEqual(g.apiTask.control, "run", "the retry dispatch runs")
    ' A busy playback lane must NOT be double-flighted: the custody
    ' point defers through the existing S-roku-26 hook instead.
    g.apiTask.control = ""
    g.apiTask.request = invalid
    g.apiTask.state = "run"
    ArmStreamLimitRetry()
    OnStreamLimitRetryFire()
    assertEqual(g.apiTask.request, invalid, "a still-busy task is never dispatched over")
    print "TestStreamLimitFireReEntersTheCustodyPoint passed"
end sub

sub TestStreamLimitGiveUpAtBudgetSpeaksTheHonestLine()
    ' THE BOUNDED END (the anti-infinite-spinner half): once the patience
    ' budget is spent the driver stops arming and the overlay says the
    ' true thing - still no stream, OK is the exit. No silent retry
    ' forever, no silent give-up.
    g = GetGlobalAA()
    seedUnlock(g)
    g.errorOverlay.visible = true
    i = 0
    while i < StreamLimitRetryBudget()
        ArmStreamLimitRetry()
        OnStreamLimitRetryFire()
        i = i + 1
    end while
    assertEqual(g.streamRetryArms, 3, "the budget is fully spent")
    ArmStreamLimitRetry()
    assertEqual(g.streamRetryTimer, invalid, "a spent budget arms no further timer")
    assertEqual(g.errorMessageLabel.text, "Still no free stream. Choose OK to return.", "the give-up line is honest and terminal-by-choice, not by silence")
    print "TestStreamLimitGiveUpAtBudgetSpeaksTheHonestLine passed"
end sub

sub TestStopStreamLimitRetryClearsHandleAndArms()
    ' The stop-and-drop custody every exit shares: paired unobserve,
    ' handle dropped, arms forgotten - so the NEXT block starts with the
    ' full patience budget rather than the previous one's leftovers.
    g = GetGlobalAA()
    seedUnlock(g)
    ArmStreamLimitRetry()
    assertTrue(g.streamRetryTimer <> invalid, "precondition: a driver is live")
    StopStreamLimitRetry()
    assertEqual(g.streamRetryTimer, invalid, "the timer is gone")
    assertEqual(g.streamRetryArms, 0, "the arms are forgotten")
    ArmStreamLimitRetry()
    assertEqual(g.streamRetryArms, 1, "a fresh block gets the whole budget again")
    print "TestStopStreamLimitRetryClearsHandleAndArms passed"
end sub

sub TestBackUnwindsTheCeremonyBeforeThePlayer()
    ' The C03 frontmost-surface law: while the PIN ceremony owns the
    ' screen, BACK folds the CEREMONY and tears nothing down - the
    ' player survives the keypress (the overlay's OK button is back).
    g = GetGlobalAA()
    seedUnlock(g)
    g.errorOverlay.visible = true
    OpenAccessUnlock()
    assertTrue(g.unlockPanel.visible, "precondition: the ceremony is up")
    OnBackPressed()
    assertEqual(g.unlockPanel.visible, false, "BACK unwinds the ceremony first")
    assertEqual(g.top.requestClose, false, "and the player is NOT torn down past it")
    assertEqual(g.errorOkButton.visible, true, "Cancel hands the quit arm back")
    assertEqual(g.errorHeaderLabel.text, "Playback Error", "the header folds back to the plain error title")
    print "TestBackUnwindsTheCeremonyBeforeThePlayer passed"
end sub

sub TestCeremonyCloseWipesTheDigits()
    ' No PIN may strand on a folded ceremony (the same wipe the Profiles
    ' scene's CloseCeremony runs): reopen starts clean, and the resolved
    ' id is forgotten with the open flag.
    g = GetGlobalAA()
    seedUnlock(g)
    openCeremonyIdle(g)
    g.unlockPinInput.text = "1234"
    CloseAccessUnlock()
    assertEqual(g.unlockPinInput.text, "", "the digits are wiped on close")
    assertEqual(g.unlockProfileId, "", "the resolved id dies with the ceremony")
    assertFalse(g.unlockOpen, "the open flag is the belt every late answer reads")
    print "TestCeremonyCloseWipesTheDigits passed"
end sub
