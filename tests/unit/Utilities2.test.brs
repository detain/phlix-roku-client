' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/Utilities2.test.brs

' ===========================================
' Utilities Unit Tests - Part 2
' Additional function tests
' ===========================================

' ---- NormalizeServerUrl tests ----

sub TestNormalizeServerUrlInvalid()
    ' Test NormalizeServerUrl with invalid input
    result = NormalizeServerUrl(invalid)
    assertEqual(result, "")
    print "TestNormalizeServerUrlInvalid passed"
end sub

sub TestNormalizeServerUrlEmpty()
    ' Test NormalizeServerUrl with empty string
    result = NormalizeServerUrl("")
    assertEqual(result, "")
    print "TestNormalizeServerUrlEmpty passed"
end sub

sub TestNormalizeServerUrlWithExplicitHttp()
    ' Test NormalizeServerUrl with explicit http://
    result = NormalizeServerUrl("http://localhost:8096")
    assertEqual(result, "http://localhost:8096")
    print "TestNormalizeServerUrlWithExplicitHttp passed"
end sub

sub TestNormalizeServerUrlWithExplicitHttps()
    ' Test NormalizeServerUrl with explicit https://
    result = NormalizeServerUrl("https://example.com")
    assertEqual(result, "https://example.com")
    print "TestNormalizeServerUrlWithExplicitHttps passed"
end sub

sub TestNormalizeServerUrlLocalhostDefaultsToHttp()
    ' Test NormalizeServerUrl infers http for localhost
    result = NormalizeServerUrl("localhost:8096")
    assertEqual(result, "http://localhost:8096")
    print "TestNormalizeServerUrlLocalhostDefaultsToHttp passed"
end sub

sub TestNormalizeServerUrlPrivateIPDefaultsToHttp()
    ' Test NormalizeServerUrl infers http for private IPs
    result = NormalizeServerUrl("192.168.1.100:8096")
    assertEqual(result, "http://192.168.1.100:8096")
    result = NormalizeServerUrl("10.0.0.1")
    assertEqual(result, "http://10.0.0.1")
    result = NormalizeServerUrl("172.16.0.1")
    assertEqual(result, "http://172.16.0.1")
    print "TestNormalizeServerUrlPrivateIPDefaultsToHttp passed"
end sub

sub TestNormalizeServerUrlPublicDefaultsToHttps()
    ' Test NormalizeServerUrl infers https for public domains
    result = NormalizeServerUrl("example.com")
    assertEqual(result, "https://example.com")
    result = NormalizeServerUrl("api.example.com")
    assertEqual(result, "https://api.example.com")
    print "TestNormalizeServerUrlPublicDefaultsToHttps passed"
end sub

sub TestNormalizeServerUrlStripsTrailingSlash()
    ' Test NormalizeServerUrl strips trailing slash
    result = NormalizeServerUrl("http://example.com/")
    assertEqual(result, "http://example.com")
    print "TestNormalizeServerUrlStripsTrailingSlash passed"
end sub

sub TestNormalizeServerUrlTrimsWhitespace()
    ' Test NormalizeServerUrl trims whitespace
    result = NormalizeServerUrl("  http://example.com  ")
    assertEqual(result, "http://example.com")
    print "TestNormalizeServerUrlTrimsWhitespace passed"
end sub

' ---- HealthOk tests ----

sub TestHealthOkInvalid()
    ' Test HealthOk with invalid input
    assertFalse(HealthOk(invalid))
    print "TestHealthOkInvalid passed"
end sub

sub TestHealthOkNonAssociativeArray()
    ' Test HealthOk with non-assocarray
    assertFalse(HealthOk("string"))
    assertFalse(HealthOk([]))
    assertFalse(HealthOk(42))
    print "TestHealthOkNonAssociativeArray passed"
end sub

sub TestHealthOkStatusOk()
    ' Test HealthOk with status "ok"
    json = { status: "ok" }
    assertTrue(HealthOk(json))
    print "TestHealthOkStatusOk passed"
end sub

sub TestHealthOkWithVersion()
    ' Test HealthOk with version key
    json = { status: "not_ok", version: "1.0.0" }
    assertTrue(HealthOk(json))
    print "TestHealthOkWithVersion passed"
end sub

sub TestHealthOkNeither()
    ' Test HealthOk with neither status nor version
    json = { foo: "bar" }
    assertFalse(HealthOk(json))
    print "TestHealthOkNeither passed"
end sub

' ---- EscapeString / UnescapeString tests ----

sub TestEscapeString()
    ' Test EscapeString encodes special characters
    assertEqual(EscapeString("&"), "&amp;")
    assertEqual(EscapeString("<"), "&lt;")
    assertEqual(EscapeString(">"), "&gt;")
    assertEqual(EscapeString(Chr(34)), "&quot;")
    assertEqual(EscapeString("a<b>c"), "a&lt;b&gt;c")
    print "TestEscapeString passed"
end sub

sub TestUnescapeString()
    ' Test UnescapeString decodes special characters
    assertEqual(UnescapeString("&amp;"), "&")
    assertEqual(UnescapeString("&lt;"), "<")
    assertEqual(UnescapeString("&gt;"), ">")
    assertEqual(UnescapeString("&quot;"), Chr(34))
    print "TestUnescapeString passed"
end sub

' ---- UrlEncode tests ----

sub TestUrlEncode()
    ' Test UrlEncode encodes special characters
    assertEqual(UrlEncode(" "), "%20")
    assertEqual(UrlEncode("&"), "%26")
    assertEqual(UrlEncode("="), "%3D")
    assertEqual(UrlEncode("?"), "%3F")
    assertEqual(UrlEncode("/"), "%2F")
    assertEqual(UrlEncode(":"), "%3A")
    assertEqual(UrlEncode("#"), "%23")
    assertEqual(UrlEncode("["), "%5B")
    assertEqual(UrlEncode("]"), "%5D")
    print "TestUrlEncode passed"
end sub

sub TestUrlEncodeInvalid()
    ' Test UrlEncode with invalid input
    assertEqual(UrlEncode(invalid), "")
    print "TestUrlEncodeInvalid passed"
end sub

sub TestUrlEncodeNoSpecialChars()
    ' Test UrlEncode passes through normal chars
    assertEqual(UrlEncode("hello"), "hello")
    print "TestUrlEncodeNoSpecialChars passed"
end sub

' ---- UrlEncode new behavior tests (RFC 3986 allow-list) ----

sub TestUrlEncodeNewBehavior()
    ' Criterion 5: allow-list characters encoded correctly
    ' Percent sign encoded first to prevent double-encoding
    assertEqual(UrlEncode("50% off"), "50%25%20off")
    ' Plus sign is NOT unreserved (RFC 3986) — encodes to %2B
    assertEqual(UrlEncode("C++"), "C%2B%2B")
    ' Non-ASCII (U+00EF = ï) encoded as 3-byte UTF-8: C3 AF
    assertEqual(UrlEncode("naïve"), "na%C3%AFve")
    ' Empty string
    assertEqual(UrlEncode(""), "")
    ' Only reserved character — plus sign encodes to %2B
    assertEqual(UrlEncode("+"), "%2B")
    print "TestUrlEncodeNewBehavior passed"
end sub

' ---- JoinStrings tests ----

sub TestJoinStrings()
    ' Test JoinStrings joins array elements
    parts = ["a", "b", "c"]
    assertEqual(JoinStrings(parts, ","), "a,b,c")
    assertEqual(JoinStrings(parts, " "), "a b c")
    assertEqual(JoinStrings(parts, "-"), "a-b-c")
    print "TestJoinStrings passed"
end sub

sub TestJoinStringsInvalid()
    ' Test JoinStrings with invalid input
    assertEqual(JoinStrings(invalid, ","), "")
    print "TestJoinStringsInvalid passed"
end sub

sub TestJoinStringsSingleElement()
    ' Test JoinStrings with single element
    parts = ["only"]
    assertEqual(JoinStrings(parts, ","), "only")
    print "TestJoinStringsSingleElement passed"
end sub

sub TestJoinStringsEmptyArray()
    ' Test JoinStrings with empty array
    parts = []
    assertEqual(JoinStrings(parts, ","), "")
    print "TestJoinStringsEmptyArray passed"
end sub

' ---- GenerateRandomId tests ----

sub TestGenerateRandomId()
    ' Test GenerateRandomId generates unique-ish IDs
    id1 = GenerateRandomId()
    id2 = GenerateRandomId()
    assertTrue(id1 <> invalid)
    assertTrue(id2 <> invalid)
    assertTrue(id1.Len() > 0)
    assertTrue(id2.Len() > 0)
    ' IDs should be different (with very high probability)
    assertTrue(id1 <> id2)
    print "TestGenerateRandomId passed"
end sub

sub TestGenerateRandomIdFormat()
    ' Test GenerateRandomId has correct format
    id = GenerateRandomId()
    ' Format: "number-number" (e.g., "123456789-987654321")
    parts = id.Split("-")
    assertEqual(parts.Count(), 2)
    print "TestGenerateRandomIdFormat passed"
end sub

' ---- SortKeyValue tests ----

sub TestSortKeyValueInvalidItem()
    ' Test SortKeyValue with invalid item
    assertEqual(SortKeyValue(invalid, "key"), 999999)
    print "TestSortKeyValueInvalidItem passed"
end sub

sub TestSortKeyValueMissingKey()
    ' Test SortKeyValue with missing key
    item = { name: "test" }
    assertEqual(SortKeyValue(item, "missing"), 999999)
    print "TestSortKeyValueMissingKey passed"
end sub

sub TestSortKeyValueInvalidValue()
    ' Test SortKeyValue with invalid value
    item = { key: invalid }
    assertEqual(SortKeyValue(item, "key"), 999999)
    print "TestSortKeyValueInvalidValue passed"
end sub

sub TestSortKeyValueValidNumber()
    ' Test SortKeyValue with valid number
    item = { key: 42 }
    assertEqual(SortKeyValue(item, "key"), 42)
    print "TestSortKeyValueValidNumber passed"
end sub

' ---- SortByEpisodeOrder tests ----

sub TestSortByEpisodeOrderInvalid()
    ' Test SortByEpisodeOrder with invalid input
    result = SortByEpisodeOrder(invalid)
    assertTrue(result <> invalid)
    assertEqual(result.Count(), 0)
    print "TestSortByEpisodeOrderInvalid passed"
end sub

sub TestSortByEpisodeOrderEmpty()
    ' Test SortByEpisodeOrder with empty array
    result = SortByEpisodeOrder([])
    assertTrue(result <> invalid)
    assertEqual(result.Count(), 0)
    print "TestSortByEpisodeOrderEmpty passed"
end sub

sub TestSortByEpisodeOrderPreservesInput()
    ' Test SortByEpisodeOrder does not modify input
    input = [{ season_number: 1, episode_number: 2, name: "A" }]
    result = SortByEpisodeOrder(input)
    assertEqual(result.Count(), 1)
    print "TestSortByEpisodeOrderPreservesInput passed"
end sub

' ---- NormalizeAlbumTrack tests ----

sub TestNormalizeAlbumTrackInvalid()
    ' Test NormalizeAlbumTrack with invalid input
    result = NormalizeAlbumTrack(invalid)
    assertTrue(result <> invalid)
    assertEqual(result.id, "")
    print "TestNormalizeAlbumTrackInvalid passed"
end sub

sub TestNormalizeAlbumTrackWithId()
    ' Test NormalizeAlbumTrack extracts id
    raw = { id: "track-123" }
    result = NormalizeAlbumTrack(raw)
    assertEqual(result.id, "track-123")
    print "TestNormalizeAlbumTrackWithId passed"
end sub

sub TestNormalizeAlbumTrackWithMetadata()
    ' Test NormalizeAlbumTrack reads metadata
    raw = { id: "t1", metadata: { title: "Song Title", artist: "Artist Name" } }
    result = NormalizeAlbumTrack(raw)
    assertEqual(result.name, "Song Title")
    print "TestNormalizeAlbumTrackWithMetadata passed"
end sub

' ---- NormalizeCollectionItem tests ----

sub TestNormalizeCollectionItemInvalid()
    ' Test NormalizeCollectionItem with invalid input
    result = NormalizeCollectionItem(invalid)
    assertTrue(result <> invalid)
    assertEqual(result.id, "")
    print "TestNormalizeCollectionItemInvalid passed"
end sub

sub TestNormalizeCollectionItemBasic()
    ' Test NormalizeCollectionItem extracts basic fields
    raw = { id: "col-1", name: "My Collection", type: "series" }
    result = NormalizeCollectionItem(raw)
    assertEqual(result.id, "col-1")
    assertEqual(result.name, "My Collection")
    assertEqual(result.type, "series")
    print "TestNormalizeCollectionItemBasic passed"
end sub

' ---- SortByTrackOrder tests ----

sub TestSortByTrackOrderInvalid()
    ' Test SortByTrackOrder with invalid input
    result = SortByTrackOrder(invalid)
    assertTrue(result <> invalid)
    assertEqual(result.Count(), 0)
    print "TestSortByTrackOrderInvalid passed"
end sub

sub TestSortByTrackOrderEmpty()
    ' Test SortByTrackOrder with empty array
    result = SortByTrackOrder([])
    assertTrue(result <> invalid)
    assertEqual(result.Count(), 0)
    print "TestSortByTrackOrderEmpty passed"
end sub

' ---- TrackCaption tests ----

sub TestTrackCaptionInvalid()
    ' Test TrackCaption with invalid input
    assertEqual(TrackCaption(invalid), "")
    print "TestTrackCaptionInvalid passed"
end sub

sub TestTrackCaptionNoTrackNumber()
    ' Test TrackCaption without track number
    track = { name: "My Song" }
    assertEqual(TrackCaption(track), "My Song")
    print "TestTrackCaptionNoTrackNumber passed"
end sub

sub TestTrackCaptionWithTrackNumber()
    ' Test TrackCaption with track number
    track = { name: "My Song", track_number: 5 }
    caption = TrackCaption(track)
    assertTrue(Left(caption, 2) = "5.")
    print "TestTrackCaptionWithTrackNumber passed"
end sub

sub TestTrackCaptionWithDuration()
    ' Test TrackCaption includes duration
    track = { name: "My Song", track_number: 1, duration_secs: 180 }
    caption = TrackCaption(track)
    ' The .Instr member form exists only in some runtimes (brs serves it
    ' 0-based); the device-safe shape is the global three-arg Instr.
    assertTrue(Instr(1, caption, "3:00") > 0)
    print "TestTrackCaptionWithDuration passed"
end sub

' ---- AlbumCaption tests ----

sub TestAlbumCaptionInvalid()
    ' Test AlbumCaption with invalid input
    assertEqual(AlbumCaption(invalid), "")
    print "TestAlbumCaptionInvalid passed"
end sub

sub TestAlbumCaptionBasic()
    ' Test AlbumCaption without artist
    album = { name: "My Album" }
    assertEqual(AlbumCaption(album), "My Album")
    print "TestAlbumCaptionBasic passed"
end sub

sub TestAlbumCaptionWithArtist()
    ' Test AlbumCaption with artist
    album = { name: "My Album", artist: "My Artist" }
    caption = AlbumCaption(album)
    assertTrue(caption.Instr(0, "My Album") >= 0)
    assertTrue(caption.Instr(0, "My Artist") >= 0)
    print "TestAlbumCaptionWithArtist passed"
end sub

sub TestAlbumCaptionWithYear()
    ' Test AlbumCaption includes year
    album = { name: "My Album", artist: "Artist", year: 2024 }
    caption = AlbumCaption(album)
    assertTrue(caption.Instr(0, "2024") > 0)
    print "TestAlbumCaptionWithYear passed"
end sub

' ---- PhotoAlbumCaption tests ----

sub TestPhotoAlbumCaptionInvalid()
    ' Test PhotoAlbumCaption with invalid input
    assertEqual(PhotoAlbumCaption(invalid), "Undated")
    print "TestPhotoAlbumCaptionInvalid passed"
end sub

sub TestPhotoAlbumCaptionUnknown()
    ' Test PhotoAlbumCaption with "Unknown" date
    album = { date: "Unknown" }
    assertEqual(PhotoAlbumCaption(album), "Undated")
    print "TestPhotoAlbumCaptionUnknown passed"
end sub

sub TestPhotoAlbumCaptionEmpty()
    ' Test PhotoAlbumCaption with empty date
    album = { date: "" }
    assertEqual(PhotoAlbumCaption(album), "Undated")
    print "TestPhotoAlbumCaptionEmpty passed"
end sub

sub TestPhotoAlbumCaptionValid()
    ' Test PhotoAlbumCaption with valid date
    album = { date: "2024-01-15" }
    assertEqual(PhotoAlbumCaption(album), "2024-01-15")
    print "TestPhotoAlbumCaptionValid passed"
end sub

' ---- IsAdminUser tests ----

sub TestIsAdminUserInvalid()
    ' Test IsAdminUser with invalid input
    assertFalse(IsAdminUser(invalid))
    print "TestIsAdminUserInvalid passed"
end sub

sub TestIsAdminUserMissingKey()
    ' Test IsAdminUser with missing is_admin
    user = { name: "test" }
    assertFalse(IsAdminUser(user))
    print "TestIsAdminUserMissingKey passed"
end sub

sub TestIsAdminUserBooleanTrue()
    ' Test IsAdminUser with Boolean true
    user = { is_admin: true }
    assertTrue(IsAdminUser(user))
    print "TestIsAdminUserBooleanTrue passed"
end sub

sub TestIsAdminUserBooleanFalse()
    ' Test IsAdminUser with Boolean false
    user = { is_admin: false }
    assertFalse(IsAdminUser(user))
    print "TestIsAdminUserBooleanFalse passed"
end sub

sub TestIsAdminUserIntegerOne()
    ' Test IsAdminUser with Integer 1
    user = { is_admin: 1 }
    assertTrue(IsAdminUser(user))
    print "TestIsAdminUserIntegerOne passed"
end sub

sub TestIsAdminUserIntegerZero()
    ' Test IsAdminUser with Integer 0
    user = { is_admin: 0 }
    assertFalse(IsAdminUser(user))
    print "TestIsAdminUserIntegerZero passed"
end sub

' ---- IsTruthyFlag tests ----

sub TestIsTruthyFlagInvalid()
    ' Test IsTruthyFlag with invalid container
    assertFalse(IsTruthyFlag(invalid, "key"))
    print "TestIsTruthyFlagInvalid passed"
end sub

sub TestIsTruthyFlagNonAssociativeArray()
    ' Test IsTruthyFlag with non-assocarray
    assertFalse(IsTruthyFlag("string", "key"))
    assertFalse(IsTruthyFlag(42, "key"))
    print "TestIsTruthyFlagNonAssociativeArray passed"
end sub

sub TestIsTruthyFlagMissingKey()
    ' Test IsTruthyFlag with missing key
    container = { name: "test" }
    assertFalse(IsTruthyFlag(container, "missing"))
    print "TestIsTruthyFlagMissingKey passed"
end sub

sub TestIsTruthyFlagTrue()
    ' Test IsTruthyFlag with true value
    container = { flag: true }
    assertTrue(IsTruthyFlag(container, "flag"))
    print "TestIsTruthyFlagTrue passed"
end sub

sub TestIsTruthyFlagFalse()
    ' Test IsTruthyFlag with false value
    container = { flag: false }
    assertFalse(IsTruthyFlag(container, "flag"))
    print "TestIsTruthyFlagFalse passed"
end sub

sub TestIsTruthyFlagIntegerOne()
    ' Test IsTruthyFlag with Integer 1
    container = { flag: 1 }
    assertTrue(IsTruthyFlag(container, "flag"))
    print "TestIsTruthyFlagIntegerOne passed"
end sub

' ---- RatingLabel tests ----

sub TestRatingLabelValid()
    ' Test RatingLabel with valid ratings
    assertEqual(RatingLabel(0), "G")
    assertEqual(RatingLabel(1), "PG")
    assertEqual(RatingLabel(2), "PG-13")
    assertEqual(RatingLabel(3), "R")
    assertEqual(RatingLabel(4), "NC-17")
    assertEqual(RatingLabel(5), "X")
    assertEqual(RatingLabel(6), "UNRATED")
    print "TestRatingLabelValid passed"
end sub

sub TestRatingLabelOutOfRange()
    ' Test RatingLabel with out-of-range values
    assertEqual(RatingLabel(-1), "UNRATED")
    assertEqual(RatingLabel(7), "UNRATED")
    assertEqual(RatingLabel(100), "UNRATED")
    print "TestRatingLabelOutOfRange passed"
end sub

' ---- PlayableTypes tests ----

' Device-safe membership scan: roArray exposes no IndexOf on the device
' (and brs does not either — measured), so the old .IndexOf arms could never
' have executed anywhere; a plain loop is the shape that works on both.
function __typeListHas(arr as Object, want as String) as Boolean
    for each e in arr
        if e = want then return true
    end for
    return false
end function

sub TestPlayableTypes()
    ' Test PlayableTypes returns expected array
    types = PlayableTypes()
    assertTrue(types <> invalid)
    assertEqual(types.Count(), 6)
    assertTrue(__typeListHas(types, "movie"), "movie in playable types")
    assertTrue(__typeListHas(types, "episode"), "episode in playable types")
    assertTrue(__typeListHas(types, "video"), "video in playable types")
    assertTrue(__typeListHas(types, "audio"), "audio in playable types")
    assertTrue(__typeListHas(types, "track"), "track in playable types")
    assertTrue(__typeListHas(types, "audiobook"), "audiobook in playable types")
    print "TestPlayableTypes passed"
end sub

' ---- Utf8BytesForCodePoint (W13L3 RT-041, review roku__secnet #5) ----
' The repo's single UTF-8 law: code point -> 1..4 byte values. UrlEncode
' percent-escapes these bytes (its live "naïve" -> na%C3%AFve pin covers the
' percent-escape leg); SyncPlayPasswordHash digests the raw bytes. Pure
' integer in / integer array out - fully live headless (no roByteArray
' needed), so this table runs in the battery, not only on-device.
sub TestUtf8BytesForCodePointTruthTable()
    ' ASCII: identity single byte (boundaries: 0, 127).
    a = Utf8BytesForCodePoint(97)
    assertEqual(a.Count(), 1)
    assertEqual(a[0], 97)
    z = Utf8BytesForCodePoint(127)
    assertEqual(z.Count(), 1)
    assertEqual(z[0], 127)
    ' 2-byte family (U+00E9 e-acute -> C3 A9 = [195,169]).
    e = Utf8BytesForCodePoint(233)
    assertEqual(e.Count(), 2)
    assertEqual(e[0], 195)
    assertEqual(e[1], 169)
    ' 2-byte boundary (U+07FF -> DF BF).
    b = Utf8BytesForCodePoint(2047)
    assertEqual(b.Count(), 2)
    assertEqual(b[0], 223)
    assertEqual(b[1], 191)
    ' 3-byte family (U+20AC EURO -> E2 82 AC = [226,130,172], probe-measured
    ' headless).
    u = Utf8BytesForCodePoint(8364)
    assertEqual(u.Count(), 3)
    assertEqual(u[0], 226)
    assertEqual(u[1], 130)
    assertEqual(u[2], 172)
    ' 3-byte top-of-range boundary (U+FFFF -> EF BF BF, probe-measured).
    ' NOTE the variable is mx, never m: `m` is BrightScript's reserved
    ' scope-pointer token and rebinding it collapses a local to the
    ' ambient AA (a probe's m.Count() answered 0 on exactly these bytes).
    mx = Utf8BytesForCodePoint(65535)
    assertEqual(mx.Count(), 3)
    assertEqual(mx[0], 239)
    assertEqual(mx[1], 191)
    assertEqual(mx[2], 191)
    ' 4-byte family (U+10437 DESERET LETTER YEA -> F0 90 90 B7, probe-measured).
    s = Utf8BytesForCodePoint(66615)
    assertEqual(s.Count(), 4)
    assertEqual(s[0], 240)
    assertEqual(s[1], 144)
    assertEqual(s[2], 144)
    assertEqual(s[3], 183)
    print "TestUtf8BytesForCodePointTruthTable passed"
end sub

' W14L1 RT-041 fold-in: the string-level UTF-8 fold the join-password
' digest now routes through. Every byte law pinned per-code-point above
' is composed HERE over whole strings - and the digest call-site wiring
' is pinned statically by Check 99 (the roEVPDigest leg stops headless
' execution short of the loop, so this vector pin + that static leg are
' the full conviction the reviewer's M-041A proved missing).
sub TestUtf8BytesFromStringTruthTable()
    ' ASCII identity + multibyte folds, probe-truth-tabled vectors.
    empty = Utf8BytesFromString("")
    assertEqual(empty.Count(), 0)

    ab = Utf8BytesFromString("ab")
    assertEqual(ab.Count(), 2)
    assertEqual(ab[0], 97)
    assertEqual(ab[1], 98)

    cafe = Utf8BytesFromString("café")
    assertEqual(cafe.Count(), 5)
    assertEqual(cafe[0], 99)
    assertEqual(cafe[1], 97)
    assertEqual(cafe[2], 102)
    assertEqual(cafe[3], 195)
    assertEqual(cafe[4], 169)

    euro = Utf8BytesFromString("€")
    assertEqual(euro.Count(), 3)
    assertEqual(euro[0], 226)
    assertEqual(euro[1], 130)
    assertEqual(euro[2], 172)

    mixed = Utf8BytesFromString("a€b")
    assertEqual(mixed.Count(), 5)
    assertEqual(mixed[0], 97)
    assertEqual(mixed[4], 98)
    print "TestUtf8BytesFromStringTruthTable passed"
end sub

' ---- RT-092 boxed-type-lift helpers (review roku__exploiter #1) ----
' The cohort choke: every DecodeJson scalar that crosses into a typed String
' field, an ordered numeric compare, or arithmetic routes through these three.
' Static per-site pins live in Check 100; these are the behavior table so a
' re-boxed site (or a broken helper) reddens both ways.

sub TestIsBoxedNumberTruthTable()
    ' The whole numeric family (intrinsic + ro names) answers true.
    assertTrue(IsBoxedNumber(5))
    assertTrue(IsBoxedNumber(-1))
    assertTrue(IsBoxedNumber(2.5))
    assertTrue(IsBoxedNumber(0))
    ' Non-numeric shapes answer false - including a numeric STRING and true,
    ' the two the old `<> invalid` guard waved straight through to `Int()`.
    assertFalse(IsBoxedNumber("5"))
    assertFalse(IsBoxedNumber(true))
    assertFalse(IsBoxedNumber(false))
    assertFalse(IsBoxedNumber(invalid))
    assertFalse(IsBoxedNumber({}))
    assertFalse(IsBoxedNumber([]))
    print "TestIsBoxedNumberTruthTable passed"
end sub

sub TestTextOrEmptyTruthTable()
    ' A real string is byte-identical.
    assertEqual(TextOrEmpty("hello"), "hello")
    assertEqual(TextOrEmpty(""), "")
    ' invalid and every non-string box answer "" (the empty-text sentinel)
    ' instead of crashing the downstream .text= write / string compare.
    assertEqual(TextOrEmpty(invalid), "")
    assertEqual(TextOrEmpty(456), "")
    assertEqual(TextOrEmpty({}), "")
    assertEqual(TextOrEmpty([]), "")
    assertEqual(TextOrEmpty(true), "")
    print "TestTextOrEmptyTruthTable passed"
end sub

sub TestNormalizeCollectionItemLiftsMalformedShapes()
    ' Happy path: a well-formed row keeps every value verbatim.
    good = NormalizeCollectionItem({ id: "c1", name: "Star Wars", type: "movie", overview: "A film", year: 1977 })
    assertEqual(good.id, "c1")
    assertEqual(good.name, "Star Wars")
    assertEqual(good.type, "movie")
    assertEqual(good.overview, "A film")
    assertEqual(good.year, 1977)

    ' Wire drift: name/overview arrive boxed as numbers and type as an AA.
    ' The old `<> invalid` guards waved these through to a crashing .text=
    ' write; the lift answers "" (no dead button, no Type Mismatch).
    bad = NormalizeCollectionItem({ id: 12, name: 456, type: { a: 1 }, metadata: { overview: 789, year: "2020" } })
    assertEqual(bad.id, "")
    assertEqual(bad.name, "")
    assertEqual(bad.type, "")
    assertEqual(bad.overview, "")
    assertTrue(bad.year = invalid)

    ' metadata as a bare string (the docblock's named hazard) is not read as an AA.
    strMeta = NormalizeCollectionItem({ name: "X", metadata: "not-an-aa" })
    assertEqual(strMeta.name, "X")
    assertEqual(strMeta.overview, "")

    ' invalid row collapses to the empty sentinel shape.
    nulled = NormalizeCollectionItem(invalid)
    assertEqual(nulled.id, "")
    assertEqual(nulled.name, "")
    assertTrue(nulled.year = invalid)
    print "TestNormalizeCollectionItemLiftsMalformedShapes passed"
end sub

' ---- IsImageUrlAdmissible tests (ROK-14 / ROK-36 image-lane leaf) ----

sub TestIsImageUrlAdmissibleLeafRefusals()
    https = "https://phlix.example.com"
    ' pkg:/ placeholder and root-relative paths always pass.
    assertTrue(IsImageUrlAdmissible(https, "pkg:/images/placeholder.png"))
    assertTrue(IsImageUrlAdmissible(https, "/api/v1/images/1.jpg"))
    assertTrue(IsImageUrlAdmissible(https, "https://cdn.example.com/a.jpg"))
    ' http downgrade off an https origin is refused; http origin keeps http.
    assertFalse(IsImageUrlAdmissible(https, "http://cdn.example.com/a.jpg"))
    assertTrue(IsImageUrlAdmissible("http://192.168.1.5:8096", "http://192.168.1.5:8096/a.jpg"))
    ' foreign / hostile shapes: file://, data://, userinfo games, blank, non-string.
    assertFalse(IsImageUrlAdmissible(https, "file:///etc/passwd"))
    assertFalse(IsImageUrlAdmissible(https, "data://x"))
    assertFalse(IsImageUrlAdmissible(https, "https://phlix.example.com@evil.example/a.jpg"))
    assertFalse(IsImageUrlAdmissible(https, ""))
    assertFalse(IsImageUrlAdmissible(https, "   "))
    assertFalse(IsImageUrlAdmissible(https, invalid))
    assertFalse(IsImageUrlAdmissible(https, 42))
    print "TestIsImageUrlAdmissibleLeafRefusals passed"
end sub

' ---- WatchStateCaption tests (ROK-S23 / ROK-24 watched/progress cue) ----

sub TestWatchStateCaptionWatchedWins()
    ' A watched row says the (caller-localized) label even with progress numbers.
    ud = { watched: true, position_ticks: 10, duration_ticks: 100, progress_percent: 10 }
    assertEqual(WatchStateCaption(ud, "Watched"), "Watched")
    print "TestWatchStateCaptionWatchedWins passed"
end sub

sub TestWatchStateCaptionPercentFromServerOrTicks()
    assertEqual(WatchStateCaption({ watched: false, progress_percent: 42.5 }, "Watched"), "42%")
    ' ticks fallback when progress_percent is absent
    assertEqual(WatchStateCaption({ watched: false, position_ticks: 300, duration_ticks: 1000 }, "Watched"), "30%")
    ' a started row under 1% earns 1%; clamp holds at 100
    assertEqual(WatchStateCaption({ watched: false, position_ticks: 1, duration_ticks: 1000000 }, "Watched"), "1%")
    assertEqual(WatchStateCaption({ watched: false, progress_percent: 400 }, "Watched"), "100%")
    print "TestWatchStateCaptionPercentFromServerOrTicks passed"
end sub

sub TestWatchStateCaptionNeverRendersBlind()
    ' Absent / non-AA / empty / zero progress -> no line, not a lie.
    assertEqual(WatchStateCaption(invalid, "Watched"), "")
    assertEqual(WatchStateCaption("nope", "Watched"), "")
    assertEqual(WatchStateCaption({}, "Watched"), "")
    assertEqual(WatchStateCaption({ watched: false, position_ticks: 0, duration_ticks: 0, progress_percent: 0 }, "Watched"), "")
    assertEqual(WatchStateCaption({ watched: "yes", position_ticks: "5" }, "Watched"), "")
    print "TestWatchStateCaptionNeverRendersBlind passed"
end sub

sub TestSettingsRowActionMapping()
    ' ROK-S34: the Down-panel row dispatch, including the Watch Together row.
    assertEqual(SettingsRowAction(0), "audio")
    assertEqual(SettingsRowAction(1), "subtitle")
    assertEqual(SettingsRowAction(2), "captionMode")
    assertEqual(SettingsRowAction(3), "watchTogether")
    assertEqual(SettingsRowAction(4), "")
    assertEqual(SettingsRowAction(-1), "")
    print "TestSettingsRowActionMapping passed"
end sub

' ---- S-roku-26 [phlix-roku-025]: direct-play gate decision table ----
' The signer-minted /media/{uuid}/stream?exp=..&sig=.. URLs are root-relative
' and dotless; the gate must join them to the origin and resolve the format
' through the server-declared container. The subs below are the decision table
' the plan's acceptance demands; PlayerScene wires exactly these two calls.

sub TestAbsolutizeStreamUrlPassesAbsoluteThrough()
    ' Live TV / hub synthesized absolute URLs ride unchanged.
    assertEqual(AbsolutizeStreamUrl("https://ph.example", "https://other/media/x/stream?sig=1"), "https://other/media/x/stream?sig=1")
    assertEqual(AbsolutizeStreamUrl("https://ph.example", "http://ph.example:8096/stream.m3u8"), "http://ph.example:8096/stream.m3u8")
    print "TestAbsolutizeStreamUrlPassesAbsoluteThrough passed"
end sub

sub TestAbsolutizeStreamUrlJoinsRootRelative()
    ' The server's actual mint shape: root-relative + signed query.
    assertEqual(AbsolutizeStreamUrl("https://ph.example", "/media/011ac181/stream?exp=17&sig=abc"), "https://ph.example/media/011ac181/stream?exp=17&sig=abc")
    assertEqual(AbsolutizeStreamUrl("https://ph.example/", "/media/x/stream"), "https://ph.example/media/x/stream")
    assertEqual(AbsolutizeStreamUrl("http://lan.local:7900", "/media/x/stream?sig=2"), "http://lan.local:7900/media/x/stream?sig=2")
    print "TestAbsolutizeStreamUrlJoinsRootRelative passed"
end sub

sub TestAbsolutizeStreamUrlRefusesUnjoinableShapes()
    assertEqual(AbsolutizeStreamUrl("https://ph.example", invalid), "")
    assertEqual(AbsolutizeStreamUrl("https://ph.example", ""), "")
    assertEqual(AbsolutizeStreamUrl("https://ph.example", "   "), "")
    assertEqual(AbsolutizeStreamUrl("https://ph.example", "media/x/stream"), "")
    assertEqual(AbsolutizeStreamUrl("https://ph.example", "nope:"), "")
    ' A root-relative URL has nothing to join to without a usable origin.
    assertEqual(AbsolutizeStreamUrl(invalid, "/media/x/stream"), "")
    assertEqual(AbsolutizeStreamUrl("", "/media/x/stream"), "")
    assertEqual(AbsolutizeStreamUrl("ftp://host", "/media/x/stream"), "")
    print "TestAbsolutizeStreamUrlRefusesUnjoinableShapes passed"
end sub

sub TestResolveStreamFormatDottedUrlOwnsTheAnswer()
    ' Known dot extensions resolve from the URL itself - query-stripped, so a
    ' SIGNED dotted URL classifies now (the legacy GetFileExtension path saw
    ' "mp4?exp=.." and answered "", silently condemning healthy URLs).
    assertEqual(ResolveStreamFormat("https://h/x/movie.mp4?exp=1&sig=a", ""), "mp4")
    assertEqual(ResolveStreamFormat("https://h/x/playlist.m3u8?sig=b", ""), "hls")
    assertEqual(ResolveStreamFormat("https://h/x/clip.MOV", ""), "mp4")
    assertEqual(ResolveStreamFormat("https://h/x/show.mkv", ""), "mkv")
    print "TestResolveStreamFormatDottedUrlOwnsTheAnswer passed"
end sub

sub TestResolveStreamFormatDotlessServerStreamUsesDeclaredContainer()
    ' THE decision the finding starved: dotless server stream URL + the item's
    ' declared path (MediaItemShaper basename for members, full path for
    ' admins) resolves through GetStreamFormat's platform-valid table.
    assertEqual(ResolveStreamFormat("https://h/media/011ac181/stream?exp=17&sig=abc", "movie.mkv"), "mkv")
    assertEqual(ResolveStreamFormat("https://h/media/011ac181/stream?exp=17&sig=abc", "movie.mp4"), "mp4")
    assertEqual(ResolveStreamFormat("https://h/media/011ac181/stream", "Movie.M4V"), "mp4")
    assertEqual(ResolveStreamFormat("https://h/media/011ac181/stream?sig=x", "/data/library/Movie.mov"), "mp4")
    assertEqual(ResolveStreamFormat("https://h/media/9/stream", "song.mp3"), "mp3")
    print "TestResolveStreamFormatDotlessServerStreamUsesDeclaredContainer passed"
end sub

sub TestResolveStreamFormatUnknownDeclaredContainerClaimsNothing()
    ' RT-105's claim-nothing contract survives the widening: an honestly
    ' unknown declared container still answers "" and takes the transcode lane.
    assertEqual(ResolveStreamFormat("https://h/media/9/stream?exp=1&sig=a", "show.webm"), "")
    assertEqual(ResolveStreamFormat("https://h/media/9/stream?exp=1&sig=a", "clip.avi"), "")
    assertEqual(ResolveStreamFormat("https://h/media/9/stream", "no_extension"), "")
    assertEqual(ResolveStreamFormat("https://h/media/9/stream", invalid), "")
    assertEqual(ResolveStreamFormat("https://h/media/9/stream", ""), "")
    print "TestResolveStreamFormatUnknownDeclaredContainerClaimsNothing passed"
end sub

sub TestResolveStreamFormatForeignShapesClaimNothing()
    ' Dotless URLs that are NOT the server stream shape never borrow the
    ' declared container, and junk/empty input answers "".
    assertEqual(ResolveStreamFormat("https://other.example/stream", "movie.mkv"), "")
    assertEqual(ResolveStreamFormat("https://h/media/9/segment?sig=1", "movie.mkv"), "")
    assertEqual(ResolveStreamFormat("https://h/x/whatever", "movie.mkv"), "")
    assertEqual(ResolveStreamFormat(invalid, "movie.mkv"), "")
    assertEqual(ResolveStreamFormat("", ""), "")
    assertEqual(ResolveStreamFormat("https://h/x/unknown.bin", ""), "")
    print "TestResolveStreamFormatForeignShapesClaimNothing passed"
end sub

' ---- UrlEncode builder-based single pass [phlix-roku-080] ----
' The encoder moved from per-character immutable-string appends to a mutable
' roString accumulator. These pins hold the byte-identical output law: the
' full unreserved/reserved matrix, control bytes, and a long-input exact
' comparison that the old loop and the builder must both satisfy.

sub TestUrlEncodeBuilderFullMatrix()
    ' One pass over the whole behavior table: unreserved pass-through
    ' (letters, digits, - . _ ~) interleaved with every escape class,
    ' including the %25-first law.
    assertEqual(UrlEncode("a b&c=d?e/f:g#h[i]j%k~l_m.n-oP0zZ"), "a%20b%26c%3Dd%3Fe%2Ff%3Ag%23h%5Bi%5Dj%25k~l_m.n-oP0zZ")
    print "TestUrlEncodeBuilderFullMatrix passed"
end sub

sub TestUrlEncodeBuilderControlBytes()
    ' Control characters are reserved: 3-char escapes, uppercase hex.
    ' (Chr(0) is NOT pinned headless - brs collapses it to the empty string,
    ' the measured gap already logged for ContentIdGuard's NUL test; the
    ' device encodes NUL via the same "%" + ByteToHex arm as every other
    ' reserved byte.)
    assertEqual(UrlEncode(Chr(9)), "%09")
    assertEqual(UrlEncode(Chr(13) + Chr(10)), "%0D%0A")
    assertEqual(UrlEncode(Chr(1)), "%01")
    print "TestUrlEncodeBuilderControlBytes passed"
end sub

sub TestUrlEncodeBuilderLongExact()
    ' 200 repetitions of a mixed token - the exact whole-string comparison
    ' the builder must produce in one pass (the old O(n^2) loop shape is
    ' what this change retired; the OUTPUT law is pinned unchanged).
    input = ""
    expected = ""
    for i = 1 to 200
        input = input + "ab c"
        expected = expected + "ab%20c"
    end for
    result = UrlEncode(input)
    assertEqual(result, expected)
    assertEqual(Len(result), 1200)
    print "TestUrlEncodeBuilderLongExact passed"
end sub

' ===============================================================
' S-roku-005 r1 [review roku-005 major] — hostile-shape legs for the
' six Utilities.brs helpers this step belted. The cure landed in
' EpisodeCaption / NormalizeAlbumTrack / TrackCaption / AlbumCaption /
' PhotoAlbumCaption / FormatExifSummary, but the seat's acceptance
' ("hostile-shape fixtures run every helper without thread abort") was
' only convicted for the component half: the pre-existing legs above are
' benign-shape (invalid / string id / `track_number: 5`), and
' EpisodeCaption and FormatExifSummary had NO test anywhere. A future
' edit that drops the IsBoxedNumber / TextOrEmpty gate in one of these
' bodies reddened nothing. These legs feed each helper the era's own
' vectors — a quoted number where a number belongs, a boxed number where
' a string belongs, and a third shape (AA / Array / Boolean) that must
' answer NEITHER arm — the same shapes ListTaskCaptionBelt and
' EpisodeListTaskSeasonBelt use (hand-built; brs has no DecodeJson, so a
' native String stands in for the device's quoted-number roString and a
' native Integer/Float for the roInteger family — the predicates are
' type()-based, so each family answers identically).
'
' Two of the malformed arms route through Translate (the "Undated" and
' "ISO " catalog copies), which brs 0.45 cannot execute — the documented
' LoadLocaleStrings function-object wall this file already carries three
' of. Those two legs ride EXCLUDED_TESTS with measured reasons and are
' pinned by EXCLUSION_CHECKS; each helper's belt DECISION is still
' convicted headless by the predicate-shape leg below plus the arms that
' answer without touching the catalog.
' ===============================================================

sub TestCaptionBeltPredicateShapes()
    ' The predicates the six bodies gate on, pinned against the EXACT
    ' literal shapes the vectors below feed them: a quoted number is not
    ' the numeric family (so no str(Int(...)) crossing), a native
    ' number is, a boxed number is not text (so the lift drops it before
    ' the plus-concat / typed sink), and invalid is absence, not shape.
    ' Naming TextOrEmpty()/IsBoxedNumber() here is also the walker's
    ' load-set edge for the legs beneath it.
    assertTrue(IsBoxedNumber(2024), "a native integer is the numeric family - admitted")
    assertTrue(IsBoxedNumber(2.5), "a native float is the numeric family - admitted")
    assertFalse(IsBoxedNumber("2024"), "a quoted number is the string family - NOT admitted")
    assertFalse(IsBoxedNumber(true), "a boolean is not the numeric family")
    assertFalse(IsBoxedNumber({}), "an assocarray is not the numeric family")
    assertFalse(IsBoxedNumber(invalid), "invalid is absence, not a number")
    assertEqual(TextOrEmpty(42), "", "a boxed number lifts to the empty sentinel")
    assertEqual(TextOrEmpty("2024-01-15"), "2024-01-15", "a real string passes the lift untouched")
    assertEqual(TextOrEmpty({}), "", "an assocarray lifts to the empty sentinel")
    assertEqual(TextOrEmpty(invalid), "", "invalid lifts to the empty sentinel")
    print "TestCaptionBeltPredicateShapes passed"
end sub

sub TestEpisodeCaptionLiftsMalformedShapes()
    ' Helper at source/lib/Utilities.brs (EpisodeCaption) — previously
    ' untested anywhere in the repo. NO-REGRESSION: the well-formed row
    ' composes byte-identically.
    assertEqual(EpisodeCaption({ name: "Pilot", episode_number: 3 }), "E3. Pilot")
    assertEqual(EpisodeCaption({ episode_title: "Arrival", name: "Fallback", episode_number: 1 }), "E1. Arrival")
    ' name-as-number: the old gate waved 42 into the typed Title/concat
    ' sink; TextOrEmpty drops it and the number arm still captions.
    assertEqual(EpisodeCaption({ name: 42, episode_number: 7 }), "E7. ", "a boxed-number name drops; the episode number survives")
    ' episode_title as a boxed number falls through to the real name.
    assertEqual(EpisodeCaption({ episode_title: 42, name: "Rising" }), "Rising", "a boxed-number title yields to the name")
    ' THE CONVICTION LEG: a quoted episode_number. Pre-cure it rode into
    ' str(Int(...)) — measured abort 'Provided arguments don't match Int's
    ' signature'. Post-cure IsBoxedNumber refuses the string family and the
    ' row answers the name alone.
    assertEqual(EpisodeCaption({ name: "Pilot", episode_number: "3" }), "Pilot", "a quoted episode_number is shape-gated out, never Int()'d")
    ' A third shape answers NEITHER arm: no caption, no abort.
    assertEqual(EpisodeCaption({ name: { a: 1 }, episode_number: { b: 2 } }), "", "an AA name + AA number answer the empty caption")
    assertEqual(EpisodeCaption({ name: [1], episode_number: true }), "", "an array name + boolean number answer the empty caption")
    assertEqual(EpisodeCaption(invalid), "", "invalid answers the empty caption")
    print "TestEpisodeCaptionLiftsMalformedShapes passed"
end sub

sub TestNormalizeAlbumTrackLiftsMalformedShapes()
    ' NO-REGRESSION: a well-formed raw row keeps every value verbatim.
    good = NormalizeAlbumTrack({ id: "t1", name: "Song", artist: "Performer", track_number: 5, disc_number: 1, duration_secs: 180 })
    assertEqual(good.id, "t1")
    assertEqual(good.name, "Song")
    assertEqual(good.artist, "Performer")
    assertEqual(good.track_number, 5)
    assertEqual(good.duration_secs, 180)
    ' Wire drift: id/name arrive boxed as numbers and artist as an AA.
    ' Pre-cure each one met a String sink (measured 'Attempting to add
    ' non-homogeneous values'); post-cure the lift answers "" for all three.
    bad = NormalizeAlbumTrack({ id: 12, name: 456, artist: { a: 1 }, track_number: "5", disc_number: "2", duration_secs: "180", metadata: { title: 789, artist: "Meta", track_number: 4, duration_secs: 90 } })
    assertEqual(bad.id, "", "a boxed-number id lifts to the empty sentinel")
    assertEqual(bad.name, "", "a boxed-number metadata title AND top-level name both lift to empty")
    assertEqual(bad.artist, "Meta", "an AA top-level artist falls through to the metadata string")
    ' A present-but-quoted top-level number now falls through to the
    ' metadata's admitted number — the old gate waved the quoted value
    ' straight into Int() (measured abort).
    assertEqual(bad.track_number, 4, "a quoted top-level track_number falls through to the boxed metadata one")
    assertEqual(bad.disc_number, 0, "a quoted disc_number with no metadata arm stays at the default")
    assertEqual(bad.duration_secs, 90, "a quoted top-level duration falls through to the boxed metadata one")
    ' metadata as a bare string (the docblock's named hazard) is not read.
    strMeta = NormalizeAlbumTrack({ id: "t", name: "N", metadata: "not-an-aa" })
    assertEqual(strMeta.name, "N")
    assertEqual(strMeta.track_number, 0)
    ' invalid collapses to the sentinel shape.
    nulled = NormalizeAlbumTrack(invalid)
    assertEqual(nulled.id, "")
    assertEqual(nulled.track_number, 0)
    print "TestNormalizeAlbumTrackLiftsMalformedShapes passed"
end sub

sub TestTrackCaptionLiftsMalformedShapes()
    ' NO-REGRESSION: the native row composes exactly as before the belt.
    assertEqual(TrackCaption({ name: "Song", track_number: 3, duration_secs: 180 }), "3. Song  (3:00)")
    ' THE quoted-number arms: pre-cure both met str(Int(...)) /
    ' FormatTime's typed numeric crossing (measured aborts).
    assertEqual(TrackCaption({ name: "S", track_number: "5" }), "S", "a quoted track_number is shape-gated out, never Int()'d")
    assertEqual(TrackCaption({ name: "S", duration_secs: "180" }), "S", "a quoted duration_secs is shape-gated out, never crossed")
    ' name-as-number: pre-cure 42 met the plus-concat (measured abort).
    assertEqual(TrackCaption({ name: 42, track_number: 3 }), "3. ", "a boxed-number name drops; the track number survives")
    ' Third shapes answer neither arm.
    assertEqual(TrackCaption({ name: { a: 1 }, track_number: [3], duration_secs: true }), "", "AA name + array number + boolean duration answer the empty caption")
    assertEqual(TrackCaption(invalid), "", "invalid answers the empty caption")
    print "TestTrackCaptionLiftsMalformedShapes passed"
end sub

sub TestAlbumCaptionLiftsMalformedShapes()
    ' NO-REGRESSION: the native row composes exactly as before the belt.
    assertEqual(AlbumCaption({ name: "My Album", artist: "My Artist", year: 2024 }), "My Album — My Artist (2024)")
    assertEqual(AlbumCaption({ name: "My Album" }), "My Album")
    ' THE quoted-year arm: pre-cure "2024" met str(Int(...)) (measured
    ' abort); post-cure the gate refuses the string family and the year
    ' segment is simply absent.
    assertEqual(AlbumCaption({ name: "A", artist: "B", year: "2024" }), "A — B", "a quoted year is shape-gated out, never Int()'d")
    ' name-as-number / artist-as-number: pre-cure each met the plus-concat
    ' (measured aborts).
    assertEqual(AlbumCaption({ name: 42, artist: "B" }), " — B", "a boxed-number name drops; the artist still composes")
    assertEqual(AlbumCaption({ name: "A", artist: 7 }), "A", "a boxed-number artist drops; the name survives")
    ' Third shapes answer no arm at all.
    assertEqual(AlbumCaption({ name: { a: 1 }, artist: [2], year: true }), "", "AA name + array artist + boolean year answer the empty caption")
    assertEqual(AlbumCaption(invalid), "", "invalid answers the empty caption")
    print "TestAlbumCaptionLiftsMalformedShapes passed"
end sub

sub TestPhotoAlbumCaptionDateArmsSurviveBelt()
    ' The headless-runnable half of PhotoAlbumCaption's belt: a real date
    ' and a numeric STRING date both ride TextOrEmpty untouched (no
    ' regression), and a bare AA date is admitted nowhere as text — the
    ' malformed-box arms that answer the catalog "Undated" ride
    ' TestPhotoAlbumCaptionBoxedDateDropsToUndated (device venue).
    assertEqual(PhotoAlbumCaption({ date: "2024-01-15" }), "2024-01-15")
    assertEqual(PhotoAlbumCaption({ date: "2024" }), "2024")
    print "TestPhotoAlbumCaptionDateArmsSurviveBelt passed"
end sub

sub TestPhotoAlbumCaptionBoxedDateDropsToUndated()
    ' THE malformed-box arm: {"date":2024} — a number where the label's
    ' String compares belong. Pre-cure it met `date = ""` / `= "Unknown"`
    ' and then the typed return (measured era: the device aborts the photo
    ' grid render). Post-cure TextOrEmpty drops it to "" and the row
    ' answers the localized "Undated" — paired against Translate so the
    ' leg holds in BOTH catalog states (the CaptionsMode idiom).
    assertEqual(PhotoAlbumCaption({ date: 2024 }), Translate("utilities_photo_album_undated"), "a boxed-number date answers the undated label, never an abort")
    assertEqual(PhotoAlbumCaption({ date: { y: 1 } }), Translate("utilities_photo_album_undated"), "an AA date answers the undated label")
    print "TestPhotoAlbumCaptionBoxedDateDropsToUndated passed"
end sub

sub TestFormatExifSummaryLiftsMalformedShapes()
    ' Helper at source/lib/Utilities.brs (FormatExifSummary) — previously
    ' untested anywhere in the repo. NO-REGRESSION: the fully native photo
    ' row composes every line.
    native = FormatExifSummary({ camera_make: "Canon", camera_model: "R5", lens: "24-70", aperture: "f/2.8", shutter_speed: "1/60", focal_length: "50mm", width: 4000, height: 3000, date_taken_formatted: "2024-01-15", gps_display: "1, 2" })
    assertTrue(Instr(1, native, "Canon R5") > 0, "the camera line survives")
    assertTrue(Instr(1, native, "24-70") > 0, "the lens line survives")
    assertTrue(Instr(1, native, "f/2.8") > 0, "the settings line survives")
    assertTrue(Instr(1, native, "4000") > 0, "the dimensions line survives")
    assertTrue(Instr(1, native, "2024-01-15") > 0, "the date line survives")
    assertTrue(Instr(1, native, "1, 2") > 0, "the GPS line survives")
    ' ALL-HOSTILE arm: every text limb a boxed number, every numeric limb
    ' quoted. Pre-cure the FIRST of them aborted the photo render
    ' (measured: Int("1920") signature abort, then the boxed-number
    ' concat abort); post-cure each answers the empty sentinel and the
    ' summary is "" — the caller's "No photo info" placeholder, not a lie.
    assertEqual(FormatExifSummary({ camera_make: 42, camera_model: 7, lens: 8, aperture: 9, shutter_speed: 10, focal_length: 11, width: "1920", height: "1080", gps_display: 99 }), "", "every hostile limb drops and the summary answers empty")
    ' Half-hostile dimensions: BOTH limbs must be admitted numbers, so a
    ' quoted partner sinks the line instead of reaching str(Int()).
    assertEqual(FormatExifSummary({ width: 4000, height: "3000" }), "", "a quoted height sinks the dimensions line beside an admitted width")
    ' A quoted iso is refused by the gate and never reaches Int(); with no
    ' other limb present the summary is empty (the boxed-iso positive arm
    ' needs the catalog prefix and rides
    ' TestFormatExifSummaryBoxedIsoArm).
    assertEqual(FormatExifSummary({ iso: "200" }), "", "a quoted iso is shape-gated out, never Int()'d")
    ' Date arms: a boxed date_taken_formatted drops to the year limb,
    ' which answers as text or as an admitted number, and a third shape
    ' answers neither.
    assertEqual(FormatExifSummary({ date_taken_formatted: 2024, date_taken_year: "2024" }), "2024", "a boxed formatted date yields to the year string")
    assertEqual(FormatExifSummary({ date_taken_year: 1999 }), "1999", "a boxed year is Int()'d only after the IsBoxedNumber gate")
    assertEqual(FormatExifSummary({ date_taken_year: { y: 1 } }), "", "an AA year answers neither arm")
    ' Non-AA and absent input are the documented empty answers.
    assertEqual(FormatExifSummary("not-an-aa"), "", "a bare string exif block answers empty")
    assertEqual(FormatExifSummary({}), "", "an empty exif block answers empty")
    assertEqual(FormatExifSummary(invalid), "", "invalid answers empty")
    print "TestFormatExifSummaryLiftsMalformedShapes passed"
end sub

sub TestFormatExifSummaryBoxedIsoArm()
    ' The iso positive arm: an admitted boxed number reaches the localized
    ' "ISO " prefix through Translate, so this leg is device venue for the
    ' catalog wall (measured: brs aborts reading LoadLocaleStrings._loaded
    ' at Utilities.brs:2050). Paired against Translate(key) so it holds in
    ' both catalog states; the QUOTED-iso refusal (the belt's conviction)
    ' runs headless in TestFormatExifSummaryLiftsMalformedShapes.
    assertEqual(FormatExifSummary({ iso: 200 }), Translate("utilities_iso_prefix") + "200", "an admitted boxed iso composes the localized ISO line")
    print "TestFormatExifSummaryBoxedIsoArm passed"
end sub

' [S-roku-007 / finding roku-043] MOVED from tests/unit/ContentIdGuard.test.brs.
' The device-twin conviction (tests/scripts/run-headless-unit.mjs) demands every
' EXCLUDED_TESTS entry name an @it sub that exists in the Rooibos device plan,
' and ContentIdGuard.test.brs cannot ride that plan: its RT-093 legs drive the
' component-scope OpCarriesContentId/ContentIdRequestRefused (components/
' ApiTask.brs) through the harness door, and a source-scope remap of those
' calls fails the device build (BS1140 'Cannot find function', measured at
' this step). This leg's subject — IsSafeContentId — is global (source/lib/
' Utilities.brs), so the leg rides the plan from this file, which is already
' remapped and already tests the same module's helpers. The per-leg exclusion
' moves with it (EXCLUDED_TESTS.Utilities2); the guard shape stays pinned by
' EXCLUSION_CHECKS (ContentIdGuard::IsSafeContentIdCharWalk).
sub TestIsSafeContentIdRejectsNulByte()
    ' Split arm (M-ROKU-15): brs collapses Chr(0) to the EMPTY string
    ' (measured Len(Chr(0))=0), so this input degrades to "ab" here and the
    ' assertion can only hold on a device, where Chr(0) is a real NUL byte
    ' the shape law rejects. Kept as its own test so the headless harness
    ' can EXCLUDE exactly this brs gap, not the whole guard suite.
    assertFalse(IsSafeContentId("a" + Chr(0) + "b"))
    print "TestIsSafeContentIdRejectsNulByte passed"
end sub
