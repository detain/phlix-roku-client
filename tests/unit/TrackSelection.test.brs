' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/TrackSelection.test.brs

' ROK-S2: persist-only-if-applied for OnAudioTrackSelected /
' OnSubtitleTrackSelected. Both scene subs persist the preference only when the
' pure node-wins matchers below answer a non-empty key; an id the Video node
' does not list answers "" and so is never applied nor stored. The matchers
' live in source/lib/Utilities.brs so this headless suite can drive them
' without a PlayerScene (brs cannot run Translate/function-object state).

sub TestNodeAudioTrackKeyMatch()
    tracks = [
        { id: 1, Track: "t1", Name: "English" },
        { id: "2", Track: "t2", Name: "French" },
    ]
    assertEqual(NodeAudioTrackKey(tracks, "1"), "t1")
    assertEqual(NodeAudioTrackKey(tracks, "2"), "t2")
    print "TestNodeAudioTrackKeyMatch passed"
end sub

sub TestNodeAudioTrackKeyUnmatchedIsNotApplied()
    tracks = [{ id: 1, Track: "t1" }]
    ' Unlisted id: "" => audioApplied stays false => preference NOT persisted.
    assertEqual(NodeAudioTrackKey(tracks, "99"), "")
    ' Matched entry lacking a Track key: also not applicable.
    assertEqual(NodeAudioTrackKey([{ id: 5 }], "5"), "")
    assertEqual(NodeAudioTrackKey([], "1"), "")
    assertEqual(NodeAudioTrackKey([invalid, { id: 1, Track: "t1" }], "1"), "t1")
    print "TestNodeAudioTrackKeyUnmatchedIsNotApplied passed"
end sub

sub TestNodeSubtitleTrackNameMatch()
    tracks = [
        { id: 3, TrackName: "eng" },
        { id: "4", name: "French" },
        { id: 5, language: "deu" },
    ]
    assertEqual(NodeSubtitleTrackName(tracks, "3"), "eng")
    assertEqual(NodeSubtitleTrackName(tracks, "4"), "French")
    assertEqual(NodeSubtitleTrackName(tracks, "5"), "deu")
    print "TestNodeSubtitleTrackNameMatch passed"
end sub

sub TestNodeSubtitleTrackNameUnmatchedIsNotApplied()
    tracks = [{ id: 3, TrackName: "eng" }]
    assertEqual(NodeSubtitleTrackName(tracks, "42"), "")
    assertEqual(NodeSubtitleTrackName([{ id: 3 }], "3"), "")
    assertEqual(NodeSubtitleTrackName([], "3"), "")
    print "TestNodeSubtitleTrackNameUnmatchedIsNotApplied passed"
end sub

' =============================================
' [S-roku-42, phlix-roku-039/-045] Sidecar subtitle leaves
' =============================================

' The sidecar builder: entries must carry a usable url string that passes
' IsStreamUrlAdmissible (root-relative always; https origins refuse
' cleartext targets; originless junk refused), and AbsolutizeStreamUrl
' joins root-relative urls onto the server origin. The signed query
' (?exp&sig) rides untouched — that IS the credential. name/id are the
' stringified server id for the selection round-trip; language copies
' through only when a string. One hostile entry drops alone.
sub TestSidecarSubtitleTrackListAdmissibleOnly()
    origin = "https://honeypot.example:8096"
    tracks = [
        { id: "uuid-1", url: "/api/v1/media/7/subtitles/external/uuid-1?exp=1700000000&sig=abc", language: "eng" },
        { id: 42, url: "https://other.example/sub.vtt" },
        { id: "clear", url: "http://cleartext.example/sub.vtt" },
        { id: "nourl", language: "eng" },
        { id: "notstr", url: 99 },
        "not-an-aa",
        invalid
    ]
    got = SidecarSubtitleTrackList(tracks, origin)
    assertEqual(got.Count(), 2)
    assertEqual(got[0].url, "https://honeypot.example:8096/api/v1/media/7/subtitles/external/uuid-1?exp=1700000000&sig=abc")
    assertEqual(got[0].language, "eng")
    assertEqual(got[0].name, "uuid-1")
    assertEqual(got[0].id, "uuid-1")
    assertEqual(got[1].url, "https://other.example/sub.vtt")
    assertFalse(got[1].DoesExist("language"))
    ' Numeric id stringifies to the selection key (TrackStringifyId law).
    assertEqual(got[1].name, "42")

    ' Cleartext origin keeps cleartext sidecars (dev-box http server).
    got2 = SidecarSubtitleTrackList([{ id: "x", url: "/s.vtt" }], "http://192.168.1.5:8096")
    assertEqual(got2.Count(), 1)
    assertEqual(got2[0].url, "http://192.168.1.5:8096/s.vtt")

    ' invalid / non-array inputs produce an empty list, never a throw.
    assertEqual(SidecarSubtitleTrackList(invalid, origin).Count(), 0)
    assertEqual(SidecarSubtitleTrackList("nope", origin).Count(), 0)
    print "TestSidecarSubtitleTrackListAdmissibleOnly passed"
end sub

' The sidecar-side selection matcher: attached tracks report our `name`
' (TrackName or name) — exact equality against the row id; misses return
' "" so the caller keeps its honest unavailable path.
sub TestNodeSidecarTrackNameMatchesAttachedNames()
    nodeTracks = [{ TrackName: "uuid-1", Language: "eng" }, { name: "uuid-2" }]
    assertEqual(NodeSidecarTrackName(nodeTracks, "uuid-1"), "uuid-1")
    assertEqual(NodeSidecarTrackName(nodeTracks, "uuid-2"), "uuid-2")
    assertEqual(NodeSidecarTrackName(nodeTracks, "absent"), "")
    assertEqual(NodeSidecarTrackName(invalid, "uuid-1"), "")
    print "TestNodeSidecarTrackNameMatchesAttachedNames passed"
end sub

' The search row sentinel: a fixed delimiter-free token that can never
' collide with a server subtitle id (UUIDs) and is dispatched before any
' persistence in the selection path.
sub TestSubtitleSearchRowIdSentinel()
    assertEqual(SubtitleSearchRowId(), "subtitle-search")
    print "TestSubtitleSearchRowIdSentinel passed"
end sub

' Device locale -> the ISO-639 region-less codes the server search takes.
' One code (the device speaks one UI language); separators _ and -;
' anything unusable falls back to "en" (the platform fallback), never an
' empty query.
sub TestSubtitleSearchLanguagesFromLocale()
    assertEqual(SubtitleSearchLanguagesFromLocale("en_US")[0], "en")
    assertEqual(SubtitleSearchLanguagesFromLocale("ja_JP")[0], "ja")
    assertEqual(SubtitleSearchLanguagesFromLocale("de-DE")[0], "de")
    assertEqual(SubtitleSearchLanguagesFromLocale("und")[0], "und")
    assertEqual(SubtitleSearchLanguagesFromLocale(invalid)[0], "en")
    assertEqual(SubtitleSearchLanguagesFromLocale("")[0], "en")
    assertEqual(SubtitleSearchLanguagesFromLocale(42)[0], "en")
    assertEqual(SubtitleSearchLanguagesFromLocale("_US")[0], "en")
    print "TestSubtitleSearchLanguagesFromLocale passed"
end sub

' Candidate caption ladder (server shapeCandidate): releaseName (+ "
' (language)"), else language, else provider, else "" — headless-pure,
' NO Translate/TrackLanguageLabel dependency (the caller localizes the
' empty arm). Non-AA input returns "".
sub TestSubtitleCandidateCaptionLadder()
    assertEqual(SubtitleCandidateCaption({ releaseName: "Big.Buck.Bunny.1080p", language: "eng" }), "Big.Buck.Bunny.1080p (eng)")
    assertEqual(SubtitleCandidateCaption({ releaseName: "Only.Name" }), "Only.Name")
    assertEqual(SubtitleCandidateCaption({ language: "por" }), "por")
    assertEqual(SubtitleCandidateCaption({ provider: "opensubtitles" }), "opensubtitles")
    assertEqual(SubtitleCandidateCaption({ releaseName: "", language: "" }), "")
    assertEqual(SubtitleCandidateCaption({}), "")
    assertEqual(SubtitleCandidateCaption(invalid), "")
    assertEqual(SubtitleCandidateCaption("not-an-aa"), "")
    print "TestSubtitleCandidateCaptionLadder passed"
end sub
