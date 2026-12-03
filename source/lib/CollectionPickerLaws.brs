'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/CollectionPickerLaws.brs

' [S-roku-37 r3 fix] The collection-picker membership laws, moved verbatim out
' of components/DetailScene.brs. Living under source/ makes them symbol-indexed
' globals that the headless unit runner resolves through the ordinary closure
' (the r4 MINOR: functions reached through a suite's EXTRA_SOURCES component
' door could not be convicted by mutation tests); the device program already
' loads every source/lib file, and components have always called source/lib
' globals (IsSafeContentId/TextOrEmpty) exactly this way.

' ---------------------------------------------------------------------
' [S-roku-37 r1 phlix-roku-041] Membership law in pure, headless-drivable
' pieces (tests/unit/DetailSceneCollectionPicker.test.brs pins each one).
'
' WIRE TRUTH that forced this rewrite: GET /collections answers Collection::
' toArray() rows — id/name/library_id/smart flags — with NO items key, so
' the r0 law (scan col.items) could never know anything on the real wire and
' the picker's remove mode was unreachable. The ONLY route carrying an item
' list is GET /collections/{id}, whose items are RAW DB rows: top-level
' id/name/type, poster_url/overview/year under metadata.* — the CARDINAL
' LANDMINE note of components/CollectionScene.brs. Membership therefore
' arrives through the bounded sequential detail-prefetch chain (StartCol-
' lectionMembershipChain below), recorded per TRIMMED collection id in
' m.membership; these functions own every judgement over that map.
' ---------------------------------------------------------------------

' Usable row id as IsSafeContentId judges it (String shape; trimmed value
' in [0-9A-Za-z_-]); returns the RAW value so callers keep Trim in their own
' hands, "" when the row cannot ride the mutation wire.
function CollectionRowId(col as Object) as String
    if type(col) <> "roAssociativeArray" then return ""
    if not col.DoesExist("id") then return ""
    if not IsSafeContentId(col.id) then return ""
    return col.id
end function

' Membership-map key law: every store and every lookup uses the TRIMMED id.
' IsSafeContentId passes " abc " on its own trim, so raw-vs-trimmed key
' drift would silently orphan a probe answer.
function CollectionRowKey(col as Object) as String
    return CollectionRowId(col).Trim()
end function

' A picker row must be able to ride the mutation wire: IsSafeContentId on
' the raw id is exactly the law AddItemToCollection/RemoveItemFromCollection
' enforce, so rows that fail it are filtered at BUILD time and a selection
' can never land on a dead row.
function CollectionRowUsable(col as Object) as Boolean
    return CollectionRowId(col) <> ""
end function

' Detail-route membership test over the RAW item rows GET /collections/{id}
' answers: only a top-level String id equal to itemId counts — TextOrEmpty
' lifts Strings alone, so a boxed-number id row can never false-match.
function CollectionDetailRowsHoldsItem(items as Object, itemId as String) as Boolean
    if type(items) <> "roArray" then return false
    for each entry in items
        if type(entry) = "roAssociativeArray" then
            if entry.DoesExist("id") and TextOrEmpty(entry.id) = itemId then return true
        end if
    end for
    return false
end function

' Known-truth lookup over the probe map. An ABSENT key is UNKNOWN, which is
' deliberately FALSE here: an unknown row stays an add candidate — a failed
' detail fetch must never hide a collection from the add list (documented
' honest degradation).
function CollectionKnownMembership(col as Object, membership as Object) as Boolean
    key = CollectionRowKey(col)
    if key = "" then return false
    if membership = invalid then return false
    if not membership.DoesExist(key) then return false
    return membership[key] = true
end function

' [S-roku-37 r2 fix2] Item identity for the membership cache. The map answers
' "does THIS item live in that collection", so it may only be read while it
' still belongs to the item on screen (the reused-node law the r3 MAJOR
' named). An unowned map (empty owner) is never fresh by construction.
function CollectionCacheOwnedByItem(ownerId as String, itemId as String) as Boolean
    if TextOrEmpty(ownerId) = "" then return false
    if TextOrEmpty(itemId) = "" then return false
    return ownerId = itemId
end function

function CollectionMembershipFresh(loaded as Boolean, ownerId as String, itemId as String) as Boolean
    if not loaded then return false
    return CollectionCacheOwnedByItem(ownerId, itemId)
end function

' The map a consumer may read for the item on screen: the owned map while
' fresh, an EMPTY map otherwise — every row then degrades to the honest
' unknown (add candidate), never the previous item's truth.
' [S-roku-37 r4 fix, r5 MAJOR-1] Fresh-native String lift. TextOrEmpty passes its
' argument straight through its own `as String` return boundary; when the value arrived
' boxed (an Object/Dynamic hop, e.g. a literal-AA member read), brs ABORTS that return
' and the silent void carries up through the caller's typed boundary — the headless
' dispatcher only counts assert failures, so a vacuous sub once printed HDR-OK with zero
' assertions executed. CollectionLawText concatenates into a FRESH native String (the
' repo's proven `x + ""` lift) so every typed edge downstream sees a plain String.
function CollectionLawText(value as Object) as String
    if value = invalid then return ""
    t = type(value)
    if t = "roString" then return value.getString()
    if t = "String" then return value
    return ""
end function

function CollectionMembershipMapForItem(loaded as Boolean, ownerId as Object, itemId as Object, membership as Object) as Object
    if not CollectionMembershipFresh(loaded, CollectionLawText(ownerId), CollectionLawText(itemId)) then return {}
    if membership = invalid then return {}
    return membership
end function

' A mutation answer may only write the map when it was dispatched FOR the
' item on screen: failure, an absent stamp, a drifted item, or a junk op all
' answer "" (no write). One pinned law for the MINOR-3 cure plus identity.
function CollectionMutationWriteVerdict(mut as Object, ok as Boolean, itemId as Object, ownerId as Object) as String
    if not ok then return ""
    if type(mut) <> "roAssociativeArray" then return ""
    if not mut.DoesExist("itemId") then return ""
    if CollectionLawText(itemId) = "" then return ""
    ' [S-roku-37 r3 fix] Ownership limb (r4 MAJOR step 3): the map is the
    ' property of ONE item; an answer landing while the cache belongs to a
    ' different item (deep-link switch under an open picker) must never write
    ' through it, even though the screen-item checks below pass.
    if not CollectionCacheOwnedByItem(CollectionLawText(ownerId), CollectionLawText(itemId)) then return ""
    if CollectionLawText(mut.itemId) <> CollectionLawText(itemId) then return ""
    return CollectionMutationMapVerdict(mut.op)
end function


' Picker mode from the map over the usable rows: "remove" iff at least one
' row is known-true. Unknown/false rows can never flip the mode — and on the
' real wire the reverse (always-add) is exactly what r0 shipped unknowingly.
function CollectionPickerModeFor(rows as Object, membership as Object) as String
    if type(rows) <> "roArray" then return "add"
    for each col in rows
        if CollectionKnownMembership(col, membership) then return "remove"
    end for
    return "add"
end function

' The visible list: "remove" offers ONLY the containing collections (the
' mutation must name a collection the item is really in); "add" offers every
' usable row — known-false and unknown alike.
function CollectionPickerRowsFor(rows as Object, membership as Object, mode as String) as Object
    out = []
    if type(rows) <> "roArray" then return out
    for each col in rows
        if mode = "remove" then
            if CollectionKnownMembership(col, membership) then out.Push(col)
        else
            out.Push(col)
        end if
    end for
    return out
end function

' Post-mutation map verdict, pure: the mutation op names its own effect;
' any other op is not a membership change ("" = leave the map alone).
' [S-roku-37 r1] String-token law: a function returning `as Object` boxes
' Booleans into roBooleans, which compare UNequal against literals on the
' brs headless runtime (device-safe, test-blind) — plain Strings pin the
' same three-state law identically on both runtimes. TextOrEmpty judges the
' op so a non-String never rides an invalid-compare.
function CollectionMutationMapVerdict(op as Object) as String
    key = CollectionLawText(op)
    if key = "addToCollection" then return "true"
    if key = "removeFromCollection" then return "false"
    return ""
end function

' Focus-stop law when the picker closes: the strip button is a legal stop
' only while it exists AND is visible (invisible-without-user_data mirrors
' the similar overlay's honest-stop law); otherwise the scene itself.
function CollectionPickerExitStop(buttonFocusable as Boolean) as String
    if buttonFocusable then return "collection"
    return "none"
end function

' Selection resolution: index -> trimmed still-usable collection id; "" for
' out-of-bounds or a row that lost its shape law in the interim. The whole
' "never a position guess" contract in one pure line-set.
function PickerSelectedRowId(rows as Object, index as Integer) as String
    if type(rows) <> "roArray" then return ""
    if index < 0 or index >= rows.Count() then return ""
    return CollectionRowKey(rows[index])
end function
