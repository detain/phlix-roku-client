' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/RemoteKeys.test.brs

' ============================================================================
' RemoteKeys.test.brs — headless pins for components/RemoteKeys.brs
' (S-roku-55 r1, issue 3). The subject lives in components/, which the runner's
' symbol index does not scan; it rides the DetailSceneYear/PhlixApp door
' precedent via EXTRA_SOURCES in tests/scripts/run-headless-unit.mjs.
'
' Pinned law:
'  * the four documented legacy transport aliases fold to their current arms
'    (rev->rewind, fwd->fastforward, instantreplay->replay, playpause->play);
'  * unlisted keys pass through UNTOUCHED (normalization never invents a key);
'  * the empty-string guard returns the raw value;
'  * BrightScript `=` is CASE-SENSITIVE: a mixed-case spelling is not an alias
'    any documented firmware/ECP path emits, so it passes through verbatim.
'    This convicts any re-drift of the docblock that used to claim `=` was
'    case-insensitive (components/RemoteKeys.brs r1 cure note).
' ============================================================================

sub TestRemoteKeysRevFoldsToRewind()
    assertEqual(NormalizeTransportKeyAlias("rev"), "rewind", "rev folds to rewind")
    print "TestRemoteKeysRevFoldsToRewind passed"
end sub

sub TestRemoteKeysFwdFoldsToFastforward()
    assertEqual(NormalizeTransportKeyAlias("fwd"), "fastforward", "fwd folds to fastforward")
    print "TestRemoteKeysFwdFoldsToFastforward passed"
end sub

sub TestRemoteKeysInstantReplayFoldsToReplay()
    assertEqual(NormalizeTransportKeyAlias("instantreplay"), "replay", "instantreplay folds to replay")
    print "TestRemoteKeysInstantReplayFoldsToReplay passed"
end sub

sub TestRemoteKeysPlayPauseFoldsToPlay()
    assertEqual(NormalizeTransportKeyAlias("playpause"), "play", "playpause folds to play")
    print "TestRemoteKeysPlayPauseFoldsToPlay passed"
end sub

sub TestRemoteKeysUnlistedKeysPassThrough()
    assertEqual(NormalizeTransportKeyAlias("stop"), "stop", "stop passes through")
    assertEqual(NormalizeTransportKeyAlias("advance"), "advance", "advance passes through")
    assertEqual(NormalizeTransportKeyAlias("repeat"), "repeat", "repeat passes through")
    assertEqual(NormalizeTransportKeyAlias("OK"), "OK", "OK passes through verbatim")
    print "TestRemoteKeysUnlistedKeysPassThrough passed"
end sub

sub TestRemoteKeysEmptyStringGuard()
    assertEqual(NormalizeTransportKeyAlias(""), "", "empty string returns the raw value")
    print "TestRemoteKeysEmptyStringGuard passed"
end sub

sub TestRemoteKeysComparisonIsCaseSensitive()
    ' The r1 truth: `=` is case-SENSITIVE (the case-insensitive operator is
    ' `like`), and the map is intentionally lowercase-keyed. Mixed-case is not
    ' an alias any documented firmware/ECP path emits - it passes through.
    assertEqual(NormalizeTransportKeyAlias("REV"), "REV", "REV is NOT folded (case-sensitive law)")
    assertEqual(NormalizeTransportKeyAlias("PlayPause"), "PlayPause", "PlayPause is NOT folded (case-sensitive law)")
    print "TestRemoteKeysComparisonIsCaseSensitive passed"
end sub
