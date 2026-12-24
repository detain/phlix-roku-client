' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/ApiClient.test.brs

' copyright 2026 Joe Huss
'


' ===========================================
' ApiClient Unit Tests
' ===========================================

sub TestApiClientInit()
    ' Test initialization
    client = ApiClient("http://localhost:8096")
    assertEqual(client.deviceType, "roku")
    assertEqual(client.baseUrl, "http://localhost:8096")
    print "TestApiClientInit passed"
end sub

sub TestApiClientDeviceId()
    ' Test device ID generation
    client = ApiClient("http://localhost:8096")
    assertTrue(client.deviceId.Len() > 0)
    assertTrue(Left(client.deviceId, 5) = "roku-")
    print "TestApiClientDeviceId passed"
end sub

sub TestApiClientDeviceProfile()
    ' Test device profile
    client = ApiClient("http://localhost:8096")
    assertEqual(client.deviceProfile.MaxStreamingBitrate, 30000000)
    assertEqual(client.deviceProfile.Name, "Roku")
    print "TestApiClientDeviceProfile passed"
end sub

sub TestApiClientToken()
    ' Test token setting
    client = ApiClient("http://localhost:8096")
    client.setToken("test-token")
    assertEqual(client.token, "test-token")
    print "TestApiClientToken passed"
end sub

sub TestApiClientSession()
    ' Test session setting
    client = ApiClient("http://localhost:8096")
    client.setSession("test-session")
    assertEqual(client.sessionId, "test-session")
    print "TestApiClientSession passed"
end sub

sub TestApiClientParseVariants()
    ' G4: the A7 variant ladder is parsed to a compact {id,label,url} list,
    ' preserving the server's highest-first order.
    client = ApiClient("http://localhost:8096")
    resp = {
        master_url: "/hls/j1/master.m3u8?sig=m"
        variants: [
            { id: "original", label: "Original (1080p)", url: "/hls/j1/media_voriginal.m3u8?sig=a" }
            { id: "720p", label: "720p", url: "/hls/j1/media_v720p.m3u8?sig=b" }
            { id: "480p", label: "480p", url: "/hls/j1/media_v480p.m3u8?sig=c" }
        ]
    }
    out = client.parseVariants(resp)
    assertEqual(out.Count(), 3)
    assertEqual(out[0].id, "original")
    assertEqual(out[0].label, "Original (1080p)")
    assertEqual(out[1].id, "720p")
    assertEqual(out[1].url, "/hls/j1/media_v720p.m3u8?sig=b")
    assertEqual(out[2].id, "480p")
    print "TestApiClientParseVariants passed"
end sub

sub TestApiClientParseVariantsLegacy()
    ' G4: a legacy single-variant job sends variants:null (or omits it) -> [];
    ' invalid input and malformed rungs (missing id/url) never crash and are
    ' dropped; a rung missing only a label falls back to its id.
    client = ApiClient("http://localhost:8096")
    assertEqual(client.parseVariants({ master_url: "/hls/j2/master.m3u8" }).Count(), 0)
    assertEqual(client.parseVariants({ variants: invalid }).Count(), 0)
    assertEqual(client.parseVariants(invalid).Count(), 0)

    ' A non-assocarray resp (roString / roArray) must return [] without a runtime
    ' type error - it passes the `invalid` check but has no .DoesExist member.
    assertEqual(client.parseVariants("not-a-response").Count(), 0)
    assertEqual(client.parseVariants([1, 2, 3]).Count(), 0)

    ' A `variants` field present but NOT an roArray (a string or assocarray) is a
    ' non-array robustness case -> [] via the type(variants) <> "roArray" guard.
    assertEqual(client.parseVariants({ variants: "720p" }).Count(), 0)
    assertEqual(client.parseVariants({ variants: { id: "720p" } }).Count(), 0)

    ' An EMPTY variants array is a valid roArray that passes every guard and
    ' reaches the for-each loop with zero iterations -> [] (distinct input shape
    ' from variants:null/omitted, which short-circuit before the loop).
    assertEqual(client.parseVariants({ variants: [] }).Count(), 0)

    resp = { variants: [ { id: "720p" }, { url: "/x.m3u8" }, invalid, { id: "480p", url: "/hls/j2/media_v480p.m3u8" } ] }
    out = client.parseVariants(resp)
    assertEqual(out.Count(), 1)
    assertEqual(out[0].id, "480p")
    assertEqual(out[0].label, "480p")
    print "TestApiClientParseVariantsLegacy passed"
end sub

sub TestApiClientParseVariantsMiniMaster()
    ' [S-roku-003 / phlix-roku-003] The mini-master law at the parse
    ' boundary: an advertised playlist_url is stored VERBATIM (the
    ' server signs it per /hls/{job} prefix - the client never
    ' re-signs), a server predating the advertisement gets the
    ' PATH-SCOPED derivation (the signed query rides byte-identical -
    ' the 2026-11-06 incident appended "_master.m3u8" AFTER "?sig="
    ' and 404'd every pinned pick), and a rung whose index is neither
    ' advertised nor derivable keeps its bare url as the documented
    ' last resort. RED AT BASE: parseVariants mapped v.url only.
    client = ApiClient("http://localhost:8096")

    ' Advertised: verbatim custody, signature untouched.
    out = client.parseVariants({ variants: [
        { id: "1080p", url: "/hls/j8/media_v1080p.m3u8?sig=a", playlist_url: "/hls/j8/media_v1080p_master.m3u8?sig=b" }
    ] })
    assertEqual(out.Count(), 1)
    assertEqual(out[0].playlist_url, "/hls/j8/media_v1080p_master.m3u8?sig=b", "the advertised index is stored verbatim")
    assertEqual(out[0].url, "/hls/j8/media_v1080p.m3u8?sig=a", "the bare url is still carried (fallback custody)")

    ' Old server (no playlist_url): path-scoped derivation, query
    ' carried from the first "?" onward, unedited.
    out = client.parseVariants({ variants: [
        { id: "720p", url: "/hls/j8/media_v720p.m3u8?sig=c" }
    ] })
    assertEqual(out[0].playlist_url, "/hls/j8/media_v720p_master.m3u8?sig=c", "the index is named left of the query, the signature byte-identical")

    ' A boxed playlist_url (the device's JSON-parsed spelling) is
    ' pair-accepted (RT-092).
    boxed = CreateObject("roString")
    boxed.SetString("/hls/j8/media_v480p_master.m3u8?sig=e")
    out = client.parseVariants({ variants: [
        { id: "480p", url: "/hls/j8/media_v480p.m3u8?sig=d", playlist_url: boxed }
    ] })
    assertEqual(out[0].playlist_url, "/hls/j8/media_v480p_master.m3u8?sig=e", "the boxed roString spelling is admitted by the same pair law")

    ' A non-string playlist_url (wire junk) is ignored and the
    ' derivation answers instead - the rung never loses its index.
    out = client.parseVariants({ variants: [
        { id: "240p", url: "/hls/j8/media_v240p.m3u8?sig=f", playlist_url: 42 }
    ] })
    assertEqual(out[0].playlist_url, "/hls/j8/media_v240p_master.m3u8?sig=f", "a junk playlist_url falls to the path-scoped derivation")

    ' A non-.m3u8 url has no index shape to name: playlist_url stays
    ' "" and the bare url is the selection (never a phantom file).
    out = client.parseVariants({ variants: [
        { id: "orig", url: "/media/stream.mp4" }
    ] })
    assertEqual(out[0].playlist_url, "", "no derivation is invented off a non-playlist url")
    print "TestApiClientParseVariantsMiniMaster passed"
end sub

' R-ROKU-24 — the keep-on-server_error law (folds in the candidate follow-up
' named by the M-ROKU-04 r2 disclosure). Every restoreSession failure arm that
' carries NO verdict on this token preserves the stored credentials; only the
' 401/403 verdict ("session_invalid") and the empty-state ("no_session") arms
' reach the wipe tail. request() is stubbed through the client's own member
' slot (m.stubEnv) so the ladder is driven end-to-end without a server.
' Venue (M-ROKU-04 Discovery.test.brs precedent): the suite constructs through
' ApiClient() which attaches function-object state brs cannot carry (runner
' EXCLUDED census), and rooibos needs hardware the CI has none of — CHECK68
' holds the static teeth meanwhile; these subs are the device-lane deliverable.
sub TestRestoreSessionKeepsOnServerError()
    client = ApiClient("http://localhost:8096")
    client.setToken("rok24-token")
    client.setRefreshToken("rok24-refresh")
    client.setSession("rok24-session")
    client.request = function(method as String, path as String, body as Object) as Object
        return m.stubEnv
    end function

    ' Arm 1: 2xx /auth/me with no user payload — server shape failure.
    client.stubEnv = { ok: true, status: 200, data: {} }
    assertEqual(client.restoreSession(), false)
    assertEqual(client.restoreReason, "server_error")
    assertEqual(GetStorage().get("auth_token"), "rok24-token")
    assertEqual(GetStorage().get("refresh_token"), "rok24-refresh")
    assertEqual(GetStorage().get("session_id"), "rok24-session")

    ' Arm 2: answered failure without a token verdict (5xx class).
    client.stubEnv = { ok: false, status: 500, error: "Server Error" }
    assertEqual(client.restoreSession(), false)
    assertEqual(client.restoreReason, "server_error")
    assertEqual(GetStorage().get("auth_token"), "rok24-token")

    ' Arm 3: the transport layer handed back nothing classifiable (invalid
    ' envelope) — still no verdict on the token, so still keep.
    client.stubEnv = invalid
    assertEqual(client.restoreSession(), false)
    assertEqual(client.restoreReason, "server_error")
    assertEqual(GetStorage().get("auth_token"), "rok24-token")

    ' Regression fence (M-ROKU-04): the transport arm keeps, untouched by the
    ' rider — the law this lane extends, not replaces.
    client.stubEnv = { ok: false, status: 0, error: "timeout" }
    assertEqual(client.restoreSession(), false)
    assertEqual(client.restoreReason, "timeout")
    assertEqual(GetStorage().get("auth_token"), "rok24-token")
    print "TestRestoreSessionKeepsOnServerError passed"
end sub

sub TestRestoreSessionWipesOnVerdictsOnly()
    client = ApiClient("http://localhost:8096")
    client.request = function(method as String, path as String, body as Object) as Object
        return m.stubEnv
    end function

    ' session_invalid: 401 — the server answered and rejected THIS token.
    client.setToken("rok24v-token")
    client.setRefreshToken("rok24v-refresh")
    client.setSession("rok24v-session")
    client.stubEnv = { ok: false, status: 401, error: "unauthorized" }
    assertEqual(client.restoreSession(), false)
    assertEqual(client.restoreReason, "session_invalid")
    assertEqual(GetStorage().get("auth_token"), invalid)
    assertEqual(GetStorage().get("refresh_token"), invalid)
    assertEqual(GetStorage().get("session_id"), invalid)

    ' session_invalid: 403 — same verdict, same wipe.
    client.setToken("rok24v-token")
    client.stubEnv = { ok: false, status: 403, error: "forbidden" }
    assertEqual(client.restoreSession(), false)
    assertEqual(client.restoreReason, "session_invalid")
    assertEqual(GetStorage().get("auth_token"), invalid)

    ' no_session: empty storage is the login answer, not a network accusation.
    client.setToken("rok24v-token")
    client.setToken("")
    client.stubEnv = { ok: true, status: 200, data: { user: { id: "nobody" } } }
    assertEqual(client.restoreSession(), false)
    assertEqual(client.restoreReason, "no_session")

    ' authenticated: the one true path, user payload lands on the client.
    client.setToken("rok24v-token")
    client.stubEnv = { ok: true, status: 200, data: { user: { id: "u-rok24" } } }
    assertEqual(client.restoreSession(), true)
    assertEqual(client.restoreReason, "authenticated")
    assertEqual(client.user.id, "u-rok24")

    ' Leave storage as found: the authenticated arm persisted nothing, but the
    ' seeded test token is still riding in the registry — clear the trio.
    client.setToken("")
    client.setRefreshToken("")
    client.setSession("")
    print "TestRestoreSessionWipesOnVerdictsOnly passed"
end sub

' [S-roku-44] Home rail path builders: the typed legs the ApiTask forwarding
' branches call. The contract pinned is the URL itself (server routes:
' manifest GET /api/v1/media/most-watched; GET /media sort family admits
' sort=date_added&order=desc per the server router docs) — the request()
' stub records what would hit the wire, whole-envelope unwrap belongs to the
' envelope suite already.
sub TestApiClientMostWatchedPath()
    client = ApiClient("http://localhost:8096")
    client.request = function(method as String, path as String, body as Object) as Object
        m.capturedMethod = method
        m.capturedPath = path
        return m.stubEnv
    end function
    client.stubEnv = { ok: true, status: 200, data: { items: [], total: 0, limit: 20, offset: 0 }, error: invalid }

    res = client.getMostWatched({})
    assertEqual(client.capturedMethod, "GET")
    assertEqual(client.capturedPath, "/media/most-watched?limit=20")
    assertTrue(res.ok)

    res = client.getMostWatched({ limit: 50 })
    assertEqual(client.capturedPath, "/media/most-watched?limit=50")
    print "TestApiClientMostWatchedPath passed"
end sub

sub TestApiClientRecentlyAddedPath()
    client = ApiClient("http://localhost:8096")
    client.request = function(method as String, path as String, body as Object) as Object
        m.capturedMethod = method
        m.capturedPath = path
        return m.stubEnv
    end function
    client.stubEnv = { ok: true, status: 200, data: { items: [], total: 0, limit: 20, offset: 0 }, error: invalid }

    ' The all-libraries feed: NO libraryId leg (absent = documented
    ' all-libraries query), date_added sort descending, same default limit.
    res = client.getRecentlyAdded({})
    assertEqual(client.capturedMethod, "GET")
    assertEqual(client.capturedPath, "/media?limit=20&sort=date_added&order=desc")
    assertTrue(res.ok)

    res = client.getRecentlyAdded({ limit: 8 })
    assertEqual(client.capturedPath, "/media?limit=8&sort=date_added&order=desc")
    print "TestApiClientRecentlyAddedPath passed"
end sub

' [S-roku-43] The RESTORED detail-enrichment reads (phlix-roku-044 parity):
' getItemTrailers / getItemExtras. The contract pinned is the URL itself
' (server routes: vendored manifest GET /api/v1/media/{id}/trailers and
' GET /api/v1/media/{id}/extras; server Router.php:947-951 ExtrasController
' family) plus the WHOLE-ENVELOPE PASS-THROUGH law — the wrapper returns
' exactly what request returned, no unwrap, no reshape. Request/response
' fixtures mirror the REAL server DTOs (Trailer::toArray / Extra::toArray
' rows): trailers ship {trailers:[...],count}; extras ship the merged
' Trailer+Extra set as {extras:[...],count} with Extra rows carrying a
' "type" the Trailer rows lack. UrlEncode custody is pinned by a key-id
' leg (RT-093 path-segment law — the same limb shape as getTrickplay).
sub TestApiClientItemTrailersPath()
    client = ApiClient("http://localhost:8096")
    client.request = function(method as String, path as String, body as Object) as Object
        m.capturedMethod = method
        m.capturedPath = path
        return m.stubEnv
    end function
    ' Server-truth response (ExtrasController::getTrailers): local row is a
    ' file:// url with quality/duration ints; TMDB row is a provider link
    ' with file_path "".
    trailerData = {
        trailers: [
            { id: "t-1", media_item_id: "m-1", title: "Teaser", source: "local", url: "file:///media/teaser.mp4", duration: 95, quality: 1080, is_local: true, file_path: "/media/teaser.mp4" }
            { id: "t-2", media_item_id: "m-1", title: "Official Trailer", source: "tmdb", url: "https://example.invalid/watch?v=1", duration: 130, quality: 720, is_local: false, file_path: "" }
        ]
        count: 2
    }
    client.stubEnv = { ok: true, status: 200, error: invalid, data: trailerData }

    res = client.getItemTrailers("m-1")
    assertEqual(client.capturedMethod, "GET")
    assertEqual(client.capturedPath, "/media/m-1/trailers")
    assertTrue(res.ok)

    ' Whole-envelope pass-through: the caller reads resp.data.trailers after
    ' the ApiTask choke; the wrapper adds/removes nothing.
    assertEqual(res.data.count, 2)
    assertEqual(res.data.trailers.Count(), 2)
    assertEqual(res.data.trailers[0].title, "Teaser")
    assertEqual(res.data.trailers[0].url, "file:///media/teaser.mp4")
    assertEqual(res.data.trailers[0].is_local, true)
    assertEqual(res.data.trailers[1].source, "tmdb")
    assertEqual(res.data.trailers[1].file_path, "")

    ' UrlEncode custody on the id limb (space and slash encode to %20/%2F).
    res = client.getItemTrailers("a b/c")
    assertEqual(client.capturedPath, "/media/a%20b%2Fc/trailers")
    print "TestApiClientItemTrailersPath passed"
end sub

sub TestApiClientItemExtrasPath()
    client = ApiClient("http://localhost:8096")
    client.request = function(method as String, path as String, body as Object) as Object
        m.capturedMethod = method
        m.capturedPath = path
        return m.stubEnv
    end function
    ' Server-truth response (ExtrasController::getExtras via
    ' TrailerResolver::getAllExtras): the merged set — a Trailer row (no
    ' "type" key) and an Extra row (type present), count = 2.
    client.stubEnv = { ok: true, status: 200, error: invalid, data: {
        extras: [
            { id: "t-9", media_item_id: "m-1", title: "Teaser Cut", source: "local", url: "file:///media/teaser-cut.mp4", duration: 88, quality: 720, is_local: true, file_path: "/media/teaser-cut.mp4" }
            { id: "x-1", media_item_id: "m-1", title: "Deleted Scene", source: "tmdb", url: "https://example.invalid/extra", duration: 210, quality: 720, is_local: false, file_path: "", type: "deleted_scene" }
        ]
        count: 2
    } }

    res = client.getItemExtras("m-1")
    assertEqual(client.capturedMethod, "GET")
    assertEqual(client.capturedPath, "/media/m-1/extras")
    assertTrue(res.ok)

    ' Pass-through pin: rows keep their shipped keys; the merged set's
    ' Trailer row has NO type key, the Extra row does.
    assertEqual(res.data.count, 2)
    assertFalse(res.data.extras[0].DoesExist("type"))
    assertEqual(res.data.extras[0].is_local, true)
    assertEqual(res.data.extras[1].type, "deleted_scene")
    assertTrue(res.data.extras[1].DoesExist("url"))

    ' UrlEncode custody on the id limb.
    res = client.getItemExtras("m/1")
    assertEqual(client.capturedPath, "/media/m%2F1/extras")
    print "TestApiClientItemExtrasPath passed"
end sub

' S-roku-40 [phlix-roku-037] — playlist request shapes. The writer trio must
' hit the server's actual playlist surface: POST /playlists is the collection
' creator alias with the @phlix/ui body shape {name, library_id} (the server
' 400s a missing library_id and never reads media_id); rename is the partial
' PUT /collections/{id} body {name} (library_id stays); delete is
' DELETE /collections/{id} with no body. The reads are NOT re-minted here —
' they ride the existing collections GETs pinned by the route gate. Id
' segments ride UrlEncode (RT-093 law: identity on the admitted UUID shapes,
' a delimiter-bearing survivor must not reshape the path).
sub TestPlaylistRequestShapes()
    client = ApiClient("http://localhost:8096")
    ' Scalar-capture stub (the green suite idiom): the brs emulator aborts
    ' array + array with 'Attempting to add non-homogeneous values', so each
    ' leg captures into fresh scalars and asserts immediately after the call.
    client.request = function(method as String, path as String, body as Object) as Object
        m.calls = m.calls + 1
        m.capMethod = method
        m.capPath = path
        m.capBody = body
        return { ok: true, status: 200, data: {} }
    end function
    client.calls = 0

    client.createPlaylist("My List", "lib-1")
    assertEqual(client.calls, 1)
    assertEqual(client.capMethod, "POST")
    assertEqual(client.capPath, "/playlists")
    assertEqual(client.capBody.name, "My List")
    assertEqual(client.capBody.library_id, "lib-1")

    client.updatePlaylist("550e8400-e29b-41d4-a716-446655440000", "Renamed")
    assertEqual(client.calls, 2)
    assertEqual(client.capMethod, "PUT")
    assertEqual(client.capPath, "/collections/550e8400-e29b-41d4-a716-446655440000")
    assertEqual(client.capBody.name, "Renamed")
    ' Partial-body law: a rename must not carry library_id.
    assertFalse(client.capBody.DoesExist("library_id"))

    client.deletePlaylist("abc-123")
    assertEqual(client.calls, 3)
    assertEqual(client.capMethod, "DELETE")
    assertEqual(client.capPath, "/collections/abc-123")
    assertTrue(client.capBody = invalid)

    ' RT-093: a delimiter-bearing id is UrlEncode-wrapped into a single path
    ' segment (identity on admitted shapes; survivors cannot reshape).
    client.updatePlaylist("evil/../x", "Z")
    assertEqual(client.calls, 4)
    assertEqual(client.capPath, "/collections/evil%2F..%2Fx")
    print "TestPlaylistRequestShapes passed"
end sub

' S-roku-41 [phlix-roku-038 part 1] — per-user settings + theme catalogue
' request shapes. The settings pair must hit the server's actual account
' surface: GET /users/me/settings answers {settings:{...}} (theme key absent
' until a theme is chosen) and PUT /users/me/settings takes a FLAT allowed-key
' map — the server admits only top-level keys (max_streams, max_bitrate,
' preferred_audio_language, preferred_subtitle_language, subtitle_mode,
' default_content_rating, transcoding_preferences, theme) and silently drops
' unknowns, so a {settings:{...}} wrapper body would write NOTHING. The
' theme_id pin below is exactly that law. The catalogue read is GET /themes
' (ThemesController::index, deterministic order, auth-gated). No path takes a
' user-controlled segment here, so no UrlEncode limb is exercised.
sub TestSettingsThemeRequestShapes()
    client = ApiClient("http://localhost:8096")
    ' Scalar-capture stub (the green suite idiom): the brs emulator aborts
    ' array + array with 'Attempting to add non-homogeneous values', so each
    ' leg captures into fresh scalars and asserts immediately after the call.
    client.request = function(method as String, path as String, body as Object) as Object
        m.calls = m.calls + 1
        m.capMethod = method
        m.capPath = path
        m.capBody = body
        return { ok: true, status: 200, data: {} }
    end function
    client.calls = 0

    client.getUserSettings()
    assertEqual(client.calls, 1)
    assertEqual(client.capMethod, "GET")
    assertEqual(client.capPath, "/users/me/settings")
    assertTrue(client.capBody = invalid)

    client.updateUserSettings({ theme: "nocturne" })
    assertEqual(client.calls, 2)
    assertEqual(client.capMethod, "PUT")
    assertEqual(client.capPath, "/users/me/settings")
    assertEqual(client.capBody.theme, "nocturne")
    ' Flat-map admission law: the server reads top-level keys only; a
    ' {settings:{...}} wrapper would be dropped whole.
    assertFalse(client.capBody.DoesExist("settings"))

    client.getThemes()
    assertEqual(client.calls, 3)
    assertEqual(client.capMethod, "GET")
    assertEqual(client.capPath, "/themes")
    assertTrue(client.capBody = invalid)
    print "TestSettingsThemeRequestShapes passed"
end sub

' [S-roku-42, phlix-roku-045] Server-proxied subtitle search leg shape.
' GET /media/{id}/subtitles/search?lang=<csv>. Languages come from the
' array SubtitleSearchLanguagesFromLocale produces; the leg joins them to
' the comma list the server splits — under the repo UrlEncode law (RFC
' 3986 unreserved-only) the comma rides percent-encoded (%2C), which the
' server urldecodes back to its declared separator. Non-string/empty
' members drop; an unusable list sends NO lang param at all (the server
' then answers its own default-language set rather than an empty filter).
' Id segments ride UrlEncode per the RT-093 law.
sub TestSubtitleSearchRequestShapes()
    client = ApiClient("http://localhost:8096")
    ' Scalar-capture stub (the green suite idiom).
    client.request = function(method as String, path as String, body as Object) as Object
        m.calls = m.calls + 1
        m.capMethod = method
        m.capPath = path
        m.capBody = body
        return { ok: true, status: 200, data: {} }
    end function
    client.calls = 0

    client.searchSubtitles("m-1", ["en"])
    assertEqual(client.calls, 1)
    assertEqual(client.capMethod, "GET")
    assertEqual(client.capPath, "/media/m-1/subtitles/search?lang=en")
    assertTrue(client.capBody = invalid)

    client.searchSubtitles("m-1", ["en", "de"])
    assertEqual(client.calls, 2)
    assertEqual(client.capPath, "/media/m-1/subtitles/search?lang=en%2Cde")

    ' Non-string and empty members never reach the query.
    client.searchSubtitles("m-1", ["en", invalid, "", 42])
    assertEqual(client.calls, 3)
    assertEqual(client.capPath, "/media/m-1/subtitles/search?lang=en")

    ' Unusable list = no lang key at all (server default set).
    client.searchSubtitles("m-1", invalid)
    assertEqual(client.calls, 4)
    assertEqual(client.capPath, "/media/m-1/subtitles/search")
    client.searchSubtitles("m-1", [])
    assertEqual(client.calls, 5)
    assertEqual(client.capPath, "/media/m-1/subtitles/search")

    ' RT-093: delimiter-bearing id is one percent-encoded segment.
    client.searchSubtitles("a b/c", ["en"])
    assertEqual(client.calls, 6)
    assertEqual(client.capPath, "/media/a%20b%2Fc/subtitles/search?lang=en")

    print "TestSubtitleSearchRequestShapes passed"
end sub

' [S-roku-42, phlix-roku-045] Download leg shape. POST
' /media/{id}/subtitles/download; provider/downloadId/language are the
' server's required trio and ride the BODY, never the path (opaque
' provider strings must not reshape the route). format/releaseName are
' forwarded only when usable strings; hearingImpaired only when true —
' the server defaults the rest, and absent keys keep its defaults intact.
sub TestSubtitleDownloadRequestShapes()
    client = ApiClient("http://localhost:8096")
    client.request = function(method as String, path as String, body as Object) as Object
        m.calls = m.calls + 1
        m.capMethod = method
        m.capPath = path
        m.capBody = body
        return { ok: true, status: 200, data: {} }
    end function
    client.calls = 0

    client.downloadSubtitle("m-1", "opensubtitles", "dl-9", "eng")
    assertEqual(client.calls, 1)
    assertEqual(client.capMethod, "POST")
    assertEqual(client.capPath, "/media/m-1/subtitles/download")
    assertEqual(client.capBody.provider, "opensubtitles")
    assertEqual(client.capBody.downloadId, "dl-9")
    assertEqual(client.capBody.language, "eng")
    assertFalse(client.capBody.DoesExist("format"))
    assertFalse(client.capBody.DoesExist("releaseName"))
    assertFalse(client.capBody.DoesExist("hearingImpaired"))

    client.downloadSubtitle("m-1", "opensubtitles", "dl-9", "eng", "srt", "Big.Buck.Bunny", "true")
    assertEqual(client.calls, 2)
    assertTrue(client.capBody.DoesExist("format"))
    assertTrue(client.capBody.DoesExist("releaseName"))
    assertTrue(client.capBody.DoesExist("hearingImpaired"))
    assertEqual(client.capBody["format"], "srt")
    assertEqual(client.capBody["releaseName"], "Big.Buck.Bunny")
    assertEqual(client.capBody["hearingImpaired"], true)

    ' false must NOT send the key (server would read an explicit claim).
    client.downloadSubtitle("m-1", "opensubtitles", "dl-9", "eng", "srt", "x", false)
    assertEqual(client.calls, 3)
    assertFalse(client.capBody.DoesExist("hearingImpaired"))

    ' invalid optionals (hostile candidate shapes) drop silently rather
    ' than riding the body — the trio alone is a complete request.
    client.downloadSubtitle("m-1", "p", "d", "l", invalid, invalid, invalid)
    assertEqual(client.calls, 4)
    assertFalse(client.capBody.DoesExist("format"))
    assertFalse(client.capBody.DoesExist("releaseName"))
    assertFalse(client.capBody.DoesExist("hearingImpaired"))

    ' Provider strings stay in the body: the path is item-shaped only.
    assertEqual(client.capPath, "/media/m-1/subtitles/download")

    print "TestSubtitleDownloadRequestShapes passed"
end sub

' ===========================================
' ROKU-039 — refresh failure triage (finding roku-039)
' ===========================================

' Door helper: an ApiClient whose transport is stubbed at the sendRaw
' member slot (the m.stubEnv precedent above rides request()). The
' scripted raw answers per path: the original call gets stubFirstRaw,
' a /auth/refresh attempt gets stubRefreshRaw, and refreshCalls counts
' the dials so a backoff-SKIPPED cycle is observable (the count must
' not move).
function HdrRefreshClient(firstRaw as Object, refreshRaw as Object) as Object
    client = ApiClient("http://localhost:8096")
    client.setToken("r39-token")
    client.setRefreshToken("r39-refresh")
    client.refreshCalls = 0
    client.sendRaw = function(method as String, path as String, body as Object) as Object
        if path = "/auth/refresh" then
            m.refreshCalls = m.refreshCalls + 1
            return m.stubRefreshRaw
        end if
        return m.stubFirstRaw
    end function
    client.stubFirstRaw = firstRaw
    client.stubRefreshRaw = refreshRaw
    return client
end function

sub TestRefreshTriageLeaves()
    ' The verdict law: only an explicit auth rejection answered by
    ' /auth/refresh proves the stored token dead.
    assertTrue(IsRefreshRevocationCode(401), "401 is a revocation verdict")
    assertTrue(IsRefreshRevocationCode(403), "403 is a revocation verdict")
    assertFalse(IsRefreshRevocationCode(429), "429 throttles, never revokes")
    assertFalse(IsRefreshRevocationCode(500), "5xx is the server admitting IT is broken")
    assertFalse(IsRefreshRevocationCode(502), "bad-gateway carries no verdict")
    assertFalse(IsRefreshRevocationCode(0), "the no-response transport class carries no verdict")
    assertFalse(IsRefreshRevocationCode(200), "a success code is not a revocation")

    ' Ladder prose-vs-table pin (1-based on the failure COUNT, per the
    ' zero-based SyncPlayBackoffMs drift lesson): rungs 2000/5000/15000/
    ' 60000, then the 60000 ceiling; a non-positive count never waits.
    assertEqual(RefreshBackoffMs(0), 0, "no failures, no wait")
    assertEqual(RefreshBackoffMs(-1), 0, "a negative count cannot arm a window")
    assertEqual(RefreshBackoffMs(1), 2000, "rung 1")
    assertEqual(RefreshBackoffMs(2), 5000, "rung 2")
    assertEqual(RefreshBackoffMs(3), 15000, "rung 3")
    assertEqual(RefreshBackoffMs(4), 60000, "rung 4")
    assertEqual(RefreshBackoffMs(5), 60000, "past the table rides the ceiling")
    assertEqual(RefreshBackoffMs(99), 60000, "the ladder is capped, not unbounded")
    print "TestRefreshTriageLeaves passed"
end sub

sub TestRefreshTransientKeepsCreds()
    ' Each no-verdict class: 429 throttle, 5xx server failure, 0
    ' transport blip. The stored credentials survive the failed refresh
    ' (pre-fix, all three wiped the token and forced a re-login on a
    ' TV that cannot easily type credentials) and the next attempt is
    ' held back by the ladder.
    firstRaw = { code: 401, json: invalid, started: true }
    for each code in [429, 500, 0]
        refreshRaw = { code: code, json: invalid, started: true }
        client = HdrRefreshClient(firstRaw, refreshRaw)
        env = client.request("GET", "/library", invalid)

        ' The original 401 still surfaces honestly.
        assertEqual(env.status, 401, "401 surfaces for refresh code " + str(code).trim())
        assertFalse(env.ok, "the call did not succeed")

        ' Creds kept — in memory AND in the registry.
        assertEqual(client.token, "r39-token", "access token kept for code " + str(code).trim())
        assertEqual(client.refreshToken, "r39-refresh", "refresh token kept for code " + str(code).trim())
        assertEqual(GetStorage().get("auth_token"), "r39-token", "registry access token kept")
        assertEqual(GetStorage().get("refresh_token"), "r39-refresh", "registry refresh token kept")

        ' Backoff armed: rung-1 window, one counted failure, the real
        ' verdict code recorded.
        assertEqual(client.lastRefreshCode, code, "attempt code recorded")
        assertEqual(client.transientRefreshFailures, 1, "one transient failure counted")
        assertTrue(client.refreshBackoffUntilMs > 0, "backoff window armed")

        ' A second 401 inside the window must NOT re-dial /auth/refresh
        ' (the retry-storm class roku-071 names) and must NOT re-count.
        client.request("GET", "/library", invalid)
        assertEqual(client.refreshCalls, 1, "backoff skips the second refresh dial")
        assertEqual(client.transientRefreshFailures, 1, "a skipped cycle does not double-count")
        assertEqual(client.token, "r39-token", "a skipped cycle cannot wipe by stale verdict")
        assertEqual(client.lastRefreshCode, 0, "no attempt, no inherited verdict")

        client.setToken("")
        client.setRefreshToken("")
    end for
    print "TestRefreshTransientKeepsCreds passed"
end sub

sub TestRefreshRevocationClearsCreds()
    ' 401 and 403 from /auth/refresh are the explicit revocation
    ' verdict — the ONLY codes that clear the stored credentials. The
    ' ladder starts mid-count with its window already expired (0 = no
    ' wait), so the dial really happens and the verdict is what wipes.
    firstRaw = { code: 401, json: invalid, started: true }
    for each code in [401, 403]
        refreshRaw = { code: code, json: invalid, started: true }
        client = HdrRefreshClient(firstRaw, refreshRaw)
        client.transientRefreshFailures = 2
        client.refreshBackoffUntilMs = 0

        env = client.request("GET", "/library", invalid)
        assertEqual(env.status, 401, "401 surfaces for revocation code " + str(code).trim())
        assertEqual(client.token, "", "revocation clears the access token")
        assertEqual(client.refreshToken, "", "revocation clears the refresh token")
        ' Storage.get contractually answers "" for a deleted key
        ' (S-roku-17b measurement) — the wipe really reaches the registry.
        assertEqual(GetStorage().get("auth_token"), "", "registry access token cleared")
        assertEqual(GetStorage().get("refresh_token"), "", "registry refresh token cleared")
        assertEqual(client.transientRefreshFailures, 0, "verdict resets the ladder")
        assertEqual(client.refreshBackoffUntilMs, 0, "verdict resets the window")
    end for
    print "TestRefreshRevocationClearsCreds passed"
end sub

sub TestRefreshSuccessResetsLadder()
    ' A refresh that pays off stores the new pair and zeroes the
    ' transient bookkeeping; the retry re-dial rides the new token.
    firstRaw = { code: 401, json: invalid, started: true }
    refreshRaw = { code: 200, json: { access_token: "r39-new", refresh_token: "r39-new-refresh" }, started: true }
    client = HdrRefreshClient(firstRaw, refreshRaw)
    client.transientRefreshFailures = 3
    client.refreshBackoffUntilMs = 0

    client.request("GET", "/library", invalid)
    assertEqual(client.token, "r39-new", "rotated access token adopted")
    assertEqual(client.refreshToken, "r39-new-refresh", "rotated refresh token adopted")
    assertEqual(GetStorage().get("auth_token"), "r39-new", "rotated token persisted")
    assertEqual(client.transientRefreshFailures, 0, "success resets the failure count")
    assertEqual(client.refreshBackoffUntilMs, 0, "success closes the window")
    assertEqual(client.refreshCalls, 1, "one refresh dial, then the retried original")

    client.setToken("")
    client.setRefreshToken("")
    print "TestRefreshSuccessResetsLadder passed"
end sub

' ===========================================
' [S-roku-062 / roku-071] TRANSPORT THROTTLE LAW (429 / Retry-After)
' ===========================================

' The pure judgement leaf: what a Retry-After directive is worth in ms.
' Arms pinned in both directions - the delta form honors the server's
' number (capped), the unreadable forms fall to the bounded default, and
' the ABSENT form answers 0 so the downloads quota special case (no
' directive, structured body) can never arm a window.
sub TestRetryAfterWindowMs()
    ' Absent / empty: no directive, no wait.
    assertEqual(RetryAfterWindowMs(invalid), 0, "missing header arms nothing")
    assertEqual(RetryAfterWindowMs(""), 0, "empty arms nothing")
    assertEqual(RetryAfterWindowMs("   "), 0, "whitespace-only arms nothing")
    assertEqual(RetryAfterWindowMs("0"), 0, "Retry-After: 0 means retry now")

    ' Delta-seconds strings: honored, capped at the 60000ms ceiling.
    assertEqual(RetryAfterWindowMs("1"), 1000, "1s")
    assertEqual(RetryAfterWindowMs("30"), 30000, "30s")
    assertEqual(RetryAfterWindowMs("60"), 60000, "rung ceiling")
    assertEqual(RetryAfterWindowMs("99999"), 60000, "hostile ceiling: a big number buys 60s, never a frozen TV")
    assertEqual(RetryAfterWindowMs(" 45 "), 45000, "padded directive trims first")

    ' Integer scalars (the harness spelling of a parsed number).
    assertEqual(RetryAfterWindowMs(0), 0, "integer zero arms nothing")
    assertEqual(RetryAfterWindowMs(45), 45000, "integer delta honored")
    assertEqual(RetryAfterWindowMs(99999), 60000, "integer delta rides the same ceiling")
    assertEqual(RetryAfterWindowMs(-5), 5000, "a negative number is not a delta the client can vouch for")

    ' Boxed roString (the device's JSON-parsed spelling, RT-092 pair law).
    boxed = CreateObject("roString")
    boxed.SetString("10")
    assertEqual(RetryAfterWindowMs(boxed), 10000, "the boxed roString spelling is admitted")

    ' Unreadable-but-present forms: the bounded 5000ms default. The
    ' HTTP-date leg is the RFC's second legal form - Val() would read
    ' "Wed, 21 Oct..." as 0 (instant-unthrottle lie), so the all-digit
    ' scan sends it to the default instead.
    assertEqual(RetryAfterWindowMs("Wed, 21 Oct 2015 07:28:00 GMT"), 5000, "HTTP-date: directive present, delta unreadable - bounded default")
    assertEqual(RetryAfterWindowMs("30s"), 5000, "partial-parse junk gets the bounded default, never Val's truncation")
    assertEqual(RetryAfterWindowMs("1e3"), 5000, "exponent notation is not all-digits")
    assertEqual(RetryAfterWindowMs({}), 5000, "an AA value is not a delta")
    assertEqual(RetryAfterWindowMs(12.5), 5000, "a float is not an integer delta")
    print "TestRetryAfterWindowMs passed"
end sub

' Door helper: an ApiClient whose sendRaw is stubbed at the member slot
' (the HdrRefreshClient precedent) with a dial counter, so "no wire touch
' inside the window" is observable.
function HdrThrottleClient(stubRaw as Object) as Object
    client = ApiClient("http://localhost:8096")
    client.dials = 0
    client.sendRaw = function(method as String, path as String, body as Object) as Object
        m.dials = m.dials + 1
        return m.stubRaw
    end function
    client.stubRaw = stubRaw
    return client
end function

sub TestThrottleScheduleThenDrop()
    ' The generic !ok path: a 429 carrying Retry-After arms a per-path
    ' hold window; attempts inside the window are answered from the held
    ' envelope WITHOUT dialing (schedule-then-drop). The held envelope is
    ' the server's own answer verbatim, so every structural branch a live
    ' 429 drove still drives it (data.code = "rate_limited" for the
    ' QuickConnect/pin verifiers, the http_ bucket otherwise).
    client = HdrThrottleClient({ code: 429, json: { error: "Too Many Requests", code: "rate_limited" }, started: true, retryAfter: "30" })

    env = client.request("GET", "/media", invalid)
    assertEqual(env.status, 429, "the 429 surfaces honestly")
    assertFalse(env.ok)
    assertEqual(env.data.code, "rate_limited", "the structural token rides")
    assertEqual(client.dials, 1, "the throttled answer itself dialed once")
    assertTrue(client.throttle.DoesExist("/media"), "the path window is armed")

    ' Storm pin: even though the wire would now answer 200, the second
    ' attempt inside the window must NOT dial and must replay the server's
    ' 429 answer (the wait is the server's directive, not the client's
    ' optimism).
    client.stubRaw = { code: 200, json: { items: [] }, started: true }
    held = client.request("GET", "/media", invalid)
    assertEqual(client.dials, 1, "no dial inside the window - the retry storm is pinned")
    assertEqual(held.status, 429, "the held envelope is replayed verbatim")
    assertEqual(held.data.code, "rate_limited", "structural branches still drive off the replay")

    ' Per-path custody: an unthrottled path is not held hostage by another
    ' path's limiter episode.
    other = client.request("GET", "/auth/me", invalid)
    assertEqual(client.dials, 2, "a different path dials freely")
    assertEqual(other.status, 200)

    ' Expiry: once the window lapses the next attempt dials, and the
    ' stale entry evicts on touch.
    slot = client.throttle["/media"]
    slot.until = 0
    after = client.request("GET", "/media", invalid)
    assertEqual(client.dials, 3, "an expired window lets the next dial through")
    assertEqual(after.status, 200, "the fresh answer is the wire's, not the held one")
    assertFalse(client.throttle.DoesExist("/media"), "the expired entry evicted on touch")

    client.setToken("")
    client.setRefreshToken("")
    print "TestThrottleScheduleThenDrop passed"
end sub

sub TestThrottleDirectivelessUnaffected()
    ' The downloads quota special case (the acceptance pin): 429 with the
    ' structured {error,downloadsRemaining,resetTimeUtc} body and NO
    ' Retry-After directive must behave exactly as before this lane -
    ' envelope returned whole, nothing armed, every later attempt dials.
    client = HdrThrottleClient({ code: 429, json: { error: "Subtitle provider download quota exceeded", downloadsRemaining: 0, resetTimeUtc: "2026-12-24T12:00:00Z" }, started: true })

    env = client.request("POST", "/media/m-1/subtitles/download", { provider: "p" })
    assertEqual(env.status, 429)
    assertFalse(env.ok)
    assertEqual(env.data.downloadsRemaining, 0, "the structured quota body rides to the scene")
    assertEqual(env.error, "Subtitle provider download quota exceeded", "the error lift is untouched")
    assertFalse(client.throttle.DoesExist("/media/m-1/subtitles/download"), "no directive, no window")

    ' Dial-for-dial: the quota read must stay reachable on the next try
    ' (the scene renders downloadsRemaining/resetTimeUtc per attempt).
    client.request("POST", "/media/m-1/subtitles/download", { provider: "p" })
    assertEqual(client.dials, 2, "a directiveless 429 never holds the lane")
    print "TestThrottleDirectivelessUnaffected passed"
end sub

sub TestThrottleHttpDateArmsBoundedDefault()
    ' A present-but-unreadable directive (HTTP-date form) still counts as
    ' a wait instruction: the bounded 5000ms default arms, and the drop
    ' shape (no body) keeps the http_429 bucket honest on replay.
    client = HdrThrottleClient({ code: 429, json: invalid, started: true, retryAfter: "Wed, 21 Oct 2015 07:28:00 GMT" })

    env = client.request("GET", "/library", invalid)
    assertEqual(env.status, 429)
    assertEqual(env.error, "http_429", "bodyless 429 keeps the bucket error")
    assertTrue(client.throttle.DoesExist("/library"), "the bounded default armed the window")
    waitMs = client.throttle["/library"].until - RefreshClockMs()
    assertTrue(waitMs > 0, "the window is live")
    assertTrue(waitMs <= 6000, "the default is the 5000ms bound, not the ceiling")

    client.stubRaw = { code: 200, json: { libraries: [] }, started: true }
    held = client.request("GET", "/library", invalid)
    assertEqual(client.dials, 1, "inside the default window the lane is held")
    assertEqual(held.status, 429, "the server's answer replays")
    print "TestThrottleHttpDateArmsBoundedDefault passed"
end sub

sub TestThrottleCeilingOnHostileDirective()
    ' Retry-After: 99999 must buy the 60000ms ceiling, never a frozen TV
    ' (the estate cap precedent this leaf inherits from RefreshBackoffMs).
    client = HdrThrottleClient({ code: 429, json: invalid, started: true, retryAfter: "99999" })
    client.request("GET", "/library", invalid)
    assertTrue(client.throttle.DoesExist("/library"))
    waitMs = client.throttle["/library"].until - RefreshClockMs()
    assertTrue(waitMs > 55000, "the ceiling window is ~60s")
    assertTrue(waitMs <= 60000, "the ceiling is a ceiling")
    print "TestThrottleCeilingOnHostileDirective passed"
end sub
