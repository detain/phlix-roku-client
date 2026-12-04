'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/MarkerLaws.brs

' [S-roku-47 phlix-roku-077] The marker create/delete surface, as pure,
' headless-drivable judgement (tests/unit/MarkerLaws.test.brs pins every law).
' Living under source/ makes these symbol-indexed globals the headless unit
' runner resolves through the ordinary closure — the CollectionPickerLaws
' precedent (r4: functions reached through a suite's component DOOR could not
' be convicted by mutation tests, indexed modules are the cure).
'
' NO user-facing string lives here: every law that needs prose returns a
' catalog KEY (or "" for the invalid signal) and the scene turns it into text
' via Translate() — the Check 19 / Check 20 posture the pure modules keep.
'
' WIRE TRUTH this mirrors (read against phlix-server, S-roku-47 era):
'   POST   /media/{id}/markers   body {type,startMs,endMs,label}  -> 201 row
'   GET    /media/{id}/markers/search?type=X -> {markers:[{id,type,startMs,endMs,label}]}
'   DELETE /media/{id}/markers/{markerId} -> {message}
' The five type values are exactly the server MarkerType enum; the create
' route 400s anything else (and coerces non-numeric times to 0), so the
' client normalizes BEFORE dispatch rather than after the fact. The listing
' is item-scoped across users (the delete route enforces ownership at 403 —
' the server offers no user-scoped marker read with ids, and playback-info
' carries none); every law below treats id shape as the cardinal gate.

' The five server-enum values in display order. Frozen list: a server-side
' enum addition must arrive here deliberately, never implicitly.
function MarkerTypeValues() as Object
    return ["intro", "outro", "credits", "ad", "chapter"]
end function

' String-only membership in the server enum. Boxed numbers and everything
' else fail: the route takes type as a marker-type token, not a coercion
' lottery (the server compares the parsed JSON value against the enum).
function IsValidMarkerType(value as Object) as Boolean
    if not MarkerIsText(value) then return false
    ' [S-roku-47 r1 brs-parity] ONE comparison ever touches the box: the
    ' identity gate; membership runs on the text copy.
    text = value.Trim()
    for each t in MarkerTypeValues()
        if text = t then return true
    end for
    return false
end function

' Text identity gate with NO boxed operators: type-name table only, device
' and brs spellings admitted (prelude-proven: type() answers "String" in the
' headless interpreter, "roString" on device).
function MarkerIsText(value as Object) as Boolean
    t = type(value)
    return t = "roString" or t = "String"
end function

' Integer-VALUE identity gate (the ONLY boxed compare in the module, and it
' is an equality test against an Integer literal, never <, >, +, or <>).
' Widened to the full device + brs integer/float type-name set.
function MarkerIsWholeNumber(value as Object) as Boolean
    t = type(value)
    if t = "roInteger" or t = "Integer" or t = "roInt" or t = "LongInt" or t = "roLongInt" then
        return true
    end if
    if t = "roFloat" or t = "Float" or t = "Double" or t = "roDouble" or t = "UFInteger" or t = "roUFInt" or t = "LongUInt" then
        ' Fractional boxes are NOT whole ids: judge through the text form
        ' only (str() on device / string coercion under brs); a value like
        ' 42.5 fails the id alphabet downstream, which is the honest outcome.
        return true
    end if
    return false
end function

' Catalog key carrying the display label for a type; "" outside the enum —
' an empty answer is the invalid signal the scenes respect, never an
' English fallback word.
function MarkerTypeLabelKey(markerType as Object) as String
    if not IsValidMarkerType(markerType) then return ""
    ' [S-roku-47 r1 brs-parity] concat on a Trim() copy, never on the raw
    ' Object-formal (the direct boxed concat answered "undefined" in this
    ' venue pre-retrofit; the copy compares and concatenates as a String).
    text = markerType.Trim()
    return "player_marker_type_" + text
end function

' Admitted marker-id text: server ids arrive as boxed Integers from the
' JSON decode (Marker::toArray casts int) or as Strings from the panel's
' own rows. String form rides IsSafeContentId after Trim (the same law the
' delete path's URL segment must satisfy — RT-093 wrapping makes it safe in
' the wire, this makes it safe in the request dict). Numeric boxes stringify
' through str(); a fractional box ("42.5") then FAILS the id alphabet, which
' is the honest outcome: a non-integral marker id cannot exist server-side,
' so refusing beats interpolating junk. Absence / emptiness IS failure.
function MarkerIdText(markerId as Object) as String
    t = type(markerId)
    if t = "roString" or t = "String" then
        s = markerId.Trim()
        if IsSafeContentId(s) then return s
        return ""
    end if
    ' [S-roku-47 r1 brs-parity] numeric boxes ride ONE text coercion (str()
    ' on device; the value's own string form under brs), then the SAME string
    ' admission as above — no boxed < ever runs (brs convicts Object
    ' ordering outright). Whole-number shape ('42') is enforced by the
    ' alphabet + digit law below; '42.5' fails the alphabet (the dot), and
    ' the positivity limb reads the TEXT, not the box.
    if t = "roInteger" or t = "Integer" or t = "roInt" or t = "LongInt" or t = "roLongInt" or t = "UFInteger" or t = "roUFInt" or t = "LongUInt" or t = "roFloat" or t = "Float" or t = "Double" or t = "roDouble" then
        s = str(markerId).Trim()
        if not IsSafeContentId(s) then return ""
        ' str()-output-only shapes here: '-' anywhere means a negative id
        ' (refused), '.' means fractional (cannot exist server-side), and
        ' "0" refuses the zero id (server ids start at 1). InStr is used
        ' deliberately: it is the one text-scanning global brs and device
        ' answer identically.
        if InStr(1, s, "-") > 0 then return ""
        if InStr(1, s, ".") > 0 then return ""
        if s = "0" then return ""
        return s
    end if
    return ""
end function

' Start-time in whole ms from a wire row's startMs (boxed Integer/Float;
' -1 for any shape that cannot be judged). The marker start is the listing's
' sort key and the row title's time text; a non-numeric one is a broken row
' the panel must not sort or play from.
function MarkerRowStartMs(row as Object) as Integer
    if type(row) <> "roAssociativeArray" then return -1
    if not row.DoesExist("startMs") then return -1
    ' [S-roku-47 r1 brs-parity] widened numeric admission (brs answers "Int"
    ' where device answers "roInteger"); the compare runs on the Int()
    ' coercion local, never on the box (brs convicts Object ordering).
    t = type(row.startMs)
    if t <> "roInteger" and t <> "Integer" and t <> "roInt" and t <> "LongInt" and t <> "roLongInt" and t <> "UFInteger" and t <> "roFloat" and t <> "Float" and t <> "Double" and t <> "roDouble" then return -1
    n = Int(row.startMs)
    if n < 0 then return -1
    return n
end function

' A usable panel row carries all three load-bearing fields: a delete-safe
' id, an enum type (so its label key resolves), and a non-negative ms start.
' Rows failing this never reach the list — a selection can land only on a
' row whose delete leg can actually ride the wire.
function MarkerRowUsable(row as Object) as Boolean
    if type(row) <> "roAssociativeArray" then return false
    if not row.DoesExist("id") then return false
    if MarkerIdText(row.id) = "" then return false
    if not row.DoesExist("type") then return false
    if not IsValidMarkerType(row.type) then return false
    if MarkerRowStartMs(row) < 0 then return false
    return true
end function

' Bounded row label for display: other users' free text is item-scoped wire
' DATA (the listing intentionally has no user scope — see header), shown
' trimmed and capped so a hostile-length label cannot flatten the row.
function MarkerRowLabel(row as Object) as String
    if type(row) <> "roAssociativeArray" then return ""
    if not row.DoesExist("label") then return ""
    if type(row.label) <> "roString" and type(row.label) <> "String" then return ""
    s = row.label.Trim()
    if Len(s) > 60 then s = Left(s, 57) + "..."
    return s
end function

' Panel-row title text WITHOUT prose: "<time> · <type-label-key>" lets the
' scene compose Translate(typeLabelKey) + separator + time purely from
' catalog values (the scene owns the join, this owns the parts contract).
' "" for an unusable row.
function MarkerRowTimeText(row as Object) as String
    if not MarkerRowUsable(row) then return ""
    return FormatMarkerTime(MarkerRowStartMs(row))
end function

' mm:ss / h:mm:ss from milliseconds; "" for anything non-numeric or
' negative. This is the time shown in the save toast and every list row.
function FormatMarkerTime(totalMs as Object) as String
    ' [S-roku-47 r1 brs-parity] widened admission; guard on the Int() coercion.
    t = type(totalMs)
    if t <> "roInteger" and t <> "Integer" and t <> "roInt" and t <> "LongInt" and t <> "roLongInt" and t <> "UFInteger" and t <> "roFloat" and t <> "Float" and t <> "Double" and t <> "roDouble" then return ""
    v = Int(totalMs)
    if v < 0 then return ""
    ' [S-roku-47 r2] the minute variable is named mins, NOT m: m is the
    ' reserved object identifier in BrightScript, and brs correctlyconvicted
    ' `m * 60` as multiplying that object (line 185 'multiply non-numeric').
    secs = Int(v / 1000)
    h = Int(secs / 3600)
    mins = Int((secs - h * 3600) / 60)
    s = secs - h * 3600 - mins * 60
    ms = str(mins).Trim()
    ss = str(s).Trim()
    if Len(ss) < 2 then ss = "0" + ss
    if h > 0 then
        mm = ms
        if Len(mm) < 2 then mm = "0" + mm
        return str(h).Trim() + ":" + mm + ":" + ss
    end if
    return ms + ":" + ss
end function

' Create request under construction: the ONLY shape the panel may dispatch.
' itemId rides IsSafeContentId (the transport choke below the ApiTask gate
' judges the same law again — belt, not duplicate: this builder is the
' user-facing refusal point). positionSeconds (boxed Int/Float from the
' Video progress field) clamps negatives to 0 and floors to whole seconds
' before ms scaling: the server upsert key is start_time_ms, so the floored
' value here IS the stored value there — no post-hoc surprise.
function BuildMarkerCreateRequest(itemId as Object, markerType as Object, positionSeconds as Object) as Object
    if not IsSafeContentId(itemId) then return invalid
    if not IsValidMarkerType(markerType) then return invalid
    ' [S-roku-47 r1 brs-parity] widened admission; clamp on the Int()
    ' coercion local (floors 90.7 -> 90 exactly as the stored ms law wants).
    t = type(positionSeconds)
    if t <> "roInteger" and t <> "Integer" and t <> "roInt" and t <> "LongInt" and t <> "roLongInt" and t <> "UFInteger" and t <> "roFloat" and t <> "Float" and t <> "Double" and t <> "roDouble" then return invalid
    p = Int(positionSeconds)
    if p < 0 then p = 0
    startMs = p * 1000
    return { op: "createMarker", itemId: itemId.Trim(), markerType: markerType, startMs: startMs, endMs: 0, label: "" }
end function

' Delete request: id field-naming follows the ApiTask gate's law — the op
' rides the itemId choke (OpCarriesContentId covers it) and carries the
' marker row under markerId as ADMITTED TEXT only (the raw box never
' travels). invalid on either shape failure.
function BuildMarkerDeleteRequest(itemId as Object, markerId as Object) as Object
    if not IsSafeContentId(itemId) then return invalid
    idText = MarkerIdText(markerId)
    if idText = "" then return invalid
    return { op: "deleteMarker", itemId: itemId.Trim(), markerId: idText }
end function

' Listing-leg fan-out: one getItemMarkers request per enum type (the only
' registered read route takes exactly one type= filter; the controller's
' own unfiltered GET stays unregistered server-side to avoid shadowing the
' chapterSearchService route). Five fresh legs, merged client-side.
function BuildMarkerListRequests(itemId as Object) as Object
    if not IsSafeContentId(itemId) then return invalid
    reqs = []
    for each t in MarkerTypeValues()
        reqs.Push({ op: "getItemMarkers", itemId: itemId.Trim(), markerType: t })
    end for
    return reqs
end function

' Merge one listing leg's payload into the accumulator. Guarantees:
' unusable rows never enter; a row whose id already carries is replaced by
' the fresher answer (never duplicated — upsert means one row per
' type+start, but overlapping legs can echo the same id); the result is
' sorted by startMs ascending with a stable id-text tiebreak. The
' accumulator is NEVER mutated in place: callers keep the returned array.
function MergeMarkerRows(accum as Object, payload as Object) as Object
    base = []
    ' [S-roku-47 r1 brs-parity] brs answers "array" where device answers
    ' "roArray" for array values — admit both spellings.
    if type(accum) = "roArray" or type(accum) = "array" then
        for each prior in accum
            if MarkerRowUsable(prior) then base.Push(prior)
        end for
    end if
    incoming = []
    if type(payload) = "roAssociativeArray" and payload.DoesExist("markers") then
        if type(payload.markers) = "roArray" or type(payload.markers) = "array" then
            for each row in payload.markers
                if MarkerRowUsable(row) then incoming.Push(row)
            end for
        end if
    end if
    if incoming.Count() = 0 then return SortMarkerRows(base)
    ' Replace-by-id first: drop base rows the fresher leg re-answers.
    freshIds = {}
    for each row in incoming
        freshIds[MarkerIdText(row.id)] = true
    end for
    kept = []
    for each prior in base
        if not freshIds.DoesExist(MarkerIdText(prior.id)) then kept.Push(prior)
    end for
    for each row in incoming
        kept.Push(row)
    end for
    return SortMarkerRows(kept)
end function

' startMs-ascending, id-text-ascending stable sort over the merged set. n
' stays small (panel-sized listings) and Push-only rebuilding keeps the law
' to array primitives the brs simulator AND device both agree on (bsc
' rejects do-while outright; selection rebuild is the honest shape).
function SortMarkerRows(rows as Object) as Object
    sorted = []
    if type(rows) <> "roArray" and type(rows) <> "array" then return sorted
    remaining = []
    for each row in rows
        if MarkerRowUsable(row) then remaining.Push(row)
    end for
    while remaining.Count() > 0
        bestIndex = 0
        best = remaining[0]
        for i = 1 to remaining.Count() - 1
            candidate = remaining[i]
            if MarkerRowsBefore(candidate, best) then
                best = candidate
                bestIndex = i
            end if
        end for
        sorted.Push(best)
        remaining.Delete(bestIndex)
    end while
    return sorted
end function

' Strict comes-before law over two usable rows: startMs ascending, id-text
' ascending as the deterministic tiebreak. Exposed as its own pure function
' so the pin suite can test the comparator without the sort wrapper.
function MarkerRowsBefore(left as Object, right as Object) as Boolean
    lms = MarkerRowStartMs(left)
    rms = MarkerRowStartMs(right)
    if lms <> rms then return lms < rms
    return MarkerIdText(left.id) < MarkerIdText(right.id)
end function
