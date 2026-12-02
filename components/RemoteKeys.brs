' S-roku-55 [phlix-roku-057]: one canonical map from the legacy alias spellings
' Roku firmware and the ECP keypress path dispatch for the transport buttons
' onto the current RSG key names the scene handlers actually arm.
'
' Why this exists (the finding): the scenes' OnKeyEvent arms match the current
' RSG set (play, pause, rewind, fastforward, replay — docs/certification.md
' row 3.1: "the arm keys are the current RSG set ... 'instantreplay' is the
' legacy SDK-era key string"). Older dispatch paths still deliver the SDK-era
' alias strings for the SAME buttons, and the ECP keypress family documented in
' docs/debugging.md (`/keypress/play` — lowercase heritage names) rides those
' generations. Before this file, a device or ECP client that delivered an alias
' fell through every arm: the button silently did nothing, and the mismatch was
' invisible from the host.
'
' The map is deliberately ONE-WAY (alias -> current arm name) and PASS-THROUGH
' (every unlisted key is returned untouched): normalization must never invent a
' key the OS did not send. BrightScript `=` string comparison is CASE-SENSITIVE
' (the case-insensitive operator is `like`; the repo folds deliberately with
' LCase wherever case-insensitivity is wanted - e.g.
' components/LibraryScene.brs' `LCase(order + "") = "desc"`). The map is
' therefore intentionally lowercase-keyed: the documented firmware/ECP key
' families dispatch these transport aliases in fixed lowercase
' (docs/certification.md row 3.1 arm set; docs/debugging.md `/keypress/play`),
' and a mixed-case spelling is NOT an alias any documented path emits - it
' passes through untouched, exactly like any other unlisted key.
' (r1 cure: the docblock formerly claimed `=` was case-insensitive; that was
' false on this repo's own headless oracle - NormalizeTransportKeyAlias("REV")
' answers "REV" - and the pinned case-sensitivity law in
' tests/unit/RemoteKeys.test.brs now convicts any re-drift of this prose.)
'
' "stop" / "advance" / "repeat" are intentionally NOT mapped: no scene arms
' them, and mapping them onto seek/play behavior would invent semantics the
' handlers never chose — pass-through leaves them to the Video node's native
' handling exactly as before.
'
' Could-not-verify clause (S-roku-55): which physical legacy remote emits
' which spelling on which firmware cannot be confirmed from the host build box
' (real hardware required); these alias arms are exercised in code paths only.
' The manifest's minimum_firmware_version line is the companion half of this
' step: it converts the implicit firmware assumption into a declared, supported
' surface.
function NormalizeTransportKeyAlias(rawKeyValue as String) as String
    if rawKeyValue = "" then return rawKeyValue

    if rawKeyValue = "rev" then return "rewind"
    if rawKeyValue = "fwd" then return "fastforward"
    if rawKeyValue = "instantreplay" then return "replay"
    if rawKeyValue = "playpause" then return "play"

    return rawKeyValue
end function
