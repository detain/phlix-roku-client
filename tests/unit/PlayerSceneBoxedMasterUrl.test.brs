' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneBoxedMasterUrl.test.brs

' ===============================================================
' S-roku-001 [phlix-roku-001] CRITICAL - the PlayHls pair must
' accept the BOXED roString spelling of the master url (RT-092
' law). components/PlayerScene.brs rides the EXTRA_SOURCES door
' (fourteenth PlayerScene door entry, one-component-per-suite law;
' the S-roku-27 ProgressBaseline, S-roku-56 SessionClassification,
' S-roku-07 FinalizeOrder, S-roku-12 Trickplay, S-roku-06 UpNext,
' S-roku-36b/c SyncPlay, S-roku-018 QualitySwitchGuard, S-roku-019
' DurationGuard, S-roku-023 ChapterBelt, S-roku-051
' TranscodePollExit, S-roku-002 UpNextStopCustody and S-roku-049
' CrownPicker suites own the other thirteen entries - this file
' never touches them).
'
' The bug class: the transcode lane's master url crosses the
' ApiTask boundary into the scene, and JSON-parsed wire strings
' arrive BOXED - the device spells their type() "roString" (the
' headless interpreter boxes hand-built strings "String", the
' DeviceSessionsLaws note). CaptureVariants already admits both
' spellings into m.masterUrl (the RT-092 pair law, the same one
' ApiClient.parseVariants and IsImageUrlAdmissible state in their
' comments), but PlayHlsUrlRefused - the single admission gate
' every HLS-lane url passes - tested only `type(url) <> "String"`.
' So the device's own shape was REFUSED at the Video boundary:
' the transcode-ready lane opened the no-stream dialog, whose
' Retry IS OnTranscodeNoStreamRetry -> PlayPreferredOrMaster ->
' the SAME boxed url -> refused again. The finding's loop: a
' dialog that can never be retried out of, on every transcode
' that completes on a device.
'
' The cure widens the gate to the pair spelling - `type(url) <>
' "String" and type(url) <> "roString"` - and nothing else: every
' use below the gate (the "" compare, IsStreamUrlAdmissible,
' LCase/Left) unboxes at its typed 'as String' boundary exactly as
' the device does (probe-measured on brs 0.45: a boxed roString
' answers type() "roString" while held, "String" inside an
' as-String formal, and compares equal to its native spelling —
' and the gate's own `url as Object` formal boxes even a native
' hand-built string, probe-measured, so this is precisely where
' the two spellings meet on both engines).
'
' Observation seams (brs-safe per the measured gap families):
'   - the refusal leg posts the no-stream dialog on m.top; seeding
'     m.top invalid makes ShowErrorDialog return at its
'     `scene = invalid` guard, so the base-red legs run to
'     completion off-device (the S-roku-018 QualitySwitchGuard
'     posture). The refusal dialog's copy rides PlayerCopyText
'     (the S-roku-57 seam), answered from the seeded override map.
'   - the play leg's seam is the state PlayHls writes on success:
'     videoPlayer.content (the built ContentNode - brs 0.45 mocks
'     generic content nodes well enough to drive property get/set,
'     the runner header), videoPlayer.control "play" and
'     isPlaying true. A refusal writes none of them.
'   - MEASURED brs mock gap (this commit, probe): a mock node field
'     write silently DROPS a boxed roString value, and the gate's own
'     `url as Object` formal BOXES every caller's string (probe: a
'     native literal reads type() "roString" inside it) — so under
'     the harness `stream.url = url` is a boxed write whatever the
'     caller spelled, and the ContentNode url read-back answers the
'     device default "" for BOTH spellings. That is harness-only: the
'     device coerces an roString into a String field (the same write
'     the base code already performed for whatever survived its gate).
'     No lift is available headlessly either — `boxed + ""` faults
'     ('left.concat is not a function', measured) and TextOrEmpty's
'     `as String` return aborts on a genuinely boxed value (measured,
'     the typed-return wall the EXCLUDED_TESTS family documents
'     estate-wide). So the byte-identical url custody stays
'     device-only, and what these legs convict is the play state the
'     finding is about: control "play", isPlaying true, the attached
'     ContentNode and its streamformat — none of which a refusal
'     writes. (The same boxing is why base failed EVERY PlayHls call
'     headlessly while on device it refused exactly the JSON-boxed
'     wire shapes — the transcode lane's master url.)
'   - the door-file walker indexes source/ only, so the names the
'     PlayerScene legs reach are seeded into the load set by
'     naming them here (the ShowErrorDialog/GetToastManager
'     idiom). GetServerUrl answers "" on the clean registry
'     (a String, never invalid - no typed-formal wall), and
'     GetStorage/GetApiClient bind through it.
' ===============================================================

sub seedBoxedMasterLane(g as Object)
    ' HLS-lane state: a transcode answered ready and the scene is about to
    ' hand the master url to the Video node. The seed mirrors the
    ' QualitySwitchGuard posture for the refusal dialog (invalid root +
    ' PlayerCopyText map) and adds the members the PLAY leg writes.
    g.itemId = "media-uuid-s001"
    g.isPlaying = false
    g.subtitleTracks = []
    g.titleLabel = invalid
    g.item = invalid
    g.videoPlayer = { control: "" }
    ' Refusal-dialog seam (base-red legs take this path): PlayerCopyText
    ' answers the four catalog keys without the LoadLocaleStrings
    ' function-object read (brs crash family), and m.top invalid
    ' neutralises the dialog post itself.
    g.playerWarningCopy = { common_error: "Error", player_err_transcode_no_stream: "Couldn't get this video ready to play.", common_retry: "Retry", common_cancel: "Cancel" }
    ' Load-set seeds: the walker indexes source/ only and does not chase
    ' the door file's outbound refs, so name the functions the legs reach.
    ShowErrorDialog(invalid, "", "")
    GetServerUrl()
    GetStorage().get("server_url")
    GetApiClient()
    g.top = invalid
end sub

function boxedWireString(s as String) as Object
    ' The device shape, built explicitly because the harness boxes
    ' hand-built strings "String" (the divergence the header names):
    ' CreateObject("roString") + SetString answers type() = "roString"
    ' under brs 0.45 (probe-measured), exactly what a JSON-parsed wire
    ' string crossing the ApiTask boundary is on hardware.
    b = CreateObject("roString")
    b.SetString(s)
    return b
end function

sub TestPlayHlsAcceptsBoxedRoStringMasterUrl()
    ' THE CURE, core leg: a boxed roString master url - the device's
    ' every-day shape after the task boundary - must reach the Video
    ' node. RED AT BASE: PlayHlsUrlRefused's single-spelling type gate
    ' refuses it ("[RT-002] refusing non-string transcode stream URL"),
    ' the dialog leg runs and none of the play-state writes happen.
    g = GetGlobalAA()
    seedBoxedMasterLane(g)
    PlayHls(boxedWireString("https://phlix.example/api/v1/transcode/job-1/master.m3u8"))
    assertTrue(g.isPlaying, "a boxed roString master url must play, not be refused")
    assertEqual(g.videoPlayer.control, "play", "the boxed url reaches the Video node")
    assertTrue(g.videoPlayer.content <> invalid, "the HLS ContentNode was built")
    assertEqual(g.videoPlayer.content.streamformat, "hls", "the HLS lane is unchanged")
    print "TestPlayHlsAcceptsBoxedRoStringMasterUrl passed"
end sub

sub TestTaskPayloadBoxedMasterPlaysEndToEnd()
    ' THE DEVICE FLOW: CaptureVariants stores the boxed master_url from
    ' the task payload (its own gate already admits it - the pair half
    ' that was right), and the preference lane hands that stored value
    ' to PlayHls. RED AT BASE: the store succeeds, PlayHls refuses what
    ' CaptureVariants admitted - the pair disagreed, and the transcode
    ' lane could never play on hardware.
    g = GetGlobalAA()
    seedBoxedMasterLane(g)
    CaptureVariants({ master_url: boxedWireString("https://phlix.example/api/v1/transcode/job-2/master.m3u8") })
    assertEqual(g.masterUrl, "https://phlix.example/api/v1/transcode/job-2/master.m3u8", "CaptureVariants admits the boxed spelling")
    PlayPreferredOrMaster()
    assertTrue(g.isPlaying, "the stored boxed master must play through the preference lane")
    assertEqual(g.videoPlayer.control, "play", "the Video node gets the stored boxed url")
    print "TestTaskPayloadBoxedMasterPlaysEndToEnd passed"
end sub

sub TestNoStreamRetryWithBoxedMasterPlaysLoopGone()
    ' THE ACCEPTANCE, crown leg: the finding's loop was the dialog
    ' itself - OnTranscodeNoStreamRetry IS PlayPreferredOrMaster, so
    ' base's Retry replayed the SAME boxed url into the SAME refusal,
    ' forever. At the cure the retry plays and the dialog never
    ' re-arms; the cancel arm (index 1) stays inert either way.
    ' RED AT BASE: the retry re-refuses - isPlaying never flips.
    g = GetGlobalAA()
    seedBoxedMasterLane(g)
    CaptureVariants({ master_url: boxedWireString("https://phlix.example/api/v1/transcode/job-3/master.m3u8") })
    OnTranscodeNoStreamRetry(0)
    assertTrue(g.isPlaying, "the no-stream Retry must play the boxed master, not re-open the dialog")
    assertEqual(g.videoPlayer.control, "play", "the retry lands content on the Video node")
    ' The cancel arm takes no replay: a dialog answer other than Retry
    ' never touches playback (fresh player state, then index 1).
    g.isPlaying = false
    g.videoPlayer = { control: "" }
    OnTranscodeNoStreamRetry(1)
    assertTrue(g.isPlaying = false, "the cancel arm never replays")
    assertEqual(g.videoPlayer.control, "", "the cancel arm leaves the Video node untouched")
    print "TestNoStreamRetryWithBoxedMasterPlaysLoopGone passed"
end sub

sub TestPlayHlsStillPlaysNativeStringMasterUrl()
    ' NO-REGRESSION: the hand-built spelling still plays. Measured
    ' RED AT BASE TOO, and that is the finding's own breadth: brs
    ' boxes even a native string at the gate's `as Object` formal
    ' (probe-measured), so the base gate refused EVERY PlayHls caller
    ' headlessly — and on device it refused the JSON-boxed wire shape
    ' the transcode lane actually carries. At the cure both spellings
    ' pass the gate.
    g = GetGlobalAA()
    seedBoxedMasterLane(g)
    PlayHls("https://phlix.example/api/v1/transcode/job-4/master.m3u8")
    assertTrue(g.isPlaying, "the native String spelling still plays")
    assertEqual(g.videoPlayer.control, "play", "the native spelling still reaches the Video node")
    assertTrue(g.videoPlayer.content <> invalid, "the ContentNode is attached for the native spelling")
    assertEqual(g.videoPlayer.content.streamformat, "hls", "the HLS lane is unchanged")
    print "TestPlayHlsStillPlaysNativeStringMasterUrl passed"
end sub

sub TestPlayHlsStillRefusesNonStringShapes()
    ' THE TEETH: the cure widens the gate from ONE String spelling to
    ' TWO, not to everything. invalid, an Integer and an
    ' roAssociativeArray are wire-junk shapes the gate exists to
    ' refuse and must never reach the Video node, and the widened
    ' spelling must STILL meet the empty-string arm — a boxed "" is
    ' refused by value compare (probe-measured: `boxedEmpty = ""` is
    ' true under brs, as on device). Green at base and
    ' cure; a cure that simply DELETED the gate reddens this leg (the
    ' AA/Integer would sail into the String operations below it).
    g = GetGlobalAA()
    seedBoxedMasterLane(g)
    PlayHls(invalid)
    PlayHls(42)
    PlayHls({ url: "https://phlix.example/api/v1/transcode/job-5/master.m3u8" })
    PlayHls(boxedWireString(""))
    assertTrue(g.isPlaying = false, "a non-string wire shape must never play")
    assertEqual(g.videoPlayer.control, "", "the Video node stays untouched behind the gate")
    assertEqual(g.videoPlayer.content, invalid, "no ContentNode is ever built for a refused shape")
    print "TestPlayHlsStillRefusesNonStringShapes passed"
end sub
