'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/components/PlayerScene.brs

' copyright 2026 Joe Huss
'


' ===========================================
' Phlix Player Scene
' Handles video playback on Roku
' ===========================================

sub Init()
    ApplyXmlChrome()
    ' Create video player
    m.videoPlayer = m.top.FindNode("videoPlayer")
    m.videoPlayer.EnableCookies()
    m.videoPlayer.SetCertificatesFile("common:/certs/ca-bundle.crt")

    ' R2.2: Set focus on Video node so Roku's built-in trick-play UI
    ' (slow-mo, instant replay via transport keys) works correctly.
    m.videoPlayer.SetFocus(true)

    ' Set up listeners
    m.videoPlayer.ObserveField("state", "OnPlayerStateChange")
    m.videoPlayer.ObserveField("position", "OnPositionUpdate")
    m.videoPlayer.ObserveField("buffering", "OnBufferingChange")

    ' R6.5: Observe globalCaptionMode changes (user can change from Roku menu during playback)
    m.videoPlayer.ObserveField("globalCaptionMode", "OnCaptionModeChanged")

    ' UI nodes
    m.progressBar = m.top.FindNode("progressBar")
    m.progressTrack = m.top.FindNode("progressTrack")
    m.timeLabel = m.top.FindNode("timeLabel")
    m.titleLabel = m.top.FindNode("titleLabel")
    m.backButton = m.top.FindNode("backButton")
    m.controlsOverlay = m.top.FindNode("controlsOverlay")

    ' R2.2: Buffering spinner
    m.bufferingSpinner = m.top.FindNode("bufferingSpinner")

    ' R2.1: Controls auto-hide timer (one-shot, created in ShowControls)
    m.controlsHideTimer = invalid
    ' C20 [review roku__gameux C1]: one-shot per item - the first "playing"
    ' transition passively reveals the control surface so it is discoverable
    ' (resets in Show()).
    m.controlsShownAtStart = false

    ' Setup button handlers
    if m.backButton <> invalid then
        m.backButton.ObserveField("buttonSelected", "OnBackPressed")
    end if

    ' Skip button - observe skipRequested interface field (SkipButton handles buttonSelected internally)
    m.skipButton = m.top.FindNode("skipButton")
    if m.skipButton <> invalid then
        m.skipButton.ObserveField("skipRequested", "OnSkipRequested")
    end if

    ' C20 [review roku__gameux C1]: the centre transport buttons live INSIDE
    ' controlsOverlay. Before this lane the overlay never showed, so they had
    ' zero references; a now-visible focusable button with no observer would
    ' just be the next dead end. Wire them to the same logic the transport
    ' keys drive (paired unobserve in ClosePlayer).
    m.rewindButton = m.top.FindNode("rewindButton")
    m.playPauseButton = m.top.FindNode("playPauseButton")
    m.forwardButton = m.top.FindNode("forwardButton")
    if m.rewindButton <> invalid then m.rewindButton.ObserveField("buttonSelected", "OnRewindPressed")
    if m.playPauseButton <> invalid then m.playPauseButton.ObserveField("buttonSelected", "OnPlayPausePressed")
    if m.forwardButton <> invalid then m.forwardButton.ObserveField("buttonSelected", "OnForwardPressed")
    ' MJ-11 [review roku__writer M-ROKU-11]: the transport cluster rendered as
    ' three blank buttons — the XML carries no chrome literals (Check 25 law)
    ' and nothing ever set a title. Catalog-backed .brs writes, SkipButton's
    ' label idiom; the play/pause title follows the player state (see
    ' OnPlayerStateChange arms), seeded here as "Play" (nothing is playing yet).
    if m.rewindButton <> invalid then m.rewindButton.text = Translate("player_btn_rewind")
    if m.forwardButton <> invalid then m.forwardButton.text = Translate("player_btn_forward")
    if m.playPauseButton <> invalid then m.playPauseButton.text = Translate("player_btn_play")

    ' ============================================================= '
    ' P3-S4 Sleep Timer: init and wire up UI nodes. Additive -        '
    ' default playback path is byte-unchanged when never used.        '
    ' ============================================================= '
    m.sleepTimerLabel = m.top.FindNode("sleepTimerLabel")
    m.sleepTimerPanel = m.top.FindNode("sleepTimerPanel")
    m.sleepTimerPresetList = m.top.FindNode("sleepTimerPresetList")
    m.sleepTimerCancelButton = m.top.FindNode("sleepTimerCancelButton")
    m.sleepTimerStatusLabel = m.top.FindNode("sleepTimerStatusLabel")
    m.sleepTimer = SleepTimer()
    m.sleepTimer.init(m.sleepTimerLabel, m.sleepTimerPanel, m.sleepTimerPresetList, m.sleepTimerStatusLabel, m.top)
    m.sleepTimer.setVideoPlayer(m.videoPlayer)
    m.sleepTimer.onTimerFire = SleepTimerFire

    if m.sleepTimerPresetList <> invalid then m.sleepTimerPresetList.ObserveField("itemSelected", "OnSleepTimerPresetSelected")
    if m.sleepTimerCancelButton <> invalid then m.sleepTimerCancelButton.ObserveField("buttonSelected", "OnSleepTimerCancelPressed")

    ' R2.6: Wire up the Sleep button to open the timer panel
    m.sleepButton = m.top.FindNode("sleepButton")
    if m.sleepButton <> invalid then m.sleepButton.ObserveField("buttonSelected", "OnSleepButtonPressed")

    ' [S-roku-47 phlix-roku-077] Marker create surface: same additive shape
    ' as the sleep trio - a transport-row button opening a type-picker panel
    ' whose rows stamp the playhead at open time (see ToggleMarkerPanel).
    m.markerButton = m.top.FindNode("markerButton")
    if m.markerButton <> invalid then m.markerButton.ObserveField("buttonSelected", "OnMarkerButtonPressed")
    m.markerPanel = m.top.FindNode("markerPanel")
    m.markerTypeList = m.top.FindNode("markerTypeList")
    if m.markerTypeList <> invalid then m.markerTypeList.ObserveField("itemSelected", "OnMarkerTypeSelected")
    m.markerCancelButton = m.top.FindNode("markerCancelButton")
    if m.markerCancelButton <> invalid then m.markerCancelButton.ObserveField("buttonSelected", "OnMarkerCancelPressed")

    ' ============================================================= '
    ' P3-S4 Picture-in-Picture: PiP snapshot overlay. Additive -      '
    ' default playback path is byte-unchanged when never used.        '
    ' ============================================================= '
    m.pipButton = m.top.FindNode("pipButton")
    m.pipSnapshotContainer = m.top.FindNode("pipSnapshotContainer")
    m.pipSnapshotImage = m.top.FindNode("pipSnapshotImage")
    m.pipExitButton = m.top.FindNode("pipExitButton")
    m.pipActive = false

    if m.pipButton <> invalid then m.pipButton.ObserveField("buttonSelected", "OnPipButtonPressed")
    if m.pipExitButton <> invalid then m.pipExitButton.ObserveField("buttonSelected", "OnPipExitPressed")

    ' R7.4b: Respect pip_enabled setting - hide PiP button if disabled
    pipEnabled = GetStorage().get("pip_enabled")
    if pipEnabled = "false" and m.pipButton <> invalid then
        m.pipButton.visible = false
    end if

    ' R2.5: Chapters button - opens chapter picker overlay
    m.chapterButton = m.top.FindNode("chapterButton")
    if m.chapterButton <> invalid then m.chapterButton.ObserveField("buttonSelected", "OnChapterButtonPressed")

    ' ApiTask: one-shot transcode start (observed).
    ' progressTask: session + progress reporting (guarded by state check).
    ' transcodePollTask: dedicated for getTranscodeStatus polling (separate node
    ' to avoid conjoining poll and start ops on the same task).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)
    m.progressTask = CreateObject("roSGNode", "ApiTask")
    m.progressTask.ObserveField("response", "OnProgressResponse")
    m.top.Append(m.progressTask)
    m.transcodePollTask = CreateObject("roSGNode", "ApiTask")
    m.transcodePollTask.ObserveField("response", "OnTranscodePollResponse")
    m.top.Append(m.transcodePollTask)
    ' [S-roku-12, phlix-roku-013] Dedicated one-shot node for the trickplay
    ' (BIF scrub-thumbnail) read — separate node per the conjoining law the
    ' transcodePollTask comment above records: a fire-and-forget scrub fetch
    ' must never share a task with session/transcode ops.
    m.trickplayTask = CreateObject("roSGNode", "ApiTask")
    m.trickplayTask.ObserveField("response", "OnTrickplayResponse")
    m.top.Append(m.trickplayTask)
    ' [S-roku-42, phlix-roku-045] Dedicated one-shot node for the server-
    ' proxied subtitle search/download legs — separate node per the same
    ' conjoining law trickplayTask records: a menu-triggered provider round
    ' trip must never share a task with session/transcode/scrub ops.
    m.subtitleTask = CreateObject("roSGNode", "ApiTask")
    m.subtitleTask.ObserveField("response", "OnSubtitleResponse")
    m.top.Append(m.subtitleTask)
    ' [S-roku-052 phlix-roku-059] Dedicated one-shot node for the proactive
    ' signed-URL re-mint (getItem refetch near the minted expiry) — separate
    ' node per the conjoining law the transcodePollTask comment records: the
    ' re-mint must never share a task with the up-next/session legs riding
    ' m.apiTask, and its response has its own observer.
    m.resignTask = CreateObject("roSGNode", "ApiTask")
    m.resignTask.ObserveField("response", "OnResignResponse")
    m.top.Append(m.resignTask)

    m.itemId = ""
    m.item = invalid
    m.playbackInfo = invalid
    m.isPlaying = false
    ' Guards against double-sending session completion for the same item.
    m.sessionCompleteReported = false
    ' [RT-089] One-shot latch for the real-end playback fallback (reset per
    ' item in Show; declared here so the field is never invalid on first read).
    m.endOfPlaybackFallbackFired = false
    ' Throttle is tracked in SECONDS (Float), never in 100ns ticks (a 32-bit
    ' Int overflows past ~214s).
    m.lastReportedPosition = 0
    m.transcodeAttempted = false
    ' S-roku-26: deferred startTranscode hook handle + contested-arm counter
    ' (declared here so the fields are never invalid on first read).
    m.transcodeStartTimer = invalid
    m.transcodeStartArms = 0
    m.transcodeJobId = ""
    m.transcodePollStartTime = 0
    m.transcodePollInterval  = 1.0
    ' [S-roku-051 phlix-roku-058] CONSECUTIVE degraded getTranscodeStatus
    ' answers, counted so the wait has a bounded user-visible exit (declared
    ' here so the field is never invalid on first read; the ceiling is
    ' TranscodePollFailureBudget()).
    m.transcodePollFailures = 0
    ' [S-roku-052 phlix-roku-059] Proactive signed-URL re-mint ledger
    ' (declared here so the fields are never invalid on first read): the
    ' minted expiry read off the direct-play URL (0 = no bound on the wire,
    ' the leg stays inert), the clock at that stamp (the TTL anchor), the
    ' container token the live stream was built with (the swap must re-build
    ' with the SAME format), the in-flight latch, consecutive degraded
    ' re-mint answers, the last attempt's clock and the last cadence-check
    ' position.
    m.signedExpirySeen = 0
    m.signedExpiryAnchor = 0
    m.directStreamFormat = ""
    m.resignInFlight = false
    m.resignFailures = 0
    m.resignLastAttempt = 0
    m.resignLastCheckPos = 0
    m.resumeSeconds = 0.0
    m.resumeApplied = false

    ' R1.5: consecutive progress-report failures for non-blocking warning
    m.progressConsecutiveFailures = 0
    ' Named constant (value fixed, naming convention signals intent):
    ' failures before showing a non-blocking warning.
    ' Do not retry aggressively — progress fires every 10 seconds.
    m.progressFailuresBeforeWarning = 3

    ' R4.11: API session state for buffered progress reporting.
    ' Tracks whether we have a valid API session (m.sessionId in ApiClient).
    ' When false, early progress reports are buffered and sent once session exists.
    m.apiSessionReady = false
    ' True when we're buffering a progress report while waiting for the API session.
    m.waitingForApiSession = false
    ' True when we've already retried createSession once after failure.
    m.apiSessionCreateRetry = false
    ' The buffered position (seconds) from ReportProgress while waiting for session.
    m.bufferedPosition = 0!
    ' Tracks the current in-flight operation on m.progressTask so OnProgressResponse
    ' can distinguish createSession responses from reportProgress responses.
    m.currentOp = ""

    ' ============================================================= '
    ' F13 SyncPlay "Watch Together" - additive, gated behind the panel. '
    ' All state initialised inert; the socket task is created LAZILY on   '
    ' first panel open (ToggleSyncPanel), so the default playback path is '
    ' byte-unchanged until then.                                         '
    ' ============================================================= '
    m.proto = SyncPlayProtocol()
    m.syncTask = invalid            ' the SyncPlayTask node (lazily created)
    m.syncActive = false            ' true once connected/active
    m.syncPanelOpen = false         ' true while the overlay is visible
    m.syncFollowing = false         ' true once in a group (apply remote playback)
    m.syncIsHost = false            ' true when this device is the group host
    m.syncGroupId = ""              ' the joined group_id
    m.yourId = ""                   ' our member id (from group_state.your_id)
    m.applyingRemote = false        ' guard: a remote-driven change must NOT rebroadcast
    m.syncAnchorApplied = false     ' MJ-9: the group anchor is adopted once per (re)join (Check 80)
    m.syncAnchorMismatchNotified = false   ' S-roku-28: one media-mismatch notice per (re)join (Check 80)
    m.syncSeekTimer = invalid         ' MJ-10: 250 ms trailing coalescer for host seek bursts
    m.syncSeekPendingFromMs = invalid ' leading edge of the burst not yet broadcast
    m.syncSeekRetryTimer = invalid    ' MJ-10: one-shot retry for a deferred remote seek
    m.pendingRemoteSeekSec = invalid
    m.lastRemoteSeekSec = invalid     ' MJ-10: duplicate-seek suppression memory
    m.userSeekInteractMs = 0&         ' last LOCAL seek press (NowMs base - Check 89)
    m.syncGroupIds = []             ' parallel array of group ids for syncGroupList rows
    ' S-roku-36b [phlix-roku-040]: SPEC §3 inbound render state. The roster
    ' feeds member names (chat/typing display + the host-transfer target
    ' cycle); typing entries self-expire (SPEC §4.3: the wire carries NO
    ' cleanup floor); syncQueue keeps the latest opaque snapshot;
    ' syncNudgeApplyMs is the directed-nudge cooldown memory; the transfer
    ' pair is the crown-relay UI state; syncPbsMismatchNotified mirrors the
    ' S-roku-28 once-per-join notice discipline on the playback_sync gate.
    m.syncRoster = {}               ' member id -> display name (group_state.members)
    m.syncTyping = {}               ' member id -> expiry L& (NowMs base)
    m.syncTypingTimer = invalid     ' self-expiry sweep timer
    m.syncQueue = []                ' latest queue broadcast snapshot (opaque)
    m.syncNudgeApplyMs = invalid    ' last DIRECTED nudge apply (cooldown gate)
    m.syncTransferTargetId = ""     ' pending host-transfer pick
    m.syncTransferIdx = 0           ' roster cycle cursor
    m.syncPbsMismatchNotified = false
    ' S-roku-36c [phlix-roku-040]: SPEC §3 OUTBOUND sender state. The chat
    ' composer is a second mutually-exclusive swap inside syncPanel (mirror
    ' of MJ-2's code mode); syncTypingSent is the announcement latch (we
    ' only ever flip the wire when the latch moves), and syncTypingIdleTimer
    ' self-retracts an announcement the peers will expire anyway — SPEC
    ' carries NO cleanup floor, so a producer that vanishes mid-typing must
    ' still not strand the banner past its TTL on every consumer.
    m.syncChatMode = false
    m.syncTypingSent = false
    m.syncTypingIdleTimer = invalid
    ' [S-roku-049] review phlix-roku-056: the KEYLESS crown picker is a third
    ' mutually-exclusive swap inside syncPanel (mirror of MJ-2's code mode and
    ' 36c's composer). Read it through SyncCrownModeOpen(), never raw `not`.
    m.syncCrownMode = false

    m.syncPanel = m.top.FindNode("syncPanel")
    m.syncGroupList = m.top.FindNode("syncGroupList")
    m.syncCreateButton = m.top.FindNode("syncCreateButton")
    m.syncLeaveButton = m.top.FindNode("syncLeaveButton")
    m.syncStatusLabel = m.top.FindNode("syncStatusLabel")
    ' MJ-2: join-by-code mode. One visibility swap inside syncPanel — the list
    ' and the code form are mutually exclusive; no new overlay, no stack move.
    m.syncCodeMode = false
    m.syncJoinCodeButton = m.top.FindNode("syncJoinCodeButton")
    m.syncCodeGroup = m.top.FindNode("syncCodeGroup")
    m.syncCodeLabel = m.top.FindNode("syncCodeLabel")
    m.syncCodeInput = m.top.FindNode("syncCodeInput")
    m.syncCodePasswordLabel = m.top.FindNode("syncCodePasswordLabel")
    m.syncCodePasswordInput = m.top.FindNode("syncCodePasswordInput")
    m.syncCodeJoinButton = m.top.FindNode("syncCodeJoinButton")
    m.syncCodeCancelButton = m.top.FindNode("syncCodeCancelButton")
    ' [S-roku-36c] chat composer nodes (same one-swap-in-panel idiom).
    m.syncChatButton = m.top.FindNode("syncChatButton")
    m.syncChatGroup = m.top.FindNode("syncChatGroup")
    m.syncChatInput = m.top.FindNode("syncChatInput")
    m.syncChatSendButton = m.top.FindNode("syncChatSendButton")
    m.syncChatCancelButton = m.top.FindNode("syncChatCancelButton")
    ' [S-roku-049] the crown handoff trigger row + its picker swap (same
    ' one-swap-in-panel idiom as the code form and the composer).
    m.syncCrownButton = m.top.FindNode("syncCrownButton")
    m.syncCrownGroup = m.top.FindNode("syncCrownGroup")
    m.syncCrownPickLabel = m.top.FindNode("syncCrownPickLabel")
    m.syncCrownNextButton = m.top.FindNode("syncCrownNextButton")
    m.syncCrownConfirmButton = m.top.FindNode("syncCrownConfirmButton")
    m.syncCrownCancelButton = m.top.FindNode("syncCrownCancelButton")

    ' M-ROKU-19: scene-level attribution banner (visible while the sync panel is
    ' closed) + its auto-hide timer. syncUserStopped suppresses the "disconnected"
    ' notice when WE closed the socket (panel close / Leave) rather than a drop.
    m.partyNotice = m.top.FindNode("partyNotice")
    m.partyNoticeLabel = m.top.FindNode("partyNoticeLabel")
    m.partyNoticeTimer = invalid
    m.syncUserStopped = false

    if m.syncGroupList <> invalid then m.syncGroupList.ObserveField("itemSelected", "OnSyncGroupSelected")
    if m.syncCreateButton <> invalid then m.syncCreateButton.ObserveField("buttonSelected", "OnSyncCreatePressed")
    if m.syncLeaveButton <> invalid then m.syncLeaveButton.ObserveField("buttonSelected", "OnSyncLeavePressed")
    ' MJ-2: the join-by-code trio (same buttonSelected idiom - focus + OK).
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.ObserveField("buttonSelected", "OnSyncJoinCodePressed")
    if m.syncCodeJoinButton <> invalid then m.syncCodeJoinButton.ObserveField("buttonSelected", "OnSyncCodeJoinPressed")
    if m.syncCodeCancelButton <> invalid then m.syncCodeCancelButton.ObserveField("buttonSelected", "OnSyncCodeCancelPressed")
    ' [S-roku-36c] the chat trio + the composer text feed (typing flips ride
    ' the same field-change idiom the player uses everywhere).
    if m.syncChatButton <> invalid then m.syncChatButton.ObserveField("buttonSelected", "OnSyncChatPressed")
    if m.syncChatSendButton <> invalid then m.syncChatSendButton.ObserveField("buttonSelected", "OnSyncChatSendPressed")
    if m.syncChatCancelButton <> invalid then m.syncChatCancelButton.ObserveField("buttonSelected", "OnSyncChatCancelPressed")
    if m.syncChatInput <> invalid then m.syncChatInput.ObserveField("text", "OnSyncChatTextChanged")
    ' [S-roku-049] the crown trio (same buttonSelected idiom - focus + OK).
    if m.syncCrownButton <> invalid then m.syncCrownButton.ObserveField("buttonSelected", "OnSyncCrownPressed")
    if m.syncCrownNextButton <> invalid then m.syncCrownNextButton.ObserveField("buttonSelected", "OnSyncCrownNextPressed")
    if m.syncCrownConfirmButton <> invalid then m.syncCrownConfirmButton.ObserveField("buttonSelected", "OnSyncCrownConfirmPressed")
    if m.syncCrownCancelButton <> invalid then m.syncCrownCancelButton.ObserveField("buttonSelected", "OnSyncCrownCancelPressed")

    ' REST group-list snapshot task is created LAZILY on first panel open (see
    ' ToggleSyncPanel) so the default playback path is truly byte-unchanged - no
    ' extra ApiTask node nor observer when SyncPlay is never used.
    m.syncListTask = invalid

    ' R7.2: Pending up-next item while fetching its playback info (invalid when not in up-next flow).
    m.pendingUpNextItem = invalid
    ' R7.2: Up Next prefetch state — true once we've requested getNextUp during last 60s.
    ' Guarded by m.apiTask.state busy check in OnPositionUpdate.
    m.upNextPrefetched = false
    ' R7.2: The prefetched up-next item (used when state="finished" fires).
    m.upNextItem = invalid

    ' S-roku-06 [phlix-roku-006/028/029/050] Up Next chain state: the card/
    ' countdown intent (wanted+shown latches), the deferred launch/chain legs,
    ' the re-issued completion intent, the shared 1s retry driver node, the
    ' resume position threaded from the next-up row, and the handoff-shell
    ' markers (depth-bound chain retirement; the close fires from the retry
    ' driver's tick, never inside OnChildRequestClose — CHECK27 R2 law).
    m.upNextCardWanted = false
    m.upNextCardShown = false
    m.upNextLaunchWanted = false
    m.upNextChainLeg = ""
    m.sessionCompleteWanted = false
    m.upNextRetryTimer = invalid
    m.upNextResumeSeconds = 0.0
    m.isUpNextHandoffShell = false
    m.upNextShellOwedRetire = false

    ' ============================================================= '
    ' G4 Quality picker (multi-variant ABR) - additive, inert until the '
    ' user opens the panel (the Up key). "Auto" = the multi-variant       '
    ' master (native ABR, byte-unchanged from before); a pinned rung swaps '
    ' to that variant's own HLS media playlist. The ladder is populated    '
    ' from the transcode start/status response (server A7); it stays empty  '
    ' for a direct-play or legacy single-variant stream, where the picker   '
    ' shows Auto only and no-ops gracefully.                                '
    ' ============================================================= '
    m.variants = []                 ' parsed A7 ladder ({id,label,url,playlist_url}); empty until a transcode
    m.masterUrl = ""                ' the multi-variant master url (Auto / native ABR)
    m.qualityPanelOpen = false      ' true while the picker overlay is visible
    m.sleepTimerPanelOpen = false   ' true while the sleep-timer panel is visible
    m.markerPanelOpen = false       ' [S-roku-47] true while the marker panel is visible
    m.markerPositionSeconds = 0     ' [S-roku-47] playhead captured when the panel opened
    m.pendingMarkerStartMs = 0      ' [S-roku-47] startMs of the in-flight create (toast text)
    m.pipActive = false            ' true while PiP snapshot overlay is active
    m.qualityIds = []               ' parallel id array for qualityList rows ("auto" + rung ids)
    m.switchingQuality = false      ' one-shot guard: a content swap is in flight (see OnPlayerStateChange)

    m.qualityPanel = m.top.FindNode("qualityPanel")
    m.qualityList = m.top.FindNode("qualityList")
    m.qualityStatusLabel = m.top.FindNode("qualityStatusLabel")

    if m.qualityList <> invalid then m.qualityList.ObserveField("itemSelected", "OnQualitySelected")

    ' ============================================================= '
    ' P3B-S7 Settings: Audio + Subtitle track selection.
    ' ============================================================= '
    m.audioTracks = []               ' StreamAudioTrack[] from playbackInfo
    m.subtitleTracks = []            ' StreamSubtitleTrack[] from playbackInfo
    m.selectedAudioTrackId = ""      ' persisted audio track id
    m.selectedSubtitleTrackId = ""   ' persisted subtitle track id (or "off")
    ' R6.5: Caption mode state - one of "On", "Off", "Instant replay", "When mute"
    ' Read from device via roDeviceInfo.GetCaptionsMode() at player start.
    m.captionMode = "Off"
    m.settingsPanelOpen = false      ' true while the settings overlay is visible
    m.trackListPanelOpen = false     ' true while the audio/subtitle sub-list is open
    m.trackListType = ""             ' "audio" or "subtitle" or "captionMode"
    ' [S-roku-42, phlix-roku-045] Server-proxied subtitle search state: the
    ' candidate list is session-scoped (re-searched on demand, never
    ' persisted — downloadIds are provider-live and go stale), and the
    ' panel type "subtitleSearch" routes selection through it.
    m.subtitleCandidates = []

    m.settingsPanel = m.top.FindNode("settingsPanel")
    m.settingsList = m.top.FindNode("settingsList")
    m.settingsStatusLabel = m.top.FindNode("settingsStatusLabel")
    m.trackListPanel = m.top.FindNode("trackListPanel")
    m.trackListTitle = m.top.FindNode("trackListTitle")
    m.trackList = m.top.FindNode("trackList")
    m.trackListBackButton = m.top.FindNode("trackListBackButton")
    m.trackListStatusLabel = m.top.FindNode("trackListStatusLabel")

    if m.settingsList <> invalid then m.settingsList.ObserveField("itemSelected", "OnSettingsRowSelected")
    if m.trackList <> invalid then m.trackList.ObserveField("itemSelected", "OnTrackSelected")
    if m.trackListBackButton <> invalid then m.trackListBackButton.ObserveField("buttonSelected", "OnTrackListBackPressed")

    ' ============================================================= '
    ' P5-S5 Access/Stream limit error overlay.                        '
    ' ============================================================= '
    m.errorOverlay = m.top.FindNode("errorOverlay")
    m.errorMessageLabel = m.top.FindNode("errorMessageLabel")
    m.errorOkButton = m.top.FindNode("errorOkButton")
    ' [S-roku-032] the overlay's header label, kept as a member so the
    ' ceremony can re-title it (player.unlock_title) and fold it back
    ' (player.playback_error) - both through the PlayerCopyText seam.
    m.errorHeaderLabel = m.top.FindNode("playbackErrorHeaderLabel")

    ' M-ROKU-06: discriminates the session-expired error - the one overlay
    ' whose copy commands "sign in again" - from the access/stream errors on
    ' the shared OK handler. True only while that dialog is on screen.
    m.errorIsAuth = false

    if m.errorOkButton <> invalid then m.errorOkButton.ObserveField("buttonSelected", "OnErrorOkPressed")

    ' [S-roku-032 phlix-roku-036] The schedule-block PIN ceremony + the
    ' stream-limit retry driver. Both surfaces are hidden-by-default children
    ' of the error overlay; nothing below runs unless a 403/429 marker lands.
    m.unlockPanel = m.top.FindNode("scheduleUnlockPanel")
    m.unlockStatusLabel = m.top.FindNode("unlockStatusLabel")
    m.unlockPinInput = m.top.FindNode("unlockPinInput")
    m.unlockVerifyButton = m.top.FindNode("unlockVerifyButton")
    m.unlockCancelButton = m.top.FindNode("unlockCancelButton")
    if m.unlockVerifyButton <> invalid then m.unlockVerifyButton.ObserveField("buttonSelected", "OnUnlockVerifyPressed")
    if m.unlockCancelButton <> invalid then m.unlockCancelButton.ObserveField("buttonSelected", "OnUnlockCancelPressed")
    ' Ceremony custody: open flag, in-flight mutex, and the active profile's
    ' id (resolved from the wire - nothing client-side persists it; the
    ' switchProfile re-mint embeds the claim in the token and stops there).
    m.unlockOpen = false
    m.unlockPending = false
    m.unlockProfileId = ""
    m.unlockTask = invalid
    ' Retry driver custody: arms spent this block and the live backoff timer.
    m.streamRetryArms = 0
    m.streamRetryTimer = invalid
end sub

sub Show(itemId as String, args as Object)
    m.itemId = itemId
    m.isPlaying = false
    ' R4.4: reset completion guard for the new item
    m.sessionCompleteReported = false
    ' [RT-089] and its end-fallback one-shot latch.
    m.endOfPlaybackFallbackFired = false
    ' S-roku-06: a (re-)Showed scene re-arms the up-next chain fresh — clear
    ' every intent flag and stop any live retry driver so a stale handoff
    ' from a previous item cannot fire into the new one.
    m.upNextCardWanted = false
    m.upNextCardShown = false
    m.upNextLaunchWanted = false
    m.upNextChainLeg = ""
    m.sessionCompleteWanted = false
    m.upNextResumeSeconds = 0.0
    m.upNextShellOwedRetire = false
    StopUpNextRetryTimer()
    ' [S-roku-032 phlix-roku-036] The same fresh-item law covers the two new
    ' error arms: a backoff armed for the previous item must never fire into
    ' this one, and a ceremony left open by the previous item must not strand
    ' digits on the new scene.
    StopStreamLimitRetry()
    CloseAccessUnlock()
    m.lastReportedPosition = 0
    m.transcodeAttempted = false
    ' S-roku-26: a new item cancels any hook deferred from the previous one.
    stopTranscodeStartRetryTimer()
    m.transcodeStartArms = 0
    m.transcodeJobId = ""
    m.transcodePollStartTime = 0
    m.transcodePollInterval  = 1.0
    ' S-roku-051: a new item starts the transcode-wait streak from zero.
    m.transcodePollFailures = 0
    ' [S-roku-052 phlix-roku-059] ...and the signed-URL re-mint ledger with
    ' it: a stale expiry/in-flight latch from the previous item must never
    ' fire a swap into this one.
    m.signedExpirySeen = 0
    m.signedExpiryAnchor = 0
    m.directStreamFormat = ""
    m.resignInFlight = false
    m.resignFailures = 0
    m.resignLastAttempt = 0
    m.resignLastCheckPos = 0
    ' R1.5: reset progress failure counter for the new item
    m.progressConsecutiveFailures = 0
    ' C20: arm the one-shot control reveal for this item's first "playing".
    m.controlsShownAtStart = false

    ' Optional resume position (F3 continue-watching rail; since MJ-1 the
    ' DetailScene play path threads it too). Absent or zero -> playback
    ' starts from the beginning.
    ' [S-roku-028 phlix-roku-032] The play-from-beginning choice threads
    ' HERE, not through a new field: DetailScene's options-menu leg clears
    ' the server resume row (completeSession reached_end:false) and zeroes
    ' its own m.resumeSeconds before it dispatches this Show, so the start-
    ' over play arrives as a plain resumeSeconds:0 call — the zero already
    ' means "from the beginning" and no seek is armed.
    m.resumeSeconds = 0.0
    m.resumeApplied = false

    ' R6.7: Reset audio track applied guard for new item.
    m.audioTrackApplied = false

    if args <> invalid then
        m.item = args.item
        m.playbackInfo = args.playbackInfo
        if args.resumeSeconds <> invalid and args.resumeSeconds > 0 then
            m.resumeSeconds = args.resumeSeconds
        end if
        ' P2-S5: trickplay was removed — m.trickplay was write-only dead plumbing
        ' (server provides sprite-sheet, Roku requires binary BIF format).
    end if

    ' P2-S5: chapter UI state (distinct from trickplay/BIF)
    m.chapterLabel = m.top.FindNode("chapterLabel")
    ' ROK-5: the label's fade timer is ONE lazily-created child re-armed by
    ' stop/start (ArmChapterLabelTimer) - never invalidated here, which would
    ' orphan a live child on a re-Show. Stop any in-flight countdown, hide the
    ' label and reset the change-only index so this item's first chapter shows.
    if m.chapterLabelTimer <> invalid then m.chapterLabelTimer.control = "stop"
    if m.chapterLabel <> invalid then m.chapterLabel.visible = false
    m.chapterLabelIndex = -1
    m.chapterMarkers = []

    ' Title (RT-092 [review roku__exploiter #1]: m.item.name is a boxed wire
    ' value; a non-string crossing into this typed String field crashed. Lifted.)
    if m.titleLabel <> invalid and m.item <> invalid then
        m.titleLabel.text = TextOrEmpty(m.item.name)
    end if

    ' Skip markers - pass the playback-info skip_button_spec through, but ONLY
    ' as a real associative array: the SkipButton.xml `markers` interface field
    ' is type=assocarray, and assigning a scalar/array wire shape into it faults
    ' the render thread with a Type Mismatch before the first frame
    ' [RT-003 review roku__exploiter M4]. Anything that is not an AA - a
    ' server-era surprise included - is the same no-markers state as invalid,
    ' announced on serial. Key-by-key numeric parsing lives at the component
    ' boundary (components/SkipButton.brs).
    skipSpec = invalid
    if m.playbackInfo <> invalid then skipSpec = m.playbackInfo.skip_button_spec
    if type(skipSpec) = "roAssociativeArray" then
        m.skipButton.markers = skipSpec
    else
        if skipSpec <> invalid then print "[RT-003] ignoring non-associative-array skip_button_spec from the wire"
        m.skipButton.markers = invalid
    end if

    ' P3B-S7: capture audio + subtitle tracks from playbackInfo.
    ' StreamAudioTrack: {id, codec, language, channels, bitrate?, title?}
    ' StreamSubtitleTrack: {id, codec, language, title?, isForced?, isDefault?}
    m.audioTracks = []
    m.subtitleTracks = []
    if m.playbackInfo <> invalid then
        if m.playbackInfo.audio_tracks <> invalid and type(m.playbackInfo.audio_tracks) = "roArray" then
            m.audioTracks = m.playbackInfo.audio_tracks
        end if
        if m.playbackInfo.subtitle_tracks <> invalid and type(m.playbackInfo.subtitle_tracks) = "roArray" then
            m.subtitleTracks = m.playbackInfo.subtitle_tracks
        end if
    end if

    ' Restore persisted track preferences.
    m.selectedAudioTrackId = GetStorage().get("preferred_audio_track")
    if m.selectedAudioTrackId = invalid then m.selectedAudioTrackId = ""
    m.selectedSubtitleTrackId = GetStorage().get("preferred_subtitle_track")
    if m.selectedSubtitleTrackId = invalid then m.selectedSubtitleTrackId = "off"

    ' P2-S5: build chapter markers on the seekbar once duration is known.
    ' Defer until first OnPositionUpdate when duration > 0.
    m.chaptersReady = false

    ' Signed direct-play URL (no Bearer needed).
    streamUrl = invalid
    if m.item <> invalid then streamUrl = m.item.stream_url
    ' MJ-19: an https session never rides a signed media URL DOWN into
    ' cleartext (media-lane TLS-boundary law, Utilities.brs). A refused URL
    ' reuses the existing no-stream dialog - refusal-reason copy is
    ' owner-gated; no new locale keys are minted this era.
    if not IsStreamUrlAdmissible(GetServerUrl(), streamUrl) then
        print "[MJ-19] refusing cleartext or malformed stream URL across the TLS origin boundary"
        streamUrl = invalid
    end if
    ' S-roku-26 [phlix-roku-025]: the signer mints media stream URLs ROOT-
    ' RELATIVE ("/media/{uuid}/stream?exp=..&sig=.."); the Video node needs an
    ' absolute URL, so join them to the connected origin BEFORE the scheme
    ' check. Absolute inputs (Live TV / hub synthesized URLs) pass through.
    streamUrl = AbsolutizeStreamUrl(GetServerUrl(), streamUrl)
    ' MN-24 (review roku__qa): after the S-roku-26 join, a still-scheme-less
    ' value (foreign shape, missing origin) cannot be fetched by the Video
    ' node - refuse it through the same no-stream dialog and never strand the
    ' party behind it (MJ-7 stop custody).
    if streamUrl <> "" and Left(LCase(streamUrl), 6) <> "https:" and Left(LCase(streamUrl), 5) <> "http:" then
        print "[MN-24] refusing scheme-less stream URL at the Video boundary"
        streamUrl = ""
    end if
    if streamUrl = invalid or streamUrl = "" then
        ShowErrorDialog(m.top, Translate("common_error"), Translate("player_err_no_stream"))
        ' MJ-7: never strand the party behind a refused stream.
        if m.syncActive then CloseSyncPanel()
        return
    end if

    ' R6.8 / RT-105 [review roku__crossfe M2]: derive the platform-valid
    ' StreamFormat token via ResolveStreamFormat (S-roku-26 [phlix-roku-025]
    ' reconciliation). The signer-minted /media/{uuid}/stream?exp=..&sig=..
    ' URLs the server hands this client carry no dot; the old GetFileExtension-
    ' only derivation answered "" for every one of them, so a well-behaved
    ' direct play was never even attempted - a permanent transcode lane. Now
    ' the dotless server stream shape resolves through the server-DECLARED
    ' container (the item's "path" member - MediaItemShaper keeps the source
    ' basename for every consumer), while a genuinely unknown container still
    ' answers the honest "" and takes the transcode lane. The old
    ' `containerExt = "" -> "mp4"` default remains forbidden: an UNOBSERVABLE
    ' claim made every direct play probe a fabricated mp4, so the capability
    ' gate could never refuse a container the device cannot decode.
    declaredPath = ""
    if m.item <> invalid then declaredPath = TextOrEmpty(m.item.path)
    streamFormat = ResolveStreamFormat(streamUrl, declaredPath)

    ' R6.8: Gate direct play on device capability check.
    ' DeviceCanDecodeVideo: https://developer.roku.com/dev/docs/ifdeviceinfo
    ' The probe codec is the estate's canonical delivery codec, named by
    ' DirectPlayProbeCodec - its docblock owns the rationale (the source's
    ' true codec never reaches this client); empty profile means "any".
    ' RT-105: an unknown container ("") is never claimed playable - it takes
    ' the same transcode lane as a container the device genuinely cannot
    ' decode. Only a known token is worth probing.
    if streamFormat = "" then
        canDirectPlay = false
    else
        canDirectPlay = DeviceCanDecodeVideo(DirectPlayProbeCodec(), streamFormat, "")
    end if
    if not canDirectPlay then
        if streamFormat = "" then
            print "Unknown container in stream URL, starting transcode immediately"
        else
            print "Device cannot decode " DirectPlayProbeCodec() " in " streamFormat ", starting transcode immediately"
        end if
        ' S-roku-26 [phlix-roku-026]: take dispatch custody FIRST. If the shared
        ' apiTask is mid-flight, RequestStartTranscode arms the deferred hook,
        ' so burning the one-shot flag below can never strand "Preparing"
        ' without an outstanding or scheduled startTranscode behind it.
        RequestStartTranscode()
        m.transcodeAttempted = true
        if m.titleLabel <> invalid and m.item <> invalid then
            m.titleLabel.text = TextOrEmpty(m.item.name) + " (" + Translate("player_transcode_preparing") + ")"
        end if
        ' C20 [review roku__gameux C1]: the hint lives in the overlay's
        ' titleLabel - surface the chrome (passively) so the wait is visible.
        ShowControls(true, true)
        return
    end if

    stream = CreateObject("roSGNode", "ContentNode")
    stream.url = streamUrl
    stream.streamformat = streamFormat
    ' [S-roku-052 phlix-roku-059] Stamp the minted bound the wire carries
    ' (exp is absolute unix-seconds; 0 answers "no bound readable" and the
    ' proactive leg stays inert on the old reactive-only law), anchor the
    ' TTL arithmetic to the clock at the stamp, and keep the container token
    ' the swap re-builds with. See MaybeRefreshSignedStream.
    m.signedExpirySeen = SignedUrlExpiry(streamUrl)
    m.directStreamFormat = streamFormat
    stampTime = CreateObject("roDateTime")
    m.signedExpiryAnchor = stampTime.AsSeconds()
    ' [S-roku-42, phlix-roku-039] Sidecar subtitle tracks. The server ships
    ' EVERY subtitle playback-info advertises as an external signed URL
    ' (StreamTrackShaper S507/AD-8 — nothing is muxed into the container the
    ' TV plays), so the Video node sees zero in-stream tracks and the menu
    ' was selection theater for any non-embedded language. Attach the
    ' admissible sidecars onto the SAME content node that owns the stream
    ' url: the signed ?exp&sig rides the query (no Bearer on device fetches)
    ' and the entry `name` is the stringified server id, so selection can
    ' round-trip through NodeSidecarTrackName below. Tracks failing the TLS/
    ' admissibility law drop one-by-one — a lone bad sidecar never sinks
    ' playback. Whether the firmware renders these mid-session is the
    ' device-verification arm the plan names; the attach is the documented
    ' ContentNode mechanism, the honest next-play guarantee is the rebuilt
    ' list on every fresh content assignment.
    sidecars = SidecarSubtitleTrackList(m.subtitleTracks, GetServerUrl())
    if sidecars.Count() > 0 then stream.subtitleTracks = sidecars
    m.videoPlayer.content = stream

    ' R6.5: Read device caption mode and apply to Video node.
    ' Per https://developer.roku.com/dev/docs/video (globalCaptionMode field):
    ' "The app should set the globalCaptionMode field... whenever the user switches
    ' on/off closed caption, it is expected that the global setting will be adjusted
    ' accordingly."
    ' The four standard modes are: "On", "Off", "Instant replay", "When mute".
    ' GetCaptionsMode() returns "" if captions are disabled at the system level.
    deviceInfo = CreateObject("roDeviceInfo")
    deviceCaptionMode = deviceInfo.GetCaptionsMode()
    if deviceCaptionMode <> "" and deviceCaptionMode <> invalid then
        m.captionMode = deviceCaptionMode
        m.videoPlayer.globalCaptionMode = deviceCaptionMode
    else
        ' Default to Off if system has captions disabled or unavailable.
        m.captionMode = "Off"
        m.videoPlayer.globalCaptionMode = "Off"
    end if

    ' [S-roku-12, phlix-roku-013] Trickplay BIF scrub thumbnails — REAL fetch.
    ' The old block read m.playbackInfo.trickplay_bif_url, a key NO server
    ' playback-info response ever carries (the era's "server provides the URL"
    ' prose was false-to-contract: getPlaybackInfo never emitted it), so the
    ' wiring was theater. The server answer lives on its own route, GET
    ' /media/{id}/trickplay, which hands back SIGNED URLs and includes
    ' trickplay_bif_url only when the .bif exists. Fire the read here (before
    ' control="play" so the URL is usually in place by first scrub; the
    ' response lands asynchronously and OnTrickplayResponse applies it), and
    ' clear the field first so a scene instance showing a second item never
    ' scrubs against the previous item's strip.
    if m.videoPlayer <> invalid then m.videoPlayer.bifDisplay = ""
    RequestTrickplay()

    m.videoPlayer.control = "play"
    m.isPlaying = true

    ' Create a session once so progress reports have a session_id (persisted to
    ' Storage by ApiClient.createSession; a later fresh GetApiClient restores it).
    ' un guarded: one-shot at playback start - m.transcodeAttempted gates re-entry.
    ' R4.11: Track currentOp so OnProgressResponse can distinguish this response
    ' from a subsequent reportProgress response, and retry once on failure.
    m.apiSessionReady = false
    m.waitingForApiSession = false
    m.apiSessionCreateRetry = false
    m.bufferedPosition = 0!
    m.currentOp = "createSession"
    m.progressTask.request = { op: "createSession" }
    m.progressTask.control = "run"
end sub

sub OnPlayerStateChange(event as Object)
    state = event.getData()

    ' G4 quality-switch guard. OnQualitySelected reassigns `content` on a *live*
    ' Video node to change quality; on several Roku firmwares/models assigning a
    ' new ContentNode to a playing Video emits a TRANSIENT state="stopped" before
    ' "buffering"/"playing". Without this guard that transient stop would hit the
    ' "stopped" branch below and tear the whole player down (ClosePlayer) instead
    ' of switching quality. We clear the one-shot flag on the first NON-"stopped"
    ' transition (buffering/playing) so any transient stop that arrives before the
    ' new source is confirmed is suppressed; on firmware that emits NO transient
    ' stop the flag clears immediately here -> pure no-op with zero downside. A
    ' genuine stop AFTER playback resumes still closes the player (flag already
    ' cleared), and BACK closes via OnBackPressed->ClosePlayer regardless of it.
    if state <> "stopped" then m.switchingQuality = false

    if state = "error" then
        print "Video playback error: "; m.videoPlayer.errorCode
        ' Transcode fallback (attempt once).
        if not m.transcodeAttempted then
            ' S-roku-26 [phlix-roku-026]: dispatch custody via the centralized
            ' guarded path (deferred hook when the task is busy) before
            ' burning the one-shot flag - same ordering as the Show() twin.
            RequestStartTranscode()
            m.transcodeAttempted = true
            if m.titleLabel <> invalid and m.item <> invalid then
                m.titleLabel.text = TextOrEmpty(m.item.name) + " (" + Translate("player_transcode_preparing") + ")"
            end if
            ' C20: surface the (Preparing...) hint live (see the Show() twin).
            ShowControls(true, true)
        else
            ShowErrorDialog(m.top, Translate("common_error"), Translate("player_err_playback_failed"), [Translate("common_retry"), Translate("common_cancel")], OnPlaybackRetry)
        end if
    else if state = "playing" then
        m.isPlaying = true
        ' MJ-11: the focused button now offers PAUSE (catalog-backed title).
        if m.playPauseButton <> invalid then m.playPauseButton.text = Translate("player_btn_pause")
        ' C20 [review roku__gameux C1]: the first "playing" of an item passively
        ' reveals the control surface (scrub bar, title, time, buttons) so it is
        ' discoverable, then R2.1's 4-second timer retires it. Every later
        ' "playing" (resume, quality switch) hides it, as before.
        if m.controlsShownAtStart then
            ShowControls(false)
        else
            m.controlsShownAtStart = true
            ShowControls(true, true)
        end if

        ' Resume seek on the FIRST "playing" transition only (reliable Roku
        ' resume pattern - content is loaded). The single resumeApplied guard
        ' also covers the transcode-fallback PlayHls path, which yields its own
        ' "playing" transition.
        if m.resumeSeconds > 0 and not m.resumeApplied then
            m.videoPlayer.seek = m.resumeSeconds
            m.resumeApplied = true
            ' S-roku-27 [phlix-roku-027]: the quality switch rides this same
            ' resume application (OnQualitySelected seeds resumeSeconds and
            ' PlayHls swaps the source). Stamp the report-the-next-tick
            ' sentinel at the post-swap seek, not at swap start, so a
            ' transient near-zero tick during the reload can never stamp a
            ' stale low position over the preserved resume data - the first
            ' genuine post-swap tick re-reports the true playhead. Cold-
            ' resume behaviour is unchanged: with the old zero baseline the
            ' first post-resume tick reported anyway.
            m.lastReportedPosition = invalid
            ' ROK-23: tell the viewer playback is resuming, not restarting.
            toast = GetToastManager()
            toast.setScene(m.top)
            toast.showInfo(TranslateWithParams("player_resuming_from", { time: FormatTime(m.resumeSeconds) }))
        end if

        ' R6.7: Apply persisted audio track preference on first "playing".
        ' The audioTrack field takes the Track value (string id) from the node's
        ' availableAudioTracks list. One-shot guard mirrors resumeApplied pattern.
        if m.selectedAudioTrackId <> "" and not m.audioTrackApplied then
            if m.videoPlayer <> invalid then
                nodeTracks = m.videoPlayer.availableAudioTracks
                for i = 0 to nodeTracks.Count() - 1
                    track = nodeTracks[i]
                    if track <> invalid then
                        serverId = ""
                        if track.DoesExist("id") then
                            serverId = TrackStringifyId(track.id)
                        end if
                        if serverId = m.selectedAudioTrackId then
                            if track.DoesExist("Track") then
                                m.videoPlayer.audioTrack = track.Track
                            end if
                            exit for
                        end if
                    end if
                end for
            end if
            m.audioTrackApplied = true
        end if
    else if state = "paused" then
        m.isPlaying = false
        ' MJ-11: the focused button now offers PLAY (catalog-backed title).
        if m.playPauseButton <> invalid then m.playPauseButton.text = Translate("player_btn_play")
        ' C20 [review roku__gameux C1/m3]: pause previously produced ZERO visual
        ' response (the review's "one ShowControls(true) call away"). Standard
        ' Roku convention: pausing reveals the transport controls. Suppressed
        ' while a sub-panel owns the screen so focus is never stolen mid-list.
        if not AnyPlayerPanelOpen() then ShowControls(true)
    else if state = "stopped" then
        ' Suppress the transient "stopped" some firmware emits mid quality-switch
        ' content swap (see the guard note above); a real stop still closes via
        ' StopPlayback so session completion is sent before teardown.
        if m.switchingQuality then return
        m.isPlaying = false
        StopPlayback()
        ' [S-roku-07, phlix-roku-009] The firmware "stopped" event arrives
        ' asynchronously - for the error paths it lands AFTER the dialog has
        ' been posted (ShowProgressAuthError/ShowAccessError/ShowStreamLimit
        ' Error run StopPlayback, then the node stop fires this arm). Closing
        ' here destroyed the dialog unread. The stop is already finalized
        ' above (the stop write and report are idempotent; completion is
        ' owned by the natural-end arms, S-roku-004); the egress waits for
        ' the user: OnErrorOkPressed (OK/BACK via OnBackPressed) routes the
        ' dismissal - plain errors close normally, the session-expired one
        ' runs the sign-in ceremony. Both become an explained stop.
        if IsErrorDialogVisible() then return
        ' [S-roku-002, phlix-roku-002] The Up Next custody arm. The end-of-
        ' playback fallback (OnPositionUpdate) and the T-10 card presenter keep
        ' the scene open ON PURPOSE: the card's own close law (OnUpNextCancel,
        ' the auto-advance, OnUpNextPlayNow) owns the egress. But on the very
        ' firmware families the fallback exists for, the node ALSO emits a
        ' real "stopped" around end-of-playback, and this arm used to run
        ' ClosePlayer under the visible card - the same defect R4.4 cured
        ' inside the fallback body, now arriving from the event side. The stop
        ' is already finalized above (idempotent per the S-roku-07 ordering
        ' law, so the fallback's own StopPlayback and this one cannot
        ' double-send); only the egress is gated, beside the error-dialog arm
        ' and mirroring the switchingQuality suppression at the head of this
        ' branch. BACK still exits (OnBackPressed closes directly, as under
        ' the switch guard), and so does the card's Cancel.
        if m.endOfPlaybackFallbackFired then return
        if m.upNextCardShown then return
        ClosePlayer()
    else if state = "finished" then
        ' Playback reached the end naturally — send completion before tearing down.
        m.isPlaying = false
        StopPlayback()
        ' [S-roku-004, phlix-roku-004] Natural end is one of the two places
        ' a completion is issued (the R4.4 fallback below is the twin for
        ' firmware that never sends "finished"). It rides AFTER the stop's
        ' final report, keeping the S-roku-07 ordering law true at the call
        ' site, and carries reached_end:true explicitly on the wire.
        CompleteSession()
        ' R7.2: Show Up Next card with 10s countdown.
        ' Do NOT call ClosePlayer() here — the scene must stay open so the user
        ' can interact with the Up Next card. ClosePlayer() is called from
        ' OnUpNextCancel() if the user cancels, or the scene is replaced when
        ' OnUpNextPlayNow() creates a new PlayerScene for the next item.
        ShowUpNextCard()
    end if
end sub

sub OnBufferingChange(event as Object)
    buffering = event.getData()
    if m.bufferingSpinner <> invalid
        m.bufferingSpinner.visible = buffering
    end if
end sub

' [S-roku-12, phlix-roku-013] Dispatch the trickplay/BIF read for the current
' item through the task thread (scene never calls the ApiClient transport —
' the task-threading law M-ROKU-55). Skip-if-busy per the CHECK 11 doctrine:
' a scrub fetch arriving while one is in flight is for the same-or-newer
' item, and a second run would conjoin responses on one node; dropping it
' loses nothing because the in-flight response carries the freshest answer.
sub RequestTrickplay()
    if m.trickplayTask = invalid then return
    if m.itemId = invalid or m.itemId = "" then return
    if m.trickplayTask.state = "run" then return
    m.trickplayTask.request = { op: "getTrickplay", itemId: m.itemId }
    m.trickplayTask.control = "run"
end sub

' [S-roku-12, phlix-roku-013] Apply the trickplay answer to the Video node.
' Failure-tolerant by law: 404 (unknown item), 400 and a payload WITHOUT the
' trickplay_bif_url key (no .bif on disk — the server omits, never nulls) are
' all honest no-ops; scrubbing simply runs without thumbnails, exactly as the
' pre-fix device already behaved for every item. The op-gate is belt for the
' dedicated-node law. trickplay_bif_url crosses a JSON parse, so it boxes as
' "roString" — TextOrEmpty type-gates both spellings and hands back a plain
' String at the field boundary (the boxed-roString silent-abort class).
sub OnTrickplayResponse(event as Object)
    resp = event.getData()
    if resp = invalid or type(resp) <> "roAssociativeArray" then return
    if resp.op <> "getTrickplay" then return
    if not resp.ok or resp.data = invalid or type(resp.data) <> "roAssociativeArray" then return
    if not resp.data.DoesExist("trickplay_bif_url") then return
    url = TextOrEmpty(resp.data.trickplay_bif_url)
    if url = "" then return
    if m.videoPlayer <> invalid then
        m.videoPlayer.bifDisplay = url
    end if
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    ' P5-S5: Check for access/stream-limit errors before processing success.
    ' Server returns 403/429 with {error:"AccessSchedule"|"StreamLimitExceeded"}
    ' in the data field even when resp.ok is true (envelope wraps it).
    if resp.data <> invalid and type(resp.data) = "roAssociativeArray" then
        ' M-ROKU-12 (review roku__exploiter M1): resp.data is the server
        ' payload; `err = resp.data.error` raw + `err = "AccessSchedule"`
        ' was an AA-vs-String compare on the RENDER thread - hostile
        ' {"error":{...}} crashed the player scene. The marker check only
        ' ever cares about exact String sentinels, so type-guard first.
        err = SafeErrorMessage(resp.data.error, "")
        if err = "AccessSchedule" then
            ShowAccessError()
            return
        else if err = "StreamLimitExceeded" then
            ShowStreamLimitError()
            return
        end if
    end if

    if resp.op = "startTranscode" then
        if not resp.ok or resp.data = invalid then
            ShowErrorDialog(m.top, Translate("common_error"), GetErrorMessage(resp.error), [Translate("common_retry"), Translate("common_cancel")], OnStartTranscodeRetry)
            return
        end if
        data = resp.data
        if data.status = "ready" or data.playlist_ready = true then
            CaptureVariants(data)
            PlayPreferredOrMaster()
        else
            m.transcodeJobId = data.job_id
            m.transcodePollStartTime = 0
            m.transcodePollInterval  = 1.0
            startTranscodePollTimer()
        end if
    else if resp.op = "completeSession" then
        ' A failed completion means the item stays in Continue Watching.
        ' Show a non-blocking warning so the user knows.
        ' S-roku-57 [phlix-roku-060]: the advisory rides the catalog.
        if not resp.ok or resp.data = invalid then
            SetProgressWarning(PlayerCopyText("player_mark_watched_failed"))
        end if
    else if resp.op = "getNextUp" then
        OnUpNextResponse(event)
    else if resp.op = "getItem" then
        ' R7.2: Distinguish up-next getItem from any other getItem call
        ' by checking m.pendingUpNextItem (set only in OnUpNextPlayNow).
        if m.pendingUpNextItem <> invalid then
            OnUpNextItemResponse(resp)
        end if
    else if resp.op = "getItemPlaybackInfo" then
        ' R7.2: Distinguish up-next playback info from any other.
        if m.pendingUpNextItem <> invalid then
            OnUpNextPlaybackInfoResponse(resp)
        end if
    else if resp.op = "createMarker" then
        ' [S-roku-47 phlix-roku-077] The create reply rides the transient
        ' warning channel (SetProgressWarning): success names the stored
        ' start time (captured at dispatch - the envelope echoes op only,
        ' and the upsert key IS this value), failure speaks the catalog
        ' caption, never the server's prose (M-ROKU-03).
        if resp.ok then
            SetProgressWarning(TranslateWithParams("player_marker_saved", { time: FormatMarkerTime(m.pendingMarkerStartMs) }))
        else
            SetProgressWarning(PlayerCopyText("player_marker_failed"))
        end if
    end if
    ' Note: getTranscodeStatus is now handled by OnTranscodePollResponse on
    ' m.transcodePollTask (separate node to avoid conjoining poll and start ops).
end sub

' Handles getTranscodeStatus responses from the dedicated transcodePollTask.
sub OnTranscodePollResponse(event as Object)
    resp = event.getData()
    if resp = invalid or resp.ok = false or resp.data = invalid then
        ' [S-roku-051 phlix-roku-058] The retired arm RETURNED here: every
        ' degraded answer (transport refusal, ok=false, boxed/failed parse,
        ' status-less envelope) was swallowed in silence while the poll timer
        ' kept re-arming, so a server-side stall showed the user nothing but
        ' the "(Preparing… Ns)" cue — the finding's indefinite spinner. The
        ' wait now counts its failures: HandleTranscodePollDegraded speaks the
        ' shipped unavailable line through the scene's non-blocking advisory
        ' and gives up into the EXISTING timeout dialog at the budget.
        HandleTranscodePollDegraded()
        return
    end if
    ' An ANSWERED poll ends any degradation streak: the server is talking
    ' again, so the counted advisories reset and a surfaced line clears
    ' (identity-based ClearProgressWarning, the S-roku-57 law).
    if m.transcodePollFailures > 0 then
        m.transcodePollFailures = 0
        ClearProgressWarning()
    end if
    data = resp.data
    if data.status = "ready" or data.playlist_ready = true then
        stopTranscodePollTimer()
        CaptureVariants(data)
        PlayPreferredOrMaster()
    else if data.status = "failed" then
        stopTranscodePollTimer()
        ShowErrorDialog(m.top, Translate("common_error"), GetErrorMessage(resp.error), [Translate("common_retry"), Translate("common_cancel")], OnTranscodeFailedRetry)
    end if
end sub

' [S-roku-051 phlix-roku-058] One counted step of the bounded transcode-wait
' exit. The counting half mirrors the R1.5 progress lane (increment, speak the
' catalog advisory through SetProgressWarning — never a modal over a wait the
' server may still win); the give-up half is what the finding names: after
' TranscodePollFailureBudget() CONSECUTIVE degraded answers the poll stops and
' the EXISTING timeout dialog takes over (Retry re-enters through
' OnTranscodeTimeoutRetry with a fresh cycle). The streak is cashed in at the
' give-up so a late in-flight answer cannot post a second dialog behind the
' first. Copy rides PlayerCopyText (the S-roku-57 seam) so every leg here is
' headless-drivable; the device path is the same Translate catalog.
sub HandleTranscodePollDegraded()
    m.transcodePollFailures = m.transcodePollFailures + 1
    print "OnTranscodePollResponse: transcode status poll degraded, consecutive=" m.transcodePollFailures
    if m.transcodePollFailures >= TranscodePollFailureBudget() then
        m.transcodePollFailures = 0
        stopTranscodePollTimer()
        ShowErrorDialog(m.top, PlayerCopyText("common_error"), PlayerCopyText("player_err_transcode_timeout"), [PlayerCopyText("common_retry"), PlayerCopyText("common_cancel")], OnTranscodeTimeoutRetry)
        return
    end if
    SetProgressWarning(PlayerCopyText("utilities_err_unavailable"))
end sub

' Named-constant idiom (TranscodeStartRetryBudget precedent): consecutive
' degraded getTranscodeStatus answers the wait tolerates before it gives up.
' Three is the same ceiling the progress lane warns at
' (m.progressFailuresBeforeWarning), and at the 1s..10s backoff cadence it
' lands the dialog well inside the 120s TIME_BUDGET leg.
function TranscodePollFailureBudget() as Integer
    return 3
end function

' [RT-002 review roku__exploiter M3] The single admission gate for every URL
' this scene hands to the Video node over the HLS lane (transcode-ready,
' poll-ready and the quality picker all arrive here). Before this cure only
' Show()'s direct lane enforced the estate's two stream-URL laws, so a
' server-shaped playlist URL reached ContentNode unchecked. It applies them
' in the same order as the direct lane: shape/MJ-19 TLS-boundary first
' (IsStreamUrlAdmissible also refuses blank and non-string wire shapes),
' then MN-24's scheme law - a root-relative survivor of MJ-19 still cannot
' be fetched by the Video node. Fail-loud to serial; the user-visible arm is
' the SAME no-stream dialog (OnTranscodeNoStreamRetry) the old invalid/""
' check used: no new wire codes, no new locale keys.
function PlayHlsUrlRefused(url as Object) as Boolean
    if url = invalid then
        print "[RT-002] refusing invalid transcode stream URL"
        return true
    end if
    ' [S-roku-001, phlix-roku-001] The RT-092 pair law: JSON-parsed wire
    ' strings arrive at the scene BOXED, and the device spells their type()
    ' "roString" (the same divergence CaptureVariants, ApiClient.parseVariants
    ' and IsImageUrlAdmissible already admit both spellings for). The old
    ' single-spelling gate refused the transcode lane's OWN master url: the
    ' no-stream dialog opened, whose Retry IS OnTranscodeNoStreamRetry ->
    ' PlayPreferredOrMaster -> the SAME boxed url -> refused again — the
    ' finding's un-exitable loop. Accept BOTH spellings; everything below the
    ' gate unboxes at its typed 'as String' boundary exactly as the device
    ' does (probe-measured on brs 0.45, where even a native string arrives
    ' here boxed: this Object formal is precisely where the two spellings
    ' meet).
    if type(url) <> "String" and type(url) <> "roString" then
        print "[RT-002] refusing non-string transcode stream URL"
        return true
    end if
    if url = "" then
        print "[RT-002] refusing empty transcode stream URL"
        return true
    end if
    if not IsStreamUrlAdmissible(GetServerUrl(), url) then
        print "[MJ-19] refusing cleartext or malformed stream URL across the TLS origin boundary"
        return true
    end if
    if Left(LCase(url), 6) <> "https:" and Left(LCase(url), 5) <> "http:" then
        print "[MN-24] refusing scheme-less stream URL at the Video boundary"
        return true
    end if
    return false
end function

sub PlayHls(url as Object)
    if PlayHlsUrlRefused(url) then
        ' [S-roku-018, phlix-roku-019] Stand the one-shot switch guard DOWN
        ' before anything else this leg does. Every refusal reason above
        ' funnels through this single leg, so this one clear covers them all.
        ' The defect it closes: OnQualitySelected arms m.switchingQuality
        ' immediately BEFORE calling PlayHls (it must be armed across the
        ' content reassignment, see the guard note in OnPlayerStateChange), and
        ' the flag is only ever cleared by a NON-"stopped" state transition. A
        ' refusal swaps no content, so no transition ever arrives to clear it:
        ' the guard stayed armed over the corpse of a switch that never
        ' happened, and the NEXT genuine "stopped" was swallowed by the
        ' stopped-arm skip - the session was never completed and the resume
        ' point lost. The refusal dialog's copy rides PlayerCopyText (the
        ' S-roku-57 seam) rather than Translate: device-identical, since the
        ' override map exists only under the headless harness, and it is what
        ' lets tests/unit/PlayerSceneQualitySwitchGuard.test.brs drive THIS leg
        ' instead of pinning it statically.
        m.switchingQuality = false
        ShowErrorDialog(m.top, PlayerCopyText("common_error"), PlayerCopyText("player_err_transcode_no_stream"), [PlayerCopyText("common_retry"), PlayerCopyText("common_cancel")], OnTranscodeNoStreamRetry)
        return
    end if

    ' RT-092 lift (see Show() title site): boxed name into String field.
    if m.titleLabel <> invalid and m.item <> invalid then
        m.titleLabel.text = TextOrEmpty(m.item.name)
    end if

    stream = CreateObject("roSGNode", "ContentNode")
    stream.url = url
    stream.streamformat = "hls"
    ' [S-roku-42, phlix-roku-039] Same sidecar law as the direct-play build:
    ' the external subtitle set is stream-format agnostic (server signs the
    ' sidecar URLs for the item, not the rendition), so the transcode/HLS
    ' lane and every PlayHls-driven quality swap carry the identical menu.
    sidecars = SidecarSubtitleTrackList(m.subtitleTracks, GetServerUrl())
    if sidecars.Count() > 0 then stream.subtitleTracks = sidecars
    m.videoPlayer.content = stream
    m.videoPlayer.control = "play"
    m.isPlaying = true
end sub

sub OnPositionUpdate(event as Object)
    position = event.getData()
    duration = m.videoPlayer.duration

    if duration > 0 then
        ' Update progress bar
        progress = (position / duration) * 100
        if m.progressBar <> invalid and m.progressTrack <> invalid then
            ' ROK-52: width derives from the XML track, not a duplicated literal.
            m.progressBar.width = Int(m.progressTrack.width * progress / 100)
        end if

        ' Update time label
        if m.timeLabel <> invalid then
            currentTime = FormatTime(position)
            totalTime = FormatTime(duration)
            m.timeLabel.text = currentTime + " / " + totalTime
        end if

        ' Update skip button based on position
        if m.skipButton <> invalid then
            m.skipButton.updatePosition(position)
        end if

        ' P2-S5: build chapter markers on first frame when duration is known.
        if not m.chaptersReady then
            BuildChapterMarkers()
            m.chaptersReady = true
        end if

        ' P2-S5: update chapter label if playing (hide if not near a chapter).
        UpdateChapterLabel(position, duration)

        ' Report progress to server (throttled to once every 10 seconds).
        ' Throttle is tracked in SECONDS to avoid the 32-bit tick overflow.
        ' S-roku-27 [phlix-roku-027]: an invalid baseline is the "report the
        ' next tick" sentinel stamped by SeekRelative and by the resume seek a
        ' quality switch rides. A rewind used to leave the playhead BEHIND the
        ' stale baseline - no resume progress reached the server until the old
        ' position plus ten seconds was passed again. BrightScript `or` is NOT
        ' short-circuit, so the sentinel test branches: the second arm would
        ' evaluate position minus invalid and Type Mismatch on device.
        if m.lastReportedPosition = invalid then
            ReportProgress(position)
            m.lastReportedPosition = position
        else if position - m.lastReportedPosition > 10 then
            ReportProgress(position)
            m.lastReportedPosition = position
        end if

        ' [S-roku-052 phlix-roku-059] Proactive signed-URL re-mint cadence
        ' leg (the finding's LEVEL_UPDATED-cadence ask): a minted direct-play
        ' URL carries a bounded lifetime as ?exp= unix-seconds on the wire.
        ' Pre-step, re-sign was reactive-only (error -> transcode fallback),
        ' so an item watched past the bound stalled until that leg recovered.
        ' This checks the bound on the position cadence and re-mints BEFORE
        ' it. Every guard inside is a cheap numeric compare until the clock
        ' is actually consulted; a server whose answer carries no readable
        ' exp (signedExpirySeen stays 0) never reaches the clock at all -
        ' the old law, byte-unchanged.
        MaybeRefreshSignedStream(position, duration)

        ' R7.2 [cured S-roku-06 / phlix-roku-028]: the last-60s window is a
        ' FETCH window ONLY. The pre-fix code routed this leg through
        ' ShowUpNextCard(), which started the 10s countdown at T-60 — auto-
        ' advance fired ~50 seconds early. The card now presents at T-10
        ' (arm below); this leg only warms m.upNextItem, and its flag is
        ' consumed solely when the request actually arms (the re-trip keeps
        ' trying every position tick until the shared task is free).
        if not m.upNextPrefetched and m.apiTask.state <> "run" and m.upNextItem = invalid then
            if duration - position <= 60 then
                m.upNextPrefetched = true
                m.apiTask.request = { op: "getNextUp" }
                m.apiTask.control = "run"
            end if
        end if

        ' S-roku-06 [phlix-roku-028]: the card WITH its fresh 10s countdown
        ' presents in the final ten seconds. A prefetched item presents
        ' immediately; a still-owed fetch queues through ShowUpNextCard and
        ' the retry driver completes it. upNextCardShown makes the whole
        ' trio of show-arms (T-10 / state finished / end fallback) one-shot.
        if m.upNextCardShown <> true and duration - position <= 10 then
            ShowUpNextCard()
        end if

        ' R4.4 [cured RT-089, review roku__crossfe C1]: Fallback for devices
        ' where "finished" does not fire. The pre-fix gate tripped at 95% of
        ' runtime - it cut the last five minutes off every film, pre-set
        ' m.sessionCompleteReported so the completion was skipped (the item
        ' never left Continue Watching), tore the scene down with ClosePlayer
        ' under the Up Next card, and re-tripped instantly on the 95% resume
        ' stamp (unwatchable loop). Now it fires ONCE at the real end (under
        ' a second of material left) and routes exactly like the firmware
        ' "finished" branch: StopPlayback reports, CompleteSession issues the
        ' completion (OWNS the flag, S-roku-004 - this arm is a natural end),
        ' and ShowUpNextCard keeps the scene open and interactive. The
        ' one-shot latch exists because position ticks keep arriving for the
        ' final second.
        if not m.endOfPlaybackFallbackFired and duration - position < 1 then
            m.endOfPlaybackFallbackFired = true
            m.isPlaying = false
            StopPlayback()
            ' [S-roku-004] The natural-end twin of the firmware "finished"
            ' arm: this exists precisely for the firmware that never reports
            ' the end, so the completion rides here, after the report.
            CompleteSession()
            ShowUpNextCard()
        end if
    end if
end sub

' =================================================================
' [S-roku-052 phlix-roku-059] Proactive re-sign of the direct-play URL.
' CONFIRMED TTL FACT (server disk, phlix-server src/Auth/SignedUrl.php):
' every minted media URL is BOUNDED — DEFAULT_TTL = 21600 s (6 h),
' PHLIX_SIGNED_URL_TTL env override, and the bound rides the wire itself
' as ?exp=<unix-seconds>. The client therefore never hardcodes a guess:
' it reads the exp the answer carries and re-mints (GET /media/{id}
' re-signs server-side, MediaItemController) inside a quarter of the
' observed TTL — clamped [60, 900] s — of the bound. Pre-step the only
' re-sign path was reactive (Video error -> transcode fallback): a
' multi-hour watch crossing the bound stalled until that leg recovered.
' The swap rides the PROVEN quality-switch machinery: the
' switchingQuality guard (S-roku-018) swallows the firmware's transient
' "stopped", and the resume-seed law (S-roku-27) carries the playhead
' and re-bases the progress throttle across the source reassignment.
' HLS/transcode-lane URLs are OUT of this leg: the rung playlist URLs
' are signed per job and their children are baked into the playlist
' file (server-side regeneration is that lane's own expiry story) —
' disclosed as the residual in docs/wire-contract-gaps.md DN-5.
' =================================================================

' Named-constant idiom (TranscodeStartRetryBudget precedent): consecutive
' degraded re-mint answers before the proactive leg retires for the item.
' Retirement is silent by law: the reactive error -> transcode-fallback
' arm still owns recovery, and a re-mint that keeps failing is a server
' condition the viewer must not be spammed about mid-film.
function SignedStreamResignBudget() as Integer
    return 3
end function

' The cadence check, driven from OnPositionUpdate. Every early return is
' the honest "nothing due": no bound on the wire, the transcode lane
' (out of scope, see the header), a re-mint already in flight, the last
' minute (Up Next custody owns the tail; a swap there is churn for a
' stream that ends before any bound), and the 30-second clock cadence
' floor (a rewind resets the floor through the absolute difference, so a
' backward seek cannot starve the check for the rest of the item).
sub MaybeRefreshSignedStream(position as Float, duration as Float)
    ' Every read below is equality-guarded against invalid BEFORE it meets
    ' an ordering compare or a `not`: the sibling PlayerScene door suites
    ' (ProgressBaseline, FinalizeOrder, DurationGuard) seed only the fields
    ' their own legs evaluate, and brs faults 'Attempting to compare non-
    ' primitive values' on `invalid <= 0` (measured) where the device
    ' coerces. BrightScript `and`/`or` are not short-circuit, so each arm
    ' branches (the S-roku-27 sentinel-branch doctrine).
    bound = m.signedExpirySeen
    if bound = invalid then return
    if bound <= 0 then return
    if m.isPlaying <> true then return
    if m.transcodeAttempted = true then return
    if m.resignInFlight = true then return
    if duration > 0 and duration - position <= 60 then return
    floor = m.resignLastCheckPos
    if floor = invalid then floor = 0
    if Abs(position - floor) < 30 then return
    m.resignLastCheckPos = position
    clock = CreateObject("roDateTime")
    nowSec = clock.AsSeconds()
    ' The margin derives from the TTL the server ACTUALLY minted (exp
    ' minus the clock at the stamp), never from a hardcoded 6 h. A clock
    ' that disagrees with the server (negative observed TTL) still gets
    ' the 60 s floor so the leg beats the bound instead of never firing.
    observedTtl = m.signedExpirySeen - m.signedExpiryAnchor
    margin = SignedStreamRefreshMargin(observedTtl)
    if margin = 0 and observedTtl <= 0 then margin = 60
    if margin = 0 then return
    if not SignedUrlRefreshDue(m.signedExpirySeen, nowSec, margin) then return
    if m.resignFailures >= SignedStreamResignBudget() then return
    ' One attempt per minute minimum: a server that keeps answering with
    ' the same (cached) bound is met by the no-improvement guard below,
    ' and the attempt throttle keeps that meeting at most once a minute.
    if nowSec - m.resignLastAttempt < 60 then return
    m.resignLastAttempt = nowSec
    if m.resignTask = invalid then return
    if m.itemId = invalid or m.itemId = "" then return
    ' Skip-if-busy (CHECK 11 doctrine): a re-mint in flight owns the swap.
    if m.resignTask.state = "run" then return
    m.resignInFlight = true
    ' The id shape is judged at the task choke (ContentIdRequestRefused,
    ' the CHECK102 single-judgment law — the ArmUpNextLaunch precedent:
    ' a scene-side re-judgement would grow the call-site census).
    m.resignTask.request = { op: "getItem", itemId: m.itemId }
    m.resignTask.control = "run"
end sub

' The three-outcome response observer (scene law): ok:true re-signs, a
' degraded answer counts toward the retirement budget, and the stale or
' foreign-shape arms discard without counting (a late answer after the
' item switched or the scene tore down is DATA with no owner). Copy is
' never involved: the swap is silent by design (a 15-minutes-before-
' expiry toast over a live film would be noise); the print mirrors the
' transcode-poll degraded-recital idiom.
sub OnResignResponse(event as Object)
    resp = event.getData()
    if resp = invalid or type(resp) <> "roAssociativeArray" then return
    if resp.op <> "getItem" then return
    if m.resignInFlight <> true then return
    m.resignInFlight = false
    if not resp.ok or resp.data = invalid or type(resp.data) <> "roAssociativeArray" then
        m.resignFailures = m.resignFailures + 1
        print "OnResignResponse: signed stream re-mint degraded, consecutive=" m.resignFailures
        if m.resignFailures >= SignedStreamResignBudget() then
            ' Retire the leg for this item: zeroing the bound sentinel
            ' makes every future cadence check a cheap early return, and
            ' the reactive error -> transcode-fallback arm takes over —
            ' exactly the pre-step law, no worse.
            m.signedExpirySeen = 0
        end if
        return
    end if
    item = resp.data
    ' Same-item law: an answer for a foreign id never touches the live
    ' stream (a deep-link or up-next chain could have swapped custody).
    ' BrightScript `and` is NOT short-circuit, so the existence test
    ' branches (the S-roku-27 sentinel-branch doctrine): an unbranched
    ' conjunction would compare an absent id (invalid) against m.itemId.
    if item.DoesExist("id") then
        if item.id <> m.itemId then return
    end if
    rawUrl = item.stream_url
    if rawUrl = invalid then
        m.resignFailures = m.resignFailures + 1
        return
    end if
    newUrl = AbsolutizeStreamUrl(GetServerUrl(), rawUrl)
    if newUrl = "" then
        m.resignFailures = m.resignFailures + 1
        return
    end if
    ' The swap must be an actual EXTENSION of the bound: a same-or-earlier
    ' exp (a cached answer, a server clock oddity) buys nothing and costs
    ' a stream break. Counted, so a server stuck on a spent bound
    ' retires the leg instead of polling once a minute forever.
    newExpiry = SignedUrlExpiry(newUrl)
    if newExpiry <= m.signedExpirySeen then
        m.resignFailures = m.resignFailures + 1
        return
    end if
    ' The same admission gates the Show() build rode (the MJ-19 TLS law +
    ' the MN-24 scheme law, through the RT-092 pair-spelling gate). A
    ' refused re-mint keeps the CURRENT stream playing untouched — the
    ' bound may still be minutes away; the reactive arm owns the rest.
    if PlayHlsUrlRefused(newUrl) then
        m.resignFailures = m.resignFailures + 1
        print "OnResignResponse: re-minted url refused by the admission law, keeping the live stream"
        return
    end if
    if m.videoPlayer = invalid then return
    fmt = m.directStreamFormat
    if fmt = invalid or fmt = "" then return
    ' Preserve the playhead across the source swap — the OnQualitySelected
    ' law: seed the resume machinery and re-base the progress throttle
    ' onto the carried position; the report-the-next-tick sentinel lands
    ' where the seek is applied (OnPlayerStateChange's resume block,
    ' S-roku-27), not here.
    currentPos = m.videoPlayer.position
    if currentPos > 0 then
        m.resumeSeconds = currentPos
        m.resumeApplied = false
        m.lastReportedPosition = currentPos
    end if
    ' Arm the switch guard BEFORE the content reassignment (S-roku-018):
    ' the firmware's transient "stopped" must not tear the session down.
    m.switchingQuality = true
    stream = CreateObject("roSGNode", "ContentNode")
    stream.url = newUrl
    stream.streamformat = fmt
    ' [S-roku-42] The sidecar subtitle set rides the SAME content node the
    ' swap builds — the menu is stream-url agnostic, so a re-sign must not
    ' silently drop the viewer's subtitle track (the PlayHls twin law).
    sidecars = SidecarSubtitleTrackList(m.subtitleTracks, GetServerUrl())
    if sidecars.Count() > 0 then stream.subtitleTracks = sidecars
    m.videoPlayer.content = stream
    m.videoPlayer.control = "play"
    m.isPlaying = true
    ' Re-stamp the ledger from the fresh mint: the next bound and the new
    ' TTL anchor (the clock now, since this is the moment the fresh exp
    ' was minted server-side), and the failure streak ends with the
    ' success.
    m.signedExpirySeen = newExpiry
    clock2 = CreateObject("roDateTime")
    m.signedExpiryAnchor = clock2.AsSeconds()
    m.resignFailures = 0
    print "OnResignResponse: direct-play URL re-signed proactively, new expiry=" newExpiry
end sub

sub OnBackPressed()
    ' [S-roku-032 phlix-roku-036] The PIN ceremony is the frontmost surface
    ' while it is open: BACK unwinds it to the overlay's OK button instead of
    ' tearing the player down past it (the C03 panel-unwind law S-roku-07
    ' states for the modal below it).
    if IsUnlockPanelVisible() then
        CloseAccessUnlock()
        return
    end if
    ' [S-roku-07, phlix-roku-009] BACK dismisses the FRONTMOST surface (the
    ' C03 panel-unwind law, already honored for the sub-panels via
    ' AnyPlayerPanelOpen upstream): when the modal error dialog owns the
    ' screen, BACK runs the same dismissal routing as its OK button instead
    ' of tearing the scene down past it — the user reads WHY playback
    ' stopped, and the auth variant lands on the sign-in ceremony rather
    ' than an unexplained ejection.
    if IsErrorDialogVisible() then
        OnErrorOkPressed()
        return
    end if
    StopPlayback()
    ClosePlayer()
end sub

sub OnSkipRequested(event as Object)
    targetPosition = event.getData()
    if targetPosition > 0 and m.videoPlayer <> invalid then
        m.videoPlayer.seek = targetPosition
    end if
end sub

' C20 [review roku__gameux C1]: overlay show/hide with focus law.
'   - showing pulls focus to the first control (backButton, the era idiom) ONLY
'     when focus is not already inside the overlay (mid-interaction re-shows
'     must not yank it) - unless the caller asks for a passive reveal (peek of
'     chrome: start-of-item, info line, "(Preparing...)" hint).
'   - hiding must never leave focus parked on now-invisible controls (an OK
'     press would fire the hidden Back button and tear the player down); it
'     hands focus back to the Video node - which also restores built-in
'     trick-play (era 2ec7d20) - unless a sub-panel owns focus.
sub ShowControls(shouldShow as Boolean, passive = false as Boolean)
    if m.controlsOverlay = invalid then return

    m.controlsOverlay.visible = shouldShow

    if shouldShow then
        if not passive then
            focusedChild = m.top.GetFocusedChild()
            if focusedChild <> m.controlsOverlay then
                if m.backButton <> invalid then
                    m.backButton.setFocus(true)
                end if
            end if
        end if
        ' R2.1: Start/reset the auto-hide timer
        startControlsHideTimer()
    else
        ' R2.1: Stop the timer when hiding
        stopControlsHideTimer()
        focusedChild = m.top.GetFocusedChild()
        if not AnyPlayerPanelOpen() then
            if focusedChild = m.controlsOverlay or focusedChild = invalid then
                if m.videoPlayer <> invalid then
                    m.videoPlayer.SetFocus(true)
                end if
            end if
        end if
    end if
end sub

' R2.1: Hide controls and stop the auto-hide timer
sub HideControls()
    ShowControls(false)
end sub

' C20: true when any player sub-surface (sleep/marker/PiP/sync/quality/
' settings/track-list) is open. Those surfaces own focus while visible; the
' control overlay reveal/hide must not steal it from them.
function AnyPlayerPanelOpen() as Boolean
    if m.sleepTimerPanelOpen then return true
    if m.markerPanelOpen then return true
    if m.pipActive then return true
    if m.syncPanelOpen then return true
    if m.qualityPanelOpen then return true
    if m.settingsPanelOpen then return true
    if m.trackListPanelOpen then return true
    return false
end function

' [S-roku-07, phlix-roku-009] Is the modal error dialog (session-expired /
' access-schedule / stream-limit) currently on screen? The stop paths read
' this to defer ClosePlayer until the user has dismissed it: an unexplained
' ejection to Home that destroys the dialog unread is what made a mid-play
' token expiry look like a crash. Guarded member-read form (no raw conjunction
' on a possibly-invalid node), per the house `<> invalid` doctrine.
function IsErrorDialogVisible() as Boolean
    if m.errorOverlay <> invalid then
        if m.errorOverlay.visible then return true
    end if
    return false
end function

' R2.1: Start or reset the controls auto-hide timer
sub startControlsHideTimer()
    ' Stop any existing timer first
    if m.controlsHideTimer <> invalid then
        m.controlsHideTimer.control = "stop"
        m.controlsHideTimer.UnObserveField("fire")
        m.top.RemoveChild(m.controlsHideTimer)
        m.controlsHideTimer = invalid
    end if

    ' Create and start new one-shot timer (4 second auto-hide)
    m.controlsHideTimer = CreateObject("roSGNode", "Timer")
    m.controlsHideTimer.duration = 4.0
    m.controlsHideTimer.repeat = false
    m.controlsHideTimer.ObserveField("fire", "OnControlsHideTimerFire")
    m.top.Append(m.controlsHideTimer)
    m.controlsHideTimer.control = "start"
end sub

' R2.1: Stop the controls auto-hide timer
sub stopControlsHideTimer()
    if m.controlsHideTimer <> invalid then
        m.controlsHideTimer.control = "stop"
        m.controlsHideTimer.UnObserveField("fire")
        m.top.RemoveChild(m.controlsHideTimer)
        m.controlsHideTimer = invalid
    end if
end sub

' R2.1: Called when the controls auto-hide timer fires
sub OnControlsHideTimerFire()
    m.controlsHideTimer = invalid
    HideControls()
end sub

' [S-roku-07, phlix-roku-008] FINALIZE ORDERING LAW: the final progress
' report must be ISSUED BEFORE session completion. The two writes ride
' independent connections (report -> m.progressTask, complete -> m.apiTask),
' so the old complete-first order let the progress UPSERT land AFTER /complete
' had zeroed the row and re-materialise a 'playing' Continue-Watching entry -
' the ghost row after every finish/exit. Ordering alone was not enough: the
' Video state="stopped" observer runs StopPlayback a SECOND time after the
' firmware stops the node, so ReportProgress carries the suppression gate
' (see its header) that makes "complete is the last finalize write issued"
' hold for every trailing progress path (second call, residual ticks, late
' buffered flushes). Server-side ordering twin is routed to phlix-server.
'
' [S-roku-004, phlix-roku-004] COMPLETION CUSTODY: StopPlayback no longer
' issues the completion itself. It used to complete on EVERY stop - the
' mid-video BACK exit, the firmware "stopped" echo, the error dialogs - and
' since the wire body rode empty while the server SessionController DEFAULTS
' reached_end to TRUE on an absent flag, every exit marked the item watched
' and destroyed the resume point the final report had just saved. The
' ordering law above is preserved by call site: the two natural-end arms
' (OnPlayerStateChange state="finished" and the R4.4 end-of-playback
' fallback) run this sub and then CompleteSession, report-then-complete.
' Every other exit stops and reports only, leaving the Continue-Watching row
' alive at the reported position.
sub StopPlayback()
    if m.videoPlayer <> invalid then
        ' RT-035: the final-position read lives INSIDE the guard. The stop
        ' control write is guarded because the node can already be gone
        ' mid-teardown; the old unguarded m.videoPlayer.position line two
        ' below contradicted that premise — on a nil player it faults the
        ' sub right after the stop write (or, where the firmware tolerates
        ' the member miss, reports a bogus position to ReportProgress).
        ' [S-roku-06 adjacent cure, disclosed]: the era's own CHECK98 R1
        ' shape law orders the stop write BEFORE the final-position read
        '(guard < control < read < end if); a later edit had re-flattened
        ' the read above the write and the upstream leg missed it. Control
        ' writes are async on SceneGraph, so the read value is unchanged.
        m.videoPlayer.control = "stop"
        position = m.videoPlayer.position
        if position > 0 then
            ' Finalize write: the trailing report (buffered when the API
            ' session is not ready - OnProgressResponse flushes it on the
            ' same connection, still ahead of any completion on the other).
            ' On a natural end the completion follows this call immediately
            ' at the arm (S-roku-004), keeping it the LAST finalize write.
            ReportProgress(position)
        end if
    end if
end sub

' positionSeconds is in SECONDS. Ticks are 100ns; SecondsToTicks uses Double math
' returning LongInteger so values past ~214s do not overflow a 32-bit Integer.
sub ReportProgress(positionSeconds as Float)
    ' [S-roku-07, phlix-roku-008] Suppression gate: once session completion
    ' has been reported, ANY progress write landing behind the /complete call
    ' re-creates the Continue-Watching row the completion just cleared (the
    ' server-side UPSERT re-materialises 'playing'). The natural-end arms
    ' issue the final report (StopPlayback) before the completion, so this
    ' flag is still false at that write; everything that can fire afterwards
    ' — the state="stopped"
    ' observer's second StopPlayback, residual position ticks during the
    ' stop, late buffered flushes from OnProgressResponse — is refused here.
    ' Comparison form (not `if m.sessionCompleteReported`) so an un-initialised
    ' flag reads Invalid and falls through safely, mirroring CompleteSession.
    if m.sessionCompleteReported = true then return

    ' R4.11: Buffer early progress reports until API session exists.
    ' If session creation is still in flight or failed, store the position and
    ' defer sending until the session is ready. OnProgressResponse will flush
    ' the buffered position when createSession succeeds.
    if not m.apiSessionReady then
        m.waitingForApiSession = true
        m.bufferedPosition = positionSeconds
        print "ReportProgress: buffering (waiting for API session, position=" positionSeconds ")"
        return
    end if

    ' Replace policy: if the task is still running from a prior call (which can
    ' happen when the server is slow), skip this call. A stale position is
    ' worthless — the next timer tick will carry the current position.
    if m.progressTask.state = "run" then return
    m.currentOp = "reportProgress"
    positionTicks = SecondsToTicks(positionSeconds)
    durationTicks = SecondsToTicks(m.videoPlayer.duration)
    m.progressTask.request = {
        op: "reportProgress"
        mediaItemId: m.itemId
        positionTicks: positionTicks
        durationTicks: durationTicks
        isPaused: (not m.isPlaying)
    }
    m.progressTask.control = "run"
end sub

' Sends POST /api/v1/sessions/{id}/complete via m.apiTask to remove the item
' from Continue Watching. [S-roku-004, phlix-roku-004] NATURAL-END ONLY: this
' sub is called from the two natural-end arms (state="finished" and the R4.4
' fallback) - never from a mid-video exit, so the resume row survives a BACK
' press. The request body names BOTH fields the endpoint requires: the
' media_item_id (the server 400s a complete without it) and reached_end sent
' EXPLICITLY as true - the server defaults the flag TRUE on an absent body,
' so silence on the wire is a claim, and this client only makes that claim
' where the media really ended. Guarded by m.sessionCompleteReported to
' prevent double-sends when called from multiple paths (the finished state
' and the fallback latch are independent signals of the same natural end).
' Skip-if-busy [cured S-roku-06 / phlix-roku-006]: the pre-fix bare
' return BURNED the completion whenever the shared task was mid-flight on the
' up-next chain — the finished exit then had no path left to re-issue it, and
' the ghost Continue-Watching row lived forever (the docblock's "retried when
' the user exits another way" was theater once the card owned the screen). The
' skip now registers m.sessionCompleteWanted with the Up Next retry driver,
' which re-issues the moment the task frees; ClosePlayer and OnUpNextCancel
' drain a final chance before the scene's requestClose tears the task down.
sub CompleteSession()
    if m.sessionCompleteReported then return
    if m.sessionCompleteReported = invalid then return  ' defensive: not yet inited

    ' Skip-if-busy: if apiTask is handling another request, defer — do NOT
    ' consume the one-shot flag; the driver re-calls this sub when free.
    if m.apiTask.state = "run" then
        m.sessionCompleteWanted = true
        StartUpNextRetryTimer()
        return
    end if

    m.sessionCompleteReported = true
    m.apiTask.request = { op: "completeSession", mediaItemId: m.itemId, reachedEnd: true }
    m.apiTask.control = "run"
end sub

' R1.5: Observe the progress task response so failures are no longer silent.
' Three distinct outcomes:
'   1. Success  -> clear any warning state
'   2. Auth failure (401 after refresh) -> session is dead, surface to user
'   3. Other failure -> log, count consecutive failures, show warning after
'      PROGRESS_FAILURES_BEFORE_WARNING consecutive hits (do not interrupt)
'
' R3.2/R3.3 implemented: ApiClient.request provides {status, ok, data, error};
' auth failure is detected via resp.ok=false, not inferred from null data.
' R4.11: Also handles createSession responses (m.currentOp = "createSession").
' On failure, retries once before surfacing an error to the user. On success,
' flushes any buffered progress report that arrived while waiting for session.
sub OnProgressResponse(event as Object)
    resp = event.getData()

    ' R4.11: Handle createSession response specially (distinct from reportProgress).
    if m.currentOp = "createSession" then
        m.currentOp = ""

        ' R4.11: Validate createSession response - must have valid session_id.
        ' success: {session_id: "..."} comes back as resp.data.session_id
        if resp <> invalid and resp.data <> invalid and resp.data.session_id <> invalid then
            ' Session created successfully - mark ready and flush buffered progress.
            m.apiSessionReady = true
            if m.waitingForApiSession then
                m.waitingForApiSession = false
                if m.bufferedPosition > 0 then
                    bufferedPos = m.bufferedPosition
                    m.bufferedPosition = 0!
                    print "OnProgressResponse: flushing buffered progress, position=" bufferedPos
                    ' Recursively call ReportProgress with the buffered position.
                    ' This will send for real now that m.apiSessionReady = true.
                    ReportProgress(bufferedPos)
                end if
            end if
        else
            ' R4.11: createSession failed - retry once before surfacing error.
            if not m.apiSessionCreateRetry then
                m.apiSessionCreateRetry = true
                print "OnProgressResponse: createSession failed, retrying..."
                if m.progressTask.state = "run" then return
                m.currentOp = "createSession"
                m.progressTask.request = { op: "createSession" }
                m.progressTask.control = "run"
            else
                ' R4.11: Retry exhausted. S-roku-56 [phlix-roku-083]:
                ' classify before deciding. An ANSWERED 401/403 is the
                ' token verdict - ApiClient.request already spent the
                ' refresh-once upstream, so this answer is about the
                ' credential itself. A transport bucket (status 0), a
                ' 5xx, or a status-less refusal is the server failing
                ' to mint a session under still-valid credentials -
                ' the same keep-arms R-ROKU-24 gave restoreSession.
                ' Non-auth degrades to the established non-blocking
                ' warning copy (reportProgress counter arm, :1112):
                ' playback continues, errorIsAuth stays false, no
                ' sign-in ceremony.
                print "OnProgressResponse: createSession failed after retry"
                m.apiSessionCreateRetry = false
                m.waitingForApiSession = false
                if IsAuthStatusVerdict(resp) then
                    ShowProgressAuthError()
                else
                    SetProgressWarning(PlayerCopyText("player_save_failed"))
                end if
            end if
        end if
        return
    end if

    ' R4.11: Handle reportProgress response (m.currentOp = "reportProgress" or empty
    ' for early code paths that don't set currentOp - backward compat for non-R4.11
    ' code paths that don't use currentOp).

    ' Guard: resp being invalid is itself a failure.
    if resp = invalid then
        m.progressConsecutiveFailures = m.progressConsecutiveFailures + 1
        if m.progressConsecutiveFailures >= m.progressFailuresBeforeWarning then
            SetProgressWarning(PlayerCopyText("player_save_failed"))
        end if
        return
    end if

    if resp.ok and resp.data <> invalid then
        ' Success: clear any lingering warning state and reset failure counter.
        m.progressConsecutiveFailures = 0
        ClearProgressWarning()
        return
    end if

    ' resp.ok = false OR resp.data = invalid -> treat as failure.
    ' S-roku-56 [phlix-roku-083] + S-roku-021 [phlix-roku-022]: the retired
    ' arm INFERRED the dead-session verdict from data=invalid ("401 after
    ' refresh exhaustion makes data invalid"), but that shape is not unique
    ' to expiry — a boxed/failed-parse ok-without-payload answer (the RT-092
    ' family) and a transport bucket present identically, and the overlay
    ' tore down live playing sessions on a malformed answer. Gate exactly
    ' like the createSession arm above: only an ANSWERED 401/403 is a verdict
    ' on the credential (ApiClient.request already spent the refresh-once
    ' upstream, so the answer is about the token itself). The classifier
    ' reads resp, not resp.data — ApplyEnvelope mirrors the HTTP status onto
    ' the scene response top level and the server payload never carries it.
    ' A non-verdict invalid degrades to the counted-failure arm below: the
    ' warning copy needs PROGRESS_FAILURES_BEFORE_WARNING consecutive hits
    ' and the periodic tick retries silently; playback continues either way.
    if resp.data = invalid then
        if IsAuthStatusVerdict(resp) then
            ShowProgressAuthError()
            m.progressConsecutiveFailures = 0
            return
        end if
    end if

    ' Other failure (server error, timeout, boxed answer, status-less
    ' refusal) — count for non-blocking warning.
    print "OnProgressResponse: progress report failed, consecutive=" m.progressConsecutiveFailures
    m.progressConsecutiveFailures = m.progressConsecutiveFailures + 1
    if m.progressConsecutiveFailures >= m.progressFailuresBeforeWarning then
        SetProgressWarning(PlayerCopyText("player_save_failed"))
    end if
end sub

' S-roku-57 [phlix-roku-084/060]: resolve player advisory copy through the
' locale catalog. The device path is Translate(key), like every other copy
' consumer in this component; the GetGlobalAA().playerWarningCopy override is
' a harness seam — brs crashes on the LoadLocaleStrings function-object
' property read that Translate performs first (the measured crash family
' documented around source/lib/Utilities.brs:2031), so a test-seeded map
' answers the key without loading the real catalog. Missing-key reads are
' Invalid on both platforms; production callers never observe one because
' every literal key rides the shipped catalogs and Check 20 existence-pins
' every PlayerCopyText("key") call. Roster (S-roku-051): the S-roku-57
' progress advisories (player_mark_watched_failed, player_marker_failed,
' player_save_failed — the two minted keys ship in all seven catalogs), the
' PlayHls refusal dialog's four existing catalog keys (common_error,
' player_err_transcode_no_stream, common_retry, common_cancel), which this
' seam carries so that leg is headless-drivable, the pre-manifest seek
' refusal's one borrowed key (recordings_not_playable — the shipped "Not
' ready to play yet" line, spoken through SetProgressWarning so the ignored
' key still answers), AND the transcode-poll give-up legs' borrowed keys
' (utilities_err_unavailable — the shipped "Server is temporarily
' unavailable." line spoken per degraded answer — plus the timeout dialog's
' four common_error / player_err_transcode_timeout / common_retry /
' common_cancel, which this seam carries so the give-up leg is
' headless-pinnable exactly as it carries the S-roku-018 refusal dialog), AND
' the S-roku-049 crown picker's two player keys (sync_crown_no_member — the
' honest no-peers refusal spoken on the status line, and sync_crown_hint — the
' picker label's pre-pick state, which this seam re-renders after a fold;
' both mint for this lane and ship in all seven catalogs).
' The dialog copy keys are shared: every OTHER
' ShowErrorDialog site in this file still reads Translate(...) directly —
' PlayerCopyText is the route for these legs only, and the mixed roster is
' deliberate, not drift.
function PlayerCopyText(key as String) as String
    overrides = GetGlobalAA().playerWarningCopy
    if overrides <> invalid then
        if overrides.doesExist(key) then
            return overrides[key]
        end if
    end if
    return Translate(key)
end function

' Set a non-blocking progress warning using the SyncPlay status label
' (safe — SyncPlay status is inert during normal playback).
sub SetProgressWarning(msg as String)
    ' Don't overwrite live SyncPlay status while the panel is open.
    if m.syncPanel <> invalid and m.syncPanel.visible then return

    ' S-roku-57: remember exactly what we rendered so the clear below can
    ' find it by identity in any language — the retired Left-7 "Progress"
    ' matcher only ever knew English.
    m.progressWarningText = msg

    ' R3.4: Use generalized toast system. M-ROKU-17 (review roku__gameux
    ' M2): BrightScript m is per component-script-scope, so this scope's
    ' ToastManager singleton started life with no scene and dropped every
    ' notice at the invalid guard (PhlixApp's Init was the only setScene
    ' caller repo-wide). Hand it this scene; show() walks the parent chain
    ' to the root coordinator that owns the showToast display arm.
    toast = GetToastManager()
    toast.setScene(m.top)
    toast.showWarning(msg)

    ' Also update the status label if visible
    if m.syncStatusLabel <> invalid and m.syncStatusLabel.visible
        m.syncStatusLabel.text = msg
    end if
end sub

' Clear any progress warning; called on success.
sub ClearProgressWarning()
    ' S-roku-57: clear by equality against what SetProgressWarning rendered.
    ' The retired Left-7 "Progress" matcher stranded every localized advisory
    ' on screen after success (and never matched the mark-watched line at
    ' all — that one now clears too, a disclosed improvement). A label owned
    ' by SyncPlay status never equals our stored advisory, so it stays
    ' untouched. Nested guards: BrightScript `and` is not short-circuit.
    written = m.progressWarningText
    if written <> invalid then
        m.progressWarningText = ""
        if written <> "" then
            if m.syncStatusLabel <> invalid then
                if m.syncStatusLabel.text = written then
                    m.syncStatusLabel.text = ""
                end if
            end if
        end if
    end if
end sub

' Surface a 401-after-refresh auth failure. The session is dead and progress
' can no longer be saved. Use the existing P5-S5 error overlay (non-blocking
' modal) so the user sees the problem and has a path to re-authenticate.
' S-roku-56 [phlix-roku-083]: the answered-token-verdict test for a
' scene task response. ApiTask.ApplyEnvelope mirrors the HTTP status
' off a transport envelope onto the scene response (absent otherwise:
' a refusal that never reached HTTP has no answer to classify, and
' readers fail-safe to KEEP). Only 401/403 verdict the credential -
' the same numeric pair ApiClient.restoreSession (R-ROKU-24) splits
' keep-vs-wipe on. Nested guards: BrightScript `and` is not short-
' circuit, so a method call must never share a condition line with
' its own existence test.
function IsAuthStatusVerdict(resp as Object) as Boolean
    if type(resp) = "roAssociativeArray"
        if resp.DoesExist("status")
            status = resp.status
            if status = 401 or status = 403 then return true
        end if
    end if
    return false
end function

sub ShowProgressAuthError()
    StopPlayback()
    if m.errorOverlay <> invalid then
        if m.errorMessageLabel <> invalid then
            ' M-ROKU-20 (review roku__gameux M5): this copy rode raw English on
            ' the one surface a player meets when something is wrong; it now
            ' rides the catalog through Translate (law: CHECK51).
            m.errorMessageLabel.text = Translate("player_err_session_expired")
        end if
        ' M-ROKU-06: this dialog commands "sign in again"; flag it so OK
        ' delivers the sign-in surface (root OnLogout ceremony) instead of
        ' dropping the user on a browse whose calls all 401 with a dead token.
        m.errorIsAuth = true
        m.errorOverlay.visible = true
        if m.errorOkButton <> invalid then m.errorOkButton.SetFocus(true)
    end if
end sub

' P2-S5: Build chapter tick markers on the seekbar.
' Chapters come from playbackInfo.chapters: [{start_seconds, end_seconds, title}, ...]
' Each marker is a small colored Rectangle positioned at the chapter start.
sub BuildChapterMarkers()
    if m.chapterMarkers.Count() > 0 then
        ' Already built (e.g. on resume after transcode).
        return
    end if

    if m.playbackInfo = invalid or m.playbackInfo.chapters = invalid then
        return
    end if
    if m.videoPlayer = invalid or m.videoPlayer.duration <= 0 then
        return
    end if

    duration = m.videoPlayer.duration
    chapters = m.playbackInfo.chapters
    if type(chapters) <> "roArray" or chapters.Count() = 0 then
        return
    end if

    ' R2.4: Read seekbar geometry from the progressBar's parent (the seekbar container)
    ' at runtime instead of using hardcoded values.
    seekbarContainer = m.progressBar.parent
    if seekbarContainer = invalid then return
    seekbarX = seekbarContainer.translation[0]
    seekbarY = seekbarContainer.translation[1] - 8   ' 8px above the seekbar
    seekbarWidth = seekbarContainer.width
    markerHeight = 6
    markerWidth = 3

    for each ch in chapters
        if ch = invalid then goto nextChapter
        ' S-roku-023 [finding roku-026, RT-092 class]: start_seconds/
        ' end_seconds are boxed wire values - a quoted number arrives as
        ' roString, an unquoted one as roDouble. The old `= invalid` guards
        ' screened absence, not shape, so a boxed row reached the compares
        ' and the division below and aborted the chapter leg (Type
        ' Mismatch). Gate the shape with the cohort predicate, then lift to
        ' a native Integer with Int() before any use - the shipped idiom
        ' (the sync-nudge cooldown lift, AudiobookPlayerScene's
        ' AB-saved-chapter arm; CHECK100 pins both).
        if not IsBoxedNumber(ch.start_seconds) or not IsBoxedNumber(ch.end_seconds) then goto nextChapter
        startSec = Int(ch.start_seconds)
        endSec = Int(ch.end_seconds)

        if startSec < 0 then goto nextChapter
        if endSec <= startSec then goto nextChapter

        ' Convert chapter start time to x position on seekbar.
        chapterX = seekbarX + Int((startSec / duration) * seekbarWidth)
        if chapterX < seekbarX then chapterX = seekbarX
        if chapterX > seekbarX + seekbarWidth - markerWidth then goto nextChapter

        marker = CreateObject("roSGNode", "Rectangle")
        marker.height = markerHeight
        marker.width = markerWidth
        marker.color = "#ffcc00"   ' gold tick for chapter start
        marker.translation = [chapterX, seekbarY]
        marker.visible = true

        ' R2.4: Append markers to controlsOverlay only (no fallback to m.top)
        if m.controlsOverlay <> invalid then
            m.controlsOverlay.Append(marker)
        end if
        m.chapterMarkers.Push(marker)

        nextChapter:
    end for
end sub

' P2-S5: Show the chapter label briefly when playback enters a chapter.
' ROK-5 change-only law: this runs on EVERY position tick (the Video node
' reports ~twice a second), so it re-shows the label only when the chapter
' INDEX changes. The pre-cure body re-armed a brand-new 2s timer on every
' tick inside a chapter, so the countdown restarted forever and the fade
' never fired - the label sat on screen for the whole chapter. Leaving all
' chapters (a gap, or no chapter list) resets the index without showing.
' @param position Float - current playback position in seconds
' @param duration Float - total duration in seconds
sub UpdateChapterLabel(position as Float, duration as Float)
    idx = GetChapterIndexAtPosition(position, duration)
    if idx = m.chapterLabelIndex then return
    m.chapterLabelIndex = idx
    ShowChapterLabelAt(idx)
end sub

' ROK-5: show the label for chapter idx (no-op for -1 or an empty title).
' The title is a boxed wire value: TextOrEmpty lifts it before it crosses
' into ShowChapterLabel's typed String formal (the RT-092 law).
sub ShowChapterLabelAt(idx as Integer)
    if idx < 0 then return
    title = TextOrEmpty(m.playbackInfo.chapters[idx].title)
    if title <> "" then ShowChapterLabel(title)
end sub

' P2-S5: Return the index of the chapter at the given position, or -1.
function GetChapterIndexAtPosition(position as Float, duration as Float) as Integer
    if m.playbackInfo = invalid or m.playbackInfo.chapters = invalid then
        return -1
    end if

    chapters = m.playbackInfo.chapters
    if type(chapters) <> "roArray" or chapters.Count() = 0 then
        return -1
    end if

    for i = 0 to chapters.Count() - 1
        ch = chapters[i]
        if ch = invalid then goto nextGetChapter
        ' S-roku-023 [finding roku-026, RT-092 class]: same boxed-shape gate
        ' as the marker builder - a quoted start_seconds reaching the ordered
        ' compares below aborts the position-tick leg. Lift to a native
        ' Integer before comparing (AudiobookPlayerScene S6 window precedent).
        if not IsBoxedNumber(ch.start_seconds) or not IsBoxedNumber(ch.end_seconds) then goto nextGetChapter
        startSec = Int(ch.start_seconds)
        endSec = Int(ch.end_seconds)

        if position >= startSec and position < endSec then
            return i
        end if

        nextGetChapter:
    end for
    return -1
end function

' P2-S5: Display the chapter label for 2 seconds then fade it out.
' @param title String - chapter title to display
sub ShowChapterLabel(title as String)
    if m.chapterLabel = invalid then return

    m.chapterLabel.text = title
    m.chapterLabel.visible = true
    ArmChapterLabelTimer()
end sub

' ROK-5: (re)arm the chapter-label fade. ONE Timer child for the scene's
' playback life, created and observed once, re-armed by stop/start (the
' ArmSyncLeaveStop idiom); a chapter change mid-countdown restarts the 2s
' window on the same node instead of minting a new child.
sub ArmChapterLabelTimer()
    if m.chapterLabelTimer = invalid then
        m.chapterLabelTimer = CreateObject("roSGNode", "Timer")
        m.chapterLabelTimer.duration = 2
        m.chapterLabelTimer.repeat = false
        m.chapterLabelTimer.ObserveField("fire", "OnChapterLabelTimerFire")
        m.top.AppendChild(m.chapterLabelTimer)
    end if
    m.chapterLabelTimer.control = "stop"
    m.chapterLabelTimer.control = "start"
end sub

' P2-S5: Hide the chapter label when the timer fires.
' ROK-5 hide-once: the fire ONLY hides - it never re-arms, and it keeps the
' child for the next chapter change (teardown alone releases it).
sub OnChapterLabelTimerFire()
    if m.chapterLabel <> invalid then
        m.chapterLabel.visible = false
    end if
end sub

sub ClosePlayer()
    ' Clean up timers
    stopTranscodePollTimer()
    ' S-roku-26: the deferred startTranscode hook leaves the same way it came.
    stopTranscodeStartRetryTimer()
    ' [S-roku-032 phlix-roku-036] The stream-limit backoff and the schedule
    ' PIN ceremony leave by the same door (timer stopped, panel folded, the
    ' dedicated task node's observer unpaired below).
    StopStreamLimitRetry()
    CloseAccessUnlock()

    ' S-roku-06 [phlix-roku-006/050]: the exit path owns the LAST chance for
    ' deferred Up Next intents. Stop the driver first (no tick may fire into
    ' a half-torn scene), drop the display/launch intents that die with the
    ' decision to exit, then give an owed session completion one final arm
    ' while the task node is still parented. (A task removed with the scene
    ' mid-flight loses its response — the pre-fix arming always shared that
    ' exposure; attempting is strictly better than silently burning.)
    StopUpNextRetryTimer()
    m.upNextCardWanted = false
    m.upNextLaunchWanted = false
    m.upNextChainLeg = ""
    if m.sessionCompleteWanted then DrainUpNextQueue()

    ' Unobserve and clear the dedicated transcode poll task.
    if m.transcodePollTask <> invalid then
        m.transcodePollTask.UnObserveField("response")
        m.transcodePollTask = invalid
    end if

    ' [S-roku-12] Pair the trickplay task's Init observer (same doctrine as
    ' the poll task above: an asymmetric ritual hides the next real leak).
    if m.trickplayTask <> invalid then
        m.trickplayTask.UnObserveField("response")
        m.trickplayTask = invalid
    end if

    ' [S-roku-052 phlix-roku-059] Pair the re-mint task's Init observer the
    ' same way: a teardown that leaves the latch or observer behind lets a
    ' late getItem answer swap the content of a scene that is already gone.
    if m.resignTask <> invalid then
        m.resignTask.UnObserveField("response")
        m.resignTask = invalid
    end if
    m.resignInFlight = false

    ' Clean up skip button - unobserve skipRequested field
    if m.skipButton <> invalid then
        m.skipButton.UnObserveField("skipRequested")
    end if

    ' P2-S5: clean up chapter markers - remove from whichever parent they were appended to
    for each marker in m.chapterMarkers
        if marker <> invalid then
            if m.controlsOverlay <> invalid and marker.getParent() = m.controlsOverlay then
                m.controlsOverlay.RemoveChild(marker)
            else
                m.top.RemoveChild(marker)
            end if
        end if
    end for
    m.chapterMarkers = []

    ' P2-S5: clean up chapter label timer (ROK-5: teardown is the ONE
    ' release site of the single child - stop, unobserve, remove)
    if m.chapterLabelTimer <> invalid then
        m.chapterLabelTimer.control = "stop"
        m.chapterLabelTimer.UnObserveField("fire")
        m.top.RemoveChild(m.chapterLabelTimer)
        m.chapterLabelTimer = invalid
    end if
    m.chapterLabelIndex = -1
    if m.chapterLabel <> invalid then
        m.chapterLabel.visible = false
    end if

    ' --- P3-S4 Sleep Timer teardown [S-roku-23, phlix-roku-022] ---
    ' Init wires three sleep observers (:97 preset list, :98 cancel button,
    ' :102 sleep button); the ritual released none of them. Scene-pop destroys
    ' the node subtree so the impact was bounded, but the explicit-unobserve
    ' doctrine is only worth having applied SYMMETRICALLY - an asymmetric
    ' ritual is the kind of drift that makes the next real leak invisible
    ' (RT-044 precedent, videoPlayer block below). The countdown ticker is
    ' internal to SleepTimer (its stop() drops the interval node) and stays
    ' there; this pairs the scene-level observers and nothing else.
    if m.sleepTimerPresetList <> invalid then
        m.sleepTimerPresetList.UnObserveField("itemSelected")
    end if
    if m.sleepTimerCancelButton <> invalid then
        m.sleepTimerCancelButton.UnObserveField("buttonSelected")
    end if
    if m.sleepButton <> invalid then
        m.sleepButton.UnObserveField("buttonSelected")
    end if

    ' --- [S-roku-47] marker panel trio: pair every Observe above ---
    if m.markerButton <> invalid then
        m.markerButton.UnObserveField("buttonSelected")
    end if
    if m.markerTypeList <> invalid then
        m.markerTypeList.UnObserveField("itemSelected")
    end if
    if m.markerCancelButton <> invalid then
        m.markerCancelButton.UnObserveField("buttonSelected")
    end if

    ' --- P3-S4 PiP cleanup: hide overlay and reset state ---
    if m.pipSnapshotContainer <> invalid then
        m.pipSnapshotContainer.visible = false
    end if
    ' S-roku-23: pipExitButton was the lone un-observed arm of the pip pair -
    ' complete the symmetry beside its sibling.
    if m.pipButton <> invalid then
        m.pipButton.UnObserveField("buttonSelected")
    end if
    if m.pipExitButton <> invalid then
        m.pipExitButton.UnObserveField("buttonSelected")
    end if
    ' Reset PiP video state if active
    if m.pipActive then
        m.pipActive = false
        if m.videoPlayer <> invalid then
            m.videoPlayer.width = 1280
            m.videoPlayer.height = 720
            m.videoPlayer.translation = [0, 0]
        end if
    end if

    ' Unobserve the video node fields registered in Init.
    ' [W13L3 RT-044, review roku__crossfe #7] symmetry: Init observes four
    ' videoPlayer fields (:27 state, :28 position, :29 buffering, :32
    ' globalCaptionMode); the teardown used to release only the first two.
    ' The ritual is belt-and-braces on the device (PopScreen destroys the
    ' node subtree, taking observers with it) but an ASYMMETRIC ritual is
    ' the kind of drift that makes the next real leak invisible; the
    ' buffering and globalCaptionMode arms now release beside their siblings.
    if m.videoPlayer <> invalid then
        m.videoPlayer.UnObserveField("state")
        m.videoPlayer.UnObserveField("position")
        m.videoPlayer.UnObserveField("buffering")
        m.videoPlayer.UnObserveField("globalCaptionMode")
    end if

    ' Unobserve button observers registered in Init.
    if m.backButton <> invalid then
        m.backButton.UnObserveField("buttonSelected")
    end if
    ' C20: centre transport buttons - pair the Init observers added above.
    if m.rewindButton <> invalid then
        m.rewindButton.UnObserveField("buttonSelected")
    end if
    if m.playPauseButton <> invalid then
        m.playPauseButton.UnObserveField("buttonSelected")
    end if
    if m.forwardButton <> invalid then
        m.forwardButton.UnObserveField("buttonSelected")
    end if
    if m.chapterButton <> invalid then
        m.chapterButton.UnObserveField("buttonSelected")
    end if

    ' Stop observing the API task.
    if m.apiTask <> invalid then
        m.apiTask.UnObserveField("response")
    end if

    ' R1.5: Stop observing the progress task (paired in Init).
    if m.progressTask <> invalid then
        m.progressTask.UnObserveField("response")
    end if

    ' --- F13 SyncPlay teardown (pairs every ObserveField from Init/open). ---
    if m.syncTask <> invalid then
        ' Best-effort close of the WS connection.
        m.syncTask.command = { kind: "close" }
    end if
    ' MJ-7: cancels any pending leave-grace timer, pairs the ConnectSyncTask
    ' observer and stops the thread so nothing lingers during teardown (the
    ' close write keeps its best-effort semantics at scene exit).
    m.syncUserStopped = true
    StopSyncTaskNow()
    if m.syncGroupList <> invalid then m.syncGroupList.UnObserveField("itemSelected")
    if m.syncCreateButton <> invalid then m.syncCreateButton.UnObserveField("buttonSelected")
    if m.syncLeaveButton <> invalid then m.syncLeaveButton.UnObserveField("buttonSelected")
    ' MJ-2: pairs the join-by-code trio wired in Init.
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.UnObserveField("buttonSelected")
    if m.syncCodeJoinButton <> invalid then m.syncCodeJoinButton.UnObserveField("buttonSelected")
    if m.syncCodeCancelButton <> invalid then m.syncCodeCancelButton.UnObserveField("buttonSelected")
    ' [S-roku-36c]: pairs the chat trio + composer text feed wired in Init.
    if m.syncChatButton <> invalid then m.syncChatButton.UnObserveField("buttonSelected")
    if m.syncChatSendButton <> invalid then m.syncChatSendButton.UnObserveField("buttonSelected")
    if m.syncChatCancelButton <> invalid then m.syncChatCancelButton.UnObserveField("buttonSelected")
    if m.syncChatInput <> invalid then m.syncChatInput.UnObserveField("text")
    ' [S-roku-049]: pairs the crown trio wired in Init (observer-pairing law).
    if m.syncCrownButton <> invalid then m.syncCrownButton.UnObserveField("buttonSelected")
    if m.syncCrownNextButton <> invalid then m.syncCrownNextButton.UnObserveField("buttonSelected")
    if m.syncCrownConfirmButton <> invalid then m.syncCrownConfirmButton.UnObserveField("buttonSelected")
    if m.syncCrownCancelButton <> invalid then m.syncCrownCancelButton.UnObserveField("buttonSelected")
    if m.syncListTask <> invalid then m.syncListTask.UnObserveField("response")
    ' [S-roku-032] pairs the unlock ceremony's Init observers (observer-pairing law).
    if m.unlockVerifyButton <> invalid then m.unlockVerifyButton.UnObserveField("buttonSelected")
    if m.unlockCancelButton <> invalid then m.unlockCancelButton.UnObserveField("buttonSelected")
    if m.unlockTask <> invalid then m.unlockTask.UnObserveField("response")

    ' --- G4 Quality picker teardown (pairs the ObserveField from Init). ---
    if m.qualityList <> invalid then m.qualityList.UnObserveField("itemSelected")

    ' --- P3B-S7 Settings/track list teardown (pairs every ObserveField from Init). ---
    if m.settingsList <> invalid then m.settingsList.UnObserveField("itemSelected")
    if m.trackList <> invalid then m.trackList.UnObserveField("itemSelected")
    if m.trackListBackButton <> invalid then m.trackListBackButton.UnObserveField("buttonSelected")

    ' Navigate back
    m.top.requestClose = true
end sub

' R5.6: Transcode status poll with exponential backoff.
' Backoff parameters (named constants at top per R5.6):
'   BACKOFF_START = 1.0  (seconds, initial poll interval)
'   BACKOFF_MULT  = 1.5  (multiplier each poll)
'   BACKOFF_CAP   = 10.0 (seconds, max interval)
'   TIME_BUDGET   = 120.0 (seconds, max total polling time)

sub startTranscodePollTimer()
    ' Reset backoff state for a fresh poll cycle.
    m.transcodePollStartTime = 0
    m.transcodePollInterval  = 1.0  ' BACKOFF_START
    ' S-roku-051: the degraded-answer streak is per cycle too — a Retry from
    ' the give-up dialog starts the wait's patience from zero.
    m.transcodePollFailures = 0

    if m.transcodePollTimer = invalid then
        m.transcodePollTimer = m.top.CreateChild("Timer")
        m.transcodePollTimer.duration = 1.0  ' BACKOFF_START
        m.transcodePollTimer.repeat    = false
        m.transcodePollTimer.ObserveField("fire", "OnTranscodePollFire")
        m.transcodePollTimer.control   = "start"
    end if
end sub

sub stopTranscodePollTimer()
    if m.transcodePollTimer <> invalid then
        m.transcodePollTimer.control = "stop"
        m.transcodePollTimer.UnObserveField("fire")
        ' S-roku-051: the member-guard idiom this file already runs at every
        ' ClosePlayer arm. Inert on device (m.top is always a real node while
        ' the scene lives); it is what lets the S-roku-051 give-up leg be
        ' driven headless with the QualitySwitchGuard scene=invalid posture
        ' (ShowErrorDialog returns at its own scene guard, and the stop-and-
        ' drop here completes its teardown instead of faulting the sub).
        if m.top <> invalid then m.top.RemoveChild(m.transcodePollTimer)
        m.transcodePollTimer = invalid
    end if
end sub

' =============================================================================
' S-roku-26 [phlix-roku-026, phlix-roku-058]: startTranscode dispatch custody.
' The former five raw dispatch sites shared two defects: burn-before-guard
' callers set m.transcodeAttempted = true and then silently RETURNED while the
' apiTask was busy (no hook, flag burned, "Preparing" forever), and
' OnStartTranscodeRetry dispatched UNGUARDED, overwriting an in-flight request
' with a second startTranscode. RequestStartTranscode is now the single
' custody point: the busy test doubles as the double-flight guard (CHECK 11's
' law satisfied at the one remaining control="run" site this flow owns), a busy
' return arms a deferred one-shot hook instead of dropping the caller's intent,
' and the hook self-cancels once the dispatch goes out.
' =============================================================================

' Dispatch now when the apiTask is idle; when it is mid-flight arm the deferred
' hook and report false so callers keep their ordering law (hook before any
' flag burn). Returns true only when this call dispatched.
function RequestStartTranscode() as Boolean
    if m.itemId = "" or m.itemId = invalid then return false
    if m.apiTask.state = "run" then
        ArmTranscodeStartRetry()
        return false
    end if
    stopTranscodeStartRetryTimer()
    m.transcodeStartArms = 0
    m.apiTask.request = { op: "startTranscode", itemId: m.itemId }
    m.apiTask.control = "run"
    return true
end function

' One-shot deferred dispatch hook, single-flight by handle: an already-armed
' hook is never stacked. After TranscodeStartRetryBudget() arms the task still
' never idled, so surface the no-stream dialog (its Retry routes back through
' OnStartTranscodeRetry with a fresh budget) rather than strand silently.
sub ArmTranscodeStartRetry()
    if m.transcodeStartTimer <> invalid then return
    if m.transcodeStartArms >= TranscodeStartRetryBudget() then
        m.transcodeStartArms = 0
        ShowErrorDialog(m.top, Translate("common_error"), Translate("player_err_no_stream"), [Translate("common_retry"), Translate("common_cancel")], OnStartTranscodeRetry)
        return
    end if
    m.transcodeStartArms = m.transcodeStartArms + 1
    m.transcodeStartTimer = m.top.CreateChild("Timer")
    m.transcodeStartTimer.duration = TranscodeStartRetryDelay()
    m.transcodeStartTimer.repeat    = false
    m.transcodeStartTimer.ObserveField("fire", "OnTranscodeStartRetryFire")
    m.transcodeStartTimer.control   = "start"
end sub

' Clear the handle first so a re-busy dispatch can re-arm, then re-enter the
' single custody point (never dispatches over a busy task).
sub OnTranscodeStartRetryFire()
    timer = m.transcodeStartTimer
    m.transcodeStartTimer = invalid
    if timer <> invalid then
        timer.control = "stop"
        timer.UnObserveField("fire")
        m.top.RemoveChild(timer)
    end if
    RequestStartTranscode()
end sub

' Stop-and-drop custody mirroring stopTranscodePollTimer (paired ObserveField/
' UnObserveField law; ClosePlayer and every successful dispatch call this).
sub stopTranscodeStartRetryTimer()
    if m.transcodeStartTimer <> invalid then
        m.transcodeStartTimer.control = "stop"
        m.transcodeStartTimer.UnObserveField("fire")
        m.top.RemoveChild(m.transcodeStartTimer)
        m.transcodeStartTimer = invalid
    end if
end sub

' Named-constant idiom (RedirectHopLimit/ResponseBodyByteCap precedent): poll
' lane a still-busy apiTask every 2 seconds...
function TranscodeStartRetryDelay() as Float
    return 2.0#
end function

' ...for at most 5 arms (~10s of contested task) before the dialog takes over.
function TranscodeStartRetryBudget() as Integer
    return 5
end function

' Returns elapsed seconds since the poll cycle started.
function GetTranscodePollElapsed() as Float
    if m.transcodePollStartTime = 0 then return 0#
    dt = CreateObject("roDateTime")
    dt.Mark()
    return CDbl(dt.AsSeconds()) + (CDbl(dt.GetMilliseconds()) / 1000#) - m.transcodePollStartTime
end function

' ROK-50: title-line "(Preparing... Ns)" cue; change-only write.
sub ShowTranscodeElapsed(secs as Integer)
    if m.titleLabel = invalid or m.item = invalid then return
    if secs < 1 then return
    txt = TextOrEmpty(m.item.name) + " (" + TranslateWithParams("player_transcode_preparing_elapsed", { seconds: secs.ToStr() }) + ")"
    if m.titleLabel.text <> txt then m.titleLabel.text = txt
end sub

sub OnTranscodePollFire()
    ' Nothing to poll without a job id.
    if m.transcodeJobId = invalid or m.transcodeJobId = "" then
        stopTranscodePollTimer()
        return
    end if

    ' R5.6: Record start time on first poll.
    if m.transcodePollStartTime = 0 then
        dt = CreateObject("roDateTime")
        dt.Mark()
        m.transcodePollStartTime = CDbl(dt.AsSeconds()) + (CDbl(dt.GetMilliseconds()) / 1000#)
    end if

    ' R5.6: Bound by time budget (120s), not poll count (was 30 polls).
    elapsed = GetTranscodePollElapsed()
    if elapsed >= 120.0 then  ' TIME_BUDGET
        stopTranscodePollTimer()
        ShowErrorDialog(m.top, Translate("common_error"), Translate("player_err_transcode_timeout"), [Translate("common_retry"), Translate("common_cancel")], OnTranscodeTimeoutRetry)
        return
    end if

    ' ROK-50: elapsed-seconds cue rides the existing single poll timer (no
    ' extra Timer); the title only re-renders when the whole second changes.
    ShowTranscodeElapsed(Int(elapsed))

    ' Guard: if the poll task is still running from a prior call, skip this
    ' tick (R1.4 busy guard). getTranscodeStatus completes in well under the
    ' poll interval; if it hasn't, the next timer fire will carry the same
    ' jobId and produce an equivalent poll.
    if m.transcodePollTask.state = "run" then
        RescheduleTranscodePoll()
        return
    end if

    m.transcodePollTask.request = { op: "getTranscodeStatus", jobId: m.transcodeJobId }
    m.transcodePollTask.control = "run"

    RescheduleTranscodePoll()
end sub

' Reschedule the poll timer with exponential backoff, respecting time budget.
sub RescheduleTranscodePoll()
    ' Advance the backoff interval (multiply by 1.5, cap at 10).
    nextInterval = m.transcodePollInterval * 1.5  ' BACKOFF_MULT
    if nextInterval > 10.0 then  ' BACKOFF_CAP
        nextInterval = 10.0
    end if
    m.transcodePollInterval = nextInterval

    ' Check time budget before scheduling next poll.
    elapsed = GetTranscodePollElapsed()
    if elapsed >= 120.0 then  ' TIME_BUDGET
        stopTranscodePollTimer()
        ShowErrorDialog(m.top, Translate("common_error"), Translate("player_err_transcode_timeout"), [Translate("common_retry"), Translate("common_cancel")], OnTranscodeTimeoutRetry)
        return
    end if

    ' Reschedule the one-shot timer with the new backoff interval.
    m.transcodePollTimer.duration = nextInterval
    m.transcodePollTimer.control  = "start"
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    ' S-roku-55 [phlix-roku-057]: normalize legacy/ECP transport aliases onto
    ' the current RSG arm names ONCE, at the boundary (parse, don't validate).
    ' Every arm below trusts `key`; unlisted keys pass through untouched.
    key = NormalizeTransportKeyAlias(key)

    if press then
        ' R2.1: Reset the auto-hide timer on any key press while controls are
        ' visible. C20: hoisted above the panel branches so every press that
        ' reaches the scene re-arms it (the review-era comment already stated
        ' this intent; the panel early-returns used to skip it).
        if m.controlsOverlay <> invalid and m.controlsOverlay.visible then
            startControlsHideTimer()
        end if

        ' --- [S-roku-47] Marker panel: back closes it, exactly like sleep. ---
        if m.markerPanelOpen then
            if key = "back" then
                CloseMarkerPanel()
                handled = true
            end if
            ' S-roku-047 [review roku-054]: play/pause falls through while the
            ' type list is not the focused row, so pausing behind an open
            ' panel works; every other key keeps the arm's terminal ownership.
            rowFocused = m.markerTypeList <> invalid and m.markerTypeList.HasFocus()
            if not PlayerPanelTransportFallthrough("marker", key, rowFocused) then return handled
        end if

        ' --- P3-S4 Sleep Timer panel handling. ---
        if m.sleepTimerPanelOpen then
            if key = "back" then
                CloseSleepTimerPanel()
                handled = true
            end if
            ' S-roku-047: same carve-out on the preset list.
            rowFocused = m.sleepTimerPresetList <> invalid and m.sleepTimerPresetList.HasFocus()
            if not PlayerPanelTransportFallthrough("sleep", key, rowFocused) then return handled
        end if

        ' --- P3-S4 PiP snapshot overlay: back/exit closes PiP mode. ---
        if m.pipActive then
            if key = "back" then
                ExitPipMode()
                handled = true
            end if
            ' S-roku-047: the PiP surface's action row is its Exit button.
            rowFocused = m.pipExitButton <> invalid and m.pipExitButton.HasFocus()
            if not PlayerPanelTransportFallthrough("pip", key, rowFocused) then return handled
        end if

        ' --- F13 SyncPlay: panel handling (additive). When the panel is open,
        '     "back"/"options" close it and the panel widgets own the rest.
        '     MJ-2: one unwind step first - while the join-by-code FORM is
        '     showing, "back"/"options" return to the room list; closing the
        '     whole panel from mid-form would strand the typed code. ---
        if m.syncPanelOpen then
            if key = "back" or key = "options" then
                ' [S-roku-36c] one more unwind step: while the chat composer
                ' is showing, "back"/"options" return to the list (ShowSyncListMode
                ' retracts the typing announcement + wipes typed text — the same
                ' stranded-input law MJ-2 bound to the code form).
                if SyncCrownModeOpen() then
                    ' [S-roku-049] the crown picker folds under the SAME law:
                    ' back/options returns to the list, never closes the whole
                    ' panel from mid-pick.
                    ShowSyncListMode()
                    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.SetFocus(true)
                else if m.syncChatMode then
                    ShowSyncListMode()
                    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.SetFocus(true)
                else if m.syncCodeMode then
                    ShowSyncListMode()
                    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.SetFocus(true)
                else
                    CloseSyncPanel()
                end if
                handled = true
            else if m.syncIsHost and m.syncGroupId <> "" and m.syncTask <> invalid then
                ' S-roku-36b [phlix-roku-040]: crown handoff while the panel is
                ' open. "list" (=) cycles the transfer target through the
                ' roster, "info" confirms it; the host_transfer wire arm landed
                ' in part 1 (SyncPlayTask.HandleCommand) and the part-1 body
                ' declared this scene trigger as its sibling duty. A member who
                ' owns nothing to hand over never enters this branch.
                ' S-roku-049 [phlix-roku-056]: while the keyless picker is
                ' OPEN the crown keys drive the very subs its buttons call —
                ' one cursor, two entries, so the remotes that DO ship the keys
                ' keep their shortcut and the ones that do not keep the form.
                if SyncCrownModeOpen() then
                    if key = "list" then
                        OnSyncCrownNextPressed()
                        handled = true
                    else if key = "info" then
                        OnSyncCrownConfirmPressed()
                        handled = true
                    end if
                else if key = "list" then
                    target = CycleSyncTransferTarget()
                    if target <> "" and m.syncStatusLabel <> invalid then
                        SetSyncStatus(TranslateWithParams("player_sync_transfer_offer", { member: SyncRosterName(target) }))
                    end if
                    handled = true
                else if key = "info" then
                    if m.syncTransferTargetId <> "" then
                        name = SyncRosterName(m.syncTransferTargetId)
                        if name <> "" then
                            SendSyncHostTransfer(m.syncTransferTargetId)
                            if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
                                NotifyPartyEvent(TranslateWithParams("player_sync_transfer_sent", { member: name }), 5.0!)
                            end if
                        end if
                        m.syncTransferTargetId = ""
                        m.syncTransferIdx = 0
                    else if m.syncStatusLabel <> invalid then
                        SetSyncStatus(Translate("player_sync_transfer_hint"))
                    end if
                    handled = true
                end if
            end if
            ' S-roku-047: this arm's own carve-out law ("the panel widgets
            ' own the rest") is only true while a widget actually holds
            ' focus — with the action row unfocused, play/pause continues
            ' down-ladder to the transport legs.
            rowFocused = false
            if m.syncChatMode then
                rowFocused = m.syncChatInput <> invalid and m.syncChatInput.HasFocus()
            else if m.syncCodeMode then
                rowFocused = m.syncCodeInput <> invalid and m.syncCodeInput.HasFocus()
            else if SyncCrownModeOpen() then
                ' [S-roku-049] the picker's action row is its button trio.
                rowFocused = (m.syncCrownNextButton <> invalid and m.syncCrownNextButton.HasFocus()) or (m.syncCrownConfirmButton <> invalid and m.syncCrownConfirmButton.HasFocus()) or (m.syncCrownCancelButton <> invalid and m.syncCrownCancelButton.HasFocus())
            else
                rowFocused = (m.syncGroupList <> invalid and m.syncGroupList.HasFocus()) or (m.syncJoinCodeButton <> invalid and m.syncJoinCodeButton.HasFocus()) or (m.syncCreateButton <> invalid and m.syncCreateButton.HasFocus()) or (m.syncLeaveButton <> invalid and m.syncLeaveButton.HasFocus())
            end if
            if not PlayerPanelTransportFallthrough("sync", key, rowFocused) then return handled
        end if

        ' --- G4 Quality picker: when open, "back"/"up" close it and the
        '     LabelList owns the rest of navigation/selection. ---
        if m.qualityPanelOpen then
            if key = "back" or key = "up" then
                CloseQualityPanel()
                handled = true
            end if
            ' S-roku-047: same carve-out on the rung list.
            rowFocused = m.qualityList <> invalid and m.qualityList.HasFocus()
            if not PlayerPanelTransportFallthrough("quality", key, rowFocused) then return handled
        end if

        ' P3B-S7 + MJ-12 [review roku__gameux]: the panel stack unwinds
        ' CHILD-FIRST. The track list is a child of the settings panel (both
        ' flags are open while it rides); the pre-cure order tested the
        ' parent first, so Back closed settings underneath a visible child
        ' and stranded the track list over nothing. PlayerTopOpenPanel
        ' (source/player/PanelStack.brs) is the unit-pinned stack decision
        ' (tests/unit/PanelStack.test.brs); only the settings owner still
        ' swallows "down".
        if m.settingsPanelOpen or m.trackListPanelOpen then
            if PlayerTopOpenPanel(m.settingsPanelOpen, m.trackListPanelOpen) = "trackList" then
                if key = "back" then
                    CloseTrackListPanel()
                    handled = true
                end if
                ' S-roku-047: the track list's action row is the list itself
                ' (the Back button is its stand-in when the list is empty).
                rowFocused = (m.trackList <> invalid and m.trackList.HasFocus()) or (m.trackListBackButton <> invalid and m.trackListBackButton.HasFocus())
                if not PlayerPanelTransportFallthrough("trackList", key, rowFocused) then return handled
            else
                if key = "back" or key = "down" then
                    CloseSettingsPanel()
                    handled = true
                end if
                ' S-roku-047: same carve-out on the settings row list.
                rowFocused = m.settingsList <> invalid and m.settingsList.HasFocus()
                if not PlayerPanelTransportFallthrough("settings", key, rowFocused) then return handled
            end if
        end if

        ' C20 [review roku__gameux C1] + S-roku-048 [phlix-roku-055]: while the
        ' control surface is open it owns the VERTICAL d-pad - up/down return
        ' false so Roku's spatial focus search moves focus between the
        ' overlay's controls (the working panels behave the same way: their
        ' LabelList consumes the d-pad before the scene sees it). LEFT/RIGHT
        ' are scrub, not focus walk: the surface rides over live playback and
        ' a viewer who reveals it mid-jump expects the thumb keys to keep
        ' jumping (README's remote map already promises this). They route
        ' through SeekRelative at the same 10 s magnitude as the hidden-
        ' surface bindings, so the S-roku-019 duration guard is honored here
        ' too - a pre-manifest jump answers with the advisory instead of
        ' landing the playhead at 0.
        if m.controlsOverlay <> invalid and m.controlsOverlay.visible then
            if key = "up" or key = "down" then
                return false
            else if key = "left" then
                SeekRelative(-10)
                return true
            else if key = "right" then
                SeekRelative(10)
                return true
            end if
        end if

        ' "*" (options) opens Watch Together. Disabled in hub mode.
        if key = "options" then
            ToggleSyncPanel()
            handled = true
        else if key = "up" then
            ' G4: Up opens the video-quality picker.
            ToggleQualityPanel()
            handled = true
        else if key = "down" then
            ' P3B-S7: Down opens the Audio/Subtitles settings panel.
            ToggleSettingsPanel()
            handled = true
        else if key = "back" then
            ' C20 [review roku__gameux C1]: Back dismisses an open control
            ' surface FIRST; only with nothing on screen to dismiss does it
            ' leave the scene (C03 layering law - panels above already
            ' early-return; the overlay is the next-closest layer).
            if m.controlsOverlay <> invalid and m.controlsOverlay.visible then
                ShowControls(false)
            else
                OnBackPressed()
            end if
            handled = true
        else if key = "OK" then
            ' C20 [review roku__gameux C1]: OK is the intended entry point to
            ' the control surface (the review's dead-key finding). While the
            ' surface is open its focused Button consumes OK itself, so this
            ' branch only runs from Video/scene focus - always a reveal.
            ShowControls(true)
            handled = true
        else if key = "play" then
            TogglePlayPause()
            handled = true
        else if key = "pause" then
            m.videoPlayer.control = "pause"
            SyncBroadcastPause()
            handled = true
        else if key = "rewind" then
            ' R6.9: Transport keys (rewind/fastforward) do the larger jump per Roku UX convention.
            ' Transport keys: ±30 s. Directional keys: ±10 s.
            ' Convention: https://developer.roku.com/dev/docs/remote-control-events
            SeekRelative(-30)
            handled = true
        else if key = "fastforward" then
            SeekRelative(30)
            handled = true
        else if key = "left" then
            SeekRelative(-10)
            handled = true
        else if key = "right" then
            SeekRelative(10)
            handled = true
        else if key = "replay" then
            ' R6.9: Instant replay — seek back 10 s and briefly flash captions if off.
            ' Standard Roku behavior: https://developer.roku.com/dev/docs/remote-control-events
            SeekRelative(-10)
            FlashCaptionsIfOff()
            handled = true
        else if key = "info" then
            ' R6.9: Info key shows the item detail overlay.
            ShowItemInfo()
            handled = true
        end if
    end if

    return handled
end function

' C20 [review roku__gameux C1]: shared play/pause toggle for the "play"
' transport key and the overlay's centre playPauseButton. Pausing drives the
' "paused" state transition, which reveals the control surface.
sub TogglePlayPause()
    if m.isPlaying then
        m.videoPlayer.control = "pause"
        SyncBroadcastPause()
    else
        m.videoPlayer.control = "resume"
        SyncBroadcastPlay()
    end if
end sub

' C20: overlay centre-row transport handlers (same magnitudes as the
' transport keys per R6.9: 30 s jumps).
sub OnRewindPressed()
    SeekRelative(-30)
end sub

sub OnForwardPressed()
    SeekRelative(30)
end sub

sub OnPlayPausePressed()
    TogglePlayPause()
end sub

sub SeekRelative(seconds as Float)
    if m.videoPlayer = invalid then return

    position = m.videoPlayer.position
    duration = m.videoPlayer.duration

    ' S-roku-019 [phlix-roku-020]: the pre-manifest window. A Video node
    ' reports duration 0 until its HLS manifest parses, and the clamp below
    ' takes that 0 as the ceiling - so EVERY jump, either direction, landed
    ' the playhead at exactly 0. The viewer was thrown to the start, the
    ' sentinel stamped "report the next tick", and the first tick behind a
    ' now-known length POSTed position 0 over the resume point the server had
    ' stored. Ignore the seek while the length is unknown and say so through
    ' the scene's existing non-blocking advisory (SetProgressWarning -> toast
    ' + status label, the S-roku-57 route). The copy is the shipped
    ' "not ready to play yet" catalog line, not a mint, so the seven-catalog
    ' set and its version pin hold; reading a sibling section's key is this
    ' file's own precedent (the settings caption keys at the track-list
    ' chrome). Nothing downstream runs: no seek write, no report sentinel, no
    ' MJ-10 interaction stamp, no chapter re-show and no SyncPlay broadcast -
    ' the party is never told to jump to a position this device refused.
    if duration <= 0 then
        SetProgressWarning(PlayerCopyText("recordings_not_playable"))
        return
    end if

    newPosition = position + seconds
    if newPosition < 0 then newPosition = 0
    if newPosition > duration then newPosition = duration

    m.videoPlayer.seek = newPosition

    ' S-roku-27 [phlix-roku-027]: a seek invalidates the throttled-report
    ' baseline. A rewind used to leave m.lastReportedPosition AHEAD of the
    ' playhead - no progress reached the server until position passed the
    ' old baseline plus ten seconds, so the stored resume point stayed where
    ' the viewer had been, not where they sought to. The sentinel makes the
    ' first tick after the seek re-report at the seeked position; forward
    ' jumps ride the same stamp and stay honest under the ten-second law.
    m.lastReportedPosition = invalid

    ' MJ-10: stamp the press. A follower mid-burst defers incoming remote
    ' seeks (ApplyRemotePlayback) instead of fighting the thumb frame-for-frame.
    m.userSeekInteractMs = NowMs()

    ' P2-S5: show chapter label if we landed inside a chapter. ROK-5: a user
    ' seek is an explicit ask, so it re-shows even within the same chapter
    ' (re-arming the one timer); recording the index keeps the next position
    ' tick change-only instead of arming a second time.
    m.chapterLabelIndex = GetChapterIndexAtPosition(newPosition, duration)
    ShowChapterLabelAt(m.chapterLabelIndex)

    ' F13 SyncPlay: a host's local seek is broadcast (from old -> new position).
    ' MJ-10: bursts coalesce - the party gets ONE trailing broadcast ~250 ms
    ' after the last press, not a re-buffer storm per key.
    ScheduleSyncSeekBroadcast(position, newPosition)
end sub

' R6.9: Instant replay caption flash. If captions are off, briefly enable them
' for 2 seconds to give the user a "replay" visual cue, then restore the prior state.
' Standard Roku behavior:
' https://developer.roku.com/dev/docs/remote-control-events
sub FlashCaptionsIfOff()
    if m.videoPlayer = invalid then return
    
    ' Only flash if captions are currently off
    if m.captionMode <> "Off" then return
    
    ' Save the current caption mode to restore later
    m.priorCaptionMode = m.captionMode
    
    ' Flash captions on for 2 seconds
    m.captionMode = "On"
    m.videoPlayer.globalCaptionMode = "On"
    
    ' Create and start the one-shot restore timer
    if m.captionFlashTimer <> invalid then
        m.captionFlashTimer.control = "stop"
        m.captionFlashTimer.UnObserveField("fire")
        m.top.RemoveChild(m.captionFlashTimer)
    end if
    m.captionFlashTimer = CreateObject("roSGNode", "Timer")
    m.captionFlashTimer.repeat = false
    m.captionFlashTimer.duration = 2
    m.captionFlashTimer.ObserveField("fire", "OnCaptionFlashTimerFire")
    m.top.Append(m.captionFlashTimer)
    m.captionFlashTimer.control = "start"
end sub

' R6.9: Restore caption mode after a flash. Called by the caption flash timer.
sub OnCaptionFlashTimerFire()
    if m.captionFlashTimer <> invalid then
        m.captionFlashTimer.control = "stop"
        m.captionFlashTimer.UnObserveField("fire")
        m.top.RemoveChild(m.captionFlashTimer)
        m.captionFlashTimer = invalid
    end if
    
    ' Restore the prior caption mode
    if m.priorCaptionMode <> invalid and m.videoPlayer <> invalid then
        m.captionMode = m.priorCaptionMode
        m.videoPlayer.globalCaptionMode = m.priorCaptionMode
        m.priorCaptionMode = invalid
    end if
end sub

' R6.9: Show item info overlay. Displays title and current playback position
' for 3 seconds before auto-dismissing. Consistent with R2.5's options/chapters
' pattern — info shows item metadata during playback.
sub ShowItemInfo()
    if m.item = invalid then return
    
    ' Find or create the info label node
    if m.infoLabel = invalid then
        m.infoLabel = m.top.FindNode("infoLabel")
    end if
    if m.infoLabel = invalid then return
    
    ' Format the info text
    title = ""
    if m.item <> invalid then
        ' RT-092 [review roku__exploiter #1]: title crosses into the
        ' `title + "  |  "` String concat at the infoLabel write below; a boxed
        ' name raised Type Mismatch. TextOrEmpty passes a real string through.
        title = TextOrEmpty(m.item.name)
    end if
    
    position = 0
    duration = 0
    if m.videoPlayer <> invalid then
        position = m.videoPlayer.position
        duration = m.videoPlayer.duration
    end if
    
    ' Format position as MM:SS or HH:MM:SS
    posStr = FormatTime(position)
    durStr = FormatTime(duration)
    
    m.infoLabel.text = title + "  |  " + posStr + " / " + durStr
    m.infoLabel.visible = true
    ' C20 [review roku__gameux C1]: infoLabel is a CHILD of controlsOverlay -
    ' writing it while the surface is hidden made the Info key invisible.
    ' Passively reveal the chrome (no focus hijack on an ambient peek); the
    ' R2.1 timer retires it in step with the label's own 3 s dismiss.
    ShowControls(true, true)
    
    ' Cancel any existing timer and start a new 3-second auto-dismiss timer
    if m.infoLabelTimer <> invalid then
        m.infoLabelTimer.control = "stop"
        m.infoLabelTimer.UnObserveField("fire")
        m.top.RemoveChild(m.infoLabelTimer)
    end if
    m.infoLabelTimer = CreateObject("roSGNode", "Timer")
    m.infoLabelTimer.repeat = false
    m.infoLabelTimer.duration = 3
    m.infoLabelTimer.ObserveField("fire", "OnInfoLabelTimerFire")
    m.top.Append(m.infoLabelTimer)
    m.infoLabelTimer.control = "start"
end sub

' R6.9: Hide info label and clean up the timer. Called by the info label timer.
sub OnInfoLabelTimerFire()
    if m.infoLabelTimer <> invalid then
        m.infoLabelTimer.control = "stop"
        m.infoLabelTimer.UnObserveField("fire")
        m.top.RemoveChild(m.infoLabelTimer)
        m.infoLabelTimer = invalid
    end if
    
    if m.infoLabel <> invalid then
        m.infoLabel.visible = false
    end if
end sub

' ===================================================================== '
' F13 SyncPlay "Watch Together" - additive integration. Nothing below   '
' runs unless the user opens the panel (ToggleSyncPanel). When the panel '
' never opened, m.syncTask stays invalid and every guard is false, so '
' the default playback path is byte-unchanged.                          '
' ===================================================================== '
' F13 SyncPlay "Watch Together" - additive integration. Nothing below   '
' runs unless the user opens the panel (ToggleSyncPanel). When the panel '
' is never opened, m.syncTask stays invalid and every guard is false, so '
' the default playback path is byte-unchanged.                          '
' ===================================================================== '

' ===================================================================== '
' P5-S5 AccessSchedule (403) / StreamLimitExceeded (429) error display. '
' Pauses playback and shows a modal overlay with the error message and    '
' an OK button that returns to the browse/home screen.                   '
' ===================================================================== '

' Show access-schedule error (403). Called when server returns a 403 with
' body {error:"AccessSchedule"}.
sub ShowAccessError()
    StopPlayback()
    if m.errorOverlay <> invalid then
        if m.errorMessageLabel <> invalid then
            ' M-ROKU-20: rides the catalog (law: CHECK51).
            m.errorMessageLabel.text = Translate("player_err_access_schedule")
        end if
        m.errorIsAuth = false ' M-ROKU-06: not a re-auth command - OK closes normally
        m.errorOverlay.visible = true
        ' [S-roku-032 phlix-roku-036] The overlay used to be the arm's whole
        ' answer: StopPlayback + a sentence + an OK that only quits. A schedule
        ' block is a PROFILE verdict, so the surface now offers the estate's
        ' own unlock (the ProfilesScene verify path: shape law before the wire,
        ' ProfileVerifyOutcome after it) and only falls back to quitting when
        ' the viewer declines it.
        OpenAccessUnlock()
    end if
end sub

' Show stream-limit exceeded error (429). Called when server returns a 429
' with body {error:"StreamLimitExceeded"}.
sub ShowStreamLimitError()
    StopPlayback()
    if m.errorOverlay <> invalid then
        if m.errorMessageLabel <> invalid then
            ' M-ROKU-20: rides the catalog (law: CHECK51).
            m.errorMessageLabel.text = Translate("player_err_stream_limit")
        end if
        m.errorIsAuth = false ' M-ROKU-06: not a re-auth command - OK closes normally
        m.errorOverlay.visible = true
        ' [S-roku-032 phlix-roku-036] A 429 is a TRANSIENT verdict - another
        ' stream ends, the limiter window rolls - so the arm drives a bounded
        ' retry-with-backoff instead of quitting on the spot (the
        ' S-roku-26/S-roku-051 named-constant idiom; the OK button stays the
        ' honest exit while the driver runs).
        ArmStreamLimitRetry()
    end if
end sub

' =====================================================================
' [S-roku-032 phlix-roku-036] ACCESS-SCHEDULE PIN UNLOCK.
'
' The server's AccessScheduleMiddleware answers 403 with no PIN override
' anywhere in the estate, and the web PinPrompt (S-ui-once-04) discloses
' why: the ceremony guards the UX gate, it defends no wire. This client
' therefore reuses the estate's REAL verify path rather than inventing a
' second one - ProfilePinShapeReason refuses a mistyped PIN before the
' round-trip (no wasted limiter tick; the server owns 5/300s outright and
' this scene never counts attempts), ProfileVerifyOutcome classifies the
' verdict, and a verified/no-pin answer retries the playback request that
' was blocked. The active profile's id is not persisted client-side (the
' switchProfile re-mint embeds the claim in the token and stops there), so
' the ceremony asks the wire - GET /profiles, the is_active row via
' ProfileRowIsActive - exactly like ProfilesScene's self-service list.
'
' The task node is DEDICATED (m.unlockTask, the trickplayTask/syncListTask
' one-node-per-trick precedent): the ceremony's verdicts must never collide
' with the playback lane that rides m.apiTask, and a response belonging to a
' closed ceremony is dropped at the m.unlockOpen belt below.
' =====================================================================

function IsUnlockPanelVisible() as Boolean
    if m.unlockPanel <> invalid then
        if m.unlockPanel.visible then return true
    end if
    return false
end function

' Lazily create the ceremony's ApiTask (the syncListTask idiom): the default
' playback path never spins up the extra node.
sub EnsureUnlockTask()
    if m.unlockTask <> invalid then return
    m.unlockTask = CreateObject("roSGNode", "ApiTask")
    if m.unlockTask <> invalid then
        m.unlockTask.ObserveField("response", "OnUnlockApiResponse")
        m.top.Append(m.unlockTask)
    end if
end sub

sub OpenAccessUnlock()
    if m.unlockPanel = invalid then return
    m.unlockOpen = true
    m.unlockPending = false
    m.unlockProfileId = ""
    m.unlockPanel.visible = true
    ' The overlay's header re-titles to the ceremony's own word (the minted
    ' player.unlock_title row) - the surface the viewer lands on says WHY.
    if m.errorHeaderLabel <> invalid then
        m.errorHeaderLabel.text = PlayerCopyText("player_unlock_title")
    end if
    ' The OK button is the QUIT arm; while the unlock offer owns the surface
    ' it comes out, and Cancel puts it back. Focus rides the digits entry.
    if m.errorOkButton <> invalid then m.errorOkButton.visible = false
    if m.unlockPinInput <> invalid then
        m.unlockPinInput.text = ""
        m.unlockPinInput.SetFocus(true)
    end if
    SetUnlockStatus("")
    EnsureUnlockTask()
    if m.unlockTask = invalid then
        ' No node, no wire: fold the ceremony back rather than strand an
        ' input the viewer cannot submit.
        CloseAccessUnlock()
        return
    end if
    if m.unlockTask.state = "run" then return
    m.unlockTask.request = { op: "listUserProfiles" }
    m.unlockTask.control = "run"
end sub

sub CloseAccessUnlock()
    m.unlockOpen = false
    m.unlockPending = false
    m.unlockProfileId = ""
    if m.unlockPinInput <> invalid then m.unlockPinInput.text = ""
    if m.unlockPanel <> invalid then m.unlockPanel.visible = false
    ' The overlay's own exit returns to focus only when the overlay is still
    ' the frontmost surface (Cancel), never while it is already coming down;
    ' the header folds back to the plain error title with it.
    if m.errorOverlay <> invalid then
        if m.errorOverlay.visible then
            if m.errorHeaderLabel <> invalid then
                m.errorHeaderLabel.text = PlayerCopyText("player_playback_error")
            end if
            if m.errorOkButton <> invalid then
                m.errorOkButton.visible = true
                m.errorOkButton.SetFocus(true)
            end if
        end if
    end if
end sub

sub SetUnlockStatus(msg as String)
    if m.unlockStatusLabel <> invalid then m.unlockStatusLabel.text = msg
end sub

' Server word first, catalog copy as the floor - the ProfilesScene
' SafeErrorMessage(outcome.message, Translate(...)) idiom, with the fallback
' reading the PlayerCopyText seam so the verdict is headless-pinnable.
function UnlockMessageOrCopy(message as String, key as String) as String
    if message <> "" then return message
    return PlayerCopyText(key)
end function

sub OnUnlockVerifyPressed(event as Object)
    if not m.unlockOpen then return
    ' Ceremony mutex (the S-roku-031 fix1 symmetry law): one verify in flight.
    if m.unlockPending then return
    if m.unlockProfileId = "" then
        SetUnlockStatus(PlayerCopyText("player_unlock_error"))
        return
    end if

    pin = ""
    if m.unlockPinInput <> invalid and m.unlockPinInput.text <> invalid then pin = m.unlockPinInput.text

    reason = ProfilePinShapeReason(pin)
    if reason = "missing" then
        SetUnlockStatus(PlayerCopyText("profiles_pin_missing"))
        return
    end if
    if reason = "length" then
        SetUnlockStatus(PlayerCopyText("profiles_pin_length"))
        return
    end if
    if reason = "digits" then
        SetUnlockStatus(PlayerCopyText("profiles_pin_digits"))
        return
    end if

    if m.unlockTask = invalid then return
    if m.unlockTask.state = "run" then return
    m.unlockPending = true
    SetUnlockStatus(PlayerCopyText("player_unlock_working"))
    m.unlockTask.request = { op: "verifyProfilePin", profileId: m.unlockProfileId, pin: pin }
    m.unlockTask.control = "run"
end sub

sub OnUnlockCancelPressed(event as Object)
    if not m.unlockOpen then return
    CloseAccessUnlock()
end sub

sub OnUnlockApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return
    ' Belt (the OnPinVerifyResponse posture): a late answer after Cancel or
    ' after the overlay came down belongs to no ceremony.
    if not m.unlockOpen then return

    if resp.op = "listUserProfiles" then
        OnUnlockProfileListed(resp)
    else if resp.op = "verifyProfilePin" then
        OnUnlockPinVerdict(resp)
    end if
end sub

' The active row's id, off the wire. Same drill-your-own-reads contract
' ProfilesScene rides: resp.data.profiles must EXIST and BE an array before
' anything walks it (CHECK26), and every id lift goes through
' ProfileRowIdText (a JSON-number id would crash a String concat).
sub OnUnlockProfileListed(resp as Object)
    if not resp.ok or resp.data = invalid then
        SetUnlockStatus(PlayerCopyText("player_unlock_error"))
        return
    end if
    if not resp.data.DoesExist("profiles") then
        SetUnlockStatus(PlayerCopyText("player_unlock_error"))
        return
    end if
    if type(resp.data.profiles) <> "roArray" then
        SetUnlockStatus(PlayerCopyText("player_unlock_error"))
        return
    end if

    m.unlockProfileId = ""
    for each row in resp.data.profiles
        if type(row) = "roAssociativeArray" then
            if ProfileRowIsActive(row) then
                m.unlockProfileId = ProfileRowIdText(row)
            end if
        end if
    end for
    if m.unlockProfileId = "" then
        SetUnlockStatus(PlayerCopyText("player_unlock_error"))
    end if
end sub

sub OnUnlockPinVerdict(resp as Object)
    m.unlockPending = false
    outcome = ProfileVerifyOutcome(resp.status, resp.data)

    if outcome.kind = "verified" or outcome.kind = "no-pin" then
        ' The unlock's promise: the blocked request goes out again under the
        ' same (still-valid) session. If the schedule still refuses, the 403
        ' lands back here and the ceremony reopens - an honest loop the viewer
        ' owns, never a silent one. The overlay comes down FIRST so the fold
        ' below never re-titles or re-focuses chrome that is leaving.
        if m.errorOverlay <> invalid then m.errorOverlay.visible = false
        CloseAccessUnlock()
        RequestStartTranscode()
        return
    end if

    if outcome.kind = "mismatch" then
        if m.unlockPinInput <> invalid then m.unlockPinInput.text = ""
        SetUnlockStatus(UnlockMessageOrCopy(SafeErrorMessage(outcome.message, ""), "player_unlock_failed"))
        return
    end if

    if outcome.kind = "throttled" then
        SetUnlockStatus(UnlockMessageOrCopy(SafeErrorMessage(outcome.message, ""), "profiles_throttled"))
        return
    end if

    SetUnlockStatus(UnlockMessageOrCopy(SafeErrorMessage(outcome.message, ""), "player_unlock_error"))
end sub

' =====================================================================
' [S-roku-032 phlix-roku-036] STREAM-LIMIT RETRY-WITH-BACKOFF.
'
' One-shot Timer re-arming the SINGLE playback custody point
' (RequestStartTranscode, so a still-busy task defers through the existing
' S-roku-26 hook rather than double-flight - CHECK11's busy guard is that
' function's own). Named-constant cadence per the RedirectHopLimit /
' TranscodeStartRetryDelay precedent; the overlay stays up while the driver
' runs and the message label carries the live state, so the wait is visible
' instead of a dead end. Budget spent = the shipped sentence is replaced by
' the honest give-up line and the OK button becomes the only arm again.
' =====================================================================

' Retry cadence: every 10 seconds... a limiter window is minutes, not ticks,
' and hammering a 429 is how a shared family account locks its own streams
' out of the slots it could otherwise have.
function StreamLimitRetryDelay() as Double
    return 10.0#
end function

' ...at most 3 times (~30s of patience) before the give-up line takes over.
function StreamLimitRetryBudget() as Integer
    return 3
end function

sub ArmStreamLimitRetry()
    ' Single-flight by handle (the ArmTranscodeStartRetry law): a re-entered
    ' 429 never stacks drivers, it just lets the live one run.
    if m.streamRetryTimer <> invalid then return
    if m.streamRetryArms >= StreamLimitRetryBudget() then
        if m.errorMessageLabel <> invalid then
            m.errorMessageLabel.text = PlayerCopyText("player_stream_retry_gave_up")
        end if
        return
    end if
    m.streamRetryArms = m.streamRetryArms + 1
    if m.errorMessageLabel <> invalid then
        m.errorMessageLabel.text = PlayerCopyText("player_stream_retry_wait")
    end if
    m.streamRetryTimer = m.top.CreateChild("Timer")
    m.streamRetryTimer.duration = StreamLimitRetryDelay()
    m.streamRetryTimer.repeat    = false
    m.streamRetryTimer.ObserveField("fire", "OnStreamLimitRetryFire")
    m.streamRetryTimer.control   = "start"
end sub

' Clear the handle first so a re-blocked dispatch can re-arm, then re-enter
' the one custody point (never dispatches over a busy task).
sub OnStreamLimitRetryFire()
    timer = m.streamRetryTimer
    m.streamRetryTimer = invalid
    if timer <> invalid then
        timer.control = "stop"
        timer.UnObserveField("fire")
        ' Member-guard posture (the S-roku-051 ClosePlayer idiom): device-
        ' inert, since m.top is always a real node while the scene lives.
        if m.top <> invalid then m.top.RemoveChild(timer)
    end if
    RequestStartTranscode()
end sub

' Stop-and-drop custody: paired ObserveField/UnObserveField, arms forgotten.
' Called by every exit that ends the wait - a play that started, a dismissal,
' a teardown, a fresh item.
sub StopStreamLimitRetry()
    if m.streamRetryTimer <> invalid then
        m.streamRetryTimer.control = "stop"
        m.streamRetryTimer.UnObserveField("fire")
        if m.top <> invalid then m.top.RemoveChild(m.streamRetryTimer)
        m.streamRetryTimer = invalid
    end if
    m.streamRetryArms = 0
end sub

' Handle OK button press on the error overlay. Ordinary errors return to
' home/browse. M-ROKU-06: the session-expired dialog (the one surface whose
' copy commands "sign in again") delivers that surface instead - it calls the
' root scene's OnLogout ceremony (six-key wipe, stack clear, ShowLogin), the
' same routing SettingsScene's Log Out button uses. PlayerScene is appended
' to the LAUNCHING scene's m.top (Home/Detail/Music/...), so the walk to the
' root scene is by parent chain rather than a fixed depth, and it fails soft:
' with no OnLogout host found the close behaves exactly as before.
sub OnErrorOkPressed()
    ' [S-roku-032 phlix-roku-036] Dismissing the overlay ends BOTH new arms:
    ' the backoff driver stops (the viewer chose to leave, so no retry may
    ' fire behind them) and the ceremony folds with its digits wiped. The
    ' overlay comes down first so the fold never re-lights chrome on a
    ' surface that is leaving.
    if m.errorOverlay <> invalid then m.errorOverlay.visible = false
    StopStreamLimitRetry()
    CloseAccessUnlock()
    wasAuthFailure = (m.errorIsAuth = true)
    m.errorIsAuth = false
    if wasAuthFailure then
        root = m.top
        while root.GetParent() <> invalid
            root = root.GetParent()
        end while
        if root <> invalid and root.HasMethod("OnLogout") then
            root.OnLogout()
            return
        end if
    end if
    ClosePlayer()
end sub

' Open/close the panel. On first open: gate hub mode out and fetch the REST
' group snapshot. The SyncPlayTask is NOT started here — it is created on
' demand when the user creates or joins a group (OnSyncGroupSelected /
' OnSyncCreatePressed), so the 4-second tick thread is never held for a
' feature the user is not actively using.
sub ToggleSyncPanel()
    if m.syncPanelOpen then
        CloseSyncPanel()
        return
    end if

    ' Hub mode: no WS relay path (hub SP1 pending) -> disabled with a message.
    if GetConnectionKind() = "hub" then
        ShowErrorDialog(m.top, Translate("common_notice"), Translate("player_sync_hub_unavailable"))
        return
    end if

    m.syncPanelOpen = true
    if m.syncPanel <> invalid then m.syncPanel.visible = true
    ' MJ-2: every open starts in list mode (the code form is per-open state).
    ShowSyncListMode()
    SetSyncStatus(Translate("player_sync_status_loading"))

    ' Lazily create the REST group-list ApiTask + its observer on first open, so
    ' the default playback path never spins up an extra node/observer.
    if m.syncListTask = invalid then
        m.syncListTask = CreateObject("roSGNode", "ApiTask")
        m.syncListTask.ObserveField("response", "OnSyncListResponse")
        m.top.Append(m.syncListTask)
    end if

    ' Refresh the room list snapshot.
    m.syncListTask.request = { op: "getSyncPlayGroups" }
    ' un guarded: panel is opened once; syncListTask is lazily created
    m.syncListTask.control = "run"

    if m.syncGroupList <> invalid then m.syncGroupList.SetFocus(true)
end sub

sub CloseSyncPanel()
    m.syncPanelOpen = false
    if m.syncPanel <> invalid then m.syncPanel.visible = false
    ' MJ-2: the code form is per-open state — folding the panel always lands
    ' back on the list shape (a stale mid-form visibility would re-appear on
    ' the next open behind ToggleSyncPanel's own reset focus).
    ShowSyncListMode()
    m.top.SetFocus(true)
    ' S-roku-36b: the crown relay is per-open UI state - a folded panel
    ' drops any half-picked transfer target.
    m.syncTransferTargetId = ""
    m.syncTransferIdx = 0

    ' Stop the SyncPlayTask when the panel is closed. The user may re-open
    ' the panel and reconnect (OnSyncGroupSelected / OnSyncCreatePressed will
    ' call ConnectSyncTask to start a fresh task).
    ' M-ROKU-19: mark intentional stop so the terminal "closed" event does not
    ' banner a false "disconnected" alarm over our own teardown.
    ' MJ-7: closing the panel WHILE JOINED is a leave - the task must flush
    ' the group_leave + close frames before the thread dies (the old immediate
    ' stop ghosted the member server-side until heartbeat expiry). A bare,
    ' never-joined connection has no group frames pending, so it may stop
    ' directly.
    if m.syncTask <> invalid then
        m.syncUserStopped = true
        if m.syncGroupId <> "" then
            m.syncTask.command = { kind: "leave", group_id: m.syncGroupId }
            m.syncGroupId = ""
            ArmSyncLeaveStop()
        else
            StopSyncTaskNow()
        end if
    end if
end sub

' Build the plaintext ws:// SyncPlay url parts from the connected server origin and
' create + connect the SyncPlayTask. Direct mode only (hub gated in ToggleSyncPanel).
sub ConnectSyncTask()
    parts = BuildSyncPlayWsParts()
    if parts = invalid then
        ' Pick the honest reason: a TLS server origin is a REFUSAL (M-ROKU-14),
        ' anything else is the era's missing-origin unavailability.
        if SyncPlayWsRefusedForOrigin(GetServerUrl()) then
            SetSyncStatus(Translate("syncplay_status_tls_refused"))
        else
            SetSyncStatus(Translate("player_sync_status_unavailable"))
        end if
        return
    end if

    m.syncTask = CreateObject("roSGNode", "SyncPlayTask")
    m.syncTask.ObserveField("event", "OnSyncEvent")
    ' MN-20: the task's connectionState field is the authoritative liveness
    ' source (the Check 88 ladder sets "reconnecting" behind every transient
    ' drop - the event channel announces none of it). StopSyncTaskNow un-
    ' observes BOTH observers below.
    m.syncTask.ObserveField("connectionState", "OnSyncConnectionState")

    memberName = GetStorage().get("device_name")
    if memberName = invalid or memberName = "" then memberName = "Roku"

    m.syncTask.config = {
        host: parts.host
        port: parts.port
        path: parts.path
        ' Handshake carrier (two-entry bearer subprotocol) — NOT the URL query.
        bearerToken: parts.token
        memberName: memberName
    }
    m.syncActive = true
    ' M-ROKU-19: a fresh socket means any later "closed" is unexpected again.
    m.syncUserStopped = false
    ' un guarded: call site gates with "if m.syncTask = invalid then" — every
    ' stop path (StopSyncTaskNow: leave/close/teardown) invalidates m.syncTask,
    ' so re-opening the panel legitimately spawns a FRESH task here.
    m.syncTask.control = "run"
    SetSyncStatus(Translate("player_sync_status_connecting"))
end sub

' Derive { host, port:8097, path:"/syncplay", token } from GetServerUrl().
' Forces ws scheme implicitly (we only return host/port/path; the Task opens a
' plaintext socket). TLS origins are REFUSED before anything is read (M-ROKU-14
' / review roku__exploiter M3 — SyncPlayWsRefusedForOrigin): the account JWT is
' never offered on a cleartext handshake behind an https origin. The token is
' returned SEPARATELY from the path so the Task can put it on the handshake
' carrier — it must never be concatenated into the path here.
'
' CARRIER LAW (flipped 2026-09-30, estate policy WEBSOCKET_URL_QUERY_REFUSED
' retired for this client): the bearer JWT rides the TWO-ENTRY bearer
' subprotocol `Sec-WebSocket-Protocol: bearer, <jwt>` on the upgrade handshake
' (SyncPlayProtocol.BearerSubprotocolOffer -> BuildHandshakeRequest
' extraHeaders), mirroring the hub relay's `new WebSocket(url, ['bearer',
' token])` serialization (scheme entry first, separate token entry, NEVER the
' dotted 'bearer.<jwt>' shape). The server adopted this on :8097 at
' phlix-server 424c14d0 (src/Server/WebSocket/SyncPlayAuthMiddleware.php +
' docs/dev/WEBSOCKET_AUTH_CARRIERS.md): the legacy ?token= query carrier is
' still ACCEPTED server-side TRANSITIONALLY while older builds roll out, a
' handshake offering BOTH carriers with different tokens is refused pre-101,
' and an accepted offered handshake is echoed exactly one
' `Sec-WebSocket-Protocol: bearer` response line (marker only — tolerated by
' HandshakeAccepted, status-line-only check). No client in the estate may
' reintroduce the query carrier. Estate wording: phlix-ui src/api/syncplay.ts
' buildWsUrl.
function BuildSyncPlayWsParts() as Object
    serverUrl = GetServerUrl()
    if serverUrl = invalid or serverUrl = "" then return invalid

    ' M-ROKU-14: an https origin established the account JWT over TLS — the
    ' plaintext :8097 bearer handshake would hand it to any passive sniffer.
    ' Refuse BEFORE the credential is even read from storage.
    if SyncPlayWsRefusedForOrigin(serverUrl) then return invalid

    ' RT-037: host authority through the canonical single-source parser
    ' (Utilities.brs HostOfUrl — the same law CHECK48 R3 pins for the
    ' connect-class predicates). The old hand-rolled three-step split was
    ' broken on IPv6: cutting at the FIRST colon blanked "[::1]"-shaped
    ' hosts to "[" and dialled garbage, and it silently accepted userinfo
    ' "user@evil" authorities. HostOfUrl keeps bracket literals intact,
    ' refuses userinfo with "", trims and lowercases (case-insensitive on
    ' the wire, so dialling is unchanged for every host the old parser
    ' parsed correctly — measured fixture table in the era register).
    ' We still IGNORE the origin port; SyncPlay is always :8097.
    host = HostOfUrl(serverUrl)
    if host = "" then return invalid

    token = GetStorage().get("auth_token")
    if token = invalid then token = ""

    ' No UrlEncode: on the subprotocol carrier the JWT travels verbatim as an
    ' RFC 7230 token (base64url + dots), and the server compares it raw.
    return { host: host, port: 8097, path: "/syncplay", token: token }
end function

' REST group-list snapshot response -> populate the LabelList + parallel id array.
sub OnSyncListResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return
    if resp.op <> "getSyncPlayGroups" then return

    m.syncGroupIds = []
    content = CreateObject("roSGNode", "ContentNode")

    groups = invalid
    if resp.ok and resp.data <> invalid and resp.data.DoesExist("groups") and type(resp.data.groups) = "roArray" then
        groups = resp.data.groups
    end if

    if groups <> invalid then
        for each g in groups
            if g <> invalid then
                ' id may be a number -> stringify before any later URL/wire use.
                gid = ""
                if g.DoesExist("id") and g.id <> invalid then gid = SyncStringifyId(g.id)
                m.syncGroupIds.Push(gid)
                content.AddChild({ title: SyncGroupCaption(g) })
            end if
        end for
    end if

    if m.syncGroupList <> invalid then m.syncGroupList.content = content

    if m.syncGroupIds.Count() = 0 then
        SetSyncStatus(Translate("player_sync_status_no_groups"))
    else
        SetSyncStatus(Translate("player_sync_status_select_group"))
    end if
end sub

' Caption for a group row: "<name> (<n>) [lock]". member_count is numeric ->
' guard DoesExist+invalid then stringify (never an Integer<>String compare).
function SyncGroupCaption(g as Object) as String
    if g = invalid then return ""
    name = ""
    ' Harden: a possibly-numeric JSON field must be type-guarded before the
    ' <> "" / concat (Integer<>String comparison crashes).
    if g.DoesExist("name") and type(g.name) = "roString" and g.name <> "" then name = g.name
    if name = "" then name = "Group"

    count = ""
    if g.DoesExist("members") and g.members <> invalid and type(g.members) = "roArray" then
        count = " (" + str(g.members.Count()).Trim() + ")"
    end if

    lock = ""
    if SyncIsTruthy(g, "has_password") then lock = "  [locked]"

    return name + count + lock
end function

' Join the selected group over the WS. Creates and starts the SyncPlayTask
' on demand if not already open, so the tick thread is only held while the user
' is actually in a group.
sub OnSyncGroupSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.syncGroupIds.Count() then return
    gid = m.syncGroupIds[index]
    if gid = "" then return

    ' Start the WS task on demand (not when panel opens).
    if m.syncTask = invalid then ConnectSyncTask()
    if m.syncTask = invalid then return

    SetSyncStatus(Translate("player_sync_status_joining"))
    m.syncTask.command = { kind: "join", group_id: gid }
end sub

' MJ-2 (review roku__casualgamer deferred item): join by SHARED CODE. The
' picker only lists discoverable public groups; a room created elsewhere
' (a phone tab, another TV) is reachable by its sp_* id — that id IS the
' invite the server's join gate accepts (SyncPlayManager::joinGroup, SPEC §4).
' The form rides the panel's own coordinate space; the password field feeds
' ONLY SyncPlayPasswordHash — the plaintext never enters the command dict and
' never touches the socket (SPEC: "New clients MUST NOT send password on the
' WebSocket"). A protected join on a device without SHA-256 custody fails
' CLOSED with honest copy: we never present a forged or absent digest.
sub OnSyncJoinCodePressed()
    ShowSyncCodeMode()
    if m.syncCodeInput <> invalid then m.syncCodeInput.SetFocus(true)
end sub

sub OnSyncCodeJoinPressed()
    gid = ""
    if m.syncCodeInput <> invalid then gid = m.syncCodeInput.text.Trim()
    if gid = "" then
        SetSyncStatus(Translate("syncplay_code_missing"))
        if m.syncCodeInput <> invalid then m.syncCodeInput.SetFocus(true)
        return
    end if

    cmd = { kind: "join", group_id: gid }
    pw = ""
    if m.syncCodePasswordInput <> invalid then pw = m.syncCodePasswordInput.text
    if pw <> "" then
        digest = SyncPlayPasswordHash(pw)
        if digest = "" then
            ' Fail-closed: this firmware cannot compute the canonical gate.
            ' An ungated attempt would either ping-pong invalid_password or
            ' (worse) join an unprotected id the user mistyped believing the
            ' password "worked". Refuse the whole join, say why.
            SetSyncStatus(Translate("syncplay_status_hash_unavailable"))
            if m.syncCodePasswordInput <> invalid then m.syncCodePasswordInput.SetFocus(true)
            return
        end if
        cmd.password_hash = digest
    end if

    ' Start the WS task on demand (same shape as the picker path).
    if m.syncTask = invalid then ConnectSyncTask()
    if m.syncTask = invalid then return

    ' Fold the form back to the list BEFORE the write, so a fast "error"
    ' event (bad code / bad gate) lands on the list view with its banner and
    ' status line, not buried behind stale inputs. m.syncGroupId stays "" —
    ' the group_state arm owns learning the joined id (picker precedent).
    ShowSyncListMode()
    SetSyncStatus(Translate("player_sync_status_joining"))
    if m.syncGroupList <> invalid then m.syncGroupList.SetFocus(true)
    m.syncTask.command = cmd
end sub

sub OnSyncCodeCancelPressed()
    ShowSyncListMode()
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.SetFocus(true)
end sub

' Visibility swap: list widgets out, code form in. No SetFocus here - every
' caller owns its focus landing (the panel already has three focus owners).
sub ShowSyncCodeMode()
    m.syncCodeMode = true
    if m.syncGroupList <> invalid then m.syncGroupList.visible = false
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.visible = false
    if m.syncCreateButton <> invalid then m.syncCreateButton.visible = false
    if m.syncLeaveButton <> invalid then m.syncLeaveButton.visible = false
    ' [S-roku-36c] the chat trigger SHARES the y-400 row with Join With Code
    ' and the code form's button pair rides over that row — same reason the
    ' trio above goes invisible, so it goes invisible too.
    if m.syncChatButton <> invalid then m.syncChatButton.visible = false
    ' [S-roku-049] the crown trigger joins the same exclusion set: the picker
    ' swap owns the panel while it is open.
    if m.syncCrownButton <> invalid then m.syncCrownButton.visible = false
    if m.syncCrownGroup <> invalid then m.syncCrownGroup.visible = false
    if m.syncCodeGroup <> invalid then m.syncCodeGroup.visible = true
end sub

sub ShowSyncListMode()
    m.syncCodeMode = false
    ' Typed custody: the form is per-open; folding it wipes both fields so a
    ' cancelled or completed join never leaves a code/password on screen for
    ' the next glance (secureMode hides rendering, not the .text field).
    if m.syncCodeInput <> invalid then m.syncCodeInput.text = ""
    if m.syncCodePasswordInput <> invalid then m.syncCodePasswordInput.text = ""
    ' [S-roku-36c] the chat composer folds under the SAME custody law: the
    ' typing announcement is retracted BEFORE the wipe (so the idle timer
    ' cannot fire a stale retraction behind a fresh session, and the clear
    ' below cannot look like a user-driven "stop typing"), the input goes
    ' empty, and the trigger row is re-derived from join state.
    StopSelfTyping()
    m.syncChatMode = false
    if m.syncChatInput <> invalid then m.syncChatInput.text = ""
    ' [S-roku-049] the crown form folds under the same per-mode custody: the
    ' half-picked target dies with the fold (CloseSyncPanel's per-open law,
    ' mirrored per-swap), so a later "info" press can never confirm a pick the
    ' viewer did not see.
    m.syncCrownMode = false
    m.syncTransferTargetId = ""
    m.syncTransferIdx = 0
    if m.syncGroupList <> invalid then m.syncGroupList.visible = true
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.visible = true
    if m.syncCreateButton <> invalid then m.syncCreateButton.visible = true
    if m.syncLeaveButton <> invalid then m.syncLeaveButton.visible = true
    if m.syncCodeGroup <> invalid then m.syncCodeGroup.visible = false
    if m.syncChatGroup <> invalid then m.syncChatGroup.visible = false
    if m.syncCrownGroup <> invalid then m.syncCrownGroup.visible = false
    UpdateSyncChatChrome()
    UpdateSyncCrownChrome()
end sub

' Create a new group (no on-screen keyboard - name is derived from the device).
' Creates and starts the SyncPlayTask on demand if not already running.
sub OnSyncCreatePressed()
    ' Start the WS task on demand (not when panel opens).
    if m.syncTask = invalid then ConnectSyncTask()
    if m.syncTask = invalid then return

    deviceName = GetStorage().get("device_name")
    if deviceName = invalid or deviceName = "" then deviceName = "Roku"
    SetSyncStatus(Translate("player_sync_status_creating"))
    m.syncTask.command = { kind: "create", group_name: deviceName + "'s Group" }
end sub

' Leave the current group (also closes the socket task-side). MJ-7: the thread
' stops from the task's own "closed" event (or a bounded fallback timer), so
' the leave + close frames are flushed before it dies.
sub OnSyncLeavePressed()
    if m.syncTask = invalid then return
    ' [S-roku-36c] retract an outstanding typing announcement FIRST (still a
    ' member, so peers get the explicit false rather than waiting on the
    ' group_state purge), then the goodbye. The clear of m.syncGroupId below
    ' makes any later composer write structurally impossible.
    StopSelfTyping()
    m.syncTask.command = { kind: "leave", group_id: m.syncGroupId }
    m.syncFollowing = false
    m.syncIsHost = false
    m.syncGroupId = ""
    UpdateSyncChatChrome()
    UpdateSyncCrownChrome()
    SetSyncStatus(Translate("player_sync_status_left"))

    ' M-ROKU-19: intentional stop — suppress the disconnect banner (we just said
    ' the left-group status in the panel label ourselves).
    ' MJ-7: do NOT stop the thread here. The leave write above must reach the
    ' task, which flushes group_leave + the close frame and only then emits
    ' "closed" — StopSyncTaskNow runs from that arm, with a bounded Timer
    ' fallback in case the event never lands.
    m.syncUserStopped = true
    ArmSyncLeaveStop()
end sub

' MJ-7: stop the sync task outright (and cancel the fallback timer). The task
' has already flushed its frames by the time any caller reaches this.
sub StopSyncTaskNow()
    if m.syncStopTimer <> invalid then
        m.syncStopTimer.control = "stop"
        m.syncStopTimer.UnObserveField("fire")
        m.top.RemoveChild(m.syncStopTimer)
        m.syncStopTimer = invalid
    end if
    ' MJ-10: a leave/close buries any pending coalesced burst and retry.
    if m.syncSeekTimer <> invalid then
        m.syncSeekTimer.control = "stop"
        m.syncSeekTimer.UnObserveField("fire")
        m.top.RemoveChild(m.syncSeekTimer)
        m.syncSeekTimer = invalid
    end if
    m.syncSeekPendingFromMs = invalid
    if m.syncSeekRetryTimer <> invalid then
        m.syncSeekRetryTimer.control = "stop"
        m.syncSeekRetryTimer.UnObserveField("fire")
        m.top.RemoveChild(m.syncSeekRetryTimer)
        m.syncSeekRetryTimer = invalid
    end if
    m.pendingRemoteSeekSec = invalid
    ' S-roku-36b: the typing sweep dies with the task, and every SPEC §3
    ' inbound render state is per-connection - cleared here too (the
    ' open/error/closed arms mirror this reset).
    if m.syncTypingTimer <> invalid then
        m.syncTypingTimer.control = "stop"
        m.syncTypingTimer.UnObserveField("fire")
        m.top.RemoveChild(m.syncTypingTimer)
        m.syncTypingTimer = invalid
    end if
    ' [S-roku-36c] the producer-side idle retraction dies with the task too.
    if m.syncTypingIdleTimer <> invalid then
        m.syncTypingIdleTimer.control = "stop"
        m.syncTypingIdleTimer.UnObserveField("fire")
        m.top.RemoveChild(m.syncTypingIdleTimer)
        m.syncTypingIdleTimer = invalid
    end if
    ResetSyncInboundState()
    if m.syncTask <> invalid then
        ' F13 pairing: the ObserveFields from ConnectSyncTask end here too
        ' (event + MN-20's connectionState).
        m.syncTask.UnObserveField("event")
        m.syncTask.UnObserveField("connectionState")
        m.syncTask.control = "stop"
        m.syncTask = invalid
    end if
    ' [S-roku-36c] no task, no send, no trigger row.
    UpdateSyncChatChrome()
    ' [S-roku-049] no task, no crown to hand, no trigger row either.
    UpdateSyncCrownChrome()
end sub

' MJ-7: give the task a bounded grace window to flush the leave + close frames
' and emit "closed"; the timer force-stops a wedged thread. (Timer node idiom
' per the vendored bsc data.json: duration is SECONDS, .fire is the event.)
sub ArmSyncLeaveStop()
    if m.syncStopTimer = invalid then
        m.syncStopTimer = CreateObject("roSGNode", "Timer")
        m.top.AppendChild(m.syncStopTimer)
        m.syncStopTimer.ObserveField("fire", "OnSyncStopTimerFired")
    end if
    m.syncStopTimer.control = "stop"
    m.syncStopTimer.duration = 2
    m.syncStopTimer.repeat = false
    m.syncStopTimer.control = "start"
end sub

sub OnSyncStopTimerFired(event as Object)
    if m.syncUserStopped and m.syncTask <> invalid then StopSyncTaskNow()
end sub

' MJ-10: one-shot retry for a remote seek deferred while the local viewer was
' mid-burst. The retry re-checks the deadband laws and defers no further.
sub ArmSyncSeekRetry()
    if m.syncSeekRetryTimer = invalid then
        m.syncSeekRetryTimer = CreateObject("roSGNode", "Timer")
        m.top.AppendChild(m.syncSeekRetryTimer)
        m.syncSeekRetryTimer.ObserveField("fire", "OnSyncSeekRetryFired")
    end if
    m.syncSeekRetryTimer.control = "stop"
    m.syncSeekRetryTimer.duration = 1
    m.syncSeekRetryTimer.repeat = false
    m.syncSeekRetryTimer.control = "start"
end sub

sub OnSyncSeekRetryFired(event as Object)
    if m.pendingRemoteSeekSec = invalid then return
    target# = m.pendingRemoteSeekSec
    m.pendingRemoteSeekSec = invalid
    if not m.syncFollowing then return
    if m.videoPlayer = invalid then return
    if m.applyingRemote then return
    if target# <> m.lastRemoteSeekSec and Abs(target# - m.videoPlayer.position) >= 0.75 then
        m.applyingRemote = true
        m.videoPlayer.seek = target#
        ' S-roku-27 r1: applied follower seeks (this retry, the MJ-9 group
        ' anchor, the ApplyRemotePlayback arms) are direct seeks like the
        ' chapter picker was - a host rewind used to leave the report
        ' baseline ahead of the playhead, so resume progress starved until
        ' the stale position plus ten seconds was passed again.
        m.lastReportedPosition = invalid
        m.lastRemoteSeekSec = target#
        m.applyingRemote = false
        NotifyPartyEvent(Translate("player_party_host_position"), 2.5!)
    end if
end sub

' Task->scene event observer. THREAD-SAFE: only assoc/string/number cross. The
' task may batch multiple events from a single socket read into
' { kind:"batch", items:[...] } (rapid same-field writes coalesce under
' SceneGraph) - unwrap and dispatch each via HandleSyncEvent; otherwise dispatch
' the single event directly.
sub OnSyncEvent(event as Object)
    ev = event.getData()
    if ev = invalid then return
    if not ev.DoesExist("kind") then return

    if ev.kind = "batch" then
        if ev.DoesExist("items") and type(ev.items) = "roArray" then
            for each one in ev.items
                if one <> invalid then HandleSyncEvent(one)
            end for
        end if
        return
    end if

    HandleSyncEvent(ev)
end sub

' Dispatch ONE scene event assoc (shared by the single and batched paths).
sub HandleSyncEvent(ev as Object)
    if ev = invalid then return
    if not ev.DoesExist("kind") then return
    kind = ev.kind

    if kind = "open" then
        SetSyncStatus(Translate("player_sync_status_connected"))
        ShowPartyNotice(Translate("player_party_connected"), 4.0!)
        ' MJ-9: a fresh connection is a fresh join - the anchor becomes
        ' adoptable again once the task re-reads group_state on it.
        m.syncAnchorApplied = false
        m.syncAnchorMismatchNotified = false
        ' S-roku-36b: fresh connection, fresh SPEC §3 render state.
        ResetSyncInboundState()

    else if kind = "group_state" then
        group = invalid
        if ev.DoesExist("group") and type(ev.group) = "roAssociativeArray" then group = ev.group
        yourId = ""
        if ev.DoesExist("your_id") and ev.your_id <> invalid then yourId = ev.your_id
        m.yourId = yourId
        m.syncFollowing = true

        if group <> invalid then
            if group.DoesExist("group_id") and group.group_id <> invalid then m.syncGroupId = SyncStringifyId(group.group_id)
            hostId = ""
            if group.DoesExist("host_id") and group.host_id <> invalid then hostId = SyncStringifyId(group.host_id)
            m.syncIsHost = (hostId <> "" and hostId = m.yourId)

            gname = ""
            if group.DoesExist("group_name") and type(group.group_name) = "roString" and group.group_name <> "" then gname = group.group_name
            ' RT-092 [review roku__exploiter #1]: member_count is Int()-ed into a
            ' numeric param; the gname line above gates type, this arm only checked
            ' invalid. Same law, applied: gate the shape then Int() the NATIVE.
            count = ""
            if group.DoesExist("member_count") and IsBoxedNumber(group.member_count) then
                count = TranslateWithParams("player_sync_members_in_group", { count: Int(group.member_count) })
            end if
            role = Translate("syncplay_role_guest")
            if m.syncIsHost then role = Translate("syncplay_role_host")
            SetSyncStatus(TranslateWithParams("player_sync_status_group", { group: gname, members: count, role: role }))
            ' S-roku-36b: normalise the roster from this frame - SPEC §4.1
            ' ships members as a dict keyed by member id; the TS reference
            ' layer mirrors it AND tolerates the array spelling (S416), so we
            ' accept both.
            SyncParseRoster(group)
        end if
        ' [S-roku-36c] join state just moved (id learned, roster parsed) —
        ' the chat trigger appears exactly when a send could succeed.
        UpdateSyncChatChrome()
        ' [S-roku-049] same resting-state law for the crown trigger: it
        ' appears exactly when this device holds a crown to hand over.
        UpdateSyncCrownChrome()

        ' MJ-9: SPEC §4 declares group.playback_position "what a joiner adopts
        ' as its starting point"; it carries no as-of stamp (§10.2 join catch-up
        ' is an OPEN decision) so we adopt it UNSTAMPED - exactly once per
        ' (re)join, only as a follower (the host owns the anchor; host-side
        ' self-application is the rubber-band class), only from a definite
        ' playing/paused frame, clamped to the cached duration (the
        ' positionOrDrop law) with negatives dropped. A definite
        ' different-title match suppresses adoption for THIS frame without
        ' consuming the register (S-roku-28 [phlix-roku-030]): a later
        ' group_state carrying the matching mediaId may still adopt the anchor,
        ' and the member sees a one-per-join notice instead of silence.
        if group <> invalid and not m.syncIsHost and not m.syncAnchorApplied then
            if m.videoPlayer <> invalid then
                havePos = false
                anchorMs# = 0.0
                if group.DoesExist("playback_position") then
                    tp = type(group.playback_position)
                    if tp = "Int" or tp = "Long" or tp = "roInt" or tp = "roLong" then
                        anchorMs# = group.playback_position
                        havePos = anchorMs# >= 0
                    end if
                end if

                st = ""
                if group.DoesExist("playback_state") then
                    ts = type(group.playback_state)
                    if ts = "String" or ts = "roString" then st = group.playback_state
                end if

                gmedia = ""
                if group.DoesExist("current_media_id") then
                    tm = type(group.current_media_id)
                    if tm = "String" or tm = "roString" then gmedia = group.current_media_id
                end if
                lmedia = ""
                if m.itemId <> invalid then
                    tl = type(m.itemId)
                    if tl = "String" or tl = "roString" then lmedia = m.itemId
                end if

                if gmedia <> "" and lmedia <> "" and gmedia <> lmedia then
                    ' S-roku-28 [phlix-roku-030]: suppress this frame but do
                    ' NOT consume the register - a later group_state carrying
                    ' the matching mediaId may still adopt the anchor. Make the
                    ' wait visible once per (re)join instead of silent.
                    if not m.syncAnchorMismatchNotified then
                        NotifyPartyEvent(Translate("player_party_media_mismatch"), 4.0!)
                        m.syncAnchorMismatchNotified = true
                    end if
                else if havePos and (st = "playing" or st = "paused") then
                    if group.DoesExist("current_media_duration") then
                        td = type(group.current_media_duration)
                        if td = "Int" or td = "Long" or td = "roInt" or td = "roLong" then
                            dur# = group.current_media_duration
                            if dur# > 0 and anchorMs# > dur# then anchorMs# = dur#
                        end if
                    end if
                    m.applyingRemote = true
                    m.videoPlayer.seek = anchorMs# / 1000.0
                    ' S-roku-27 r1: anchor adoption is a direct seek - stamp
                    ' the sentinel so a rewind-onto-lower-anchor still reports.
                    m.lastReportedPosition = invalid
                    if st = "playing" then
                        m.videoPlayer.control = "play"
                        m.isPlaying = true
                    else
                        m.videoPlayer.control = "pause"
                        m.isPlaying = false
                    end if
                    m.applyingRemote = false
                    m.syncAnchorApplied = true
                    NotifyPartyEvent(Translate("player_party_host_position"), 2.5!)
                end if
            end if
        end if

    else if kind = "playback" then
        ApplyRemotePlayback(ev)

    else if kind = "info" then
        msg = ""
        if ev.DoesExist("message") and type(ev.message) = "roString" then msg = ev.message
        if ev.DoesExist("member_name") and type(ev.member_name) = "roString" and ev.member_name <> "" then
            msg = TranslateWithParams("player_party_member_joined", { member: ev.member_name })
        end if
        ' M-ROKU-19: join/leave info must be visible while watching (panel closed).
        if msg <> "" then NotifyPartyEvent(msg, 4.0!)

    else if kind = "host_elect" then
        electedId = ""
        if ev.DoesExist("elected_id") and ev.elected_id <> invalid then electedId = ev.elected_id
        m.syncIsHost = (electedId <> "" and electedId = m.yourId)
        if m.syncIsHost then
            NotifyPartyEvent(Translate("player_party_you_are_host"), 4.0!)
        else
            NotifyPartyEvent(Translate("player_party_host_changed"), 4.0!)
        end if
        ' [S-roku-049] the crown just moved — the picker row follows it.
        UpdateSyncCrownChrome()

    else if kind = "timesync" then
        ' A bool crossing the task->scene field boundary may box as "roBoolean"
        ' (not just "Boolean") - accept BOTH.
        stable = false
        if ev.DoesExist("stable") and (type(ev.stable) = "Boolean" or type(ev.stable) = "roBoolean") then stable = ev.stable
        if stable then
            SetSyncStatus(Translate("player_sync_status_in_sync"))
        end if

    else if kind = "error" then
        msg = Translate("player_party_error_fallback")
        if ev.DoesExist("message") and type(ev.message) = "roString" and ev.message <> "" then msg = ev.message
        NotifyPartyEvent(msg, 6.0!)
        m.syncFollowing = false
        m.syncIsHost = false
        ' S-roku-36b: a wired error ends the directed-nudge/roster story too.
        ResetSyncInboundState()

    else if kind = "closed" then
        SetSyncStatus(Translate("player_sync_status_disconnected"))
        ' M-ROKU-19: a socket drop mid-playback is exactly the invisible event the
        ' item names. Banner it UNLESS we closed the socket ourselves (panel close
        ' or Leave already explained it in the panel label).
        if not m.syncUserStopped then ShowPartyNotice(Translate("player_party_disconnected"), 6.0!)
        m.syncFollowing = false
        m.syncIsHost = false
        m.syncActive = false
        ' MJ-7: an intentional leave/close reaches this terminal event only AFTER
        ' the task flushed the leave + close frames - stop the thread now.
        if m.syncUserStopped then StopSyncTaskNow()
        ' S-roku-36b: a dead connection cannot render stale transients.
        ResetSyncInboundState()

    else if kind = "chat" then
        HandleSyncChat(ev)

    else if kind = "typing" then
        HandleSyncTyping(ev)

    else if kind = "queue" then
        HandleSyncQueue(ev)

    else if kind = "playback_sync" then
        HandleSyncPlaybackSync(ev)
    end if
end sub

' Apply a host's rebroadcast play/pause/seek to the local Video node. Echo-
' suppressed by member_id == our id. The drift-corrected position arrives as
' adjusted_ms (ms) from the task -> convert ms->seconds before seek. The
' m.applyingRemote guard prevents the resulting local state change from
' re-broadcasting.
sub ApplyRemotePlayback(ev as Object)
    if not m.syncFollowing then return
    if m.videoPlayer = invalid then return

    ' Echo-suppression: ignore our own rebroadcast.
    if ev.DoesExist("member_id") and ev.member_id <> invalid and ev.member_id = m.yourId then return

    t = ""
    if ev.DoesExist("type") and ev.type <> invalid then t = ev.type

    adjustedMs# = 0.0
    if ev.DoesExist("adjusted_ms") and ev.adjusted_ms <> invalid then adjustedMs# = ev.adjusted_ms
    seconds# = adjustedMs# / 1000.0
    if seconds# < 0 then seconds# = 0.0

    m.applyingRemote = true
    pos# = m.videoPlayer.position

    if t = "syncplay_playback_play" then
        ' MJ-10: the STATE always lands; a seek inside the 0.75 s deadband (or
        ' the target already applied) would only re-buffer what is right there.
        if seconds# <> m.lastRemoteSeekSec and Abs(seconds# - pos#) >= 0.75 then
            m.videoPlayer.seek = seconds#
            ' S-roku-27 r1: applied remote seeks stamp the baseline sentinel
            ' (see OnSyncSeekRetryFired for the law; this arm and pause/seek).
            m.lastReportedPosition = invalid
            m.lastRemoteSeekSec = seconds#
        end if
        m.videoPlayer.control = "play"
        m.isPlaying = true
        ' M-ROKU-19: the picture changed with no explanation before this leg —
        ' attribute host-driven transport changes on screen while watching.
        NotifyPartyEvent(Translate("player_party_host_resumed"), 2.5!)
    else if t = "syncplay_playback_pause" then
        if seconds# <> m.lastRemoteSeekSec and Abs(seconds# - pos#) >= 0.75 then
            m.videoPlayer.seek = seconds#
            ' S-roku-27 r1: same sentinel stamp as the play arm above.
            m.lastReportedPosition = invalid
            m.lastRemoteSeekSec = seconds#
        end if
        m.videoPlayer.control = "pause"
        m.isPlaying = false
        NotifyPartyEvent(Translate("player_party_host_paused"), 2.5!)
    else if t = "syncplay_playback_seek" then
        if seconds# <> m.lastRemoteSeekSec and Abs(seconds# - pos#) >= 0.75 then
            if NowMs() - m.userSeekInteractMs < 1500& then
                ' MJ-10 defer-while-interacting: the local thumb is mid-burst;
                ' retry ONCE shortly instead of fighting it frame-for-frame.
                m.pendingRemoteSeekSec = seconds#
                ArmSyncSeekRetry()
            else
                m.videoPlayer.seek = seconds#
                ' S-roku-27 r1: same sentinel stamp as the play/pause arms.
                m.lastReportedPosition = invalid
                m.lastRemoteSeekSec = seconds#
                ' The notice sinks (partyNotice, syncStatusLabel) are both
                ' Init FindNode fields the shipped PlayerScene.xml declares,
                ' so on device this guard is true and the notice lands
                ' unchanged. Off-device it is the honest skip: brs cannot
                ' carry Translate()'s LoadLocaleStrings function-object
                ' state (the measured EXCLUDED_TESTS family in
                ' tests/scripts/run-headless-unit.mjs), and the copy
                ' argument evaluates unconditionally before any sink can
                ' refuse - this arm's baseline law was otherwise
                ' headless-unconvictable. A notice with no listener has
                ' never been part of the contract.
                if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
                    NotifyPartyEvent(Translate("player_party_host_position"), 2.5!)
                end if
            end if
        end if
    end if

    m.applyingRemote = false
end sub

' --- Host broadcast helpers. Only the group host broadcasts, and only when the
'     change was NOT itself remote-applied (m.applyingRemote). All are no-ops
'     unless syncActive + syncIsHost. Positions go out as MILLISECONDS. ---

function SyncShouldBroadcast() as Boolean
    if not m.syncActive then return false
    if not m.syncIsHost then return false
    if m.applyingRemote then return false
    if m.syncTask = invalid then return false
    return true
end function

' Current local position in MS as a LongInteger (position is seconds Float;
' multiply with a LongInteger literal to stay 64-bit-safe).
function SyncPositionMs() as LongInteger
    if m.videoPlayer = invalid then return 0&
    pos# = m.videoPlayer.position
    return Int(pos# * 1000.0)
end function

sub SyncBroadcastPlay()
    FlushSyncSeekBroadcast()
    if not SyncShouldBroadcast() then return
    m.syncTask.command = { kind: "play", group_id: m.syncGroupId, position_ms: SyncPositionMs() }
end sub

sub SyncBroadcastPause()
    FlushSyncSeekBroadcast()
    if not SyncShouldBroadcast() then return
    m.syncTask.command = { kind: "pause", group_id: m.syncGroupId, position_ms: SyncPositionMs() }
end sub

sub SyncBroadcastSeekMs(fromMs as LongInteger, toMs as LongInteger)
    if not SyncShouldBroadcast() then return
    if fromMs = toMs then return
    m.syncTask.command = { kind: "seek", group_id: m.syncGroupId, from_ms: fromMs, to_ms: toMs }
end sub

' MJ-10: schedule (never spam) a host seek. The first press of a burst latches
' the leading edge; every press re-arms a 250 ms trailing timer; the flush
' broadcasts leading-edge -> wherever the playhead settled. Worst case (a pause
' within the 250 ms window) the coalesced seek rides the SAME command channel
' law every broadcast already depends on, and the server heartbeat corrects.
sub ScheduleSyncSeekBroadcast(fromSeconds as Float, toSeconds as Float)
    if not SyncShouldBroadcast() then return
    if m.syncSeekPendingFromMs = invalid then
        m.syncSeekPendingFromMs = Int(fromSeconds * 1000.0)
    end if
    if m.syncSeekTimer = invalid then
        m.syncSeekTimer = CreateObject("roSGNode", "Timer")
        m.top.AppendChild(m.syncSeekTimer)
        m.syncSeekTimer.ObserveField("fire", "OnSyncSeekCoalesceFired")
    end if
    m.syncSeekTimer.control = "stop"
    m.syncSeekTimer.duration = 0.25
    m.syncSeekTimer.repeat = false
    m.syncSeekTimer.control = "start"
end sub

sub OnSyncSeekCoalesceFired(event as Object)
    if m.syncSeekPendingFromMs = invalid then return
    fromMs = m.syncSeekPendingFromMs
    m.syncSeekPendingFromMs = invalid
    SyncBroadcastSeekMs(fromMs, SyncPositionMs())
end sub

' MJ-10: flush a pending burst NOW - a play/pause command must land AFTER the
' seeks it follows, never after their timer expires.
sub FlushSyncSeekBroadcast()
    if m.syncSeekPendingFromMs = invalid then return
    if m.syncSeekTimer <> invalid then m.syncSeekTimer.control = "stop"
    OnSyncSeekCoalesceFired(invalid)
end sub

sub OnSyncConnectionState(event as Object)
    s = event.GetData()
    ' MN-20: the ONE transition the event channel cannot announce. Surface it
    ' on the panel-independent party banner (M-ROKU-19 law), reusing the
    ' existing player_sync_status_connecting copy (zero new strings). open/
    ' closed/error keep riding the event channel exactly as before.
    if s = "reconnecting" then
        NotifyPartyEvent(Translate("player_sync_status_connecting"), 4.0!)
    end if
end sub

sub SetSyncStatus(text as String)
    if m.syncStatusLabel <> invalid then m.syncStatusLabel.text = text
end sub

' --- M-ROKU-19: watch-party attribution banner ---------------------------------
' The syncStatus label lives INSIDE syncPanel, so with the panel closed (the
' normal watching state) every party event was invisible. These subs drive the
' scene-level partyNotice strip instead; deliberately panel-independent (bodies
' never touch syncPanel - CHECK50 pins it). show/hide use the R2.1 one-shot
' Timer idiom (startControlsHideTimer shape).
' -----------------------------------------------------------------------------
sub ShowPartyNotice(text as String, hold as Float)
    if m.partyNotice = invalid or m.partyNoticeLabel = invalid then return
    StopPartyNoticeTimer()
    m.partyNoticeLabel.text = text
    m.partyNotice.visible = true
    m.partyNoticeTimer = CreateObject("roSGNode", "Timer")
    m.partyNoticeTimer.duration = hold
    m.partyNoticeTimer.repeat = false
    m.partyNoticeTimer.ObserveField("fire", "OnPartyNoticeTimerFire")
    m.top.Append(m.partyNoticeTimer)
    m.partyNoticeTimer.control = "start"
end sub

sub HidePartyNotice()
    StopPartyNoticeTimer()
    if m.partyNotice <> invalid then m.partyNotice.visible = false
end sub

sub StopPartyNoticeTimer()
    if m.partyNoticeTimer <> invalid then
        m.partyNoticeTimer.control = "stop"
        m.partyNoticeTimer.UnObserveField("fire")
        m.top.RemoveChild(m.partyNoticeTimer)
        m.partyNoticeTimer = invalid
    end if
end sub

sub OnPartyNoticeTimerFire()
    m.partyNoticeTimer = invalid
    HidePartyNotice()
end sub

' Panel label AND banner in one call (the choke point every attributed party
' event uses; M-ROKU-20's i18n sweep localizes here and at the literals' calls).
sub NotifyPartyEvent(text as String, hold as Float)
    SetSyncStatus(text)
    ShowPartyNotice(text, hold)
end sub

' Stringify an id that may be a JSON number OR string (never concat a raw number).
function SyncStringifyId(v as Object) as String
    if v = invalid then return ""
    tp = type(v)
    if tp = "String" or tp = "roString" then return v
    if tp = "Integer" or tp = "roInt" then return str(v).Trim()
    if tp = "LongInteger" or tp = "roLongInteger" then return (str(v)).Trim()
    if tp = "Float" or tp = "roFloat" or tp = "Double" or tp = "roDouble" then return str(Int(v)).Trim()
    return ""
end function

' S-roku-36b: same id-stringify law as SyncStringifyId, but reachable under brs.
' Measured brs gap (fix2's documented family): brs enforces a function's DECLARED
' return type against the STATIC type of the returned expression, so SyncStringifyId's
' `return v` arm (parameter declared Object) aborts headless with "Attempting to
' return value of type Object" whenever a boxed string flows through it; firmware
' coerces and runs it. toStr() is the identity on strings and declares String, so
' the numeric arm delegates to SyncStringifyId - identical values on both engines,
' and brs also demands statically-String AA indexes. §3 legs normalize here.
function SyncIdOf(v as Object) as String
    if v <> invalid then
        tv = type(v)
        if tv = "String" or tv = "roString" then return v.toStr()
    end if
    return SyncStringifyId(v)
end function

' Truthy guard for a possibly-bool/numeric JSON flag (never an Integer<>String
' compare). Accepts Boolean true, a non-zero number, or the string "true"/"1".
function SyncIsTruthy(container as Object, key as String) as Boolean
    if container = invalid then return false
    if not container.DoesExist(key) then return false
    v = container[key]
    if v = invalid then return false
    tp = type(v)
    if tp = "Boolean" or tp = "roBoolean" then return v
    if tp = "Integer" or tp = "roInt" or tp = "LongInteger" or tp = "roLongInteger" or tp = "Float" or tp = "roFloat" or tp = "Double" or tp = "roDouble" then return (v <> 0)
    if tp = "String" or tp = "roString" then return (v = "true" or v = "1")
    return false
end function

' ---------------------------------------------------------------------
' S-roku-36b [phlix-roku-040 part 2/3]: consume the SPEC §3 broadcasts the
' SyncPlayTask began forwarding in 9e8b6c9 (chat/typing/queue/playback_sync)
' and the host-transfer trigger UI for the part-1 wire arm. The task layer
' normalised the frames; the scene renders and acts. NOTICE DISCIPLINE (era
' law, ApplyRemotePlayback seek arm): every Translate-bearing sink sits behind
' the node-presence guard so the off-device harness never evaluates the
' argument - brs carries no function-object state for LoadLocaleStrings.
' ---------------------------------------------------------------------

' Per-(re)join transient render state; the open/error/closed arms and
' StopSyncTaskNow call this so no stale member name or nudge memory survives
' a connection.
sub ResetSyncInboundState()
    m.syncRoster = {}
    m.syncTyping = {}
    m.syncQueue = []
    m.syncNudgeApplyMs = invalid
    m.syncTransferTargetId = ""
    m.syncTransferIdx = 0
    m.syncPbsMismatchNotified = false
    ' [S-roku-36c] producer side of the same per-connection discipline: the
    ' announcement latch DIES SILENT here (no retraction write - the socket
    ' is what just broke, and the consumer sweep self-expires the banner on
    ' its TTL anyway). The armed idle timer is left to fire into the cleared
    ' latch exactly like the consumer prune timer above: the handler checks
    ' the latch, so a dead session cannot emit a ghost retraction.
    m.syncTypingSent = false
end sub

' SPEC §4.1: group.members is a DICT keyed by member id whose entries carry
' {id, name, is_host, joined_at}; the TS reference layer mirrors it AND
' tolerates the array spelling (S416 law) - normalise BOTH to id->name, then
' enforce the §4.3 cleanup the wire omits: typing indicators and a dangling
' transfer target for departed members die with the roster, not a frame.
sub SyncParseRoster(group as Object)
    if group = invalid then return
    roster = {}
    if group.DoesExist("members") then
        members = group.members
        tm = type(members)
        if tm = "roAssociativeArray" then
            for each mid in members
                entry = members[mid]
                if type(entry) = "roAssociativeArray" then
                    name = ""
                    if entry.DoesExist("name") and (type(entry.name) = "String" or type(entry.name) = "roString") then name = entry.name
                    roster[SyncIdOf(mid)] = name
                end if
            end for
        else if tm = "roArray" then
            for each entry in members
                if type(entry) = "roAssociativeArray" then
                    id = ""
                    if entry.DoesExist("id") then id = SyncIdOf(entry.id)
                    if id <> "" then
                        name = ""
                        if entry.DoesExist("name") and (type(entry.name) = "String" or type(entry.name) = "roString") then name = entry.name
                        roster[id] = name
                    end if
                end if
            end for
        end if
    end if
    m.syncRoster = roster

    staleTyping = []
    for each tid in m.syncTyping
        if not roster.DoesExist(tid) then staleTyping.Push(tid)
    end for
    for each tid in staleTyping
        m.syncTyping.Delete(tid)
    end for

    if m.syncTransferTargetId <> "" and not roster.DoesExist(m.syncTransferTargetId) then
        m.syncTransferTargetId = ""
        m.syncTransferIdx = 0
    end if
end sub

function SyncRosterName(id as String) as String
    if id = "" or m.syncRoster = invalid then return ""
    if m.syncRoster.DoesExist(id) then
        v = m.syncRoster[id]
        if type(v) = "String" or type(v) = "roString" then return v
    end if
    return ""
end function

' SPEC §4.2 chat: the fan-out INCLUDES the sender, so every frame renders -
' the echo is the receipt that the line landed server-side.
sub HandleSyncChat(ev as Object)
    if ev = invalid then return
    msg = ""
    if ev.DoesExist("message") and (type(ev.message) = "String" or type(ev.message) = "roString") then msg = ev.message
    if msg = "" then return
    who = ""
    if ev.DoesExist("member_name") and (type(ev.member_name) = "String" or type(ev.member_name) = "roString") then who = ev.member_name
    if who = "" and ev.DoesExist("member_id") and ev.member_id <> invalid then who = SyncRosterName(SyncIdOf(ev.member_id))
    if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
        NotifyPartyEvent(TranslateWithParams("player_party_chat", { member: who, message: msg }), 6.0!)
    end if
end sub

' SPEC §4.3 typing: the broadcast EXCLUDES the sender and the wire carries NO
' cleanup floor - every consumer must expire stale indicators itself. Each
' true stamps a 4 s expiry and re-shows the banner (a live typer refreshes it,
' a silent one lets both die); false deletes the entry outright.
sub HandleSyncTyping(ev as Object)
    if ev = invalid then return
    mid = ""
    if ev.DoesExist("member_id") and ev.member_id <> invalid then mid = SyncIdOf(ev.member_id)
    if mid = "" then return
    if SyncIsTruthy(ev, "is_typing") then
        m.syncTyping[mid] = NowMs() + 4000&
        ArmSyncTypingPrune()
        if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
            NotifyPartyEvent(TranslateWithParams("player_party_typing", { member: SyncRosterName(mid) }), 4.0!)
        end if
    else
        if m.syncTyping.DoesExist(mid) then m.syncTyping.Delete(mid)
    end if
end sub

' Keep m.syncTyping bounded even if a member vanishes without a false frame
' (roster departure covers known drops; this covers every other). One-shot,
' re-armed while anyone is still live.
sub ArmSyncTypingPrune()
    if m.syncTypingTimer = invalid then
        m.syncTypingTimer = CreateObject("roSGNode", "Timer")
        m.top.AppendChild(m.syncTypingTimer)
        m.syncTypingTimer.ObserveField("fire", "OnSyncTypingPruneFired")
    end if
    m.syncTypingTimer.control = "stop"
    m.syncTypingTimer.duration = 4
    m.syncTypingTimer.repeat = false
    m.syncTypingTimer.control = "start"
end sub

sub OnSyncTypingPruneFired(event as Object)
    nowL& = NowMs()
    stale = []
    for each tid in m.syncTyping
        e = m.syncTyping[tid]
        if not IsBoxedNumber(e) or e <= nowL& then stale.Push(tid)
    end for
    for each tid in stale
        m.syncTyping.Delete(tid)
    end for
    if m.syncTyping.Count() > 0 then ArmSyncTypingPrune()
end sub

' SPEC §4.2 queue: items are opaque client-side (media_id plus optional
' media_info the hub relay may narrow). Store the latest snapshot for the
' sibling surfaces; the disclosure here is the change itself.
sub HandleSyncQueue(ev as Object)
    if ev <> invalid and ev.DoesExist("queue") and type(ev.queue) = "roArray" then
        m.syncQueue = ev.queue
    else
        m.syncQueue = []
    end if
    if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
        NotifyPartyEvent(Translate("player_party_queue_updated"), 4.0!)
    end if
end sub

' SPEC §4.3 playback_sync: the GROUP echo is broadcast (sender included) and
' stamped with the HOST id; a NUDGE is unicast to the drifting member and
' carries THAT MEMBER'S OWN id - so the echo-suppression that
' ApplyRemotePlayback runs on member_id must NOT gate nudges. Roku exposes no
' playback-rate control; the spec's rate-first law leaves the rate-less
' fallback unruled (R-SP-W2-04), so the honest consumer path is the task-
' precomputed adjusted_ms through the era's full seek law: deadband, MJ-10
' duplicate memory + defer-while-interacting, applyingRemote wrap, S-roku-27
' sentinel - plus the frame's own tolerance/cooldown declarations.
sub HandleSyncPlaybackSync(ev as Object)
    if ev = invalid then return
    if not m.syncFollowing then return
    if m.videoPlayer = invalid then return

    nudge = invalid
    if ev.DoesExist("nudge") and type(ev.nudge) = "roAssociativeArray" then nudge = ev.nudge

    mid = ""
    if ev.DoesExist("member_id") and ev.member_id <> invalid then mid = SyncIdOf(ev.member_id)
    ' Our own report flowed back unstamped-by-others and we ARE its
    ' reference frame; a directed nudge (own id by SPEC design) proceeds.
    if nudge = invalid and mid <> "" and mid = m.yourId then return

    ' S-roku-28 discipline: a definite different-title frame suppresses the
    ' correction ONCE per (re)join - visible, not silent.
    gmedia = ""
    if ev.DoesExist("current_media_id") then
        tm = type(ev.current_media_id)
        if tm = "String" or tm = "roString" then gmedia = ev.current_media_id
    end if
    lmedia = ""
    if m.itemId <> invalid then
        tl = type(m.itemId)
        if tl = "String" or tl = "roString" then lmedia = m.itemId
    end if
    if gmedia <> "" and lmedia <> "" and gmedia <> lmedia then
        if not m.syncPbsMismatchNotified then
            m.syncPbsMismatchNotified = true
            if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
                NotifyPartyEvent(Translate("player_party_media_mismatch"), 4.0!)
            end if
        end if
        return
    end if

    seconds# = 0.0
    hasAdj = false
    if ev.DoesExist("adjusted_ms") and IsBoxedNumber(ev.adjusted_ms) then
        seconds# = ev.adjusted_ms / 1000.0
        if seconds# < 0 then seconds# = 0.0
        hasAdj = true
    end if

    doSeek = false
    if hasAdj then
        doSeek = seconds# <> m.lastRemoteSeekSec and Abs(seconds# - m.videoPlayer.position) >= 0.75
        if doSeek and nudge <> invalid then
            ' A nudge inside its own declared tolerance is not a correction.
            drift# = 0.0
            tol# = 2000.0
            if nudge.DoesExist("drift_ms") and IsBoxedNumber(nudge.drift_ms) then drift# = nudge.drift_ms
            if nudge.DoesExist("tolerance_ms") and IsBoxedNumber(nudge.tolerance_ms) then tol# = nudge.tolerance_ms
            if drift# <= tol# then doSeek = false
        end if
        if doSeek and nudge <> invalid then
            ' Server-declared nudge cooldown (default 1000 ms): a frame that
            ' lands inside the window never re-seeks.
            cd& = 1000
            if nudge.DoesExist("cooldown_ms") and IsBoxedNumber(nudge.cooldown_ms) then cd& = Int(nudge.cooldown_ms)
            if m.syncNudgeApplyMs <> invalid and (NowMs() - m.syncNudgeApplyMs) < cd& then doSeek = false
        end if
    end if

    playing = SyncIsTruthy(ev, "is_playing")
    m.applyingRemote = true
    if playing <> m.isPlaying then
        if playing then
            m.videoPlayer.control = "play"
            m.isPlaying = true
        else
            m.videoPlayer.control = "pause"
            m.isPlaying = false
        end if
    end if
    if doSeek then
        if NowMs() - m.userSeekInteractMs < 1500& then
            ' MJ-10: the local thumb is mid-burst; defer and retry instead of
            ' fighting it frame-for-frame.
            m.pendingRemoteSeekSec = seconds#
            ArmSyncSeekRetry()
        else
            m.videoPlayer.seek = seconds#
            ' S-roku-27 r1: applied follower seeks stamp the baseline
            ' sentinel (OnSyncSeekRetryFired carries the law).
            m.lastReportedPosition = invalid
            m.lastRemoteSeekSec = seconds#
            if nudge <> invalid then m.syncNudgeApplyMs = NowMs()
            if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
                NotifyPartyEvent(Translate("player_party_host_position"), 2.5!)
            end if
        end if
    end if
    m.applyingRemote = false
end sub

' Crown relay: "list" cycles the transfer target through the roster minus
' ourselves; returns the fresh pick ("" when there is nobody to hand to).
function CycleSyncTransferTarget() as String
    ids = []
    if m.syncRoster <> invalid then
        for each rid in m.syncRoster
            if rid <> m.yourId then ids.Push(rid)
        end for
    end if
    n = ids.Count()
    if n = 0 then
        m.syncTransferTargetId = ""
        m.syncTransferIdx = 0
        return ""
    end if
    m.syncTransferIdx = (m.syncTransferIdx + 1) mod n
    m.syncTransferTargetId = ids[m.syncTransferIdx]
    return m.syncTransferTargetId
end function

' The command shape is exactly what SyncPlayTask.HandleCommand forwards to
' the wire (HostTransferPayload stringifies the ids; part 1 law).
sub SendSyncHostTransfer(targetId as String)
    if m.syncTask = invalid or m.syncGroupId = "" or targetId = "" then return
    m.syncTask.command = { kind: "host_transfer", group_id: m.syncGroupId, current_host_id: m.yourId, new_host_id: targetId }
end sub

' ======================================================================
' S-roku-049 [phlix-roku-056] THE KEYLESS CROWN PICKER.
'
' The crown relay S-roku-36b shipped was reachable ONLY through two crown
' keys: "list" cycled m.syncTransferTargetId through the roster and "info"
' confirmed it. Streamliner-era Roku voice remotes ship neither key visibly,
' so for those viewers the whole host-handoff affordance was dead — and the
' panel offered no alternative entry and said nothing about the requirement.
'
' The cure puts the SAME custody field behind a walkable control: the panel's
' Hand Off Hosting row opens an in-panel picker (third mutually-exclusive
' swap, the code form and the composer own the other two) whose Next/Confirm/
' Cancel buttons drive exactly the state machine the crown keys drove. The
' wire arm is untouched — SendSyncHostTransfer is still the single egress and
' m.syncTransferTargetId/m.syncTransferIdx are still the only state — so the
' crown keys keep working and now ride the identical path: while the picker
' is open, "list" is Next and "info" is Confirm (OnKeyEvent routes them
' through these very subs), which is what "honor host_transfer once enabled
' by any means" means here.
'
' NOTICE DISCIPLINE (era law, ApplyRemotePlayback seek arm): every
' Translate-bearing sink sits behind a node-presence guard so the off-device
' harness never evaluates the argument, and the picker's own copy rides
' PlayerCopyText (the S-roku-57 seam) — device-identical, since the override
' map exists only under the harness and the device falls through to the real
' Translate catalog.
' ======================================================================

' Flag reader that survives an UNSEEDED door: brs evaluates `not` of a
' missing assoc field (invalid) as a type fault, so every read of
' m.syncCrownMode goes through here. The outbound-suite door predates this
' field and stays unseeded on purpose — one suite per component, and that
' suite's legs never enter crown mode.
function SyncCrownModeOpen() as Boolean
    if m.syncCrownMode = true then return true
    return false
end function

' Structural gate shared by the picker's four controls: the handoff is a
' HOST act inside a LEARNED group, exactly the shape the crown-key arm tested
' before it existed (S-roku-36b). A session that lost either mid-form can
' only idle the controls, never misfire a frame.
function SyncCrownSessionLive() as Boolean
    if not SyncJoined() then return false
    if not m.syncIsHost then return false
    return true
end function

' Render the current pick into the form label. The bare member name is roster
' DATA, not caption copy — so this leg is Translate-free by construction, and
' a member the wire never named falls back to its id rather than a blank row.
sub RenderSyncCrownPick()
    if m.syncCrownPickLabel = invalid then return
    target = m.syncTransferTargetId
    if target = invalid or target = "" then
        m.syncCrownPickLabel.text = PlayerCopyText("player_sync_crown_hint")
        return
    end if
    name = SyncRosterName(target)
    if name = "" then name = target
    m.syncCrownPickLabel.text = name
end sub

' Trigger row visibility: only while joined AND this device is the host (the
' crown has something to hand over). Same recomputes-the-RESTING-state idiom
' as UpdateSyncChatChrome, and node-guarded for the headless doors.
sub UpdateSyncCrownChrome()
    if m.syncCrownButton = invalid then return
    crownRowVisible = false
    if SyncJoined() then
        if m.syncIsHost then
            crownRowVisible = not SyncCrownModeOpen() and not m.syncCodeMode and not m.syncChatMode
        end if
    end if
    m.syncCrownButton.visible = crownRowVisible
end sub

' Visibility swap: list widgets out, crown picker in. Focus landing is the
' caller's (the panel has several focus owners; SetFocus fights per law).
sub ShowSyncCrownMode()
    m.syncCrownMode = true
    if m.syncGroupList <> invalid then m.syncGroupList.visible = false
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.visible = false
    if m.syncCreateButton <> invalid then m.syncCreateButton.visible = false
    if m.syncLeaveButton <> invalid then m.syncLeaveButton.visible = false
    if m.syncChatButton <> invalid then m.syncChatButton.visible = false
    if m.syncCrownButton <> invalid then m.syncCrownButton.visible = false
    if m.syncCodeGroup <> invalid then m.syncCodeGroup.visible = false
    if m.syncChatGroup <> invalid then m.syncChatGroup.visible = false
    if m.syncCrownGroup <> invalid then m.syncCrownGroup.visible = true
end sub

' Open the picker. The first press IS the first pick (CycleSyncTransferTarget
' is the single cursor owner), so the form never opens on an empty label. A
' host with nobody to hand to is answered on the status line instead of being
' shown a form it cannot complete — the finding's "no on-screen hint" half.
sub OnSyncCrownPressed()
    if not SyncCrownSessionLive() then return
    target = CycleSyncTransferTarget()
    if target = "" then
        if m.syncStatusLabel <> invalid then SetSyncStatus(PlayerCopyText("player_sync_crown_no_member"))
        return
    end if
    ShowSyncCrownMode()
    RenderSyncCrownPick()
    if m.syncCrownNextButton <> invalid then m.syncCrownNextButton.SetFocus(true)
end sub

' Next: advance the cursor and re-render. A roster that emptied while the
' form was open folds back to the list with the same honest line the trigger
' refuses with (the departed-member purge in SyncParseRoster can clear the
' pick underneath us).
sub OnSyncCrownNextPressed()
    if not SyncCrownSessionLive() then return
    target = CycleSyncTransferTarget()
    if target = "" then
        ShowSyncListMode()
        if m.syncStatusLabel <> invalid then SetSyncStatus(PlayerCopyText("player_sync_crown_no_member"))
        if m.syncGroupList <> invalid then m.syncGroupList.SetFocus(true)
        return
    end if
    RenderSyncCrownPick()
    if m.syncCrownNextButton <> invalid then m.syncCrownNextButton.SetFocus(true)
end sub

' Confirm: the crown act itself. The wire write happens FIRST and unconditionally
' through the single egress (SendSyncHostTransfer), then the pick custody is
' dropped and the form folds — the exact ordering the "info" key arm runs, so
' both entries cannot diverge. The party notice rides the key arm's own guarded
' caption (TranslateWithParams is the CHECK-24 law for a token-bearing key).
sub OnSyncCrownConfirmPressed()
    if not SyncCrownSessionLive() then return
    target = m.syncTransferTargetId
    if target = "" then
        ShowSyncListMode()
        if m.syncGroupList <> invalid then m.syncGroupList.SetFocus(true)
        return
    end if
    name = SyncRosterName(target)
    if name = "" then name = target
    SendSyncHostTransfer(target)
    if m.partyNotice <> invalid or m.syncStatusLabel <> invalid then
        NotifyPartyEvent(TranslateWithParams("player_sync_transfer_sent", { member: name }), 5.0!)
    end if
    m.syncTransferTargetId = ""
    m.syncTransferIdx = 0
    ShowSyncListMode()
    if m.syncGroupList <> invalid then m.syncGroupList.SetFocus(true)
end sub

' Cancel: fold WITHOUT touching the wire. The half-picked target dies with the
' fold, mirroring CloseSyncPanel's per-open custody (a stale pick must not
' survive into the next open and be confirmed by a later "info" press).
sub OnSyncCrownCancelPressed()
    if not SyncCrownSessionLive() then return
    m.syncTransferTargetId = ""
    m.syncTransferIdx = 0
    ShowSyncListMode()
    if m.syncGroupList <> invalid then m.syncGroupList.SetFocus(true)
end sub

' ======================================================================
' S-roku-36c [phlix-roku-040]: SPEC §3 OUTBOUND sender half — chat +
' typing. The finding's core charge was one-way watch-party UX: 36 wired
' the protocol catalog, 36b the inbound consumption, this is the side the
' estate library has always had (sendChat/sendTyping, M-SYNCPLAY-11 "the
' missing sender half") and this client never did.
'
' Wire law (syncplay SPEC §3 is the authority):
'  - chat {group_id, member_id, message}: member_id is server-derived
'    (a self-asserted one is IGNORED — S289), the echo comes back
'    THROUGH the chat inbound leg including our own message (that echo
'    IS the receipt; 36b's party_chat caption renders it), so the
'    composer sends and trusts the round-trip — no optimistic append.
'  - typing {group_id, member_id, is_typing}: fan-out EXCLUDES the
'    sender, so this is an announcement, and the spec carries NO
'    cleanup floor: our composer self-retracts on a 4 s idle (mirrors
'    the consumer-side TTL 36b expires foreign indicators on), plus a
'    retract on send/cancel/fold.
'  - Queue client->server is a HOST REPLACE-whole-queue operation this
'    build has no editing UX for: conformant NON-PRODUCER decision,
'    recorded in the step bank (not silently skipped).
' Blank messages never reach the wire (the server drops them IN
' SILENCE; a client that spends a frame for a guaranteed nothing just
' wastes the socket). The structural join gate (task alive + learned
' group id) guards EVERY outbound leg, so a composer that outlives its
' connection can only idle, never misfire.
' ======================================================================

' True while a send could actually reach the relay.
function SyncJoined() as Boolean
    return m.syncTask <> invalid and m.syncGroupId <> ""
end function

' Chat trigger visibility: only while joined and showing the list (the
' chat form and the code form own the swap themselves; every mode-entry
' hides it anyway — this recomputes the RESTING state). Node-guarded for
' headless doors and pre-panel-init calls.
sub UpdateSyncChatChrome()
    if m.syncChatButton = invalid then return
    chatRowVisible = SyncJoined() and not m.syncChatMode and not m.syncCodeMode
    m.syncChatButton.visible = chatRowVisible
end sub

' Swap: list widgets out, composer in. Focus landing is the caller's.
sub ShowSyncChatMode()
    m.syncChatMode = true
    if m.syncGroupList <> invalid then m.syncGroupList.visible = false
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.visible = false
    if m.syncCreateButton <> invalid then m.syncCreateButton.visible = false
    if m.syncLeaveButton <> invalid then m.syncLeaveButton.visible = false
    if m.syncChatButton <> invalid then m.syncChatButton.visible = false
    ' [S-roku-049] the crown trigger + form join the composer's exclusion set.
    if m.syncCrownButton <> invalid then m.syncCrownButton.visible = false
    if m.syncCrownGroup <> invalid then m.syncCrownGroup.visible = false
    if m.syncChatGroup <> invalid then m.syncChatGroup.visible = true
end sub

' The trigger row itself: opens the composer and pops the system
' keyboard (the join-code TextEditBox is the in-repo precedent that this
' panel's focus plumbing drives the keyboard).
sub OnSyncChatPressed()
    if not SyncJoined() then return
    ShowSyncChatMode()
    if m.syncChatInput <> invalid then m.syncChatInput.SetFocus(true)
end sub

' Send law: trim, refuse-blank silently (never spend the frame), retract
' the typing announcement BEFORE the message write (peers clear "is
' typing…" then render the echo — the readable order), and leave the
' composer open for the next line. Receipt is the server echo rendered
' by 36b's HandleSyncChat caption, not a local optimistic push.
sub OnSyncChatSendPressed()
    if not SyncJoined() then return
    text = ""
    if m.syncChatInput <> invalid then text = m.syncChatInput.text.Trim()
    if text = "" then return
    StopSelfTyping()
    m.syncTask.command = { kind: "chat", group_id: m.syncGroupId, message: text }
    if m.syncChatInput <> invalid then m.syncChatInput.text = ""
end sub

' Cancel folds through ShowSyncListMode: typing retract + input wipe +
' chrome recompute all ride the SAME custody path back/the-panel/leave
' use — one fold, one law.
sub OnSyncChatCancelPressed()
    ShowSyncListMode()
    if m.syncJoinCodeButton <> invalid then m.syncJoinCodeButton.SetFocus(true)
end sub

' The composer text feed drives the typing flip edge-only: false->true
' rides the first non-blank change, true->false rides a blank edit or
' the idle timer. Every keystroke RE-ARMS the 4 s idle so a continuously
' typing member never has their banner expire mid-thought (consumer TTL
' is 4 s; ours renews inside it).
sub OnSyncChatTextChanged(event as Object)
    if not m.syncPanelOpen or not m.syncChatMode then return
    if not SyncJoined() then return
    text = ""
    if m.syncChatInput <> invalid then text = m.syncChatInput.text
    if text = "" then
        if m.syncTypingSent then StopSelfTyping()
        return
    end if
    if not m.syncTypingSent then
        SendSyncTypingFlag(true)
        m.syncTypingSent = true
    end if
    ArmSyncTypingIdle()
end sub

' Outbound typing write (shape law lives in the protocol builder).
sub SendSyncTypingFlag(flag as Boolean)
    if not SyncJoined() then return
    m.syncTask.command = { kind: "typing", group_id: m.syncGroupId, is_typing: flag }
end sub

' 4 s self-retract window, one-shot and re-armed on every keystroke —
' same lazy Timer node idiom as the inbound prune (ArmSyncTypingPrune).
sub ArmSyncTypingIdle()
    if m.syncTypingIdleTimer = invalid then
        m.syncTypingIdleTimer = CreateObject("roSGNode", "Timer")
        m.top.AppendChild(m.syncTypingIdleTimer)
        m.syncTypingIdleTimer.ObserveField("fire", "OnSyncTypingIdleFired")
    end if
    m.syncTypingIdleTimer.control = "stop"
    m.syncTypingIdleTimer.duration = 4
    m.syncTypingIdleTimer.repeat = false
    m.syncTypingIdleTimer.control = "start"
end sub

sub OnSyncTypingIdleFired(event as Object)
    ' StopSelfTyping checks the latch AND join state: a timer that fires
    ' into a dead/reset session writes nothing (the latch is cleared by
    ' ResetSyncInboundState the moment the connection goes).
    StopSelfTyping()
end sub

' Retract: disarm the idle, and spend the false frame ONLY when an
' announcement is actually outstanding on a live join. Never called from
' ResetSyncInboundState (there the connection is the thing that broke).
sub StopSelfTyping()
    if m.syncTypingIdleTimer <> invalid then m.syncTypingIdleTimer.control = "stop"
    if m.syncTypingSent and SyncJoined() then SendSyncTypingFlag(false)
    m.syncTypingSent = false
end sub

' ===================================================================== '
' G4 Quality picker (multi-variant ABR). Additive: nothing here runs     '
' unless a transcode has produced a ladder AND the user opens the panel  '
' (the Up key). "Auto" plays the multi-variant master (native ABR); a    '
' pinned rung plays that variant's own signed HLS media playlist. The    '
' chosen quality is persisted (Storage "preferred_quality") and re-applied'
' on the next ready transcode. Direct-play / legacy single-variant jobs   '
' carry no ladder, so the picker offers Auto only and no-ops gracefully.  '
' ===================================================================== '

' Capture the ladder + master url from a ready transcode start/status response.
' parseVariants (ApiClient) yields a compact {id,label,url,playlist_url} list,
' highest-first.
sub CaptureVariants(data as Object)
    m.masterUrl = ""
    if data <> invalid and data.DoesExist("master_url") and (type(data.master_url) = "roString" or type(data.master_url) = "String") then
        m.masterUrl = data.master_url
    end if
    m.variants = GetApiClient().parseVariants(data)
    if m.variants = invalid then m.variants = []
end sub

' Play the stream matching the persisted quality preference: a pinned rung's
' media playlist, else the multi-variant master (Auto). Falls back to the master
' whenever the preference is "auto"/unset or the pinned rung is absent from THIS
' job's clamped ladder (e.g. a 1080p pin against a 720p-max source). With no
' ladder this is byte-identical to the old PlayHls(master_url) behavior.
sub PlayPreferredOrMaster()
    ' [S-roku-032 phlix-roku-036] A stream that actually starts playing ends
    ' the 429 backoff for good: the driver stops, its arms are forgotten and
    ' the overlay that carried the limit notice comes down.
    StopStreamLimitRetry()
    if m.errorOverlay <> invalid then m.errorOverlay.visible = false
    pref = GetStorage().get("preferred_quality")
    if pref = invalid then pref = ""

    url = m.masterUrl
    if pref <> "" and pref <> "auto" then
        variantUrl = FindVariantUrl(pref)
        if variantUrl <> "" then url = variantUrl
    end if

    PlayHls(url)
end sub

' Return the playlist url of the rung with this id, or "" when absent.
' [S-roku-003 / phlix-roku-003] THE MINI-MASTER LAW: a pinned rung plays from
' its `playlist_url` (the mini-master index carrying the EXT-X-MEDIA audio
' group), NOT the bare `url` — multi-audio rungs are encoded `-an`, so the
' bare rung plays silent. parseVariants prefers the server's advertised value
' VERBATIM and names the index path-scoped for a server that predates the
' field, so a non-empty `playlist_url` here is the loadable one; the bare
' `url` stays the documented last resort when neither is available.
function FindVariantUrl(id as String) as String
    for each v in m.variants
        if v <> invalid and v.id = id then
            if v.playlist_url <> invalid and v.playlist_url <> "" then return v.playlist_url
            return v.url
        end if
    end for
    return ""
end function

' Open/close the picker. On open, build the row list (Auto first, then each rung
' highest-first) and focus the list. The video keeps playing behind the overlay.
sub ToggleQualityPanel()
    if m.qualityPanelOpen then
        CloseQualityPanel()
        return
    end if

    m.qualityPanelOpen = true
    if m.qualityPanel <> invalid then m.qualityPanel.visible = true

    ' R1.6: Read preferred_quality ONCE before the loop instead of per-row.
    ' This collapses N registry reads (N = variant count + 1) into a single read.
    prefQuality = GetStorage().get("preferred_quality")
    if prefQuality = invalid or prefQuality = "" then prefQuality = "auto"

    m.qualityIds = ["auto"]
    content = CreateObject("roSGNode", "ContentNode")
    content.AddChild({ title: QualityRowCaption("auto", "Auto", prefQuality) })
    for each v in m.variants
        if v <> invalid then
            m.qualityIds.Push(v.id)
            content.AddChild({ title: QualityRowCaption(v.id, v.label, prefQuality) })
        end if
    end for
    if m.qualityList <> invalid then m.qualityList.content = content

    if m.variants.Count() = 0 then
        SetQualityStatus(Translate("player_quality_status_adaptive"))
    else
        SetQualityStatus(Translate("player_quality_status_auto_hint"))
    end if

    if m.qualityList <> invalid then m.qualityList.SetFocus(true)
end sub

sub CloseQualityPanel()
    m.qualityPanelOpen = false
    if m.qualityPanel <> invalid then m.qualityPanel.visible = false
    m.top.SetFocus(true)
end sub

' Caption for a row; the already-read preferred_quality is passed in so
' we don't hit the registry per row. The current preference is marked "(current)".
' (Plain text - the Roku system font has no reliable check-mark glyph.)
' @param id String - the quality rung id (e.g. "auto", "1080p", "720p")
' @param label String - display label for this rung
' @param pref String - the persisted preferred_quality value (already read once)
function QualityRowCaption(id as String, label as String, pref as String) as String
    if id = pref then return label + "  (current)"
    return label
end function

' Row selected: persist the choice, preserve the current position across the
' source swap (seed the existing resume machinery so OnPlayerStateChange re-seeks
' on the next "playing"), then play the master (Auto) or the pinned rung's url.
sub OnQualitySelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.qualityIds.Count() then return
    id = m.qualityIds[index]

    GetStorage().set("preferred_quality", id)
    GetStorage().flush()  ' R1.6: batched flush after deliberate user choice

    ' Resolve the target stream url first so the (live) content swap happens
    ' exactly once. Auto -> the multi-variant master; a pinned rung -> its own
    ' media playlist, falling back to the master when the rung is absent from
    ' THIS job's clamped ladder.
    url = ""
    if id = "auto" then
        url = m.masterUrl
    else
        url = FindVariantUrl(id)
        if url = "" then url = m.masterUrl
    end if

    ' No ladder / no master to swap to -> just close the picker; the current
    ' stream keeps playing untouched (and we must NOT arm the switch guard, or a
    ' later genuine stop could be wrongly suppressed).
    if url = "" then
        CloseQualityPanel()
        return
    end if

    ' Preserve the current position across the source swap (seed the existing
    ' resume machinery so OnPlayerStateChange re-seeks on the next "playing").
    if m.videoPlayer <> invalid then
        currentPos = m.videoPlayer.position
        if currentPos > 0 then
            m.resumeSeconds = currentPos
            m.resumeApplied = false
            ' S-roku-27 [phlix-roku-027]: re-base the progress-report throttle
            ' onto the position carried across the swap, so pre-swap reporting
            ' is not stranded behind a stale baseline. The "report the next
            ' tick" sentinel is deliberately NOT stamped here - content-swap
            ' transients tick near zero; it lands where the swap's seek is
            ' applied, in OnPlayerStateChange's resume block.
            m.lastReportedPosition = currentPos
        end if
    end if

    ' Arm the quality-switch guard just BEFORE the content reassignment (inside
    ' PlayHls) so OnPlayerStateChange does not misread the firmware's transient
    ' "stopped" as a real stop. See the guard note in OnPlayerStateChange.
    m.switchingQuality = true

    PlayHls(url)

    CloseQualityPanel()
end sub

sub SetQualityStatus(text as String)
    if m.qualityStatusLabel <> invalid then m.qualityStatusLabel.text = text
end sub

' ===================================================================== '
' P3B-S7 Settings panel (Audio + Subtitle track selection). Additive: '
' nothing here runs unless the user opens the panel (the Down key).     '
' When the panel is never opened, state stays empty and every guard is  '
' false, so the default playback path is byte-unchanged.                '
' ===================================================================== '

' Open/close the settings panel. On open, build the row list (Audio,
' Subtitles) and focus the list. The video keeps playing behind.
sub ToggleSettingsPanel()
    if m.settingsPanelOpen then
        CloseSettingsPanel()
        return
    end if

    m.settingsPanelOpen = true
    if m.settingsPanel <> invalid then m.settingsPanel.visible = true

    content = CreateObject("roSGNode", "ContentNode")
    content.AddChild({ title: Translate("player_settings_audio") })
    content.AddChild({ title: Translate("player_settings_subtitles") })
    content.AddChild({ title: Translate("settings_item_caption_mode") })
    ' ROK-49: Watch Together is also reachable from the Down panel (mirrors the
    ' options-key path; hub mode gets ToggleSyncPanel's honest not-available copy).
    content.AddChild({ title: Translate("player_settings_watch_together") })
    if m.settingsList <> invalid then m.settingsList.content = content

    SetSettingsStatus(Translate("player_settings_hint"))

    if m.settingsList <> invalid then m.settingsList.SetFocus(true)
end sub

sub CloseSettingsPanel()
    m.settingsPanelOpen = false
    if m.settingsPanel <> invalid then m.settingsPanel.visible = false
    m.top.SetFocus(true)
end sub

sub SetSettingsStatus(text as String)
    if m.settingsStatusLabel <> invalid then m.settingsStatusLabel.text = text
end sub

' Row selected: "Audio" (index 0), "Subtitles" (index 1), or "Caption Mode" (index 2)
' -> open the corresponding track list sub-panel.
sub OnSettingsRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return

    ' ROK-S34: the row -> action map is the pure SettingsRowAction leaf
    ' (Utilities.brs, headless-tested), so index 3 = Watch Together is pinned.
    action = SettingsRowAction(index)
    if action = "audio" then
        OpenAudioTrackList()
    else if action = "subtitle" then
        OpenSubtitleTrackList()
    else if action = "captionMode" then
        OpenCaptionModeList()
    else if action = "watchTogether" then
        ' ROK-49: mirror the options-key path (hub gate lives in ToggleSyncPanel).
        CloseSettingsPanel()
        ToggleSyncPanel()
    end if
end sub

' Build and open the audio track list. "Off" is NOT offered for audio
' (the server always provides at least one track; default = first/only).
'
' R6.7: The Video node exposes real audio track switching via:
' - availableAudioTracks: READ_ONLY array of {Language: String, Name: String,
'   Track: String, HasAccessibilityDescription: Boolean, HasAccessibilityEAI: Boolean}
' - audioTrack: READ_WRITE string — set to the Track value to switch tracks
' Per https://sdkdocs.roku.com/display/sdkdoc/Video (audioTrack field).
sub OpenAudioTrackList()
    m.trackListType = "audio"
    if m.trackListTitle <> invalid then m.trackListTitle.text = Translate("player_audio_tracks")

    if m.audioTracks.Count() = 0 then
        SetTrackListStatus(Translate("player_no_audio_tracks"))
        if m.trackList <> invalid then m.trackList.content = CreateObject("roSGNode", "ContentNode")
        if m.trackListBackButton <> invalid then m.trackListBackButton.SetFocus(true)
        m.trackListPanelOpen = true
        if m.trackListPanel <> invalid then m.trackListPanel.visible = true
        return
    end if

    m.audioTrackIds = []
    content = CreateObject("roSGNode", "ContentNode")

    for each track in m.audioTracks
        if track <> invalid then
            id = TrackStringifyId(track.id)
            m.audioTrackIds.Push(id)
            caption = TrackAudioCaption(track)
            if id = m.selectedAudioTrackId then caption = caption + "  " + Translate("player_current_suffix")
            content.AddChild({ title: caption })
        end if
    end for

    if m.trackList <> invalid then m.trackList.content = content
    SetTrackListStatus(PlayerAudioTrackCountText(m.audioTracks.Count()))

    m.trackListPanelOpen = true
    if m.trackListPanel <> invalid then m.trackListPanel.visible = true
    if m.trackList <> invalid then m.trackList.SetFocus(true)
end sub

' Build and open the subtitle track list. "Off" is always the first row.
sub OpenSubtitleTrackList()
    m.trackListType = "subtitle"
    if m.trackListTitle <> invalid then m.trackListTitle.text = Translate("player_subtitle_tracks")

    if m.subtitleTracks.Count() = 0 then
        ' [S-roku-42, phlix-roku-045] An empty delivered set is exactly when
        ' the server-proxied search is worth running — items WITHOUT
        ' subtitles are the ones a viewer wants to fix. The status line
        ' stays truthful; the panel now carries the one actionable row and
        ' focus goes to it (previously the empty panel focused Back only).
        SetTrackListStatus(Translate("player_no_subtitle_tracks"))
        m.subtitleTrackIds = [SubtitleSearchRowId()]
        emptyContent = CreateObject("roSGNode", "ContentNode")
        emptyContent.AddChild({ title: Translate("player_subtitle_search") })
        if m.trackList <> invalid then m.trackList.content = emptyContent
        m.trackListPanelOpen = true
        if m.trackListPanel <> invalid then m.trackListPanel.visible = true
        if m.trackList <> invalid then m.trackList.SetFocus(true)
        return
    end if

    m.subtitleTrackIds = []
    content = CreateObject("roSGNode", "ContentNode")

    ' Row 0 is always "Off".
    m.subtitleTrackIds.Push("off")
    offCaption = Translate("settings_button_caption_off")
    if m.selectedSubtitleTrackId = "off" then offCaption = offCaption + "  " + Translate("player_current_suffix")
    content.AddChild({ title: offCaption })

    ' Then each available subtitle track.
    for each track in m.subtitleTracks
        if track <> invalid then
            id = TrackStringifyId(track.id)
            m.subtitleTrackIds.Push(id)
            caption = TrackSubtitleCaption(track)
            if id = m.selectedSubtitleTrackId then caption = caption + "  " + Translate("player_current_suffix")
            content.AddChild({ title: caption })
        end if
    end for

    ' [S-roku-42, phlix-roku-045] Trailing command row: fetch a subtitle the
    ' item does not already ship. Provider credentials never live on the
    ' device — the search/download legs are server-proxied (ApiClient
    ' docblocks carry the law).
    m.subtitleTrackIds.Push(SubtitleSearchRowId())
    content.AddChild({ title: Translate("player_subtitle_search") })

    if m.trackList <> invalid then m.trackList.content = content
    SetTrackListStatus(PlayerSubtitleTrackCountText(m.subtitleTracks.Count()))

    m.trackListPanelOpen = true
    if m.trackListPanel <> invalid then m.trackListPanel.visible = true
    if m.trackList <> invalid then m.trackList.SetFocus(true)
end sub

' R6.5: Build and open the caption mode selection list.
' The four standard platform modes ("On", "Off", "Instant replay", "When
' mute", per https://developer.roku.com/dev/docs/video globalCaptionMode) are
' the WIRE vocabulary owned by source/lib/Utilities.brs
' GetCaptionsModeWireValues() — single source of truth (this component
' declares that script in PlayerScene.xml; review #91 removed the local copy
' of the list). Row labels are the localized display labels (CaptionsModeLabel); the wire bytes still go only to the OS.
sub OpenCaptionModeList()
    m.trackListType = "captionMode"
    if m.trackListTitle <> invalid then m.trackListTitle.text = Translate("settings_item_caption_mode")

    ' The four standard caption modes per Roku certification requirements:
    ' the SSOT array, index order identical to the previous local copy.
    captionModes = GetCaptionsModeWireValues()

    content = CreateObject("roSGNode", "ContentNode")

    for each mode in captionModes
        if mode <> invalid then
            label = CaptionsModeLabel(mode)
            if mode = m.captionMode then label = label + "  " + Translate("player_current_suffix")
            content.AddChild({ title: label })
        end if
    end for

    if m.trackList <> invalid then m.trackList.content = content
    SetTrackListStatus(TranslateWithParams("player_caption_current", { mode: CaptionsModeLabel(m.captionMode) }))

    m.trackListPanelOpen = true
    if m.trackListPanel <> invalid then m.trackListPanel.visible = true
    if m.trackList <> invalid then m.trackList.SetFocus(true)
end sub

sub CloseTrackListPanel()
    m.trackListPanelOpen = false
    if m.trackListPanel <> invalid then m.trackListPanel.visible = false
    ' MJ-12 [review roku__gameux]: focus follows the stack. The settings list
    ' may hold focus only while the settings panel is actually open; the
    ' chapter picker ("C") rides this same panel WITHOUT it, and the old
    ' unconditional re-focus parked on the hidden settingsList — a write that
    ' cannot land per this file's own ShowControls focus law. sceneRoot is
    ' the shipped CloseSettingsPanel idiom's answer.
    if PlayerPanelCloseFocus("trackList", m.settingsPanelOpen) = "settingsList" then
        if m.settingsList <> invalid then m.settingsList.SetFocus(true)
    else
        m.top.SetFocus(true)
    end if
end sub

' P2-S5: Open/close the chapter picker. Shows a list of all chapters when
' user presses "C" during playback. Reuses the existing trackListPanel.
sub ToggleChapterPicker()
    if m.trackListPanelOpen and m.trackListType = "chapter" then
        CloseTrackListPanel()
        m.trackListType = ""
        return
    end if

    ' Chapters come from playbackInfo.chapters: [{start_seconds, end_seconds, title}, ...]
    if m.playbackInfo = invalid or m.playbackInfo.chapters = invalid then
        ShowErrorDialog(m.top, Translate("common_notice"), Translate("player_no_chapters"))
        return
    end if

    chapters = m.playbackInfo.chapters
    if type(chapters) <> "roArray" or chapters.Count() = 0 then
        ShowErrorDialog(m.top, Translate("common_notice"), Translate("player_no_chapters"))
        return
    end if

    OpenChapterPicker()
end sub

' R2.5: Handle chapter button press - opens the chapter picker.
sub OnChapterButtonPressed()
    ToggleChapterPicker()
end sub

' Build and open the chapter list using the trackListPanel.
sub OpenChapterPicker()
    m.trackListType = "chapter"
    if m.trackListTitle <> invalid then m.trackListTitle.text = Translate("common_chapters")

    chapters = m.playbackInfo.chapters
    if chapters.Count() = 0 then
        SetTrackListStatus(Translate("player_no_chapters_status"))
        if m.trackList <> invalid then m.trackList.content = CreateObject("roSGNode", "ContentNode")
        if m.trackListBackButton <> invalid then m.trackListBackButton.SetFocus(true)
        m.trackListPanelOpen = true
        if m.trackListPanel <> invalid then m.trackListPanel.visible = true
        return
    end if

    m.chapterIds = []
    content = CreateObject("roSGNode", "ContentNode")

    for each ch in chapters
        if ch <> invalid then
            startSec = 0
            title = Translate("player_chapter_default")
            ' S-roku-023 [finding roku-026, RT-092 class]: start_seconds is a
            ' boxed wire value and crosses into FormatTime's typed Float formal
            ' plus the seek field downstream - a quoted number aborted the
            ' picker build. Shape-gate and lift with Int() (the
            ' AudiobookPlayerScene S6-start-gate precedent); a boxed row
            ' keeps the 0-default rather than aborting the leg.
            if ch.DoesExist("start_seconds") and IsBoxedNumber(ch.start_seconds) then startSec = Int(ch.start_seconds)
            if ch.DoesExist("title") and ch.title <> invalid and ch.title <> "" then title = ch.title

            m.chapterIds.Push(startSec)
            ' Format start time as HH:MM:SS or MM:SS
            timeStr = FormatTime(startSec)
            content.AddChild({ title: timeStr + "  " + title })
        end if
    end for

    if m.trackList <> invalid then m.trackList.content = content
    SetTrackListStatus(PlayerChapterCountText(chapters.Count()))

    m.trackListPanelOpen = true
    if m.trackListPanel <> invalid then m.trackListPanel.visible = true
    if m.trackList <> invalid then m.trackList.SetFocus(true)
end sub

' Handle chapter selection from the picker - seek to chapter start.
sub OnChapterSelected(index as Integer)
    if index < 0 or index >= m.chapterIds.Count() then return
    startSec = m.chapterIds[index]

    if m.videoPlayer <> invalid then
        m.videoPlayer.seek = startSec
        ' S-roku-27 r1: the chapter picker seeks DIRECTLY, bypassing
        ' SeekRelative, so without this stamp a backward pick left the
        ' throttled-report baseline ahead of the playhead - the same
        ' rewind starvation the SeekRelative cure closed, one call
        ' site over. The sentinel makes the first tick re-report.
        m.lastReportedPosition = invalid
    end if

    CloseTrackListPanel()
    m.trackListType = ""
end sub

sub OnTrackListBackPressed()
    CloseTrackListPanel()
end sub

sub SetTrackListStatus(text as String)
    if m.trackListStatusLabel <> invalid then m.trackListStatusLabel.text = text
end sub

' Track selected from the audio, subtitle, or chapter list. Persist the
' preference (audio/subtitle/captionMode) and apply it to the Video node; for chapters,
' seek to the selected chapter's start position.
sub OnTrackSelected(event as Object)
    index = event.getData()
    if index = invalid then return

    if m.trackListType = "audio" then
        OnAudioTrackSelected(index)
    else if m.trackListType = "subtitle" then
        OnSubtitleTrackSelected(index)
    else if m.trackListType = "subtitleSearch" then
        ' [S-roku-42, phlix-roku-045] Candidate rows index m.subtitleCandidates
        ' directly (positional, never persisted).
        OnSubtitleCandidateSelected(index)
    else if m.trackListType = "captionMode" then
        OnCaptionModeSelected(index)
    else if m.trackListType = "chapter" then
        OnChapterSelected(index)
    end if
end sub

sub OnAudioTrackSelected(index as Integer)
    if index < 0 or index >= m.audioTrackIds.Count() then return
    id = m.audioTrackIds[index]

    ' R6.7: Apply audio track using the Video node's audioTrack field.
    ' Per https://sdkdocs.roku.com/display/sdkdoc/Video:
    ' - availableAudioTracks: READ_ONLY array of {Language, Name, Track, ...}
    ' - audioTrack: READ_WRITE string — set to the Track value to switch
    '
    ' The node's own availableAudioTracks list is authoritative — the server's
    ' playbackInfo.audio_tracks reflects what was requested, but the node
    ' may have a different (or no) actual track available. If the two disagree,
    ' the node wins.
    audioApplied = false
    if m.videoPlayer <> invalid then
        ' ROK-S2: the matching is the pure NodeAudioTrackKey leaf (Utilities.brs,
        ' headless-tested): an unmatched id answers "" and so is never applied
        ' nor persisted.
        trackId = NodeAudioTrackKey(m.videoPlayer.availableAudioTracks, id)
        if trackId <> "" then
            m.videoPlayer.audioTrack = trackId
            audioApplied = true
        end if

        ' Read back actual state for the confirmation message — the requested
        ' id may not have matched any node track (node wins on disagreement).
        actualTrack = m.videoPlayer.audioTrack
        if actualTrack <> "" and actualTrack <> invalid then
            SetSettingsStatus(TranslateWithParams("player_status_audio_track", { track: actualTrack }))
        else
            SetSettingsStatus(TranslateWithParams("player_status_audio_track", { track: TrackAudioIdToLabel(id) }))
        end if
    else
        SetSettingsStatus(TranslateWithParams("player_status_audio_track", { track: TrackAudioIdToLabel(id) }))
        audioApplied = true
    end if

    ' R6.7: Persist AFTER confirming the change took effect (node track match).
    if audioApplied then
        GetStorage().set("preferred_audio_track", id)
        GetStorage().flush()
        m.selectedAudioTrackId = id
    else
        SetSettingsStatus(Translate("player_err_track_unavailable"))
        SetProgressWarning(Translate("player_err_track_unavailable"))
    end if

    CloseTrackListPanel()
end sub

sub OnSubtitleTrackSelected(index as Integer)
    if index < 0 or index >= m.subtitleTrackIds.Count() then return
    id = m.subtitleTrackIds[index]

    ' [S-roku-42, phlix-roku-045] The search row is a COMMAND, not a track:
    ' it never reaches the node and must never persist as a preference —
    ' dispatch before anything else and return.
    if id = SubtitleSearchRowId() then
        RequestSubtitleSearch()
        return
    end if

    subtitleApplied = false

    ' R6.6: Apply subtitle track using the correct Video node API.
    ' - subtitleTracks: read-only array of {TrackName: String, Language: String, ...}
    ' - currentSubtitleTrack: String TrackName, "" to disable
    ' - globalCaptionMode: controls caption rendering (separate from track selection)
    '
    ' The node's own subtitleTracks list is authoritative — the server's
    ' playbackInfo.subtitle_tracks reflects what was requested, but the node
    ' may have a different (or no) actual track available. If the two disagree,
    ' the node wins. [S-roku-42, phlix-roku-039] The former "R7-scope"
    ' sidecar deferral is LIFTED: every server subtitle track now arrives as
    ' a signed external sidecar attached to the content node (attach sites
    ' beside both content builds), and the node still arbitrates — a sidecar
    ' the firmware has not surfaced yet misses both matchers below and keeps
    ' the honest unavailable path (no persist, visible refusal).
    if m.videoPlayer <> invalid then
        nodeTracks = m.videoPlayer.subtitleTracks
        if id = "off" then
            m.videoPlayer.currentSubtitleTrack = ""
            subtitleApplied = true
        else
            ' Find the track in the node's own track list by matching the
            ' stringified server-side id to find the node's TrackName string.
            trackName = NodeSubtitleTrackName(nodeTracks, id)
            if trackName = "" then
                ' [S-roku-42, phlix-roku-039] Sidecar entries surface on the
                ' node under the name we attached them with — the stringified
                ' server id (NodeSidecarTrackName).
                trackName = NodeSidecarTrackName(nodeTracks, id)
            end if
            if trackName <> "" then
                m.videoPlayer.currentSubtitleTrack = trackName
                subtitleApplied = true
            end if
        end if

        ' Read back actual state for the confirmation message — the requested
        ' id may not have matched any node track (node wins on disagreement).
        actualTrackName = m.videoPlayer.currentSubtitleTrack
        if actualTrackName = "" then
            SetSettingsStatus(TranslateWithParams("player_status_subtitle_track", { track: Translate("settings_button_caption_off") }))
        else
            SetSettingsStatus(TranslateWithParams("player_status_subtitle_track", { track: actualTrackName }))
        end if
    else
        SetSettingsStatus(TranslateWithParams("player_status_subtitle_track", { track: TrackSubtitleIdToLabel(id) }))
        subtitleApplied = true
    end if

    ' R1.6/R6.6: persist ONLY after the Video node accepted the track; an
    ' unmatched id must not become the stored preference (ROK-2).
    if subtitleApplied then
        GetStorage().set("preferred_subtitle_track", id)
        GetStorage().flush()
        m.selectedSubtitleTrackId = id
    else
        SetSettingsStatus(Translate("player_err_track_unavailable"))
        SetProgressWarning(Translate("player_err_track_unavailable"))
    end if

    CloseTrackListPanel()
    CloseSettingsPanel()
end sub

' ---------------------------------------------
' [S-roku-42, phlix-roku-045] Server-proxied subtitle search + download
' ---------------------------------------------
' THE PROXY LAW, restated where it is exercised: provider accounts, quota,
' and the search index all live on the server (RemoteSubtitleController).
' The Roku client holds ONE credential — its session Bearer, already
' carried by every ApiClient request — and never learns an opensubtitles-
' style key. The device locale is passed as the search language hint
' because it is the user's own preference, not a secret.

' Kick off a search for the current item. One task node, one pending
' question: a second selection while the provider round trip is live is a
' BUSY refusal (status line), not a duplicated request — same law the
' progress/heartbeat lanes follow.
sub RequestSubtitleSearch()
    if m.subtitleTask = invalid then return
    if m.subtitleTask.state = "run" then
        SetTrackListStatus(Translate("player_subtitle_searching"))
        return
    end if
    languages = SubtitleSearchLanguagesFromLocale(CreateObject("roDeviceInfo").GetLocale())
    m.subtitleTask.request = { op: "searchSubtitles", itemId: m.itemId, languages: languages }
    m.subtitleTask.control = "run"
    SetTrackListStatus(Translate("player_subtitle_searching"))
end sub

' Rebuild the shared track-list panel as the candidate view. Selection is
' positional (m.subtitleCandidates[index]) and the view lives only until
' the panel closes — candidates are provider-live and are never persisted.
sub OpenSubtitleSearchResults()
    m.trackListType = "subtitleSearch"
    if m.trackListTitle <> invalid then m.trackListTitle.text = Translate("player_subtitle_search")
    content = CreateObject("roSGNode", "ContentNode")
    for each candidate in m.subtitleCandidates
        caption = SubtitleCandidateCaption(candidate)
        if caption = "" then caption = Translate("player_track_unknown")
        content.AddChild({ title: caption })
    end for
    if m.trackList <> invalid then m.trackList.content = content
    SetTrackListStatus(PlayerSubtitleTrackCountText(m.subtitleCandidates.Count()))
    m.trackListPanelOpen = true
    if m.trackListPanel <> invalid then m.trackListPanel.visible = true
    if m.trackList <> invalid then m.trackList.SetFocus(true)
end sub

sub OnSubtitleCandidateSelected(index as Integer)
    if index < 0 or index >= m.subtitleCandidates.Count() then return
    candidate = m.subtitleCandidates[index]
    if candidate = invalid or type(candidate) <> "roAssociativeArray" then return
    provider = TextOrEmpty(candidate.provider)
    downloadId = TextOrEmpty(candidate.downloadId)
    language = TextOrEmpty(candidate.language)
    if provider = "" or downloadId = "" or language = "" then
        ' A candidate missing the server's required trio cannot be
        ' requested honestly — refuse locally rather than fire a 400.
        SetTrackListStatus(Translate("player_subtitle_download_failed"))
        return
    end if
    if m.subtitleTask = invalid then return
    if m.subtitleTask.state = "run" then
        SetTrackListStatus(Translate("player_subtitle_searching"))
        return
    end if
    m.subtitleTask.request = { op: "downloadSubtitle", itemId: m.itemId, provider: provider, downloadId: downloadId, language: language, format: candidate.format, releaseName: candidate.releaseName, hearingImpaired: SubtitleFlagToken(candidate) }
    m.subtitleTask.control = "run"
    SetTrackListStatus(Translate("player_subtitle_searching"))
end sub

' Single response sink for both subtitle legs (dedicated node — nothing
' else routes here). Envelope law: resp.ok + resp.data (server payload)
' + resp.status (present when the transport answered; the 429 quota arm
' needs it and NOTHING may infer quota from error prose).
sub OnSubtitleResponse(event as Object)
    resp = event.getData()
    if resp = invalid or type(resp) <> "roAssociativeArray" then return
    if resp.op = "searchSubtitles" then
        if resp.ok then
            payload = resp.data
            candidates = []
            if payload <> invalid and type(payload) = "roAssociativeArray" then
                if payload.DoesExist("candidates") then
                    if type(payload.candidates) = "roArray" or type(payload.candidates) = "Array" then
                        candidates = payload.candidates
                    end if
                end if
            end if
            m.subtitleCandidates = candidates
            if candidates.Count() > 0 then
                OpenSubtitleSearchResults()
            else
                SetTrackListStatus(Translate("player_subtitle_search_no_results"))
            end if
        else
            SetTrackListStatus(Translate("player_subtitle_search_failed"))
        end if
    else if resp.op = "downloadSubtitle" then
        if resp.ok then
            payload = resp.data
            track = invalid
            if payload <> invalid and type(payload) = "roAssociativeArray" then
                if payload.DoesExist("track") and type(payload.track) = "roAssociativeArray" then
                    if payload.track.DoesExist("url") then track = payload.track
                end if
            end if
            if track <> invalid then
                ' [S-roku-42, phlix-roku-039] The downloaded row has the
                ' SAME signed-sidecar shape playbackInfo hands (attachedTrack
                ' / StreamTrackShaper parity), so it joins the in-session
                ' track set and rides the identical attach path. The live
                ' content node gets the rebuilt set WITHOUT a stream restart;
                ' whether the firmware picks it up mid-play is the device-
                ' verification arm of the plan — the next fresh content
                ' assignment (quality swap, re-open, next item) carries it
                ' for certain.
                m.subtitleTracks.Push(track)
                if m.videoPlayer <> invalid and m.videoPlayer.content <> invalid then
                    m.videoPlayer.content.subtitleTracks = SidecarSubtitleTrackList(m.subtitleTracks, GetServerUrl())
                end if
                SetTrackListStatus(Translate("player_subtitle_added"))
            else
                SetTrackListStatus(Translate("player_subtitle_download_failed"))
            end if
        else if resp.status = 429 then
            ' QUOTA_EXCEEDED — the server's camelCase downloadsRemaining/
            ' resetTimeUtc ride resp.data for callers that can render them;
            ' the TV status line keeps the honest localized refusal (the
            ' numbers vary by provider and must not be re-assembled from
            ' prose).
            SetTrackListStatus(Translate("player_subtitle_download_quota"))
        else
            SetTrackListStatus(Translate("player_subtitle_download_failed"))
        end if
    end if
end sub

' R6.5: Handle caption mode selection from the channel-level toggle.
' The selected mode is the index into the SAME SSOT array OpenCaptionModeList
' renders (Utilities.brs GetCaptionsModeWireValues: 0=On, 1=Off,
' 2=Instant replay, 3=When mute) — selection binds by index, never by string
' equality, so list and handler cannot drift (review #91 dedupe).
' Setting globalCaptionMode on the Video node honours the device caption preference.
sub OnCaptionModeSelected(index as Integer)
    ' The four standard caption modes per Roku certification requirements:
    ' the SSOT array, index order identical to the previous local copy.
    captionModes = GetCaptionsModeWireValues()
    if index < 0 or index >= captionModes.Count() then return

    selectedMode = captionModes[index]
    m.captionMode = selectedMode

    ' Apply to Video node - this is the channel-level toggle that sets
    ' globalCaptionMode for the session (per R6.5 requirement).
    if m.videoPlayer <> invalid then
        m.videoPlayer.globalCaptionMode = selectedMode
    end if

    ' Also sync to device settings so the Roku system is aware.
    ' Per docs: "Whenever the user switches on/off closed caption, it is expected
    ' that the global setting will be adjusted accordingly."
    deviceInfo = CreateObject("roDeviceInfo")
    deviceInfo.SetCaptionsMode(selectedMode)

    SetSettingsStatus(TranslateWithParams("settings_caption_mode_label", { mode: CaptionsModeLabel(selectedMode) }))

    CloseTrackListPanel()
    CloseSettingsPanel()
end sub

' R6.5: Observer callback for globalCaptionMode field changes.
' Called when the user changes caption mode from the Roku system menu during playback.
' Per https://developer.roku.com/dev/docs/video: "Whenever the user switches on/off
' closed caption, it is expected that the global setting will be adjusted accordingly."
sub OnCaptionModeChanged(event as Object)
    newMode = event.getData()
    if newMode = invalid then return

    ' Sync our state to the device's reported mode.
    ' This ensures the channel-level toggle stays consistent with system setting.
    m.captionMode = newMode
end sub

' Caption helper for an audio track row: "English (AAC, 6ch, 256kbps)" or
' "Director's Commentary (MP3, 2ch) [title]"
function TrackAudioCaption(track as Object) as String
    if track = invalid then return ""
    parts = []
    lang = ""
    if track.DoesExist("language") and track.language <> invalid then
        lang = TrackLanguageLabel(track.language)
        parts.Push(lang)
    end if
    codec = ""
    if track.DoesExist("codec") and track.codec <> invalid then
        codec = track.codec
        parts.Push(codec)
    end if
    channels = 0
    if track.DoesExist("channels") and track.channels <> invalid then channels = track.channels
    if channels > 0 then parts.Push(channels.toStr() + "ch")
    bitrate = 0
    if track.DoesExist("bitrate") and track.bitrate <> invalid then bitrate = track.bitrate
    if bitrate > 0 then parts.Push(Int(bitrate / 1000).toStr() + "kbps")
    title = ""
    if track.DoesExist("title") and track.title <> invalid and track.title <> "" then title = track.title
    result = JoinStrings(parts, ", ")
    if title <> "" then result = result + " [" + title + "]"
    return result
end function

' Caption helper for a subtitle track row: "English" or "Spanish (Forced)" etc.
function TrackSubtitleCaption(track as Object) as String
    if track = invalid then return ""
    lang = ""
    if track.DoesExist("language") and track.language <> invalid then
        lang = TrackLanguageLabel(track.language)
    end if
    if lang = "" then lang = Translate("player_track_unknown")
    flags = []
    if track.DoesExist("isForced") and TrackIsTruthy(track, "isForced") then flags.Push(Translate("player_track_forced"))
    if track.DoesExist("isDefault") and TrackIsTruthy(track, "isDefault") then flags.Push(Translate("player_track_default"))
    result = lang
    if flags.Count() > 0 then result = result + " (" + JoinStrings(flags, ", ") + ")"
    return result
end function

' Convert a language code to a human-readable label.
function TrackLanguageLabel(code as String) as String
    if code = "" or code = invalid then return ""
    ' Common language codes -> labels.
    langMap = {
        "eng": "English",
        "spa": "Spanish",
        "fra": "French",
        "deu": "German",
        "ita": "Italian",
        "por": "Portuguese",
        "rus": "Russian",
        "jpn": "Japanese",
        "kor": "Korean",
        "chi": "Chinese",
        "zho": "Chinese",
        "hin": "Hindi",
        "ara": "Arabic",
        "dut": "Dutch",
        "pol": "Polish",
        "tur": "Turkish",
        "vie": "Vietnamese",
        "tha": "Thai",
        "swe": "Swedish",
        "nor": "Norwegian",
        "dan": "Danish",
        "fin": "Finnish",
        "hun": "Hungarian",
        "ces": "Czech",
        "ell": "Greek",
        "heb": "Hebrew",
        "ind": "Indonesian",
        "mal": "Malay",
        "ron": "Romanian",
        "ukr": "Ukrainian",
        "cat": "Catalan"
    }
    key = LCase(code)
    if langMap.DoesExist(key) then return langMap[key]
    return code
end function

' Truthy guard for a possibly-bool/numeric JSON flag.
function TrackIsTruthy(container as Object, key as String) as Boolean
    if container = invalid then return false
    if not container.DoesExist(key) then return false
    v = container[key]
    if v = invalid then return false
    tp = type(v)
    if tp = "Boolean" or tp = "roBoolean" then return v
    if tp = "Integer" or tp = "roInt" or tp = "LongInteger" or tp = "roLongInteger" or tp = "Float" or tp = "roFloat" or tp = "Double" or tp = "roDouble" then return (v <> 0)
    if tp = "String" or tp = "roString" then return (v = "true" or v = "1")
    return false
end function

' Find the display label for an audio track id (or the id itself).
function TrackAudioIdToLabel(id as String) as String
    if id = "" then return Translate("player_track_default")
    for each track in m.audioTracks
        if track <> invalid and TrackStringifyId(track.id) = id then
            return TrackAudioCaption(track)
        end if
    end for
    return id
end function

' Find the display label for a subtitle track id (or "Off" or the id).
function TrackSubtitleIdToLabel(id as String) as String
    if id = "off" then return Translate("settings_button_caption_off")
    for each track in m.subtitleTracks
        if track <> invalid and TrackStringifyId(track.id) = id then
            return TrackSubtitleCaption(track)
        end if
    end for
    return id
end function

' ===================================================================== '
' P3-S4 Sleep Timer - additive. Default playback path is byte-unchanged '
' when the timer is never set.                                          '
' ===================================================================== '

' Open/close the Sleep Timer panel.
sub ToggleSleepTimerPanel()
    if m.sleepTimerPanelOpen then
        CloseSleepTimerPanel()
        return
    end if

    m.sleepTimerPanelOpen = true
    if m.sleepTimerPanel <> invalid then
        m.sleepTimerPanel.visible = true
        m.sleepTimerPresetList.content = m.sleepTimer.buildPresetContent()
    end if
    if m.sleepTimerPresetList <> invalid then m.sleepTimerPresetList.SetFocus(true)
end sub

sub CloseSleepTimerPanel()
    m.sleepTimerPanelOpen = false
    if m.sleepTimerPanel <> invalid then m.sleepTimerPanel.visible = false
    m.top.SetFocus(true)
end sub

' Handle preset item selection from the sleep timer list.
sub OnSleepTimerPresetSelected(event as Object)
    list = event.getRoSGNode()
    index = list.itemSelected
    content = list.content
    if content = invalid or index < 0 then return

    item = content.getChild(index)
    if item = invalid then return

    presetIndex = item.presetIndex

    if presetIndex = -1 then
        ' Cancel selected
        m.sleepTimer.cancel()
        CloseSleepTimerPanel()
        return
    end if

    ' Start the timer with the selected preset
    m.sleepTimer.startFromPreset(presetIndex)
    CloseSleepTimerPanel()
end sub

' Handle the Cancel button press on the Sleep Timer panel.
sub OnSleepTimerCancelPressed()
    m.sleepTimer.cancel()
    CloseSleepTimerPanel()
end sub

' R2.6: Handle the Sleep button press - opens the sleep timer panel.
sub OnSleepButtonPressed(event as Object)
    ToggleSleepTimerPanel()
end sub

' ===================================================================== '
' [S-roku-47 phlix-roku-077] Marker create surface - additive in the    '
' exact shape of the sleep trio: default playback path is               '
' byte-unchanged when never opened. Rows carry the server MarkerType    '
' enum labels through the catalog (MarkerLaws owns every judgement);    '
' the playhead is captured at OPEN so the value stamped matches the     '
' second the user saw on screen.                                        '
' ===================================================================== '

' Handle the Marker button press - opens the type-picker panel.
sub OnMarkerButtonPressed(event as Object)
    ToggleMarkerPanel()
end sub

' Open/close the marker panel.
sub ToggleMarkerPanel()
    if m.markerPanelOpen then
        CloseMarkerPanel()
        return
    end if

    ' Capture BEFORE building rows: the content rows stamp this value, so a
    ' pause/seek while the panel sits open cannot move the stamped time.
    if m.videoPlayer <> invalid then
        m.markerPositionSeconds = m.videoPlayer.position
    else
        m.markerPositionSeconds = 0
    end if

    m.markerPanelOpen = true
    if m.markerPanel <> invalid then
        m.markerPanel.visible = true
        m.markerTypeList.content = BuildMarkerTypeContent()
    end if
    if m.markerTypeList <> invalid then m.markerTypeList.SetFocus(true)
end sub

sub CloseMarkerPanel()
    m.markerPanelOpen = false
    if m.markerPanel <> invalid then m.markerPanel.visible = false
    m.top.SetFocus(true)
end sub

' The five enum rows, in MarkerLaws display order. Titles are catalog
' prose through Translate(); the custom markerType field is what the
' selection handler sends - never the visible label.
function BuildMarkerTypeContent() as Object
    root = CreateObject("roSGNode", "ContentNode")
    for each t in MarkerTypeValues()
        item = root.CreateChild("ContentNode")
        item.Title = Translate(MarkerTypeLabelKey(t))
        item.markerType = t
    end for
    return root
end function

' Row selection: build the create request under the pure laws, dispatch
' through the single ApiTask sink, and close the panel first-hand (the
' selection always resolves - keeping it open would imply a retry the
' response arm does not offer).
sub OnMarkerTypeSelected(event as Object)
    list = event.getRoSGNode()
    index = list.itemSelected
    content = list.content
    if content = invalid or index < 0 then return

    item = content.getChild(index)
    if item = invalid then return

    req = BuildMarkerCreateRequest(m.itemId, item.markerType, m.markerPositionSeconds)
    CloseMarkerPanel()
    if req = invalid then
        SetProgressWarning(PlayerCopyText("player_marker_failed"))
        return
    end if

    m.pendingMarkerStartMs = req.startMs
    if m.apiTask = invalid or m.apiTask.state = "run" then
        SetProgressWarning(PlayerCopyText("player_marker_failed"))
        return
    end if
    m.apiTask.request = req
    m.apiTask.control = "run"
end sub

' Handle the Cancel button press on the marker panel.
sub OnMarkerCancelPressed(event as Object)
    CloseMarkerPanel()
end sub

' Called when the Sleep Timer fires (playback stops).
sub SleepTimerFire()
    print "SleepTimer fired - stopping playback"
    if m.videoPlayer <> invalid then
        m.videoPlayer.control = "stop"
    end if
    CloseSleepTimerPanel()
end sub

' ===================================================================== '
' P3-S4 Picture-in-Picture - additive. Uses a snapshot of the video   '
' rendered to a floating overlay. Default playback path is              '
' byte-unchanged when PiP is never used.                                '
' ===================================================================== '

' Enter PiP mode: shrink the video to a small corner window.
' On Roku there is no native system PiP - this minimizes the Video node
' to a floating corner tile with a "tap to exit" overlay.
sub EnterPipMode()
    if m.pipActive then return
    if m.videoPlayer = invalid then return

    m.pipActive = true

    ' Shrink video to bottom-right corner tile (simulated PiP)
    m.videoPlayer.width = 340
    m.videoPlayer.height = 200
    m.videoPlayer.translation = [920, 500]

    ' Show the PiP overlay (Exit button)
    if m.pipSnapshotContainer <> invalid then
        m.pipSnapshotContainer.visible = true
        ' C20: a visible control must be pressable - move focus to the Exit
        ' button instead of leaving it on the hidden overlay control it came
        ' from (the bootRetryButton "visible-never-focusable" class).
        if m.pipExitButton <> invalid then m.pipExitButton.SetFocus(true)
    end if

    ' Hide main controls overlay (C20: funnel through ShowControls so the
    ' auto-hide timer stops and the focus law applies - PiP is open, so no
    ' focus is pulled back to the Video node).
    ShowControls(false)

    print "Entered PiP mode"
end sub

' Exit PiP mode: restore the video to full screen.
sub ExitPipMode()
    if not m.pipActive then return

    m.pipActive = false

    ' Hide the PiP overlay
    if m.pipSnapshotContainer <> invalid then
        m.pipSnapshotContainer.visible = false
    end if

    ' Restore video to full screen
    if m.videoPlayer <> invalid then
        m.videoPlayer.width = 1280
        m.videoPlayer.height = 720
        m.videoPlayer.translation = [0, 0]
    end if

    ' Show controls overlay again
    ShowControls(true)

    print "Exited PiP mode"
end sub

' Handle PiP button press on the player controls.
sub OnPipButtonPressed()
    if m.pipActive then
        ExitPipMode()
    else
        EnterPipMode()
    end if
end sub

' Handle PiP exit button press inside the PiP overlay.
sub OnPipExitPressed()
    ExitPipMode()
end sub

' =========================================================== '
' Dialog retry callbacks                                        '
' =========================================================== '

' Retry callback: re-attempt transcode after a playback error.
sub OnPlaybackRetry(index as Integer)
    if index <> 0 then return
    if m.item = invalid or m.itemId = invalid or m.itemId = "" then return
    ' S-roku-26 [phlix-roku-026]: a manual tap gets a fresh deferred-arm budget,
    ' dispatches through the guarded custody point (hook instead of silent busy-
    ' return), and only burns the one-shot flag once a hook or a dispatch exists.
    m.transcodeStartArms = 0
    RequestStartTranscode()
    m.transcodeAttempted = true
    if m.titleLabel <> invalid then
        m.titleLabel.text = TextOrEmpty(m.item.name) + " (" + Translate("player_transcode_preparing") + ")"
    end if
end sub

' Retry callback: re-fire the startTranscode request after it failed.
sub OnStartTranscodeRetry(index as Integer)
    if index <> 0 then return
    if m.itemId = invalid or m.itemId = "" then return
    ' S-roku-26 [phlix-roku-058]: fresh budget for the human tap, then the
    ' guarded custody point - an in-flight startTranscode is NEVER overwritten;
    ' while the task is busy the intent rides the deferred hook instead of
    ' double-flying the request.
    m.transcodeStartArms = 0
    RequestStartTranscode()
end sub

' Retry callback: restart transcode job after it reported failed.
sub OnTranscodeFailedRetry(index as Integer)
    if index <> 0 then return
    if m.itemId = invalid or m.itemId = "" then return
    if m.apiTask.state = "run" then return
    m.transcodeJobId = invalid
    m.transcodePollStartTime = 0
    m.transcodePollInterval  = 1.0
    ' S-roku-051: a restarted job restarts the wait's patience from zero.
    m.transcodePollFailures = 0
    m.apiTask.request = { op: "startTranscode", itemId: m.itemId }
    m.apiTask.control = "run"
end sub

' Retry callback: re-invoke PlayPreferredOrMaster using the stored master URL.
sub OnTranscodeNoStreamRetry(index as Integer)
    if index <> 0 then return
    PlayPreferredOrMaster()
end sub

' Retry callback: reset poll state and restart transcode polling.
sub OnTranscodeTimeoutRetry(index as Integer)
    if index <> 0 then return
    if m.transcodeJobId = invalid or m.transcodeJobId = "" then return
    m.transcodePollStartTime = 0
    m.transcodePollInterval  = 1.0
    startTranscodePollTimer()
end sub

' ===================================================================== '
' R7.2 Next episode autoplay - Up Next card with 10s countdown.       '
' ===================================================================== '

' R7.2 [cured S-roku-06 / phlix-roku-006/028]: present the Up Next card and
' start the 10s countdown FROM NOW. The pre-fix body cleared m.upNextItem
' BEFORE its busy guard and the T-60 prefetch routed through here — a busy
' response handler silently consumed the card, and a landed item restarted
' the countdown at fetch time. This body NEVER clears stored state.
sub ShowUpNextCard()
    m.upNextCardWanted = true
    ' Once the countdown is live the arm trio (T-10 / finished / end
    ' fallback) is done: a re-entry must not restart a running countdown.
    if m.upNextCardShown then return

    if m.upNextItem <> invalid then
        m.upNextCardShown = true
        PresentUpNextCard()
        return
    end if

    IssueUpNextFetch()
end sub

' S-roku-06: arm the getNextUp fetch. A busy shared task defers through the
' retry driver (DrainUpNextQueue re-enters while the card is wanted, no item
' is in hand and no request is outstanding). A definitive empty answer keeps
' m.upNextPrefetched set — there IS no next episode, no retry storm.
sub IssueUpNextFetch()
    if m.apiTask = invalid then return
    if m.upNextItem <> invalid then
        if not m.upNextCardShown then
            m.upNextCardShown = true
            PresentUpNextCard()
        end if
        return
    end if
    if m.apiTask.state = "run" then
        StartUpNextRetryTimer()
        return
    end if
    if m.upNextPrefetched then return  ' request already outstanding
    m.upNextPrefetched = true
    m.apiTask.request = { op: "getNextUp" }
    m.apiTask.control = "run"
end sub

' S-roku-06 [phlix-roku-050]: the countdown timer's retirement ritual in one
' body (drifted inline copies existed pre-fix).
sub StopUpNextCountdownTimer()
    if m.upNextTimer <> invalid then
        m.upNextTimer.control = "stop"
        m.upNextTimer.UnObserveField("fire")
        m.top.RemoveChild(m.upNextTimer)
        m.upNextTimer = invalid
    end if
end sub

' S-roku-06: ONE shared 1s repeat driver retires every deferred Up Next
' intent through the estate single-flight law (CHECK11): each tick arms AT
' MOST ONE request, priority owed session completion > mid-launch chain hop >
' queued launch > owed fetch. Start is idempotent; the drain stops it when
' the slate is clean. The driver also carries the CHECK27-R2-legal handoff-
' shell retirement (the close fires from THIS tick, never from inside
' OnChildRequestClose).
sub StartUpNextRetryTimer()
    if m.upNextRetryTimer <> invalid then return
    t = CreateObject("roSGNode", "Timer")
    if t = invalid then return  ' intent flags persist; a later caller retries
    t.duration = 1
    t.repeat = true
    t.ObserveField("fire", "OnUpNextRetryTimerFire")
    m.top.Append(t)
    m.upNextRetryTimer = t
    t.control = "start"
end sub

sub StopUpNextRetryTimer()
    if m.upNextRetryTimer <> invalid then
        m.upNextRetryTimer.control = "stop"
        m.upNextRetryTimer.UnObserveField("fire")
        m.top.RemoveChild(m.upNextRetryTimer)
        m.upNextRetryTimer = invalid
    end if
end sub

sub OnUpNextRetryTimerFire()
    if m.upNextShellOwedRetire then
        ' CHECK27-legal shell retirement: the nested player this shell
        ' launched for the up-next chain has closed; the shell is finished
        ' backdrop — retire it now so the chain collapses to the real owner
        ' (Detail/Home/Music) with correct focus, one back press instead of
        ' an invisible dead player per auto-advance.
        m.upNextShellOwedRetire = false
        m.top.requestClose = true
        return
    end if
    DrainUpNextQueue()
end sub

' S-roku-06: single-arm queue drain. Every branch that CONSUMES the tick
' returns; the busy top-guard simply waits for the next tick. When nothing
' remains wanted, the driver puts itself out of its misery.
sub DrainUpNextQueue()
    if m.apiTask = invalid then return
    if m.apiTask.state = "run" then return

    if m.sessionCompleteWanted then
        m.sessionCompleteWanted = false
        CompleteSession()
        ' Either armed (tick consumed) or re-queued behind a busy task; the
        ' response path owns custody from here either way.
        return
    end if

    if m.upNextChainLeg = "chain2" and m.pendingUpNextItem <> invalid then
        m.upNextChainLeg = ""
        m.apiTask.request = { op: "getItemPlaybackInfo", itemId: UpNextRowId(m.pendingUpNextItem) }
        m.apiTask.control = "run"
        return
    end if

    if m.upNextLaunchWanted and m.upNextItem <> invalid then
        ArmUpNextLaunch()
        return
    end if

    if m.upNextCardWanted and m.upNextItem = invalid and not m.upNextPrefetched then
        IssueUpNextFetch()
        return
    end if

    StopUpNextRetryTimer()
end sub

' S-roku-06: up-next row id resolution (the /users/me/next-up wrapper rows
' carry media_item_id; legacy shapes carry id). Guard-free BY DESIGN — the
' single IsSafeContentId judgment lives at the OnUpNextPlayNow gate (CHECK102
' R1 pins exactly one call site in this component).
function UpNextRowId(row as Object) as Object
    if row = invalid then return ""
    if row.DoesExist("id") then return row.id
    if row.DoesExist("media_item_id") then return row.media_item_id
    return ""
end function

' S-roku-06 [phlix-roku-050]: the SOLE arming site — tears the card UI down
' only when the launch actually arms (pre-fix, teardown ran BEFORE every
' guard so a failed arm dismissed the card with nothing launching). The id
' shape was judged by the sole gate (OnUpNextPlayNow) before custody was
' queued; re-judging here would grow the CHECK102 call-site census.
sub ArmUpNextLaunch()
    m.upNextLaunchWanted = false
    StopUpNextCountdownTimer()
    if m.upNextCard <> invalid then
        m.upNextCard.visible = false
    end if
    if m.apiTask = invalid then return
    if m.apiTask.state = "run" then
        ' Slipped busy between the guard and the arm: keep the intent.
        m.upNextLaunchWanted = true
        StartUpNextRetryTimer()
        return
    end if
    mediaItemId = UpNextRowId(m.upNextItem)
    m.pendingUpNextItem = m.upNextItem
    m.apiTask.request = { op: "getItem", itemId: mediaItemId }
    m.apiTask.control = "run"
end sub

' R7.2: Handle the getNextUp API response.
sub OnUpNextResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return
    if resp.op <> "getNextUp" then return

    if not resp.ok or resp.data = invalid then
        ' No up next item available. [cured S-roku-06] A transport failure is
        ' transient: release the fetch latch so the retry driver re-arms while
        ' the card is wanted. (A malformed/empty payload falls through to the
        ' definitive-none path below — no retry storm on "there is no next".)
        OnUpNextNoItem(true)
        return
    end if

    ' [RT-090 review roku__gameux C1] The endpoint answers with the WRAPPER
    ' {items: [...]} (rows carry media_item_id - the same envelope law as
    ' /me/continue-watching, whose handler reads resp.data.items). The pre-fix
    ' code stored resp.data itself as the item: the card lost its title, the
    ' countdown auto-fired on an EMPTY items array, and Play-Now resolved no
    ' id - it dismissed the card and returned without launching, stranding the
    ' post-playback screen. First row is the next up; anything else is "none".
    if type(resp.data) <> "roAssociativeArray" then return
    items = resp.data.items
    if type(items) <> "roArray" or items.Count() = 0 then return
    item = items[0]
    if type(item) <> "roAssociativeArray" then return

    m.upNextItem = item

    ' S-roku-06 [phlix-roku-029]: thread the row's resume position through to
    ' the launch. Next-up rows carry position_ticks from the server's Watch-
    ' History (a fresh episode is 0); the pre-fix launch hardcoded
    ' resumeSeconds: 0 and every auto-advanced episode restarted from the
    ' top. RT-092's boxed-shape law applies before arithmetic — the HomeScene
    ' resume read (position_ticks / 10000000.0) is the estate idiom.
    m.upNextResumeSeconds = 0.0
    if item.DoesExist("position_ticks") and IsBoxedNumber(item.position_ticks) then
        ticks = item.position_ticks / 10000000.0
        if ticks > 0 then m.upNextResumeSeconds = ticks
    end if

    ' [cured S-roku-06 / phlix-roku-028] The card presents only once the
    ' DISPLAY window has opened (the T-10 / finished / end-fallback arms set
    ' upNextCardWanted via ShowUpNextCard). A T-60 prefetch lands here and
    ' just STORES — the countdown belongs to the presentation, not the fetch.
    if m.upNextCardWanted and not m.upNextCardShown then
        m.upNextCardShown = true
        PresentUpNextCard()
    end if
end sub

' R7.2: Handle a transport-failure getNextUp answer. [cured S-roku-06] A
' transient failure releases the fetch latch so the retry driver re-arms
' while the card is wanted; a definitive empty answer (parsed, zero items)
' keeps m.upNextPrefetched set — there is no next episode, no retry storm.
sub OnUpNextNoItem(retry as Boolean)
    if retry then
        m.upNextPrefetched = false
        if m.upNextCardWanted and not m.upNextCardShown then StartUpNextRetryTimer()
    end if
end sub

' S-roku-06 (split from OnUpNextResponse): show the card and start the fresh
' 10s countdown from THIS moment.
sub PresentUpNextCard()
    ' Find the upNextCard overlay node and populate it
    m.upNextCard = m.top.FindNode("upNextCard")
    m.upNextCardTitle = m.top.FindNode("upNextCardTitle")
    m.upNextCardCountdown = m.top.FindNode("upNextCardCountdown")
    m.upNextPlayButton = m.top.FindNode("upNextPlayButton")
    m.upNextCancelButton = m.top.FindNode("upNextCancelButton")

    if m.upNextCard = invalid then return

    ' Set title
    if m.upNextCardTitle <> invalid and m.upNextItem <> invalid and m.upNextItem.name <> invalid then
        m.upNextCardTitle.text = TranslateWithParams("player_up_next_title", { title: m.upNextItem.name })
    else if m.upNextCardTitle <> invalid then
        m.upNextCardTitle.text = Translate("common_up_next")
    end if

    ' Show the card
    m.upNextCard.visible = true

    ' Wire up button observers if not already
    if m.upNextPlayButton <> invalid then
        m.upNextPlayButton.UnObserveField("buttonSelected")
        m.upNextPlayButton.ObserveField("buttonSelected", "OnUpNextPlayNow")
    end if
    if m.upNextCancelButton <> invalid then
        m.upNextCancelButton.UnObserveField("buttonSelected")
        m.upNextCancelButton.ObserveField("buttonSelected", "OnUpNextCancel")
    end if

    ' Start the countdown timer — from NOW, at ten (S-roku-06 / 028: the
    ' pre-fix site started it at fetch time, ~T-60).
    m.upNextCountdown = 10
    StartUpNextTimer()
end sub

' R7.2: Start the 1-second countdown timer.
sub StartUpNextTimer()
    if m.upNextTimer <> invalid then
        m.upNextTimer.control = "stop"
        m.upNextTimer.UnObserveField("fire")
        m.top.RemoveChild(m.upNextTimer)
    end if

    m.upNextTimer = CreateObject("roSGNode", "Timer")
    m.upNextTimer.duration = 1
    m.upNextTimer.repeat = false
    m.upNextTimer.ObserveField("fire", "OnUpNextTimerFire")
    m.top.Append(m.upNextTimer)
    m.upNextTimer.control = "start"
end sub

' R7.2: Called every second during the Up Next countdown.
sub OnUpNextTimerFire()
    if m.upNextCard = invalid or not m.upNextCard.visible then
        ' Card was dismissed — stop the timer
        if m.upNextTimer <> invalid then
            m.upNextTimer.control = "stop"
            m.upNextTimer.UnObserveField("fire")
            m.top.RemoveChild(m.upNextTimer)
            m.upNextTimer = invalid
        end if
        return
    end if

    if m.upNextCountdown <= 0 then
        ' Auto-advance reached zero. [cured S-roku-06 / phlix-roku-050 —
        ' supersedes the RT-093 timer-retry arm, whose frozen "In -1 s"
        ' countdown was the retry it papered over:] hand to OnUpNextPlayNow,
        ' which now guards BEFORE touching the UI and, when the shared task
        ' is busy, registers the launch intent with the retry driver instead
        ' of racing the task or dropping the launch. The card keeps showing
        ' "In 0 s" (label clamped below) until the driver arms for real; the
        ' Play-Now double-press fence makes each re-entry this second a
        ' no-op while an intent is in flight.
        OnUpNextPlayNow()
        return
    end if
    m.upNextCountdown = m.upNextCountdown - 1

    ' Update countdown label (S-roku-06: clamp at zero — pre-fix, the busy
    ' retry path re-raced the decrement and rendered negative seconds).
    if m.upNextCardCountdown <> invalid then
        secondsLeft = m.upNextCountdown
        if secondsLeft < 0 then secondsLeft = 0
        m.upNextCardCountdown.text = TranslateWithParams("player_playing_in", { seconds: secondsLeft.toStr() })
    end if

    ' Reschedule for the next second
    StartUpNextTimer()
end sub

' R7.2 [cured S-roku-06 / phlix-roku-050]: Play Now / auto-advance entry.
' Guards run FIRST now — the pre-fix body tore the UI down (timer stop + card
' hide) before every guard, so a failed arm (invalid item, refused id, busy
' task) left the user with a dismissed card and nothing launching. A busy
' shared task now QUEUES the launch intent for the retry driver; the card
' stays up and the countdown keeps its zero-clamped cadence until ArmUpNext-
' Launch (the sole teardown site) really arms.
sub OnUpNextPlayNow()
    if m.upNextItem = invalid then return

    ' Fetch playback info and start the next item
    mediaItemId = UpNextRowId(m.upNextItem)

    ' [RT-093 W16L5] Shape law replaces the old `= ""` probe BEFORE the
    ' custody arming (full note: HomeScene's OnUpNextItemSelected gate);
    ' CHECK102 R1: this is the ONE IsSafeContentId call site in this
    ' component by law — the queue/drain legs inherit this judgment.
    if not IsSafeContentId(mediaItemId) then return

    ' Double-press fence (RT-091 first-arm-owns law, now honest: an intent
    ' already in flight — queued behind a busy task or armed and awaiting
    ' responses — owns the launch; pre-fix, a press landing between the
    ' timer-stop and the busy return would silently re-teardown).
    if m.upNextLaunchWanted or m.pendingUpNextItem <> invalid then return

    if m.apiTask <> invalid and m.apiTask.state = "run" then
        m.upNextLaunchWanted = true
        StartUpNextRetryTimer()
        return
    end if

    ' Fire getItem -> getItemPlaybackInfo -> PlayerScene.Show (same pattern as HomeScene resume)
    ArmUpNextLaunch()
end sub

' R7.2: Handle getItem response for the up-next item.
sub OnUpNextItemResponse(resp as Object)
    if m.pendingUpNextItem = invalid then return

    if not resp.ok or resp.data = invalid then
        ' Launch-chain failure [S-roku-06]: drop custody and every queued
        ' intent — the card was already dismissed at arm time; the user is
        ' left on the finished player and exits as before.
        m.pendingUpNextItem = invalid
        m.upNextChainLeg = ""
        m.upNextLaunchWanted = false
        return
    end if

    item = resp.data
    mediaItemId = UpNextRowId(m.pendingUpNextItem)

    if mediaItemId = "" then
        m.pendingUpNextItem = invalid
        m.upNextChainLeg = ""
        m.upNextLaunchWanted = false
        return
    end if

    ' Fetch playback info [cured S-roku-06 / phlix-roku-006]: the pre-fix
    ' busy return BURNED the chain — Play Now had dismissed the card and a
    ' busy shared task meant nothing ever launched. The hop now rides the
    ' retry driver (DrainUpNextQueue re-arms getItemPlaybackInfo the moment
    ' the task frees; pendingUpNextItem keeps custody meanwhile).
    m.upNextItem = item
    if m.apiTask.state = "run" then
        m.upNextChainLeg = "chain2"
        StartUpNextRetryTimer()
        return
    end if
    m.apiTask.request = { op: "getItemPlaybackInfo", itemId: mediaItemId }
    m.apiTask.control = "run"
end sub

' R7.2: Handle requestClose from the Up Next child scene
sub OnChildRequestClose(event as Object)
    child = event.GetNode()
    if child <> invalid then
        ' Stop any timers and clean up the child scene (S-roku-06: one body).
        StopUpNextCountdownTimer()

        ' Dismiss the up-next card
        if m.upNextCard <> invalid then
            m.upNextCard.visible = false
        end if

        ' Remove the child scene — the observing-parent removal law, unchanged.
        m.top.RemoveChild(child)

        ' S-roku-06 [phlix-roku-029]: bounded depth, honest stack. This scene
        ' is a handoff SHELL when it launched a nested up-next player; once
        ' that chain closes the shell is finished backdrop — register the
        ' retirement so the retry driver fires requestClose from ITS tick
        ' (CHECK27 R2 forbids the close write inside this handler). The chain
        ' then collapses back to the real owner with correct focus in one
        ' beat instead of stacking invisible dead players forever.
        if m.isUpNextHandoffShell then
            m.upNextShellOwedRetire = true
            StartUpNextRetryTimer()
        end if
    end if
end sub

' R7.2: Handle getItemPlaybackInfo response — launch PlayerScene for the up-next item.
sub OnUpNextPlaybackInfoResponse(resp as Object)
    if m.pendingUpNextItem = invalid then return

    if not resp.ok or resp.data = invalid then
        m.pendingUpNextItem = invalid
        return
    end if

    scene = CreateObject("roSGNode", "PlayerScene")
    if scene = invalid then
        m.pendingUpNextItem = invalid
        return
    end if
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")

    mediaItemId = UpNextRowId(m.pendingUpNextItem)

    ' S-roku-06 [phlix-roku-029]: the resume position threaded from the
    ' next-up row — pre-fix a literal 0! restarted every auto-advanced
    ' episode from the top despite the row carrying its position_ticks.
    scene.Show(mediaItemId, {
        item: m.upNextItem
        playbackInfo: resp.data
        resumeSeconds: m.upNextResumeSeconds
    })

    ' S-roku-06: this scene's watch ends HERE — the nested scene carries
    ' playback (and its own up-next chain) from now on. Mark the shell so
    ' it retires itself when the chain closes: bounded nesting depth, one
    ' correct back-press, no stack of invisible finished players.
    m.isUpNextHandoffShell = true

    m.pendingUpNextItem = invalid
end sub

' R7.2 [cured S-roku-06 / phlix-roku-050]: Cancel retires the card AND every
' queued launch intent — the pre-fix body cleared only the display, so a
' launch queued moments earlier still fired after the user said no. The owed
' session completion gets a final drain BEFORE the scene's requestClose tears
' the task node down (Cancel bypasses ClosePlayer; without this the
' completion could burn silently on the last surviving intent).
sub OnUpNextCancel()
    StopUpNextCountdownTimer()

    ' Dismiss the card
    if m.upNextCard <> invalid then
        m.upNextCard.visible = false
    end if

    ' Reset the item and every deferred intent (S-roku-06).
    m.upNextItem = invalid
    m.upNextCardWanted = false
    m.upNextCardShown = false
    m.upNextLaunchWanted = false
    m.upNextChainLeg = ""
    StopUpNextRetryTimer()
    if m.sessionCompleteWanted then DrainUpNextQueue()

    ' R7.2: Return to the origin scene (not home screen) by closing this player.
    m.top.requestClose = true
end sub

' ===================================================================== '
' End R7.2 Next episode autoplay                                   '
' ===================================================================== '

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("backButton")
    if n <> invalid then n.text = Translate("common_back")
    n = m.top.findNode("chapterButton")
    if n <> invalid then n.text = Translate("common_chapters")
    n = m.top.findNode("sleepButton")
    if n <> invalid then n.text = Translate("player_sleep")
    n = m.top.findNode("markerButton")
    if n <> invalid then n.text = Translate("player_marker")
    n = m.top.findNode("markerPanelHeaderLabel")
    if n <> invalid then n.text = Translate("player_marker_title")
    n = m.top.findNode("markerCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
    n = m.top.findNode("syncHeaderLabel")
    if n <> invalid then n.text = Translate("syncplay_title")
    n = m.top.findNode("syncCreateButton")
    if n <> invalid then n.text = Translate("player_create_group")
    n = m.top.findNode("syncLeaveButton")
    if n <> invalid then n.text = Translate("player_leave")
    ' MJ-2: the join-by-code form speaks through the same override path as the
    ' rest of the panel chrome (CHECK25's net; the XML literals are en-fallback).
    n = m.top.findNode("syncJoinCodeButton")
    if n <> invalid then n.text = Translate("syncplay_join_with_code")
    n = m.top.findNode("syncCodeLabel")
    if n <> invalid then n.text = Translate("syncplay_code_label")
    n = m.top.findNode("syncCodeInput")
    if n <> invalid then n.hintText = Translate("syncplay_code_hint")
    n = m.top.findNode("syncCodePasswordLabel")
    if n <> invalid then n.text = Translate("syncplay_password_label")
    n = m.top.findNode("syncCodeJoinButton")
    if n <> invalid then n.text = Translate("syncplay_join")
    n = m.top.findNode("syncCodeCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
    ' [S-roku-36c] the chat composer chrome rides the same override path
    ' (CHECK25's net; the XML literals are en-fallback).
    n = m.top.findNode("syncChatButton")
    if n <> invalid then n.text = Translate("syncplay_send_message")
    n = m.top.findNode("syncChatLabel")
    if n <> invalid then n.text = Translate("syncplay_message_label")
    n = m.top.findNode("syncChatInput")
    if n <> invalid then n.hintText = Translate("syncplay_chat_hint")
    n = m.top.findNode("syncChatSendButton")
    if n <> invalid then n.text = Translate("syncplay_send")
    n = m.top.findNode("syncChatCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
    ' [S-roku-049] the crown picker chrome rides the same override path
    ' (CHECK25's net; the XML literals are en-fallback).
    n = m.top.findNode("syncCrownButton")
    if n <> invalid then n.text = Translate("player_sync_crown_button")
    n = m.top.findNode("syncCrownPickLabel")
    if n <> invalid then n.text = Translate("player_sync_crown_hint")
    n = m.top.findNode("syncCrownNextButton")
    if n <> invalid then n.text = Translate("common_next")
    n = m.top.findNode("syncCrownConfirmButton")
    if n <> invalid then n.text = Translate("common_confirm")
    n = m.top.findNode("syncCrownCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
    n = m.top.findNode("qualityHeaderLabel")
    if n <> invalid then n.text = Translate("player_video_quality")
    n = m.top.findNode("settingsHeaderLabel")
    if n <> invalid then n.text = Translate("common_settings")
    n = m.top.findNode("trackListTitle")
    if n <> invalid then n.text = Translate("player_select_track")
    n = m.top.findNode("trackListBackButton")
    if n <> invalid then n.text = Translate("common_back")
    n = m.top.findNode("sleepTimerHeaderLabel")
    if n <> invalid then n.text = Translate("player_sleep_timer")
    n = m.top.findNode("sleepTimerCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
    n = m.top.findNode("pipExitButton")
    if n <> invalid then n.text = Translate("common_exit")
    n = m.top.findNode("playbackErrorHeaderLabel")
    if n <> invalid then n.text = Translate("player_playback_error")
    n = m.top.findNode("errorOkButton")
    if n <> invalid then n.text = Translate("common_ok")
    n = m.top.findNode("upNextCardCountdown")
    if n <> invalid then n.text = Translate("player_up_next_in")
    n = m.top.findNode("upNextPlayButton")
    if n <> invalid then n.text = Translate("common_play")
    n = m.top.findNode("upNextCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
    ' [S-roku-032 phlix-roku-036] the schedule-unlock ceremony chrome rides
    ' the same override path (CHECK25's net; the XML literals are en-fallback).
    ' The Verify / PIN-entry literals reuse the shipped profiles rows rather
    ' than minting ceremony twins - the same wire, the same words.
    n = m.top.findNode("unlockPromptLabel")
    if n <> invalid then n.text = Translate("player_unlock_prompt")
    n = m.top.findNode("unlockPinInput")
    if n <> invalid then n.hintText = Translate("profiles_pin_hint")
    n = m.top.findNode("unlockVerifyButton")
    if n <> invalid then n.text = Translate("profiles_verify")
    n = m.top.findNode("unlockCancelButton")
    if n <> invalid then n.text = Translate("common_cancel")
end sub
