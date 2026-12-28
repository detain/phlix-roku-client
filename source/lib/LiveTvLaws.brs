' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/LiveTvLaws.brs

' [S-roku-39 phlix-roku-043 / phlix-roku-073] Live-TV DVR write + playback
' laws, PURE.
'
' The recordings/guide screens were READ-ONLY inert views: the server's
' recording API was fully routed but the TV never wrote to it, and a
' completed recording could not be played from the list. The wire contract
' (all four routes present in the vendored
' tests/fixtures/server-route-manifest.json):
'   POST   /api/v1/admin/livetv/recordings      body {channel_id,
'          start_time, end_time, title?, program_id?, priority?}
'          -> 200 {success, recording} | 400/500 {error}
'   DELETE /api/v1/admin/livetv/recordings/{id} -> {success:true} | 404
'          - {id} is the recording_id UUID column (Recorder::deleteRecording
'          keys the lookup on recording_id, NOT the internal integer id),
'          so the delete law stringifies recording_id and never the int.
'   POST   /api/v1/admin/livetv/series-rules    body {series_id,
'          channel_id, title?, priority?, pre_padding_seconds?,
'          post_padding_seconds?, max_recordings?, days_ahead?}
'          -> 200 {success, rule} | 400/500
'   DELETE /api/v1/admin/livetv/series-rules/{id} -> {success:true} | 404
'
' PLAYBACK TRUTH: Recorder registers every COMPLETED recording as a
' media_items row (RecordingMediaRegistrar) and stamps media_item_id on the
' recording. The tuner stream route /livetv/recording/{id}/stream is
' Bearer/signed-only (SignedUrlMiddleware) and roSGNode Video cannot carry a
' Bearer header, so playback rides the ordinary library path:
' getItem + getItemPlaybackInfo chained through the task, then PlayerScene
' Show with {item, playbackInfo, resumeSeconds} - the HomeScene/DetailScene
' launch law. In-flight (status "recording") rows are NOT lifted here:
' timeshift stays upstream-deferred; "recording" fails the playback gate and
' honestly reports not-ready.
'
' Everything judgemental lives here as pure functions (the
' DeviceSessionsLaws/MarkerLaws precedent: source/lib is symbol-indexed for
' the device program, the component scopes and the headless unit runner
' alike). NO Translate() and NO device state: the catalog path crashes the
' headless interpreter, so the scenes compose copy around these verdicts and
' every conviction is pinned in tests/unit/LiveTvLaws.test.brs.

' String-type gate for values lifted out of PARSED wire payloads. The device
' answers roString; the headless interpreter boxes AA-member strings as
' "String" (measured under brs), so every payload-string read in this module
' admits both spellings - the IsDeviceSessionString idiom, not a bare check.
function IsLiveTvString(value as Object) as Boolean
    t = type(value)
    return t = "roString" or t = "String"
end function

' Defensive stringify of one payload field: the string rides as-is, a boxed
' number renders via str(Int()).trim, everything else (absent, invalid,
' containers, booleans) reads "". The DeviceSessionIdText law re-armed for
' the DVR ids - keeping "/recordings/" + an Integer (Type mismatch CRASH)
' off the wire, and keeping a boxed float/bool from ever posing as an id.
function LiveTvFieldText(row as Object, field as String) as String
    if type(row) <> "roAssociativeArray" then return ""
    if not row.DoesExist(field) then return ""
    raw = row[field]
    t = type(raw)
    if IsLiveTvString(raw) then return raw
    if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
        return str(Int(raw)).trim()
    end if
    return ""
end function

' Membership: the four live-tv MUTATION op names the task dispatches. Read
' ops (getChannels/getGuide/getRecordings/getSeriesRules) are NOT here -
' they ride ListTask or their plain arms.
function LiveTvWriteOp(op as String) as Boolean
    if op = "createLiveTvRecording" return true
    if op = "deleteLiveTvRecording" return true
    if op = "createLiveTvSeriesRule" return true
    if op = "deleteLiveTvSeriesRule" return true
    return false
end function

' Task-thread shape guard (the DeviceSessionsRequestRefused landing): a
' mutation whose payload the server could never accept must die BEFORE the
' URL concat / body send. Deletes need a non-empty trimmed string id; the
' recording create needs a body AA carrying a non-empty channel_id and
' numeric start_time < end_time; the series-rule create needs a body AA
' carrying non-empty series_id AND channel_id. Unknown ops are NOT refused
' here - the dispatch chain below this guard owns them.
function LiveTvWriteRequestRefused(req as Object) as Boolean
    if type(req) <> "roAssociativeArray" then return false
    if not req.DoesExist("op") then return false
    op = req.op
    if not IsLiveTvString(op) then return false

    if op = "deleteLiveTvRecording" or op = "deleteLiveTvSeriesRule" then
        if not req.DoesExist("id") then return true
        id = req.id
        return not (IsLiveTvString(id) and id.trim() <> "")
    end if

    if op = "createLiveTvRecording" or op = "createLiveTvSeriesRule" then
        if not req.DoesExist("body") then return true
        body = req.body
        if type(body) <> "roAssociativeArray" then return true
        if LiveTvFieldText(body, "channel_id") = "" then return true
        if op = "createLiveTvRecording" then
            if not body.DoesExist("start_time") then return true
            if not body.DoesExist("end_time") then return true
            if not IsBoxedNumber(body.start_time) then return true
            if not IsBoxedNumber(body.end_time) then return true
            if Int(body.start_time) >= Int(body.end_time) then return true
        else
            if LiveTvFieldText(body, "series_id") = "" then return true
        end if
        return false
    end if

    return false
end function

' Refusal reason token (the DeviceSessionsInvalidReason idiom): shape-law
' refusals never reach the network, so the error is a local stable token,
' not a server code.
function LiveTvWriteInvalidReason() as String
    return "invalid_livetv_write_request"
end function

' The id a DELETE /livetv/recordings/{id} must carry: the recording_id UUID
' (Recorder::deleteRecording keys on it), NOT the internal integer id row.
' Whitespace-only or boxed-wrong reads collapse to "" and the guard arm /
' scene gate refuses before the concat.
function RecordingDeleteIdText(recording as Object) as String
    text = LiveTvFieldText(recording, "recording_id")
    if text = "" then return ""
    if text.trim() = "" then return ""
    return text
end function

' Playback gate: only a COMPLETED recording whose media_item_id passes the
' estate's IsSafeContentId shape law is liftable to PlayerScene. Answer is
' {itemId: <string>} or invalid. status must be the literal String
' "completed" (boxed-wrong types fail closed, NEVER an Integer<>String
' compare); "recording"/"scheduled"/"failed"/"cancelled" honestly answer
' invalid. media_item_id stringifies through the same defensive law so an
' emulated integer never crashes the concat downstream.
function LiveTvPlaybackTarget(recording as Object) as Object
    if type(recording) <> "roAssociativeArray" then return invalid
    if not recording.DoesExist("status") then return invalid
    status = recording.status
    if not IsLiveTvString(status) then return invalid
    if status <> "completed" then return invalid
    itemId = LiveTvFieldText(recording, "media_item_id")
    if itemId = "" then return invalid
    if itemId.trim() = "" then return invalid
    if not IsSafeContentId(itemId) then return invalid
    return { itemId: itemId }
end function

' Deletable gate: scheduled/completed/failed/cancelled rows answer true —
' the server's DELETE stops capture first, but this TV never scouts the
' cancel-ceremony of a LIVE capture (that surface is the 39c continuation's
' to own honestly), so "recording" fails closed alongside missing or
' boxed-wrong status reads.
function LiveTvRecordingDeletable(recording as Object) as Boolean
    if type(recording) <> "roAssociativeArray" then return false
    if not recording.DoesExist("status") then return false
    status = recording.status
    if not IsLiveTvString(status) then return false
    return status = "scheduled" or status = "completed" or status = "failed" or status = "cancelled"
end function

' Schedule body builder for "record this program" (guide row -> POST
' /livetv/recordings). channel_id rides the defensive stringify; the window
' must be numeric with start < end (the server validates the same shape and
' this law never sends a body it could only 400 with). title is carried only
' when a non-empty String is actually present, program_id only when the
' defensive read yields a non-empty id — absent keys keep the server's own
' defaults (title "Untitled Recording", program_id NULL). invalid = the row
' is not schedulable; the scene reports honestly and the shape guard would
' have refused the request anyway.
function LiveTvRecordingBody(program as Object) as Object
    if type(program) <> "roAssociativeArray" then return invalid
    channelId = LiveTvFieldText(program, "channel_id")
    ' A whitespace channel is no channel - the wire would only 404, and the
    ' task-side shape guard trims before admitting; the builder must not mint
    ' what the guard would refuse.
    channelId = channelId.trim()
    if channelId = "" then return invalid
    if not program.DoesExist("start_time") then return invalid
    if not program.DoesExist("end_time") then return invalid
    if not IsBoxedNumber(program.start_time) then return invalid
    if not IsBoxedNumber(program.end_time) then return invalid
    startTime = Int(program.start_time)
    endTime = Int(program.end_time)
    if startTime >= endTime then return invalid

    body = { channel_id: channelId, start_time: startTime, end_time: endTime }
    if program.DoesExist("title") then
        title = program.title
        if IsLiveTvString(title) and title <> "" then body.title = title
    end if
    programId = LiveTvFieldText(program, "program_id")
    if programId <> "" then body.program_id = programId
    return body
end function

' Series-rule body builder for "record the series" (guide row -> POST
' /livetv/series-rules). The rule needs BOTH series_id and channel_id
' (stringified through the same defensive law); a program row without a
' series_id is not series content and honestly refuses. title falls back to
' the program's own title so the rule list reads meaningfully.
function LiveTvSeriesRuleBody(program as Object) as Object
    if type(program) <> "roAssociativeArray" then return invalid
    seriesId = LiveTvFieldText(program, "series_id")
    seriesId = seriesId.trim()
    if seriesId = "" then return invalid
    channelId = LiveTvFieldText(program, "channel_id")
    channelId = channelId.trim()
    if channelId = "" then return invalid

    body = { series_id: seriesId, channel_id: channelId }
    if program.DoesExist("title") then
        title = program.title
        if IsLiveTvString(title) and title <> "" then body.title = title
    end if
    return body
end function

' ---------------------------------------------------------------------------
' [S-roku-39c phlix-roku-043 / phlix-roku-073] "Record now" + rule-delete
' laws. S-roku-39 deferred the LiveTvScene record-now arm because the server
' createRecording REQUIRES an explicit window (channel_id + start_time +
' end_time, 400 without them) and Recorder::scheduleRecording blind-inserts
' the STATUS_SCHEDULED row - the server derives NO duration, so a TV-side
' "record now" that invented a length would be policy invention on the
' client. The honest shape: record the program the EPG says is airing at
' this very second, and let THAT ROW's own start/end window ride the POST.
' If nothing is airing, honestly say so - zero wire, zero invented length.
' ---------------------------------------------------------------------------

' Guide-window SEARCH radius around "now" (Unix seconds) for the airing
' lookup. These bounds are the QUERY window sent to GET /livetv/guide -
' they are NOT a recording duration and never reach any POST body. The
' lookback (12h) covers a program that started but has not ended; the
' lookahead (6h) gives the server's channel-scoped query a sane horizon.
' now must be a boxed number > 0 (roDateTime.Seconds rides Integer; a
' boxed LongInteger/Float admits too); a from that would go negative
' clamps to 0 (the server accepts it; only 12h-after-epoch "now" does).
function LiveTvGuideWindow(nowSeconds as Object) as Object
    if not IsBoxedNumber(nowSeconds) then return invalid
    now = Int(nowSeconds)
    if now <= 0 then return invalid
    fromTime = now - 43200
    if fromTime < 0 then fromTime = 0
    return { from: fromTime, to: now + 21600 }
end function

' Pick the program AIRING at nowSeconds from a guide payload: a boxed-
' numeric row window with start_time <= now < end_time (end-exclusive -
' a program whose end equals "now" has ended) on the requested channel.
' The row must carry the SAME channel_id the scene queried - the server
' filters by channel, but this law never trusts that filter blindly on
' data that becomes a scheduled recording's window. Rows missing the
' fields, boxed-string windows, foreign channels and non-AA entries all
' skip. First match in payload order wins (deterministic). invalid =
' nothing airing - the scene reports honestly and the POST never fires.
function LiveTvAiringProgram(programs as Object, nowSeconds as Object, channelId as String) as Object
    if type(programs) <> "roArray" then return invalid
    if not IsBoxedNumber(nowSeconds) then return invalid
    if channelId = "" then return invalid
    wantChannel = channelId.trim()
    if wantChannel = "" then return invalid
    now = Int(nowSeconds)
    for each program in programs
        if type(program) = "roAssociativeArray" then
            rowChannel = LiveTvFieldText(program, "channel_id")
            if rowChannel <> "" and rowChannel.trim() = wantChannel then
                if program.DoesExist("start_time") and program.DoesExist("end_time") then
                    if IsBoxedNumber(program.start_time) and IsBoxedNumber(program.end_time) then
                        startTime = Int(program.start_time)
                        endTime = Int(program.end_time)
                        if startTime <= now and now < endTime then return program
                    end if
                end if
            end if
        end if
    end for
    return invalid
end function

' The id a DELETE /livetv/series-rules/{id} must carry: the rule_id UUID
' (SeriesRuleManager::deleteRule keys WHERE rule_id = ?), NEVER a `rule.id`
' - the LANDMINE a series rule has no top-level id field at all. Same
' defensive stringify as RecordingDeleteIdText: whitespace-only or
' boxed-wrong reads collapse to "" and the scene gate refuses pre-wire.
function SeriesRuleDeleteIdText(rule as Object) as String
    text = LiveTvFieldText(rule, "rule_id")
    if text = "" then return ""
    if text.trim() = "" then return ""
    return text
end function

' [S-roku-012 phlix-roku-012] The live-family ROSTER, pure.
'
' The owner ruling for this row ratifies that Live TV / Guide / Recordings /
' Series Rules reach MEMBERS, not just admins. Three of those four surfaces
' had exactly one creator in the whole channel - the Admin menu - and the
' Admin menu itself sat behind the client's own is_admin reveal, so a
' non-admin profile could not reach the live family at ANY depth. The roster
' is the door the Home Live TV hop carries for every profile: one entry per
' surface, each a {key, scene} pair where `key` is a CATALOG KEY THE SET
' ALREADY SHIPS (common.live_tv, common.tv_guide, common.recordings,
' seriesrules.title - this landing mints NOTHING, so CHECK-93 R3's leaf
' census and the v1.50.0 version pins hold) and `scene` is the roSGNode type
' to create.
'
' Order is the dialog's button order and is LAW, not decoration (the headless
' pin asserts the exact sequence, and the scene walks it by index).
' Entitlement is NOT decided here: this roster answers "what can the viewer
' open", the server answers "what may they read or write". The read routes
' ride the admin group this client vendored, so a member who opens a surface
' meets the server's own refusal envelope and the scene reports it through
' the honest copy it already ships ("Live TV unavailable") - the ratified
' interim posture. Writes (POST/DELETE recordings + series rules) stay on the
' admin routes because that IS what the server enforces: every live mutation
' is AdminMiddleware-gated server-side.
'
' NO Translate() (the catalog path crashes the headless interpreter): the
' scene composes copy around this verdict, exactly as its siblings do.
function LiveTvFamilyMenu() as Object
    return [
        { key: "common_live_tv", scene: "LiveTvScene" }
        { key: "common_tv_guide", scene: "GuideScene" }
        { key: "common_recordings", scene: "RecordingsScene" }
        { key: "seriesrules_title", scene: "SeriesRulesScene" }
    ]
end function

' =========================================================================
' [S-roku-046 phlix-roku-053] The LIVE PLAYER affordance map, the channel-
' step arithmetic and the INFO detail line, PURE.
'
' The live player shipped as a video wall with one exit: OnKeyEvent armed
' Back and nothing else, so a viewer mid-channel could not leave the channel
' they were shown. The finding's own fix names the two affordances the
' server live API can actually ANSWER — channel up/down (the roster the list
' screen already holds, each row re-tuned through the existing
' getChannelStreamUrl op) and INFO (the airing row of the existing
' getGuideWindow read) — and the seat's NOTE keeps the on-device feel of the
' result device-gated. What is host-verifiable is the MAP and the arithmetic,
' so both live here as data-shaped laws and every arm is convicted in
' tests/unit/LivePlayerKeys.test.brs; the scene handlers stay thin
' dispatchers that cannot drift from them silently.
'
' NO Translate() and NO node access: the catalog path crashes the headless
' interpreter (the module law above), so the scenes compose copy around
' these verdicts.
' =========================================================================

' The live-player key map: a key that has arrived (already folded through
' components/RemoteKeys.brs, the S-roku-55 boundary law) answers the NAME OF
' THE ARM it drives, and every other key answers "" — which is the scene's
' instruction to return handled=false and let the press keep bubbling,
' exactly as an unlisted key always has.
'
' Arming law: a key is armed only when it has a referent the server can
' answer. `up`/`down` ride the same arms as the dedicated
' `channelup`/`channeldown` keys because a full-screen live surface owns no
' list for the arrows to move and the finding names the arrows as the zap
' keys. play/pause/rewind/fastforward/replay/left/right are NOT armed: a live
' tuner stream has no position to move (the finding's own Roku-inherent-
' unsupported half), so the Video node keeps whatever native handling
' firmware gives them rather than the channel faking a seek. `OK`/`options`
' is NOT armed either — this scene owns no dialog to open, and inventing
' semantics the handlers never chose is the S-roku-55 refusal law.
'
' Lowercase-keyed for the same reason RemoteKeys.brs is: BrightScript `=` is
' CASE-SENSITIVE (the case-insensitive operator is `like`) and the documented
' RSG key families dispatch these names in fixed lowercase, so a mixed-case
' spelling is not a key any documented path emits and passes through unarmed.
function LivePlayerKeyArm(key as String) as String
    if key = "back" then return "back"
    if key = "channelup" then return "channelup"
    if key = "up" then return "channelup"
    if key = "channeldown" then return "channeldown"
    if key = "down" then return "channeldown"
    if key = "info" then return "info"
    return ""
end function

' Channel-zap arithmetic over the roster the list screen holds: answer the
' index `delta` rows from `index`, WRAPPING at either end — the live-TV
' posture, channel up from the last row lands on the first, so the viewer is
' never parked against the end of the list. Only a single-row step is in
' contract (one press is one channel; the map above mints nothing else), so a
' `delta` of 0 or |delta| > 1 is a caller bug and answers invalid rather than
' inventing a multi-zap nobody asked for. invalid is also the answer for an
' empty roster, an index the roster does not have (the list re-loaded under
' the open player) and any boxed-wrong operand — every refusal is the scene's
' instruction to do nothing, never to guess a channel.
'
' The answer is the AA { index: <row> }, the same shape LiveTvGuideWindow
' above mints: a bare number crossing an `as Object` return arrives boxed as
' roInt, which the headless oracle cannot compare against an intrinsic
' literal — the AA member is intrinsic on both interpreters, so the pin
' convicts the VALUE instead of tripping over the boxing.
function LivePlayerChannelStep(index as Object, delta as Object, count as Object) as Object
    if not IsBoxedNumber(index) then return invalid
    if not IsBoxedNumber(delta) then return invalid
    if not IsBoxedNumber(count) then return invalid

    n = Int(count)
    if n <= 0 then return invalid

    i = Int(index)
    if i < 0 or i >= n then return invalid

    shift = Int(delta)
    if shift = 0 or shift > 1 or shift < -1 then return invalid

    nxt = i + shift
    ' One pass each way is the whole wrap once |step| = 1 and n >= 1, both
    ' proved above. BrightScript has no signed-safe modulo idiom this module
    ' ships (and `Mod` follows the dividend's sign), so the end arm is spelled
    ' out instead of folded into an operator nobody else here uses. The local
    ' is named `shift`, never `step`: `step` is a reserved word here (the
    ' `for ... step` clause) and brs rejects it as an identifier.
    if nxt < 0 then nxt = nxt + n
    if nxt >= n then nxt = nxt - n
    return { index: nxt }
end function

' The INFO detail line for an airing program row, composed from the row's OWN
' fields: "<title>  <start>-<end>", with the row's description on the tail
' when it carries one. No catalog copy is minted here — the whole line is
' server data, which is also what keeps CHECK-19's hardcoded-string law over
' the rendering scene satisfied by the scene that shows it. Every field rides
' the caption belt's own gates: TextOrEmpty for the display strings (a
' boxed-number title never reaches the label write — the row answers "" and
' the scene composes its honest line instead), IsBoxedNumber before
' FormatUnixTime's typed crossing — the S-roku-005 lesson. A row with no
' speakable title answers "": the scene then reports the honest "nothing is
' airing" line it already ships rather than blanking the label in silence.
function LiveTvProgramDetailText(program as Object) as String
    if type(program) <> "roAssociativeArray" then return ""

    title = ""
    if program.DoesExist("title") then title = TextOrEmpty(program.title)
    if title.trim() = "" then return ""
    line = title.trim()

    startText = ""
    if program.DoesExist("start_time") and IsBoxedNumber(program.start_time) then
        startText = FormatUnixTime(program.start_time)
    end if
    endText = ""
    if program.DoesExist("end_time") and IsBoxedNumber(program.end_time) then
        endText = FormatUnixTime(program.end_time)
    end if

    if startText <> "" then
        if endText <> "" then
            line = line + "  " + startText + "-" + endText
        else
            line = line + "  " + startText
        end if
    end if

    desc = ""
    if program.DoesExist("description") then desc = TextOrEmpty(program.description)
    if desc.trim() <> "" then line = line + "  " + desc.trim()

    return line
end function
