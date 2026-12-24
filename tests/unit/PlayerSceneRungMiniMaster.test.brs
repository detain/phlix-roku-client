' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlayerSceneRungMiniMaster.test.brs

' ===============================================================
' S-roku-003 [phlix-roku-003] HIGH - the pinned-quality load
' must consume the rung's MINI-MASTER index (playlist_url), not
' the bare rung playlist (server law:
' phlix-server TranscodeManager::getJobVariants advertises both;
' TranscodeController::signVariantUrls signs each VERBATIM).
' components/PlayerScene.brs rides the EXTRA_SOURCES door
' (fifteenth PlayerScene door entry, one-component-per-suite law;
' the S-roku-27 ProgressBaseline, S-roku-56 SessionClassification,
' S-roku-07 FinalizeOrder, S-roku-12 Trickplay, S-roku-06 UpNext,
' S-roku-36b/c SyncPlay, S-roku-018 QualitySwitchGuard, S-roku-019
' DurationGuard, S-roku-023 ChapterBelt, S-roku-051
' TranscodePollExit, S-roku-002 UpNextStopCustody, S-roku-049
' CrownPicker and S-roku-001 BoxedMasterUrl suites own the other
' fourteen entries - this file never touches them).
'
' The bug class (finding roku-003): the server encodes every
' multi-audio rung `-an` - video-only - and the audio renditions
' live ONLY in the mini-master index's EXT-X-MEDIA group. The
' picker's load site selected v.url, the bare rung, so a pinned
' quality played SILENT: the audio-drop class the ui cured at
' v0.99.20 era, re-opened on Roku. The Auto path (master_url,
' native ABR) is unaffected - the master always carries the group.
'
' The cure: parseVariants (ApiClient) maps playlist_url alongside
' url - the advertised value VERBATIM (pair-accepted per RT-092),
' path-scoped-derived for a server predating the advertisement
' (DeriveRungMiniMasterUrl; the 2026-11-06 incident law is that a
' signed URL is never re-derived by query-string surgery, and this
' derivation edits only the path left of "?"). FindVariantUrl -
' the single selection point both PlayPreferredOrMaster and
' OnQualitySelected load through - prefers the non-empty
' playlist_url and falls back to the bare url only when absent.
'
' Observation seams (brs-safe per the measured gap families):
'   - m.variants under the door is GetGlobalAA().variants (the
'     module-scope m idiom the BoxedMasterUrl suite proves), so
'     the legs seed the ladder directly or drive it end-to-end
'     through CaptureVariants, and convict FindVariantUrl's exact
'     returned bytes - the URL custody the finding is about.
'   - the device's JSON-boxed spelling is built explicitly with
'     CreateObject("roString")+SetString (type() "roString" under
'     brs 0.45, probe-measured at S-roku-001) - the shape a wire
'     string crossing the ApiTask boundary carries on hardware.
'   - the Auto no-regression leg observes the play state PlayHls
'     writes (control "play", isPlaying, streamformat "hls") with
'     the QualitySwitchGuard refusal-dialog neutralisation (m.top
'     invalid + PlayerCopyText map), the BoxedMasterUrl posture.
' ===============================================================

sub seedRungMiniMasterLane(g as Object)
    ' HLS-lane state: a ready transcode, a ladder captured, the scene
    ' about to hand a resolved url to the Video node. Mirrors the
    ' BoxedMasterUrl seed; the refusal-dialog neutralisation only the
    ' Auto leg's failure arms could ever need.
    g.itemId = "media-uuid-s003"
    g.isPlaying = false
    g.subtitleTracks = []
    g.titleLabel = invalid
    g.item = invalid
    g.videoPlayer = { control: "" }
    g.playerWarningCopy = { common_error: "Error", player_err_transcode_no_stream: "Couldn't get this video ready to play.", common_retry: "Retry", common_cancel: "Cancel" }
    ' Load-set seeds: the walker indexes source/ only and does not chase
    ' the door file's outbound refs, so name the functions the legs reach.
    ShowErrorDialog(invalid, "", "")
    GetServerUrl()
    GetStorage().get("server_url")
    GetApiClient()
    g.top = invalid
end sub

function boxedWireStringR3(s as String) as Object
    ' The device shape: CreateObject("roString") + SetString answers
    ' type() "roString" under brs 0.45 (S-roku-001 probe) - what a
    ' JSON-parsed wire string crossing the ApiTask boundary is on
    ' hardware.
    b = CreateObject("roString")
    b.SetString(s)
    return b
end function

sub TestPinnedRungSelectsMiniMasterVerbatim()
    ' THE CURE, core leg: a rung carrying both urls must resolve to the
    ' advertised playlist_url, BYTE-IDENTICAL including its signature
    ' query (VERBATIM law - the client never re-signs, never edits).
    ' RED AT BASE: FindVariantUrl returned v.url, the bare -an rung -
    ' silent playback on every multi-audio title at a pinned quality.
    g = GetGlobalAA()
    seedRungMiniMasterLane(g)
    g.variants = [
        { id: "1080p", label: "1080p", url: "/hls/j3/media_v1080p.m3u8?sig=a", playlist_url: "/hls/j3/media_v1080p_master.m3u8?sig=b" }
        { id: "720p", label: "720p", url: "/hls/j3/media_v720p.m3u8?sig=c", playlist_url: "/hls/j3/media_v720p_master.m3u8?sig=d" }
    ]
    assertEqual(FindVariantUrl("1080p"), "/hls/j3/media_v1080p_master.m3u8?sig=b", "the pinned rung loads the mini-master index, not the bare video-only rung")
    assertEqual(FindVariantUrl("720p"), "/hls/j3/media_v720p_master.m3u8?sig=d", "every rung resolves to its own index, verbatim")
    print "TestPinnedRungSelectsMiniMasterVerbatim passed"
end sub

sub TestBareRungStillSelectedWhenIndexAbsent()
    ' FALLBACK: playlist_url is consulted first, and the bare url stays
    ' the documented last resort when the index is absent or empty (a
    ' rung the picker seeded before any parse, or a server whose entry
    ' carries neither an advertised nor derivable index). Green at base
    ' and cure - the leg exists so the preference cannot DELETE the
    ' fallback path.
    g = GetGlobalAA()
    seedRungMiniMasterLane(g)
    g.variants = [
        { id: "480p", label: "480p", url: "/hls/j4/media_v480p.m3u8?sig=e", playlist_url: "" }
        { id: "240p", label: "240p", url: "/hls/j4/media_v240p.m3u8?sig=f" }
    ]
    assertEqual(FindVariantUrl("480p"), "/hls/j4/media_v480p.m3u8?sig=e", "an empty playlist_url falls back to the bare url")
    assertEqual(FindVariantUrl("240p"), "/hls/j4/media_v240p.m3u8?sig=f", "a rung without the key falls back to the bare url")
    print "TestBareRungStillSelectedWhenIndexAbsent passed"
end sub

sub TestBoxedWireLadderCarriesMiniMasterIntoTheLadder()
    ' THE DEVICE FLOW + AUDIO-PRESENCE PROOF: the wire shape arrives
    ' JSON-boxed (type() "roString" on hardware for every field - the
    ' RT-092 class). CaptureVariants stores it through parseVariants
    ' (pair-accept both spellings) and the stored rung must carry the
    ' index file - the ONLY rung document that announces the audio
    ' renditions (the bare rung is encoded -an, so "index captured" IS
    ' the audio-presence proof; the group lines exist nowhere else).
    ' Convicted at the parse boundary, not through FindVariantUrl:
    ' brs 0.45 aborts a boxed value returned from an 'as String'
    ' function (the measured typed-return wall the EXCLUDED_TESTS
    ' family documents estate-wide; the device coerces). The
    ' selection legs above drive the same custody with the native
    ' spelling. RED AT BASE: parseVariants mapped url only - the
    ' stored rung had no playlist_url at all (invalid).
    g = GetGlobalAA()
    seedRungMiniMasterLane(g)
    CaptureVariants({
        master_url: "/hls/j5/master.m3u8?sig=m"
        variants: [
            { id: boxedWireStringR3("original"), label: boxedWireStringR3("Original (1080p)"), url: boxedWireStringR3("/hls/j5/media_voriginal.m3u8?sig=g"), playlist_url: boxedWireStringR3("/hls/j5/media_voriginal_master.m3u8?sig=h") }
        ]
    })
    assertEqual(g.variants.Count(), 1, "the boxed ladder is captured (RT-092 pair-accept at the parse)")
    assertEqual(g.variants[0].playlist_url, "/hls/j5/media_voriginal_master.m3u8?sig=h", "the boxed playlist_url is stored VERBATIM - the audio-carrying mini-master reaches the ladder")
    print "TestBoxedWireLadderCarriesMiniMasterIntoTheLadder passed"
end sub

sub TestOldServerLadderDerivesIndexPathScoped()
    ' THE WIRE NOTE (old servers): a server predating the playlist_url
    ' advertisement still writes the index beside every rung
    ' (writeVodPlaylists "always emits" it; a missing playlist
    ' self-heals via HlsController -> ensurePlaylistRegenerated), so
    ' the load resolves to the PATH-SCOPED derivation - "_master"
    ' appended to the path BEFORE the query, the signed query riding
    ' byte-identical (the signature is minted per /hls/{job} prefix).
    ' This is also the 2026-11-06 incident teeth: the derivation must
    ' never produce "...m3u8?sig=X_master.m3u8" (append AFTER the
    ' query), which 404'd every pinned-quality pick. RED AT BASE: no
    ' derivation existed; the selection returned the bare rung.
    g = GetGlobalAA()
    seedRungMiniMasterLane(g)
    CaptureVariants({
        master_url: "/hls/j6/master.m3u8?sig=m"
        variants: [
            { id: "720p", label: "720p", url: "/hls/j6/media_v720p.m3u8?sig=k" }
        ]
    })
    assertEqual(g.variants.Count(), 1, "the old-server ladder is captured")
    assertEqual(FindVariantUrl("720p"), "/hls/j6/media_v720p_master.m3u8?sig=k", "the index is named path-scoped, the signature query untouched")
    print "TestOldServerLadderDerivesIndexPathScoped passed"
end sub

sub TestAutoPathStillPlaysMaster()
    ' NO-REGRESSION (the finding names it): Auto - preference unset -
    ' plays the multi-variant master (native ABR, which always carries
    ' the audio group), never a rung index. Green at base and cure.
    g = GetGlobalAA()
    seedRungMiniMasterLane(g)
    g.masterUrl = "https://phlix.example/hls/j7/master.m3u8?sig=m"
    g.variants = [
        { id: "1080p", label: "1080p", url: "/hls/j7/media_v1080p.m3u8?sig=a", playlist_url: "/hls/j7/media_v1080p_master.m3u8?sig=b" }
    ]
    PlayPreferredOrMaster()
    assertTrue(g.isPlaying, "Auto still plays - the master lane is untouched by the mini-master law")
    assertEqual(g.videoPlayer.control, "play", "the Video node gets the master")
    assertEqual(g.videoPlayer.content.streamformat, "hls", "the HLS lane is unchanged")
    print "TestAutoPathStillPlaysMaster passed"
end sub
