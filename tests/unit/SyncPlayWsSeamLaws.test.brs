' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/SyncPlayWsSeamLaws.test.brs

' ===========================================
' Headless unit suite: the WS endpoint seam —
' [phlix-roku-072] (Low), landed by [S-roku-063] 2026-12-24.
'
' THE DEFECT. The :8097 /syncplay dial target was a literal law with no
' operator seam: a deployment whose SyncPlay worker actually listens on
' another port or behind a path prefix could not be dialed from the Roku at
' all (the scene forces port 8097 and the task hard-defaults "/syncplay").
' The estate already ships the twin seam everywhere else (phlix-hub
' HUB_WS_URL/HUB_WS_PATH -> window.__PHLIX__.wsUrl/wsPath; @phlix/ui's
' wsUrl/wsPath config options) — this client was the odd one out.
'
' THE CURE THIS SUITE PINS. Two OPTIONAL Storage keys consulted at Task
' entry in components/SyncPlayTask.brs:
'   server_ws_url  "ws://" + host + optional ":port" (no path — that is
'                  ws_path's leg); host through the canonical HostOfUrl
'                  choke; ws:// ONLY (wss/https/http/bare shapes are
'                  malformed for this plaintext build, refused as grammar,
'                  never silently downgraded).
'   ws_path        a single absolute path, leading "/", path-safe charset
'                  (the hub twin's grammar), bounded 200.
' ADOPTION LAW (r1 CRITICAL cure): each leg adopts the value its parser
' VALIDATED — the trimmed path, the parsed host — never the raw pin, so a
' padded pin can neither reach the wire carrying whitespace nor survive
' validation only to be refused by the handshake builder. The authority host
' carries its own charset (the twin's [A-Za-z0-9._-] plus a bracketed IPv6
' literal), which is how a space-bearing "host" and a bare IPv6 are refused
' as grammar instead of dialed as garbage.
' Absent/blank keys keep today's literal law; a malformed pin fails SOFT
' back to it with a loud notice. Accepted values still ride the ONE
' handshake builder, so BuildHandshakeRequest's CR/LF choke
' (phlix-roku-036) stays the last line of defense — the end-to-end leg
' below proves the seam output splices through it, and the raw-CRLF sub-leg
' proves the choke still convicts anything that reaches it unvalidated.
'
' Door: components/SyncPlayTask.brs (the seam lives in the task scope; the
' symbol index auto-resolves the source/lib Storage/Utilities/SyncPlay
' Protocol closure — GetStorage, HostOfUrl and SyncPlayProtocol are all
' referenced below, so every leg runs REAL product code, nothing is
' replicated). The Storage carrier is the headless in-memory stand-in
' (roRegistrySection is absent in brs — same shape the Storage suite
' already pins); the cross-thread leg plants through the carrier directly,
' exactly like TestStorageSizeEstimateCountsDiskPresentCacheAbsentKeys.
' Era law (S-roku-16): every leg prints its own 'Name passed' trailer and
' NEVER resets the global hdr_fails counter.
'
' ## Could not verify: a real operator listener and NVRAM persistence of
' the two keys on a Roku (no device here) — the seam is pinned as pure
' resolution + splice custody headless; the dial itself is the device
' venue (rooibos integration plan).
' ===========================================

sub seamFail(msg as String)
    g = GetGlobalAA()
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + msg
end sub

sub seamTrailer(name as String)
    print name + " passed"
end sub

' The registry stand-in persists across the legs of one interpreter run, so
' every leg starts by wiping both seam keys through the public API (delete
' flushes immediately; the same-thread cache is cleared with it).
sub seamClearPins()
    s = GetStorage()
    s.delete("server_ws_url")
    s.delete("ws_path")
end sub

' Plant a seam key through the Storage carrier so this thread's cache never
' saw it (the cross-thread shape: another thread wrote, we must invalidate).
sub seamPlantViaCarrier(key as String, value as String)
    s = GetStorage()
    wrote = s.registry.Write(key, value)
    if not wrote then seamFail("carrier Write refused the plant: " + key)
    s.registry.Flush()
end sub

' The absent-keys law: with no pin anywhere, the resolver answers the
' caller's parts UNCHANGED — today's literal (:8097 / "/syncplay") survives
' byte-for-byte (the seat's acceptance, second half).
sub TestSeamAbsentKeysKeepLiteralLaw()
    seamClearPins()
    d = SyncPlayDialParts("192.168.1.5", 8097, "/syncplay")
    if d = invalid then seamFail("resolver returned invalid with no pins")
    if d.host <> "192.168.1.5" then seamFail("absent-key host moved: " + d.host)
    if d.port <> 8097 then seamFail("absent-key port moved")
    if d.path <> "/syncplay" then seamFail("absent-key path moved: " + d.path)
    seamTrailer("TestSeamAbsentKeysKeepLiteralLaw")
end sub

' A blank pin is an absent pin: the resolver must not read "" as a host.
sub TestSeamBlankPinsAreAbsentPins()
    seamClearPins()
    s = GetStorage()
    s.set("server_ws_url", "")
    s.set("ws_path", "")
    d = SyncPlayDialParts("192.168.1.5", 8097, "/syncplay")
    if d.host <> "192.168.1.5" then seamFail("blank url pin took effect")
    if d.port <> 8097 then seamFail("blank url pin moved the port")
    if d.path <> "/syncplay" then seamFail("blank path pin took effect")
    seamTrailer("TestSeamBlankPinsAreAbsentPins")
end sub

' The full pin: host AND port relocate; the path leg is untouched.
sub TestSeamPinsHostAndPort()
    seamClearPins()
    GetStorage().set("server_ws_url", "ws://10.0.0.5:9001")
    d = SyncPlayDialParts("192.168.1.5", 8097, "/syncplay")
    if d.host <> "10.0.0.5" then seamFail("pinned host lost: " + d.host)
    if d.port <> 9001 then seamFail("pinned port lost")
    if d.path <> "/syncplay" then seamFail("url pin leaked into the path leg: " + d.path)
    seamTrailer("TestSeamPinsHostAndPort")
end sub

' A host-only pin keeps the CALLER's port (the fallback passes through —
' 9999 here proves it is the caller's value, not a hidden 8097 default).
sub TestSeamHostOnlyKeepsCallerPort()
    seamClearPins()
    GetStorage().set("server_ws_url", "ws://listener.example")
    d = SyncPlayDialParts("192.168.1.5", 9999, "/syncplay")
    if d.host <> "listener.example" then seamFail("host-only pin lost the host")
    if d.port <> 9999 then seamFail("host-only pin invented a port")
    seamTrailer("TestSeamHostOnlyKeepsCallerPort")
end sub

' Mixed case and surrounding whitespace normalize through the same shapes
' the scene-side parser uses (LCase + Trim; HostOfUrl lowercases anyway).
sub TestSeamAuthorityNormalizesCaseAndWhitespace()
    seamClearPins()
    GetStorage().set("server_ws_url", "  WS://Listener.Example:9001  ")
    d = SyncPlayDialParts("h", 8097, "/syncplay")
    if d.host <> "listener.example" then seamFail("mixed-case pin not normalized: " + d.host)
    if d.port <> 9001 then seamFail("padded pin lost the port")
    seamTrailer("TestSeamAuthorityNormalizesCaseAndWhitespace")
end sub

' ws:// ONLY. wss/https/http and a bare host are all malformed for this
' plaintext build — refused as grammar, soft-falling back to the derived
' origin. The wss arm is the load-bearing one: a TLS pin must NEVER be
' silently downgraded to a cleartext dial of the same host (the refusal
' doctrine of M-ROKU-14, kept at the seam door).
sub TestSeamRefusesNonWsSchemes()
    seamClearPins()
    s = GetStorage()
    cases = ["wss://relay.example.com:9443", "https://listener.example", "http://listener.example:8097", "listener.example:9001"]
    for each c in cases
        s.set("server_ws_url", c)
        d = SyncPlayDialParts("derived.host", 8097, "/syncplay")
        if d.host <> "derived.host" then seamFail("non-ws pin took effect: " + c)
        if d.port <> 8097 then seamFail("non-ws pin moved the port: " + c)
        p = SyncPlayParseWsAuthority(c)
        if p <> invalid then seamFail("authority parser accepted a non-ws scheme: " + c)
    end for
    seamTrailer("TestSeamRefusesNonWsSchemes")
end sub

' The authority leg refuses anything carrying a path/query/fragment (the
' path belongs to ws_path), userinfo (HostOfUrl's own refusal — the same
' canonical choke RT-037 pins scene-side), and an empty authority.
sub TestSeamRefusesPathQueryUserinfoShapes()
    seamClearPins()
    cases = ["ws://h:9001/syncplay", "ws://h?token=x", "ws://h#f", "ws://user@evil.example:9001", "ws://", "ws://[unclosed:9001"]
    for each c in cases
        p = SyncPlayParseWsAuthority(c)
        if p <> invalid then seamFail("authority parser accepted a refused shape: " + c)
        GetStorage().set("server_ws_url", c)
        d = SyncPlayDialParts("derived.host", 8097, "/syncplay")
        if d.host <> "derived.host" or d.port <> 8097 then seamFail("refused shape took effect at the resolver: " + c)
    end for
    ' The shared-choke pin: userinfo is refused by the SAME parser the scene
    ' uses, not by a seam-local guess.
    if HostOfUrl("ws://user@evil.example:9001") <> "" then seamFail("HostOfUrl stopped refusing userinfo")
    seamTrailer("TestSeamRefusesPathQueryUserinfoShapes")
end sub

' IPv6 keeps its brackets through the canonical parser (the RT-037 class
' the scene side already pinned): "[::1]:9001" splits host "[::1]" + port
' 9001, and a bare bracket literal keeps the caller's port.
sub TestSeamIpv6BracketLiteral()
    seamClearPins()
    p = SyncPlayParseWsAuthority("ws://[::1]:9001")
    if p = invalid then seamFail("bracketed IPv6 pin refused")
    if p.host <> "[::1]" then seamFail("bracketed IPv6 host mangled: " + p.host)
    if p.port <> 9001 then seamFail("bracketed IPv6 port lost")
    q = SyncPlayParseWsAuthority("ws://[::1]")
    if q = invalid then seamFail("bracketed IPv6 without port refused")
    if q.port <> 0 then seamFail("bracketed IPv6 invented a port")
    GetStorage().set("server_ws_url", "ws://[::1]:9001")
    d = SyncPlayDialParts("derived.host", 8097, "/syncplay")
    if d.host <> "[::1]" or d.port <> 9001 then seamFail("bracketed IPv6 pin lost at the resolver")
    seamTrailer("TestSeamIpv6BracketLiteral")
end sub

' Port grammar: digits only, 1..65535. Zero, out-of-range, empty-after-
' colon and non-digit tails are all refused outright (never clamped).
sub TestSeamPortRangeAndShape()
    bad = ["ws://h:0", "ws://h:70000", "ws://h:", "ws://h:99999999", "ws://h:9o01", "ws://h:-1", "ws://h:8097x"]
    for each c in bad
        p = SyncPlayParseWsAuthority(c)
        if p <> invalid then seamFail("parser accepted a bad port shape: " + c)
    end for
    ok = SyncPlayParseWsAuthority("ws://h:65535")
    if ok = invalid then seamFail("65535 refused")
    if ok.port <> 65535 then seamFail("65535 mangled")
    lead = SyncPlayParseWsAuthority("ws://h:00081")
    if lead = invalid or lead.port <> 81 then seamFail("leading-zero port not parsed as 81")
    seamTrailer("TestSeamPortRangeAndShape")
end sub

' The path leg: a valid absolute path is adopted verbatim; host/port stay
' the caller's. Grammar-accepted shapes include a trailing slash and the
' full path-safe charset (letters, digits, "._~/-").
sub TestSeamPathAdopted()
    seamClearPins()
    GetStorage().set("ws_path", "/relay-ws")
    d = SyncPlayDialParts("derived.host", 8097, "/syncplay")
    if d.path <> "/relay-ws" then seamFail("valid path pin lost: " + d.path)
    if d.host <> "derived.host" or d.port <> 8097 then seamFail("path pin leaked into the authority legs")
    GetStorage().set("ws_path", "/a.b_c~d-e/1")
    d2 = SyncPlayDialParts("h", 1, "/x")
    if d2.path <> "/a.b_c~d-e/1" then seamFail("path-safe charset refused: " + d2.path)
    if SyncPlayWsPathValid("/syncplay/") = false then seamFail("trailing-slash mount refused")
    seamTrailer("TestSeamPathAdopted")
end sub

' The path leg refuses, softly: relative, bare "/", space/query/fragment
' bytes, a lone CR or LF, non-string shapes, and the 200-char payload bound.
' The charset IS the CR/LF defense (path-safe bytes cannot carry a header
' terminator) — same range-compare idiom as IsCanonicalPasswordHash.
sub TestSeamPathGrammarRefusals()
    seamClearPins()
    bad = ["syncplay", "/", "/a b", "/a?b", "/a#b", "/a" + Chr(13) + "b", "/a" + Chr(10) + "b", "/" + Chr(9), "/a:b", "/a;b"]
    for each c in bad
        if SyncPlayWsPathValid(c) then seamFail("path parser accepted a refused shape: [" + c + "]")
        GetStorage().set("ws_path", c)
        d = SyncPlayDialParts("h", 8097, "/syncplay")
        if d.path <> "/syncplay" then seamFail("refused path pin took effect")
    end for
    longPath = ""
    for i = 1 to 201
        longPath = longPath + "a"
    end for
    if SyncPlayWsPathValid("/" + longPath) then seamFail("201-char payload accepted as a path")
    if SyncPlayWsPathValid(invalid) then seamFail("invalid accepted as a path")
    if SyncPlayWsPathValid(42) then seamFail("a number accepted as a path")
    seamTrailer("TestSeamPathGrammarRefusals")
end sub

' Both keys compose: the authority pin moves host+port, the path pin moves
' the path, and neither leg interferes with the other.
sub TestSeamBothKeysCompose()
    seamClearPins()
    s = GetStorage()
    s.set("server_ws_url", "ws://relay.example.com:9001")
    s.set("ws_path", "/relay-ws")
    d = SyncPlayDialParts("192.168.1.5", 8097, "/syncplay")
    if d.host <> "relay.example.com" then seamFail("composed host pin lost")
    if d.port <> 9001 then seamFail("composed port pin lost")
    if d.path <> "/relay-ws" then seamFail("composed path pin lost")
    seamTrailer("TestSeamBothKeysCompose")
end sub

' Cross-thread reader discipline (roku-081 law, at the seam): a pin written
' by ANOTHER thread is invisible to this thread's cache until it
' invalidates — the hazard leg pins that staleness — and the shipped
' RunSocket form IS ResetCachedStorage(false) at Task entry, so the fresh
' pin IS live at the seam. That cure is proven here against a carrier-
' planted value the primed cache cannot see before the reset.
sub TestSeamCrossThreadPinNeedsCacheInvalidation()
    seamClearPins()
    s = GetStorage()
    ' Prime this thread's cache with the absent value ("" = no pin).
    if s.get("server_ws_url") <> "" then seamFail("pre-planted pin?")
    ' Plant through the carrier: this thread's _cache never saw it.
    seamPlantViaCarrier("server_ws_url", "ws://late.example:9100")
    if s.get("server_ws_url") <> "" then seamFail("cache priming lost — the hazard leg cannot prove staleness (harness change)")
    d = SyncPlayDialParts("derived.host", 8097, "/syncplay")
    if d.host <> "derived.host" then seamFail("stale cached read resolved a pin this thread never saw")
    ' The shipped reader form: invalidate, then the pin is live.
    ResetCachedStorage(false)
    d2 = SyncPlayDialParts("derived.host", 8097, "/syncplay")
    if d2.host <> "late.example" then seamFail("post-reset read lost the fresh pin")
    if d2.port <> 9100 then seamFail("post-reset read lost the fresh port")
    seamTrailer("TestSeamCrossThreadPinNeedsCacheInvalidation")
end sub

' The seat's "same validation choke", end to end: seam-resolved parts splice
' through the ONE handshake builder — the GET line carries the pinned path,
' the Host line the pinned host:port — and the builder's CR/LF choke still
' convicts a raw control byte handed to it directly (the last line of
' defense is unrotated: the seam validates BEFORE the splice, it did not
' replace the splice-time refusal).
sub TestSeamRidesTheHandshakeChoke()
    seamClearPins()
    s = GetStorage()
    s.set("server_ws_url", "ws://relay.example.com:9001")
    s.set("ws_path", "/relay-ws")
    d = SyncPlayDialParts("192.168.1.5", 8097, "/syncplay")
    proto = SyncPlayProtocol()
    keyB64 = "dGhlIHNhbXBsZSBub25jZQ=="
    req = proto.BuildHandshakeRequest(d.host, d.port, d.path, keyB64)
    if req = invalid then seamFail("builder refused seam-resolved parts")
    if Left(req, Len("GET /relay-ws HTTP/1.1")) <> "GET /relay-ws HTTP/1.1" then seamFail("pinned path not on the GET line")
    if req.Instr(0, "Host: relay.example.com:9001") <= 0 then seamFail("pinned authority not on the Host line")
    ' The choke survives: a CRLF-bearing host is refused outright, send
    ' nothing — exactly the phlix-roku-036 law for scene-derived parts.
    poisoned = proto.BuildHandshakeRequest("evil" + Chr(13) + Chr(10) + "X-Injected: 1", 8097, "/syncplay", keyB64)
    if poisoned <> invalid then seamFail("handshake choke stopped convicting a CRLF host")
    seamTrailer("TestSeamRidesTheHandshakeChoke")
end sub

' THE ADOPTION LAW. A padded pin is adopted in the form the grammar checked,
' never as the raw string. Two measured defects this pins shut: " /syncplay "
' used to reach the wire as `GET  /syncplay  HTTP/1.1` — a request line padded
' on both sides of the target, the exact shape the charset check was written to
' make impossible (it convicts spaces in the TRIMMED value and then handed the
' untrimmed one back as a mere Boolean). And "/syncplay" + CRLF passed the
' trimmed check, was adopted raw, and was then refused by BuildHandshakeRequest
' — so the dial died at builder time and spent the whole reconnect ladder on a
' permanently-poisoned pin, with the documented soft fallback and its loud
' print never firing.
sub TestSeamPathAdoptsTheValidatedValue()
    seamClearPins()
    s = GetStorage()
    ' Surrounding whitespace — of every kind an operator can paste — is
    ' normalized away by the parser that checks it.
    if SyncPlayWsPathNormalized(" /syncplay ") <> "/syncplay" then seamFail("space-padded pin not normalized")
    if SyncPlayWsPathNormalized(Chr(9) + "/relay-ws ") <> "/relay-ws" then seamFail("tab-padded pin not normalized")
    if SyncPlayWsPathNormalized("/syncplay" + Chr(13) + Chr(10)) <> "/syncplay" then seamFail("CRLF-padded pin not normalized")
    ' A refusal answers "", never a value — and the sentinel cannot collide
    ' with a real path, because the grammar minimum is two bytes.
    if SyncPlayWsPathNormalized("/a b") <> "" then seamFail("space-bearing pin normalized to a value")
    if SyncPlayWsPathNormalized("syncplay") <> "" then seamFail("relative pin normalized to a value")
    if SyncPlayWsPathNormalized("/") <> "" then seamFail("bare root normalized to a value")
    if SyncPlayWsPathNormalized(invalid) <> "" then seamFail("invalid normalized to a value")
    if SyncPlayWsPathNormalized(42) <> "" then seamFail("a number normalized to a value")
    ' The Boolean door and the normalizer can never disagree: one is the other.
    if SyncPlayWsPathValid("/syncplay" + Chr(13) + Chr(10)) <> (SyncPlayWsPathNormalized("/syncplay" + Chr(13) + Chr(10)) <> "") then seamFail("Valid and Normalized disagree on a padded pin")
    ' The resolver adopts the CLEAN form — measured by length, since padding
    ' is invisible between brackets: "/syncplay" is 9 bytes, the raw pin 11.
    s.set("ws_path", " /syncplay ")
    d = SyncPlayDialParts("h", 8097, "/syncplay")
    if d.path <> "/syncplay" then seamFail("space-padded pin adopted raw")
    if Len(d.path) <> 9 then seamFail("adopted path still carries padding")
    if Len(SyncPlayWsPathNormalized(" /syncplay ")) <> 9 then seamFail("normalizer returned a padded value")
    ' ...and the CRLF-padded pin now takes as its clean value instead of
    ' surviving validation only to die in the builder.
    s.set("ws_path", "/syncplay" + Chr(13) + Chr(10))
    d2 = SyncPlayDialParts("h", 8097, "/syncplay")
    if d2.path <> "/syncplay" then seamFail("CRLF-padded pin not adopted clean")
    if Instr(1, d2.path, Chr(13)) > 0 or Instr(1, d2.path, Chr(10)) > 0 then seamFail("adopted path carries a header terminator")
    seamTrailer("TestSeamPathAdoptsTheValidatedValue")
end sub

' The adoption law end to end, through the REAL builder: every pin arrives
' padded, and the bytes on the wire are the ones the law promises — one space
' either side of the request target, the pinned authority on the Host line.
sub TestSeamPaddedPinsSpliceCleanEndToEnd()
    seamClearPins()
    s = GetStorage()
    s.set("server_ws_url", "  ws://relay.example.com:9001  ")
    s.set("ws_path", " /relay-ws " + Chr(13) + Chr(10))
    d = SyncPlayDialParts("192.168.1.5", 8097, "/syncplay")
    proto = SyncPlayProtocol()
    keyB64 = "dGhlIHNhbXBsZSBub25jZQ=="
    req = proto.BuildHandshakeRequest(d.host, d.port, d.path, keyB64)
    if req = invalid then seamFail("builder refused the normalized seam parts")
    ' The defect's fingerprint is a doubled space: "GET  /relay-ws  HTTP/1.1".
    if Left(req, 22) <> "GET /relay-ws HTTP/1.1" then seamFail("padded pin reached the request line")
    if req.Instr(0, "Host: relay.example.com:9001") <= 0 then seamFail("padded authority pin lost")
    seamTrailer("TestSeamPaddedPinsSpliceCleanEndToEnd")
end sub

' The authority host charset (r1 minors). The pre-existing refusals speak "/",
' "?", "#" and CR/LF only, so two shapes walked through and were adopted: a
' space-bearing "host" ("ws://a b:9001" — HostOfUrl answers "a b", and a space
' inside a Host header is malformed HTTP every real listener rejects, leaving
' the party re-dialing garbage with no notice) and a bare IPv6 ("ws://::1:9001"
' — HostOfUrl hands back the WHOLE blob because the colon-split cannot
' disambiguate an unbracketed literal, so the dial got a nonsense name AND
' silently kept the default port). Both are now refused as grammar, with the
' loud soft fallback. The bracketed form stays accepted (the twin above),
' including the embedded-IPv4 shape.
sub TestSeamHostCharsetRefusals()
    seamClearPins()
    s = GetStorage()
    bad = ["ws://a b:9001", "ws://a b", "ws://h ost:9001", "ws:://::1", "ws://::1:9001", "ws://::1", "ws://[::1", "ws://[]:9001", "ws://[gg::1]:9001", "ws://a(b", "ws://a]b", "ws://a%20b"]
    for each c in bad
        p = SyncPlayParseWsAuthority(c)
        if p <> invalid then seamFail("host charset refused nothing: [" + c + "]")
        s.set("server_ws_url", c)
        d = SyncPlayDialParts("derived.host", 8097, "/syncplay")
        if d.host <> "derived.host" or d.port <> 8097 then seamFail("refused host pin took effect at the resolver: " + c)
    end for
    ok = ["ws://h", "ws://a-b.example", "ws://a_b.example", "ws://10.0.0.5:8097", "ws://listener.example.com:9001", "ws://[::1]:9001", "ws://[fe80::1ff:fe23:4567:890a]:9001", "ws://[::ffff:1.2.3.4]"]
    for each c in ok
        p = SyncPlayParseWsAuthority(c)
        if p = invalid then seamFail("host charset refused a valid authority: " + c)
    end for
    ' The leaf itself, convict-not-abort at the door.
    if SyncPlayWsHostValid("a b") then seamFail("host leaf accepted a space")
    if SyncPlayWsHostValid("::1") then seamFail("host leaf accepted a bare IPv6")
    if SyncPlayWsHostValid("[") then seamFail("host leaf accepted a lone bracket")
    if SyncPlayWsHostValid("[::1") then seamFail("host leaf accepted an unclosed bracket")
    if SyncPlayWsHostValid("[::1]") = false then seamFail("host leaf refused a bracket literal")
    if SyncPlayWsHostValid(invalid) then seamFail("invalid accepted as a host")
    if SyncPlayWsHostValid(7) then seamFail("a number accepted as a host")
    seamTrailer("TestSeamHostCharsetRefusals")
end sub
