' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneTranscodePollExit.test.brs

' ===============================================================
' S-roku-051 [phlix-roku-058] LOW - a degrading transcode-status
' poll must surface its trouble and then give up, instead of
' spinning forever. components/PlayerScene.brs rides the
' EXTRA_SOURCES door (eleventh PlayerScene door entry,
' one-component-per-suite law; the S-roku-27 ProgressBaseline,
' S-roku-56 SessionClassification, S-roku-07 FinalizeOrder,
' S-roku-12 Trickplay, S-roku-06 UpNext, S-roku-36b/c SyncPlay,
' S-roku-018 QualitySwitchGuard, S-roku-019 DurationGuard and
' S-roku-023 ChapterBelt suites own the other ten entries - this
' file never touches them).
'
' The bug class: OnTranscodePollResponse's degraded arm
' (`if resp = invalid or resp.ok = false or resp.data = invalid
' then return`) answered EVERY failed poll with silence while the
' poll timer kept re-arming. A server that refuses the status call
' (transport error, 5xx envelope, boxed/failed parse) therefore
' looked exactly like a server that is still working: the user
' watched the "(Preparing… Ns)" title cue with no hint that the
' wait had gone bad, and the only exit was the reactive 120s
' TIME_BUDGET leg. The finding's indefinite spinner.
'
' The cure counts consecutive degraded answers: each one speaks the
' shipped "Server is temporarily unavailable." line through the
' scene's existing non-blocking advisory (SetProgressWarning ->
' toast + status label, the S-roku-57 route), and
' TranscodePollFailureBudget() consecutive ones stop the poll and
' hand the wait to the EXISTING timeout dialog (Retry re-enters
' through OnTranscodeTimeoutRetry with a fresh cycle). An ANSWERED
' poll ends the streak and clears the advisory. Zero new wire
' codes, zero new locale keys.
'
' Observation seams (brs-safe per the measured gap families):
'   - the dialog POST itself is device-only, measured at this
'     commit: ShowErrorDialog's CreateObject("roSGNode","Dialog")
'     answers invalid under brs (the runner stages no XML component
'     defs, and "Dialog" is not in brs 0.45's ComponentFactory
'     roster), so the body faults at its first dialog write
'     (Utilities.brs:1117 "Attempting to set property on
'     non-iterable value" - probe-measured). The S-roku-018
'     refusal-suite posture therefore carries these legs: the
'     give-up legs neutralise the dialog by seeding m.top invalid
'     (ShowErrorDialog returns at its own scene=invalid guard),
'     and what gets pinned here is the state the exit IS: the
'     counted streak, the surfaced advisory, the stopped poll
'     timer, the cashed-in streak at the give-up, and the named
'     budget. The dialog's four copy keys ride PlayerCopyText, so
'     Check 20 existence-pins each literal against the shipped
'     catalogs, and the sub-budget legs run with a real AA root so
'     g.top.dialog staying invalid is observable.
'   - the give-up's stopTranscodePollTimer runs against that same
'     invalid root, so the sub needed the member-guard idiom this
'     file already runs at every ClosePlayer arm (the m.top
'     RemoveChild guard added with this cure; device-inert, since
'     m.top is always a real node while the scene lives).
'   - the toast door on brs: this suite's root is a live (plain-AA)
'     scene, so SetProgressWarning -> show() -> deliver() walks it and
'     lands on the designed foreign-root silent no-op (GetParent
'     answers invalid, DoesExist("toastSeq") answers false - the
'     ToastManager's own guard, so no notice is written to a node that
'     has no toast channel). The observable the legs assert is the
'     second sink SetProgressWarning owns: the status label plus the
'     identity-remembered progressWarningText. The walker does not
'     chase the door file's outbound refs, so GetToastManager() and
'     ShowErrorDialog are named in the seed to load their files (the
'     DurationGuard / SessionClassification precedent).
'   - the "working" answer the recovery leg feeds is the third
'     non-degraded wire shape: ok=true with a payload, neither
'     "ready" nor "failed", so the leg never reaches
'     CaptureVariants/PlayPreferredOrMaster (the device-coercion brs
'     gap families) and never speaks Translate.
' ===============================================================

sub seedPollExit(g as Object)
    ' Mid-wait state: startTranscode landed a job id and the poll lane is
    ' armed. Every field the degraded/give-up/recovery legs evaluate is
    ' seeded - including the operands behind `and` chains, which
    ' BrightScript evaluates even when the left side is false.
    g.itemId = "media-uuid-s051"
    g.transcodeJobId = "job-abc"
    g.transcodePollStartTime = 0
    g.transcodePollInterval = 1.0
    ' [S-roku-051] The new streak counter (Init/Show/startTranscodePollTimer
    ' all declare it, so the first read is never invalid).
    g.transcodePollFailures = 0
    ' The live poll timer: a handle the give-up leg can be seen stopping.
    g.transcodePollTimer = {
        control: "start"
        duration: 1.0
        UnObserveField: sub(field as String)
        end sub
    }
    g.transcodePollTask = { state: "", control: "", request: invalid }
    g.apiTask = { state: "", control: "", request: invalid }
    ' Advisory sinks: the panel-owned early return stays closed so the
    ' status label actually receives the copy.
    g.syncPanel = { visible: false }
    g.syncStatusLabel = { text: "", visible: true }
    g.progressWarningText = ""
    ' S-roku-57 headless seam - answers the give-up and advisory keys
    ' without the LoadLocaleStrings function-object read Translate performs
    ' first (brs crash family). Values are the shipped catalog lines.
    g.playerWarningCopy = {
        utilities_err_unavailable: "Server is temporarily unavailable."
        common_error: "Error"
        player_err_transcode_timeout: "This video is taking longer than usual to get ready. Choose Retry to keep waiting."
        common_retry: "Retry"
        common_cancel: "Cancel"
    }
    ' The give-up leg reaches for ShowErrorDialog (source/lib/Utilities.brs,
    ' NOT chased by the door-file walker) and SetProgressWarning reaches for
    ' GetToastManager (source/lib/ToastManager.brs): naming them here seeds
    ' them into the load set. scene=invalid returns ShowErrorDialog
    ' immediately, so this pin is inert.
    ShowErrorDialog(invalid, "", "")
    GetToastManager()._pending = []
    ' Scene root: the plain-AA precedent (FinalizeOrder/QualitySwitchGuard)
    ' widened with exactly the members the legs call - the dialog post
    ' landing (dialog), the give-up's re-arm (CreateChild) and the timer
    ' teardown walk (RemoveChild).
    g.top = {
        RemoveChild: sub(child as Object)
        end sub
        ' The toast door's designed foreign-root posture (ToastManager
        ' deliver): a root that answers GetParent with invalid and has no
        ' toastSeq field is a silent no-op, so SetProgressWarning reaches the
        ' status label without faulting the walk (m.top invalid instead
        ' queues into _pending, the pre-attach arm - the DurationGuard
        ' shape; this suite needs a live root for CreateChild/RemoveChild,
        ' so it rides the foreign-root arm).
        GetParent: function() as Object
            return invalid
        end function
        DoesExist: function(field as String) as Boolean
            return false
        end function
        GetChildren: function(index as Integer, depth as Integer) as Object
            return []
        end function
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
        dialog: invalid
        requestClose: false
    }
end sub

function pollExitEvent(data as Object) as Object
    return {
        getData: function() as Object
            return m.respBox
        end function
        respBox: data
    }
end function

sub neutraliseDialog(g as Object)
    ' The S-roku-018 posture: brs cannot build the Dialog node (measured,
    ' header), so the give-up legs hand the dialog an invalid scene -
    ' ShowErrorDialog returns at its own guard and the leg runs to
    ' completion. On device m.top is always a real node.
    g.top = invalid
end sub

sub TestPollInvalidAnswerCountsAndSpeaksStatus()
    ' THE CURE, first leg: a status-less answer (resp invalid - the shape
    ' ApiTask hands back when the transport refused) is a FAILURE, not
    ' silence. RED AT BASE: the guard returned without touching any state,
    ' so neither the streak nor an advisory exists.
    g = GetGlobalAA()
    seedPollExit(g)
    OnTranscodePollResponse(pollExitEvent(invalid))
    assertEqual(g.transcodePollFailures, 1, "a degraded poll answer must be counted")
    assertEqual(g.syncStatusLabel.text, "Server is temporarily unavailable.", "the degradation must surface on the status label")
    assertEqual(g.progressWarningText, "Server is temporarily unavailable.", "the advisory must be remembered for the identity-based clear")
    print "TestPollInvalidAnswerCountsAndSpeaksStatus passed"
end sub

sub TestPollFailedEnvelopeCountsToo()
    ' The degraded family is THREE shapes, not one: ok=false (server
    ' refused) and data=invalid (boxed/failed parse) ride the same arm.
    ' Pinning a second shape stops a cure that counted only resp=invalid.
    g = GetGlobalAA()
    seedPollExit(g)
    OnTranscodePollResponse(pollExitEvent({ ok: false, data: invalid }))
    assertEqual(g.transcodePollFailures, 1, "an ok=false poll answer must be counted")
    OnTranscodePollResponse(pollExitEvent({ ok: true, data: invalid }))
    assertEqual(g.transcodePollFailures, 2, "a payload-less answer must be counted too, consecutively")
    assertEqual(g.syncStatusLabel.text, "Server is temporarily unavailable.", "the advisory still speaks")
    print "TestPollFailedEnvelopeCountsToo passed"
end sub

sub TestPollStreakBelowBudgetKeepsPolling()
    ' NO-REGRESSION: below the ceiling the wait stays non-blocking - the
    ' poll timer keeps running and no dialog posts over a wait the server
    ' may still win. Two answers is budget-1.
    g = GetGlobalAA()
    seedPollExit(g)
    OnTranscodePollResponse(pollExitEvent(invalid))
    OnTranscodePollResponse(pollExitEvent(invalid))
    assertEqual(g.transcodePollFailures, 2, "the streak is still below the ceiling")
    assertTrue(g.transcodePollTimer <> invalid, "the poll must keep running below the give-up budget")
    assertEqual(g.top.dialog, invalid, "a sub-budget streak must never post a dialog")
    print "TestPollStreakBelowBudgetKeepsPolling passed"
end sub

sub TestPollStreakGivesUpByTheBudgetAnswer()
    ' THE ACCEPTANCE, crown leg: the budget-th consecutive degraded answer
    ' stops the poll and takes the dialog leg (the post neutralised per the
    ' header) - the indefinite spinner now has a bounded, user-visible
    ' exit. RED AT BASE: the answer is swallowed, the timer never stops and
    ' the streak never exists.
    g = GetGlobalAA()
    seedPollExit(g)
    OnTranscodePollResponse(pollExitEvent(invalid))
    OnTranscodePollResponse(pollExitEvent(invalid))
    neutraliseDialog(g)
    OnTranscodePollResponse(pollExitEvent(invalid))
    assertTrue(g.transcodePollTimer = invalid, "the give-up must stop the poll timer")
    assertEqual(g.transcodePollFailures, 0, "the streak is cashed in at the give-up, so a late in-flight answer cannot post a second dialog")
    print "TestPollStreakGivesUpByTheBudgetAnswer passed"
end sub

sub TestPollGiveUpThresholdIsTheNamedBudget()
    ' THE PINNED THRESHOLD: the give-up ceiling is the named constant,
    ' exactly 3 - a cure that guessed a different ceiling reddens this leg.
    g = GetGlobalAA()
    seedPollExit(g)
    assertEqual(TranscodePollFailureBudget(), 3, "the give-up budget is pinned at 3 consecutive degraded answers")
    i = 0
    while i < TranscodePollFailureBudget() - 1
        OnTranscodePollResponse(pollExitEvent(invalid))
        i = i + 1
    end while
    assertEqual(g.transcodePollFailures, 2, "budget-1 answers stay counted, not given up")
    assertTrue(g.transcodePollTimer <> invalid, "budget-1 answers keep the poll alive")
    print "TestPollGiveUpThresholdIsTheNamedBudget passed"
end sub

sub TestPollAnsweredStatusClearsTheStreak()
    ' THE RECOVERY arm: a server that starts answering again (a real
    ' "working" payload) ends the streak and clears the advisory it put up,
    ' so a recovered wait never strands stale trouble on screen - and a
    ' healthy answer neither stops the poll nor dialogs.
    g = GetGlobalAA()
    seedPollExit(g)
    OnTranscodePollResponse(pollExitEvent(invalid))
    OnTranscodePollResponse(pollExitEvent(invalid))
    assertTrue(g.transcodePollFailures = 2, "precondition: two degraded answers counted")
    OnTranscodePollResponse(pollExitEvent({ ok: true, data: { status: "working" } }))
    assertEqual(g.transcodePollFailures, 0, "an answered poll ends the streak")
    assertEqual(g.syncStatusLabel.text, "", "the cleared advisory must not strand on the label")
    assertTrue(g.transcodePollTimer <> invalid, "a healthy answer keeps the poll alive")
    assertEqual(g.top.dialog, invalid, "a healthy answer never posts a dialog")
    print "TestPollAnsweredStatusClearsTheStreak passed"
end sub

sub TestFreshPollCycleResetsTheStreak()
    ' THE CYCLE LAW: the patience budget is per poll cycle. Every fresh
    ' start (and the give-up dialog's Retry) routes through
    ' startTranscodePollTimer, which resets backoff AND the streak - else a
    ' single earlier hiccup would hand the user the dialog on the first
    ' failure of the new wait.
    g = GetGlobalAA()
    seedPollExit(g)
    OnTranscodePollResponse(pollExitEvent(invalid))
    OnTranscodePollResponse(pollExitEvent(invalid))
    assertTrue(g.transcodePollFailures = 2, "precondition: two degraded answers counted")
    g.transcodePollTimer = invalid
    startTranscodePollTimer()
    assertEqual(g.transcodePollFailures, 0, "a fresh poll cycle starts the streak from zero")
    assertEqual(g.transcodePollInterval, 1.0, "the backoff resets with the cycle")
    assertTrue(g.transcodePollTimer <> invalid, "the fresh cycle re-arms the timer")
    print "TestFreshPollCycleResetsTheStreak passed"
end sub

sub TestTimeoutRetryReEntryStartsAZeroedStreak()
    ' THE RE-ENTRY CUSTODY: the give-up dialog's Retry IS
    ' OnTranscodeTimeoutRetry, and the wait it restarts must carry the
    ' full patience budget again (the same zeroing the fresh cycle pins,
    ' observed from the retry arm itself, with the job id still live).
    g = GetGlobalAA()
    seedPollExit(g)
    OnTranscodePollResponse(pollExitEvent(invalid))
    OnTranscodePollResponse(pollExitEvent(invalid))
    assertTrue(g.transcodePollFailures = 2, "precondition: two degraded answers counted")
    g.transcodePollTimer = invalid
    OnTranscodeTimeoutRetry(0)
    assertEqual(g.transcodePollFailures, 0, "the give-up Retry restarts the streak from zero")
    assertTrue(g.transcodePollTimer <> invalid, "the give-up Retry re-arms the poll")
    ' Cancel (index 1) takes no re-arm: a second dialog answer must not
    ' restart the wait behind the user's cancel.
    g.transcodePollTimer = invalid
    OnTranscodeTimeoutRetry(1)
    assertEqual(g.transcodePollTimer, invalid, "the cancel arm never re-arms the poll")
    print "TestTimeoutRetryReEntryStartsAZeroedStreak passed"
end sub
