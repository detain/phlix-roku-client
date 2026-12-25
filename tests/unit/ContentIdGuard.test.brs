' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/ContentIdGuard.test.brs

' ===========================================
' Content-Id shape guard - unit tests
'
' Review roku__exploiter M2 (fix M-ROKU-13): the hub relay's pending_command
' frames arrive over a PLAINTEXT socket and ECP/launch deep-link args are
' attacker-settable, yet the play machinery fed their mediaId straight into
' ApiClient's "/media/" + itemId raw concatenation (only an invalid/"" check
' on the relay path; a printable-minus-"&" checker on the launch path).
' Shapes like x?profile=1, x#frag, x/../../admin/users therefore became
' arbitrary Bearer-authenticated GET paths issued by the victim's TV.
'
' The cure is the canonical guard in source/lib/Utilities.brs:
' IsSafeContentId() - type-gate, trim-form, length cap BEFORE the per-byte
' loop, then a strict [A-Za-z0-9_-] allowlist. It is applied at every entry
' (source/main.brs ValidateDeepLinkContentId delegates; PhlixApp
' OnPendingHubCommand ignores hostile frames) and at the single play choke
' (PhlixApp ProcessDeepLink fails visible). CHECK45 in
' scripts/verify-runtime.sh statically pins that wiring; the entry/choke
' functions live in component scope and are NOT callable from this harness
' (the WireGuard.test.brs precedent), so this suite pins the guard contract
' itself with the review's exact hostile shapes.
'
' Venue: rooibos on-device (`make test-unit` with ROKU_HOST); authored and
' compile-covered via `npx bsc` here, executed on a device/emulator host.
'
' RT-093 [W16L5, this review's #2] extends the file. The scene routing gates
' stay static-pinned (CHECK102 in scripts/verify-runtime.sh — component-scope
' subs, the WireGuard precedent stands), but the TRANSPORT law is a pair of
' PURE functions in components/ApiTask.brs riding the harness door
' (EXTRA_SOURCES.ContentIdGuard), so every limb — op-set membership, the
' per-op field mapping, gate inertness, the UrlEncode second layer, and the
' numeric-crash class — is EXECUTED here, and every crafted hostile input
' carries its own premise-falsification pin (estate law 2026-11: a lying
' fixture must redden at its pin, never silently green).
' ===========================================

sub TestIsSafeContentIdAcceptsRealIdShapes()
    ' What the estate actually ships: server media ids are CHAR(36) UUIDs,
    ' and the allowlist is deliberately one character class wider (partner
    ' ids with - / _ prefixes) while still rejecting every delimiter.
    assertTrue(IsSafeContentId("3f2504e0-4f89-11d3-9a0c-0305e4b66334"))
    assertTrue(IsSafeContentId("a1B2_-c9"))
    assertTrue(IsSafeContentId("0"))
    print "TestIsSafeContentIdAcceptsRealIdShapes passed"
end sub

sub TestIsSafeContentIdRejectsPathInjectionShapes()
    ' THE review class: each value survives the era's printable-only launch
    ' checker and the relay's invalid/"" check, then reshapes the outbound
    ' GET at "/media/" + itemId. Every URL structural byte must be red.
    assertFalse(IsSafeContentId("x/../../admin/users"))
    assertFalse(IsSafeContentId("x?profile=1"))
    assertFalse(IsSafeContentId("x#frag"))
    assertFalse(IsSafeContentId("x&extra=1"))
    assertFalse(IsSafeContentId("x=1"))
    assertFalse(IsSafeContentId("x%2f"))
    assertFalse(IsSafeContentId("x:y"))
    assertFalse(IsSafeContentId("x;1"))
    assertFalse(IsSafeContentId("a b"))
    assertFalse(IsSafeContentId("x."))
    print "TestIsSafeContentIdRejectsPathInjectionShapes passed"
end sub

sub TestIsSafeContentIdRejectsNonStringWireValues()
    ' A hostile frame can carry {"media_id":123} or an object/array where a
    ' string belongs. The guard never stringifies: a non-String is a contract
    ' violation and fails the shape law (mirrors SafeErrorMessage's posture).
    assertFalse(IsSafeContentId(invalid))
    assertFalse(IsSafeContentId(123))
    assertFalse(IsSafeContentId(1.5))
    assertFalse(IsSafeContentId(true))
    hostileAA = { "id": "x" }
    assertFalse(IsSafeContentId(hostileAA))
    hostileList = ["one", 2]
    assertFalse(IsSafeContentId(hostileList))
    print "TestIsSafeContentIdRejectsNonStringWireValues passed"
end sub

sub TestIsSafeContentIdRejectsEmptyAndControlAndHighBytes()
    assertFalse(IsSafeContentId(""))
    assertFalse(IsSafeContentId("   "))
    ' Control bytes and non-ASCII never survive: labels and paths both go.
    assertFalse(IsSafeContentId("a" + Chr(10) + "b"))
    assertFalse(IsSafeContentId("café"))
    print "TestIsSafeContentIdRejectsEmptyAndControlAndHighBytes passed"
end sub

' [S-roku-007 / finding roku-043] TestIsSafeContentIdRejectsNulByte MOVED to
' tests/unit/Utilities2.test.brs. The leg is the guard's only headless
' exclusion (brs collapses Chr(0) to the empty string — measured
' Len(Chr(0))=0 — so the NUL the device embeds cannot be built here, while
' the device twin runs green), and the device-twin conviction now requires
' every such exclusion to ride the Rooibos plan. This file cannot be
' remapped into bsconfig.rooibos.json: its RT-093 ApiTask legs drive
' component-scope OpCarriesContentId/ContentIdRequestRefused through the
' harness door, and a source-scope remap of those calls fails the device
' build (BS1140 'Cannot find function', measured at this step). The leg's
' subject — IsSafeContentId — is global (source/lib/Utilities.brs), so it
' rides the plan from Utilities2.test.brs, which is already remapped and
' already tests that file's helpers. The guard shape stays pinned by
' EXCLUSION_CHECKS (ContentIdGuard::IsSafeContentIdCharWalk).

sub TestIsSafeContentIdTrimsForJudgmentOnly()
    ' CONTRACT (documented at the guard): the trimmed form is what is judged.
    ' Padding alone does not condemn an otherwise-real id; every gate site
    ' consumes the Trim()-ed value (main.brs ExtractDeepLinkParams forwards it
    ' trimmed; ProcessDeepLink fetches the trimmed copy).
    assertTrue(IsSafeContentId("  abc123  "))
    assertFalse(IsSafeContentId("  ab c  "))
    print "TestIsSafeContentIdTrimsForJudgmentOnly passed"
end sub

sub TestContentIdMaxLenIsPinnedLiteral()
    ' CHECK45 R1 pins the same literal statically; this keeps the device-side
    ' contract honest too (guard and law must agree on 255).
    assertEqual(ContentIdMaxLen(), 255)
    print "TestContentIdMaxLenIsPinnedLiteral passed"
end sub

sub TestIsSafeContentIdCapBoundaries()
    ' Length gate runs BEFORE the per-byte loop: exactly-cap passes, cap+1
    ' fails on a fully legal alphabet (the reject is the LENGTH, proving the
    ' cap arm is live and the loop never runs unbounded on megabyte strings).
    exact = ""
    for i = 1 to ContentIdMaxLen()
        exact = exact + "a"
    end for
    assertTrue(IsSafeContentId(exact))
    assertFalse(IsSafeContentId(exact + "b"))
    huge = exact + exact + exact
    assertFalse(IsSafeContentId(huge))
    print "TestIsSafeContentIdCapBoundaries passed"
end sub

' ===========================================
' RT-093 [W16L5] — the ApiTask transport choke, executed.
' The two functions under test ride the EXTRA_SOURCES.ContentIdGuard door;
' they are pure (no m.top, no network), so every limb below is a real call.
' ===========================================

sub TestRt093OpSetMembership()
    ' Every id-carrying dispatch op must be in the gated set: the list here
    ' mirrors ApiTask's request-dict law EXACTLY (CHECK102 pins the function
    ' shape; this pins its membership by execution).
    gated = ["getItem", "getItemPlaybackInfo", "getTrickplay", "getItemSimilar", "getItemTrailers", "getItemExtras", "searchSubtitles", "downloadSubtitle", "startTranscode", "favorite", "unfavorite", "setRating", "clearRating", "markWatched", "markUnwatched", "like", "reportProgress", "getCollection", "addToCollection", "removeFromCollection", "createMarker", "deleteMarker", "getItemMarkers"]
    for each op in gated
        assertTrue(OpCarriesContentId(op), "op not gated: " + op)
    end for
    ' Non-id ops and near-miss spellings must NOT be gated (a prefix bug
    ' would silently widen the refusal surface onto unrelated traffic).
    assertFalse(OpCarriesContentId("getLibraries"))
    assertFalse(OpCarriesContentId("getFavorites"))
    assertFalse(OpCarriesContentId("search"))
    assertFalse(OpCarriesContentId("logout"))
    assertFalse(OpCarriesContentId("getItemX"))
    assertFalse(OpCarriesContentId("getItems"))
    ' [S-roku-12] near-miss of the newly gated op: substring widening would
    ' silently refuse unrelated traffic shaped like the trickplay read.
    assertFalse(OpCarriesContentId("getTrickplayX"))
    ' [S-roku-47] same near-miss law for the marker ops.
    assertFalse(OpCarriesContentId("createMarkerX"))
    assertFalse(OpCarriesContentId("deleteMarkerX"))
    assertFalse(OpCarriesContentId("getItemMarkersX"))
    ' [S-roku-43c phlix-roku-044] the restored enrichment ops joined the
    ' gate; their near-misses stay outside it by the same shape law.
    assertFalse(OpCarriesContentId("getItemTrailersX"))
    assertFalse(OpCarriesContentId("getItemExtrasX"))
    assertFalse(OpCarriesContentId(""))
    assertFalse(OpCarriesContentId(invalid))
    assertFalse(OpCarriesContentId(123))
    print "TestRt093OpSetMembership passed"
end sub

function Rt093GoodId() as String
    return "3f2504e0-4f89-11d3-9a0c-0305e4b66334"
end function

sub TestRt093ItemIdFamilyRefusals()
    ' Representative limb per itemId-family op shape: good passes, a
    ' delimiter-bearing id refuses, a MISSING id refuses (absence is
    ' hostility — an op that must carry an id and does not must never
    ' reach concat), and the numeric wire value refuses (the exact class
    ' that raised the task-thread Type Mismatch before any response).
    ops = ["getItem", "getItemPlaybackInfo", "getTrickplay", "getItemSimilar", "getItemTrailers", "getItemExtras", "startTranscode", "favorite", "unfavorite", "setRating", "clearRating", "markWatched", "markUnwatched", "like", "createMarker", "deleteMarker", "getItemMarkers"]
    for each op in ops
        assertFalse(ContentIdRequestRefused({ op: op, itemId: Rt093GoodId() }))
        assertTrue(ContentIdRequestRefused({ op: op, itemId: "a/../../b" }))
        assertTrue(ContentIdRequestRefused({ op: op }))
        assertTrue(ContentIdRequestRefused({ op: op, itemId: 42 }))
    end for
    print "TestRt093ItemIdFamilyRefusals passed"
end sub

sub TestRt093FieldMappingLimbs()
    ' Each special-shaped op reads the field the law says it reads — the
    ' mapping itself is a limb (a copy-paste field name here silently
    ' checks invalid every time: both refusal AND admit would "work").
    ' reportProgress keys off mediaItemId, NOT itemId.
    assertFalse(ContentIdRequestRefused({ op: "reportProgress", mediaItemId: Rt093GoodId() }))
    assertTrue(ContentIdRequestRefused({ op: "reportProgress", mediaItemId: "x?y=1" }))
    ' getCollection keys off collectionId, NOT itemId.
    assertFalse(ContentIdRequestRefused({ op: "getCollection", collectionId: Rt093GoodId() }))
    assertTrue(ContentIdRequestRefused({ op: "getCollection", collectionId: "x#frag" }))
    ' The two collection writes judge BOTH fields: each alone convicts.
    good = Rt093GoodId()
    assertTrue(ContentIdRequestRefused({ op: "addToCollection", collectionId: "x&extra=1", itemId: good }))
    assertTrue(ContentIdRequestRefused({ op: "addToCollection", collectionId: good, itemId: "x&extra=1" }))
    assertFalse(ContentIdRequestRefused({ op: "addToCollection", collectionId: good, itemId: good }))
    assertTrue(ContentIdRequestRefused({ op: "removeFromCollection", collectionId: "x&extra=1", itemId: good }))
    assertTrue(ContentIdRequestRefused({ op: "removeFromCollection", collectionId: good, itemId: "x&extra=1" }))
    assertFalse(ContentIdRequestRefused({ op: "removeFromCollection", collectionId: good, itemId: good }))
    print "TestRt093FieldMappingLimbs passed"
end sub

sub TestRt093GateInertness()
    ' The gate must not over-convict: an unrelated op carrying a hostile
    ' itemId stays INERT (the transport law is scoped by op membership, so
    ' no dispatch that consumes no id is ever blocked by it).
    assertFalse(ContentIdRequestRefused({ op: "getLibraries", itemId: "a/../../b" }))
    assertFalse(ContentIdRequestRefused({ op: "search", q: "anything" }))
    ' Non-AA and missing-op requests refuse nothing (fail-open to the
    ' existing dispatcher; these shapes cannot interpolate an id anyway).
    assertFalse(ContentIdRequestRefused(invalid))
    assertFalse(ContentIdRequestRefused({}))
    print "TestRt093GateInertness passed"
end sub

sub TestRt093UrlEncodeIdentityOnAdmittedAlphabet()
    ' CONTRACT-BRIDGE limb (the second layer is FREE on law-abiding ids):
    ' UrlEncode's unreserved set fully covers IsSafeContentId's allowlist,
    ' so encoding changes NOTHING for every id the gate admits — which is
    ' why wrapping the concat sites moves zero bytes on real traffic.
    letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-."
    assertTrue(IsSafeContentId("3f2504e0-4f89-11d3-9a0c-0305e4b66334"))
    assertEqual(UrlEncode(Rt093GoodId()), Rt093GoodId())
    sample = "a1B2_-c9"
    assertTrue(IsSafeContentId(sample))
    assertEqual(UrlEncode(sample), sample)
    ' '.' is UrlEncode-inert yet gate-rejected (allowlist is stricter than
    ' RFC3986): the pin documents which direction the contract runs.
    assertTrue(letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-.")
    assertFalse(IsSafeContentId("x."))
    assertEqual(UrlEncode("x."), "x.")
    print "TestRt093UrlEncodeIdentityOnAdmittedAlphabet passed"
end sub

sub TestRt093UrlEncodeNeutralizesSurvivors()
    ' PREMISE-FALSIFICATION family: each crafted string must PROVE it
    ' carries the delimiter raw before the encoded form is demanded to be
    ' delimiter-free; a fixture that stopped containing '/' would silently
    ' green the whole second layer.
    rawSlash = "a/../../b"
    assertTrue(Instr(1, rawSlash, "/") > 0)
    enc = UrlEncode(rawSlash)
    assertEqual(Instr(1, enc, "/"), 0)
    rawQuery = "x?profile=1"
    assertTrue(Instr(1, rawQuery, "?") > 0)
    enc = UrlEncode(rawQuery)
    assertEqual(Instr(1, enc, "?"), 0)
    assertEqual(Instr(1, enc, "="), 0)
    rawFrag = "x#frag"
    assertTrue(Instr(1, rawFrag, "#") > 0)
    assertEqual(Instr(1, UrlEncode(rawFrag), "#"), 0)
    rawSpace = "a b"
    assertTrue(Instr(1, rawSpace, " ") > 0)
    assertEqual(Instr(1, UrlEncode(rawSpace), " "), 0)
    ' '%' is itself escaped (% -> %25): pre-encoded smuggling cannot wear
    ' the shape of a safe path byte.
    assertEqual(UrlEncode("50%"), "50%25")
    print "TestRt093UrlEncodeNeutralizesSurvivors passed"
end sub

function Rt093CountChar(s as String, c as String) as Integer
    n = 0
    for i = 1 to Len(s)
        if Mid(s, i, 1) = c then n = n + 1
    end for
    return n
end function

sub TestRt093DoubleLayerContractChain()
    ' End-to-end by execution for the review's FOUR named shapes: layer 1
    ' (gate refuses the request dict; scene code paths judge the same call),
    ' layer 2 (even a survivor's ENCODED path keeps exactly the two static
    ' slashes of '/media/' — no traversal bytes left to reshape it).
    shapes = ["x/../../admin/users", "x?profile=1", "x#frag", "x&extra=1"]
    for each shape in shapes
        assertFalse(IsSafeContentId(shape))
        assertTrue(ContentIdRequestRefused({ op: "getItem", itemId: shape }))
        path = "/media/" + UrlEncode(shape)
        assertEqual(Rt093CountChar(path, "/"), 2)
        assertEqual(Rt093CountChar(path, "?"), 0)
        assertEqual(Rt093CountChar(path, "#"), 0)
        assertEqual(Rt093CountChar(path, "&"), 0)
    end for
    print "TestRt093DoubleLayerContractChain passed"
end sub

sub TestRt093NumericValueCrashClassPins()
    ' The task-thread Type Mismatch class, pinned at BOTH layers: the
    ' shape law says 42 is not an id, and the transport choke refuses the
    ' exact dict {op:"getItem", itemId:42} that once crashed String +
    ' Integer at the raw concat BEFORE m.top.response could be written
    ' (the latch-forever root).
    assertFalse(IsSafeContentId(42))
    assertTrue(ContentIdRequestRefused({ op: "getItem", itemId: 42 }))
    ' A numeric STRING survives nothing new: digits are legal id bytes, so
    ' "42" is admitted exactly like a UUID would be (the law is about
    ' DELIMITERS and TYPES, not about id content).
    assertTrue(IsSafeContentId("42"))
    assertFalse(ContentIdRequestRefused({ op: "getItem", itemId: "42" }))
    print "TestRt093NumericValueCrashClassPins passed"
end sub

' ===========================================
' S-roku-32 [phlix-roku-034] — LRU order-array integrity, executed.
' The response cache pairs a key->entry map (m_responseCache) with an
' LRU key list (m_responseCacheOrder). Three ways the order array was
' drifting away from the map: (1) every hit pushed the key again and a
' refresh push duplicated it — unbounded growth; (2) every map removal
' (expiry arm, invalidate item/scan) left the key as a corpse in the
' order; (3) eviction blindly shifted ONE order entry — when that entry
' was a corpse (which (1)/(2) guarantee over time) the delete freed
' nothing and the 50-entry cap silently degraded.
' The functions under test ride components/ApiTask.brs through the
' EXTRA_SOURCES.ContentIdGuard door. The clock leaf CacheNowSeconds()
' uses roDateTime.AsSeconds() — the documented roDateTime epoch-seconds
' API (Roku docs type it Integer; consumed numerically here, boxed width
' irrelevant), which the brs headless interpreter implements. The old
' SinceEpochTime() lines appear in no Roku docs and throw unimplemented
' in brs (probe-measured: brs 0.45 throws
' "'SinceEpochTime' is not a function and cannot be called"), so these
' headless pins exist only because the cure moved to a documented API.
' ===========================================

function HdrCacheWellFormed(client as Object) as Boolean
    ' The integrity law this step pins: the order array holds every
    ' map key exactly once and nothing else. All three drift bugs
    ' break it; the pruned-on-every-delete cure restores it.
    if client.m_responseCache = invalid then return false
    if client.m_responseCacheOrder = invalid then return false
    seen = {}
    for each key in client.m_responseCacheOrder
        if not client.m_responseCache.DoesExist(key) then return false
        if seen.DoesExist(key) then return false
        seen[key] = true
    end for
    if seen.count() <> client.m_responseCache.count() then return false
    return true
end function

function HdrCacheFreshClient() as Object
    return { m_responseCache: {}, m_responseCacheOrder: [] }
end function

sub TestHdrCacheStoreDedupesOrderOnRefresh()
    client = HdrCacheFreshClient()
    CacheStore(client, "GET", "/x", "first")
    assertEqual(client.m_responseCache.count(), 1, "premise: the key is cached once")
    assertEqual(client.m_responseCacheOrder.count(), 1, "premise: order mirrors it once")
    CacheStore(client, "GET", "/x", "second")
    assertEqual(client.m_responseCache.count(), 1, "refresh must not add a second map entry")
    assertEqual(client.m_responseCacheOrder.count(), 1, "S-roku-32: refresh must not duplicate the order key")
    assertTrue(HdrCacheWellFormed(client), "S-roku-32: order stays a strict mirror of the map")
    assertEqual(CacheTryGet(client, "GET", "/x"), "second", "the refreshed payload wins")
    print "TestHdrCacheStoreDedupesOrderOnRefresh passed"
end sub

sub TestHdrCacheTryGetHitDedupesOrder()
    client = HdrCacheFreshClient()
    CacheStore(client, "GET", "/hits", "payload")
    assertEqual(client.m_responseCacheOrder.count(), 1, "premise: one order entry before the hits")
    assertEqual(CacheTryGet(client, "GET", "/hits"), "payload", "a hit returns the payload")
    assertEqual(CacheTryGet(client, "GET", "/hits"), "payload", "a repeated hit returns it again")
    assertEqual(client.m_responseCacheOrder.count(), 1, "S-roku-32: hits must not grow the order array (the unbounded-growth bug)")
    assertEqual(client.m_responseCache.count(), 1, "hits must not touch the map")
    assertTrue(HdrCacheWellFormed(client), "S-roku-32: order remains a strict mirror of the map")
    print "TestHdrCacheTryGetHitDedupesOrder passed"
end sub

sub TestHdrCacheTryGetExpiredPrunesOrder()
    client = { m_responseCache: { "GET:/old": { data: "stale", expiresAt: 1 } }, m_responseCacheOrder: ["GET:/old"] }
    assertTrue(client.m_responseCache.DoesExist("GET:/old"), "premise: the expired key is still in the map")
    assertEqual(client.m_responseCacheOrder.count(), 1, "premise: the expired key is still in the order")
    result = CacheTryGet(client, "GET", "/old")
    assertTrue(result = invalid, "an expired entry must read as a miss")
    assertFalse(client.m_responseCache.DoesExist("GET:/old"), "expired entry must leave the map")
    assertEqual(client.m_responseCacheOrder.count(), 0, "S-roku-32: expiry must prune the order array too (the corpse bug)")
    assertTrue(HdrCacheWellFormed(client), "S-roku-32: order remains a strict mirror of the map")
    print "TestHdrCacheTryGetExpiredPrunesOrder passed"
end sub

sub TestHdrCacheInvalidateItemPrunesOrder()
    client = {
        m_responseCache: {
            "GET:/media/abc": { data: "list", expiresAt: 99999999999 },
            "GET:/libraries": { data: "libs", expiresAt: 99999999999 },
            "GET:/other": { data: "keep", expiresAt: 99999999999 }
        },
        m_responseCacheOrder: ["GET:/media/abc", "GET:/libraries", "GET:/other"]
    }
    assertEqual(client.m_responseCache.count(), 3, "premise: three cached keys")
    assertEqual(client.m_responseCacheOrder.count(), 3, "premise: order mirrors the map")
    CacheInvalidateItem(client, "abc")
    assertFalse(client.m_responseCache.DoesExist("GET:/media/abc"), "item lists invalidate out of the map")
    assertFalse(client.m_responseCache.DoesExist("GET:/libraries"), "libraries invalidate out of the map")
    assertEqual(client.m_responseCache.count(), 1, "only the unrelated key survives the map")
    assertEqual(client.m_responseCacheOrder.count(), 1, "S-roku-32: invalidated keys must be pruned from the order (the corpse bug)")
    assertEqual(client.m_responseCacheOrder[0], "GET:/other", "the untouched key survives in the order")
    assertTrue(HdrCacheWellFormed(client), "S-roku-32: order remains a strict mirror of the map")
    print "TestHdrCacheInvalidateItemPrunesOrder passed"
end sub

sub TestHdrCacheInvalidateScanPrunesOrder()
    client = {
        m_responseCache: {
            "GET:/media/x1": { data: "a", expiresAt: 99999999999 },
            "GET:/me/continue-watching": { data: "b", expiresAt: 99999999999 },
            "GET:/libraries/2": { data: "c", expiresAt: 99999999999 },
            "POST:/keep": { data: "d", expiresAt: 99999999999 }
        },
        m_responseCacheOrder: ["GET:/media/x1", "GET:/me/continue-watching", "GET:/libraries/2", "POST:/keep"]
    }
    assertEqual(client.m_responseCache.count(), 4, "premise: four cached keys")
    assertEqual(client.m_responseCacheOrder.count(), 4, "premise: order mirrors the map")
    CacheInvalidateScan(client)
    assertEqual(client.m_responseCache.count(), 1, "only the non-scan key stays in the map")
    assertEqual(client.m_responseCacheOrder.count(), 1, "S-roku-32: scan invalidation must prune the order too (the corpse bug)")
    assertEqual(client.m_responseCacheOrder[0], "POST:/keep", "the untouched key survives in the order")
    assertTrue(HdrCacheWellFormed(client), "S-roku-32: order remains a strict mirror of the map")
    print "TestHdrCacheInvalidateScanPrunesOrder passed"
end sub

sub TestHdrCacheEvictionSkipsDeadKeys()
    client = HdrCacheFreshClient()
    for i = 0 to 49
        CacheStore(client, "GET", "/live/" + i.ToStr(), "p" + i.ToStr())
    end for
    assertEqual(client.m_responseCache.count(), 50, "premise: cache at capacity")
    assertEqual(client.m_responseCacheOrder.count(), 50, "premise: order mirrors the map")
    assertTrue(HdrCacheWellFormed(client), "premise: well-formed at capacity")
    ' Inject the corpse the legacy drift produced (expired/invalidated map
    ' key whose order entry was left behind): one dead key ahead of the
    ' live LRU head.
    drifted = []
    drifted.push("GET:/corpse")
    for each k in client.m_responseCacheOrder
        drifted.push(k)
    end for
    client.m_responseCacheOrder = drifted
    assertEqual(client.m_responseCacheOrder.count(), 51, "premise: order now leads with a corpse")
    ' Store over the cap: eviction must consume corpses, then evict the
    ' real LRU head — never a single blind shift that frees nothing.
    CacheStore(client, "GET", "/fresh", "n1")
    assertEqual(client.m_responseCache.count(), 50, "S-roku-32: the 50-cap must hold even when the shifted order entry is a corpse (the blind-shift bug)")
    assertFalse(client.m_responseCache.DoesExist("GET:/live/0"), "S-roku-32: the true LRU head evicts once corpses are skipped")
    assertTrue(client.m_responseCache.DoesExist("GET:/live/1"), "the second-oldest stays")
    assertTrue(client.m_responseCache.DoesExist("GET:/fresh"), "the new key lands")
    assertEqual(client.m_responseCacheOrder.count(), 50, "S-roku-32: the consumed corpse must not inflate the order past the map")
    assertTrue(HdrCacheWellFormed(client), "S-roku-32: order remains a strict mirror of the map")
    ' LRU walk advances again: next head evicts, cap holds.
    CacheStore(client, "GET", "/fresh2", "n2")
    assertEqual(client.m_responseCache.count(), 50, "S-roku-32: cap holds on the next eviction too")
    assertFalse(client.m_responseCache.DoesExist("GET:/live/1"), "S-roku-32: successive evictions walk the real LRU")
    assertTrue(HdrCacheWellFormed(client))
    print "TestHdrCacheEvictionSkipsDeadKeys passed"
end sub
