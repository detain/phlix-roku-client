'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/DetailEnrichmentLaws.brs

' [S-roku-43c phlix-roku-044] The detail-screen trailers/extras/cast surface,
' as pure, headless-drivable judgement (tests/unit/DetailEnrichmentLaws.test.brs
' pins every law). Living under source/ makes these symbol-indexed globals the
' headless unit runner resolves through the ordinary closure — the
' CollectionPickerLaws / MarkerLaws precedent (r4: functions reached through a
' suite's component DOOR could not be convicted by mutation tests; indexed
' modules are the cure).
'
' NO user-facing string lives here: the only prose this module assembles is
' the ' · ' / 'p' join below, built from EXISTING catalog values and pure
' numerics (FormatTime is a clock, not words) — the Check 19 / Check 20
' posture the pure modules keep.
'
' WIRE TRUTH this mirrors (part 1 of S-roku-43 f08175fe read it against
' phlix-server; vendored manifest @serverSha 413765b6):
'   GET /media/{id}/trailers -> {trailers:[{id,title,source,url,duration,
'                                          quality,is_local,file_path}],count}
'   GET /media/{id}/extras   -> {extras:[same rows + type: featurette |
'                               behind_the_scenes | interview | clip |
'                               deleted_scene | trailer],count}
'   GET /media/{id}          -> shapeDetail ALSO carries
'                               cast:[{name,role,profile_url}] and
'                               crew:[{name,job,profile_url}]
' duration is seconds (0 = unknown) and quality is a pixel-class int
' (0 = unknown); both arrive boxed, so every numeric read is gated on the
' boxed-number family before it formats. The wire row is NEVER re-shaped
' beyond label text — rows ride the scene as parsed. There is NO per-item
' /cast route: cast/crew exist only as detail-payload riders, which is why
' the cast section is a no-fetch build (CastRowsFromItem).

' The three enrichment legs for one item, in dispatch order. Similar rides
' first because it is the only section with a follow-up action (opening a
' suggested item); trailers and extras are informational listings. Returns
' invalid for a hostile id — the same gate the ApiTask dispatch applies,
' applied HERE so a queue can never be built for an id the transport will
' (correctly) refuse.
function BuildEnrichmentRequests(itemId as String) as Object
    if not IsSafeContentId(itemId) then return invalid
    return [
        { op: "getItemSimilar", itemId: itemId },
        { op: "getItemTrailers", itemId: itemId },
        { op: "getItemExtras", itemId: itemId }
    ]
end function

' Pop the head of the queue (mutates it), or invalid once drained. The
' markers queue law, same shape minus the dispatch coupling.
function NextEnrichmentLeg(queue as Object) as Object
    if queue = invalid then return invalid
    if type(queue) <> "roArray" then return invalid
    if queue.Count() = 0 then return invalid
    leg = queue[0]
    queue.Delete(0)
    return leg
end function

' The trailers rows out of whatever the envelope carried. Server truth is the
' {trailers:[...],count} map; a bare array is tolerated the same way the
' similar arm tolerates both shapes; anything else answers empty — a section
' with no trustworthy rows shows NO stop at all rather than a guess.
function TrailersFromResponse(data as Dynamic) as Object
    return SectionRowsFromResponse(data, "trailers")
end function

' The extras rows twin (the type discriminator stays on the row; no prose
' label is invented for the enum — catalog discipline above).
function ExtrasFromResponse(data as Dynamic) as Object
    return SectionRowsFromResponse(data, "extras")
end function

function SectionRowsFromResponse(data as Dynamic, key as String) as Object
    rows = invalid
    if type(data) = "roArray" then
        rows = data
    else if type(data) = "roAssociativeArray" then
        if data.DoesExist(key) and type(data[key]) = "roArray" then rows = data[key]
    end if
    if rows = invalid then return []
    filtered = []
    for each row in rows
        if type(row) = "roAssociativeArray" then
            if row.DoesExist("title") and TextOrEmpty(row.title).Trim() <> "" then filtered.Push(row)
        end if
    end for
    return filtered
end function

' Row labels for a stored section: associative rows are formatted, plain
' String rows (the shape the scene stores after one pass) pass through so the
' helper is idempotent.
function DetailSectionRowLabels(rows as Object) as Object
    if rows = invalid then return []
    if type(rows) <> "roArray" then return []
    labels = []
    for each row in rows
        if type(row) = "roAssociativeArray" then
            labels.Push(TrailerRowLabel(row))
        else if type(row) = "String" then
            labels.Push(row)
        end if
    end for
    return labels
end function

' Display line for a trailer/extra row: the title, then only the segments the
' wire actually vouches for — a boxed-number duration > 0 becomes the
' FormatTime clock, a boxed-number quality > 0 becomes '<n>p'. Zero means
' unknown on both fields server-side, so it never renders as '0:00'/'0p'.
function TrailerRowLabel(row as Object) as String
    line = ""
    if row = invalid or type(row) <> "roAssociativeArray" then return line
    if row.DoesExist("title") then line = TextOrEmpty(row.title)
    if row.DoesExist("duration") then
        if IsBoxedNumber(row.duration) and row.duration > 0 then
            line = line + " · " + FormatTime(row.duration * 1.0)
        end if
    end if
    if row.DoesExist("quality") then
        if IsBoxedNumber(row.quality) and row.quality > 0 then
            line = line + " · " + str(row.quality).Trim() + "p"
        end if
    end if
    return line
end function

' The extras twin. Same numeric-segment law; the type discriminator stays
' unlabelled on purpose (enum-to-prose would need a catalog family that does
' not exist — see the header note).
function ExtraRowLabel(row as Object) as String
    return TrailerRowLabel(row)
end function

' Cast/crew rows straight off the detail payload — no fetch, because no
' fetch exists (shapeDetail riders only). Cast rows first, crew merged under
' the same heading in wire order; a row without a name is unusable and drops.
' profile_url is deliberately NOT rendered: the listing chrome is a LabelList
' (no thumbnail shape) and inventing one here is the panel's job to decline.
function CastRowsFromItem(item as Object) as Object
    if item = invalid or type(item) <> "roAssociativeArray" then return []
    strings = []
    if item.DoesExist("cast") and type(item.cast) = "roArray" then
        for each row in item.cast
            label = PersonRowLabel(row, "role")
            if label <> "" then strings.Push(label)
        end for
    end if
    if item.DoesExist("crew") and type(item.crew) = "roArray" then
        for each row in item.crew
            label = PersonRowLabel(row, "job")
            if label <> "" then strings.Push(label)
        end for
    end if
    return strings
end function

function PersonRowLabel(row as Object, roleField as String) as String
    if row = invalid or type(row) <> "roAssociativeArray" then return ""
    if not row.DoesExist("name") then return ""
    name = TextOrEmpty(row.name)
    if name = "" then return ""
    role = ""
    if row.DoesExist(roleField) then role = TextOrEmpty(row[roleField])
    if role = "" then return name
    return name + " · " + role
end function

' A section earns a focus stop on the strip ONLY with rows to show — the
' OpenSimilarPanel empty-means-no-stop law expressed as a predicate.
function SectionHasRows(rows as Dynamic) as Boolean
    if rows = invalid then return false
    if type(rows) <> "roArray" then return false
    return rows.Count() > 0
end function

' [S-roku-011 phlix-roku-011] THE HONEST-HIDE LAW, as a predicate: does a row
' in this section carry an action the Roku can actually take? Every focused
' list on the detail screen answers its rows — the similar grid opens the
' picked item, the markers list deletes the picked marker, the collection
' picker adds to the picked collection. A list whose rows answer NOTHING is
' the dead row action CR-1 convicts, and the review (roku-011) re-convicted
' it here: focus + OK, no error, no navigation, on a screen a viewer reads as
' "videos I can start". Rows are necessary (SectionHasRows above) but no
' longer sufficient; this is the second gate.
'
' Trailer and extra rows cannot carry an action on this platform, and the WIRE
' is the reason (part 1 f08175fe read it against phlix-server; vendored
' manifest @413765b6 — the shapes this module already mirrors):
'   * `id` is a media_extras row UUID (ExtrasRepository::generateUuid), NOT a
'     media_items id, so the standard launch law's first hop getItem(row.id)
'     404s by construction. The row's `media_item_id` names the PARENT item,
'     so playing that answers "Official Trailer" with the feature — the wrong
'     item wearing the user's press.
'   * `url` is 'https://www.youtube.com/watch?v=<key>' for source "tmdb"
'     (TmdbProvider) and 'file://<server-side path>' for source "local"
'     (TrailerResolver::scanLocalTrailers). Neither is a Roku Video source:
'     this build ships no YouTube playback, and the file path is on the
'     server's disk, not at a URL the device can fetch.
'   * there is no /extras/{id}/playback-info route to build a third way.
'
' So no launch law these two panels could honour exists client-side: the
' section is hidden rather than left as bait, which is the same degradation
' idiom as the empty-means-no-stop law it sits beside. Cast/crew rows are
' credits prose (name · role), not media, and roku-011 does not convict them:
' they keep their surface. The gate is an ALLOW-LIST that fails closed — a
' section earns a stop only by being named interactive here, so the next
' listing added to the detail screen cannot re-grow the bait by omission.
' Flipping these two arms back is the WHOLE re-arm if the server grows a
' playable-extra contract — the XML chrome, the chain legs and the row
' parsers all stayed in place for exactly that.
function SectionHasRowAction(which as String) as Boolean
    if which = "cast" then return true
    return false
end function
