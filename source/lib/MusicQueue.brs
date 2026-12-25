'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/MusicQueue.brs

' [S-roku-030 phlix-roku-034] The client-side music queue: the content
' sequence behind play-album-continuously, append and shuffle, riding the
' existing item-playback law (getItem -> getItemPlaybackInfo -> PlayerScene).
' The finding's estate reference is the ui/console queue law: the sequence is
' CLIENT state — the server carries no queue endpoint, and the single-track
' play path stays exactly as shipped.
'
' Living under source/ makes the factory and its judgement functions
' symbol-indexed globals the headless unit runner resolves through the
' ordinary closure (the MarkerLaws / CollectionPickerLaws precedent): every
' law here is pure BrightScript — no I/O, no nodes, no user-facing strings —
' so tests/unit/MusicQueueLaws.test.brs pins them all without a door. The
' shuffle law is pinned through the injected picker (ShuffleWith), never
' through the device RNG: the Rnd call rides only the one-line default arm,
' so a headless run never touches it.
'
' NO user-facing string lives here: the scenes turn state into prose through
' their own catalog-routed status labels.

' The queue's per-thread singleton. Mirrors Storage(): the instance rides
' GetGlobalAA(), which is THREAD-local — every music scene lives on the
' render thread, so one shared queue is exactly the coherence these callers
' want; no Task thread ever touches it (the Storage coherence law,
' source/lib/Storage.brs, applies unchanged).
' @return Object - the shared MusicQueue instance for this thread
function GetMusicQueue() as Object
    globals = GetGlobalAA()
    if globals.phlixMusicQueueSingleton <> invalid then
        return globals.phlixMusicQueueSingleton
    end if
    globals.phlixMusicQueueSingleton = MusicQueue()
    return globals.phlixMusicQueueSingleton
end function

' Factory: an ordered list of opaque track rows plus a cursor at the row
' currently launched. Rows are never inspected beyond their `id` (through the
' MusicQueueRowId belt), so raw getTracks rows and NormalizeAlbumTrack rows
' ride the same queue. There are no classes: state and methods live on the
' returned object literal (the repo factory law).
' @return Object - the queue
function MusicQueue() as Object
    return {
        items: [],
        pos: -1,

        ' Replace the whole sequence with a copy of rows (invalid members
        ' are refused at the door); the cursor starts unplayed.
        Reset: function(rows as Object) as Void
            m.items = []
            m.pos = -1
            if rows <> invalid and type(rows) = "roArray" then
                for each row in rows
                    if row <> invalid then m.items.Push(row)
                end for
            end if
        end function,

        ' Add one row to the tail of the sequence.
        Append: function(row as Object) as Void
            if row <> invalid then m.items.Push(row)
        end function,

        ' The append lane's join: insert the row immediately AFTER the
        ' cursor and park the cursor on it — the tapped track plays now and
        ' the unplayed tail continues behind it. An unplayed queue (cursor
        ' before the head) grows at the head; a spent cursor grows at the
        ' tail. BrightScript arrays have no splice, so the sequence is
        ' rebuilt. Returns the parked index (-1 refused, nothing moved).
        AppendNext: function(row as Object) as Integer
            if row = invalid then return -1
            at = m.pos + 1
            if at > m.items.Count() then at = m.items.Count()
            rebuilt = []
            i = 0
            while i < m.items.Count()
                if i = at then rebuilt.Push(row)
                rebuilt.Push(m.items[i])
                i = i + 1
            end while
            if at >= m.items.Count() then rebuilt.Push(row)
            m.items = rebuilt
            m.pos = at
            return at
        end function,

        ' Add every member of rows to the tail (invalid members refused).
        AppendAll: function(rows as Object) as Void
            if rows <> invalid and type(rows) = "roArray" then
                for each row in rows
                    if row <> invalid then m.items.Push(row)
                end for
            end if
        end function,

        Clear: function() as Void
            m.items = []
            m.pos = -1
        end function,

        Count: function() as Integer
            return m.items.Count()
        end function,

        ' A queue with rows in it is ACTIVE: while it is, the scenes route
        ' track taps through the append lane instead of the single-track
        ' path (MusicQueueTrackLane).
        Active: function() as Boolean
            return m.items.Count() > 0
        end function,

        ' The row under the cursor (the one launched), or invalid.
        Current: function() as Object
            if m.pos < 0 or m.pos >= m.items.Count() then return invalid
            return m.items[m.pos]
        end function,

        ' Rows left AFTER the cursor (the paused tail a resume continues
        ' through). An unplayed queue still counts its whole list.
        Remaining: function() as Integer
            if m.pos < 0 then return m.items.Count()
            left = m.items.Count() - m.pos - 1
            if left < 0 then left = 0
            return left
        end function,

        ' (The id formal is Object-typed: callers feed MusicQueueRowId's
        ' lift directly, and brs refuses a roString actual into an
        ' as-String formal — the same wall as the belt's return shape.)
        Contains: function(id as Object) as Boolean
            if id = "" then return false
            for each row in m.items
                if MusicQueueRowId(row) = id then return true
            end for
            return false
        end function,

        ' Park the cursor on the first row carrying id. Out-of-range and
        ' unknown-id taps refuse and leave the cursor exactly as it was —
        ' a refused seek must never strand a half-moved sequence.
        ' (id formal Object-typed for the same belt-composition reason as
        ' Contains above.)
        SeekToId: function(id as Object) as Object
            if id = "" then return invalid
            i = 0
            while i < m.items.Count()
                if MusicQueueRowId(m.items[i]) = id then
                    m.pos = i
                    return m.items[i]
                end if
                i = i + 1
            end while
            return invalid
        end function,

        SeekToIndex: function(index as Integer) as Object
            if index < 0 or index >= m.items.Count() then return invalid
            m.pos = index
            return m.items[index]
        end function,

        ' Advance the cursor to the next row: from the unplayed door it
        ' lands on the first row; from the tail it answers invalid (the
        ' sequence is spent — the caller clears). Never wraps.
        Next: function() as Object
            if m.items.Count() = 0 then return invalid
            if m.pos < 0 then
                m.pos = 0
                return m.items[0]
            end if
            if m.pos + 1 < m.items.Count() then
                m.pos = m.pos + 1
                return m.items[m.pos]
            end if
            return invalid
        end function,

        ' Device shuffle: Fisher-Yates over the not-yet-played tail through
        ' the platform RNG. The repo idiom is Rnd (the SyncPlayProtocol
        ' RandomByte precedent, :208): Rnd(N) answers 1..N, so Rnd(spread)
        ' - 1 is [0, spread-1]. (GenRandomInt is deliberately NOT used:
        ' bsc's vendored Roku types declare no such symbol and the lint
        ' gate is zero-diagnostic — BS1140 measured at this step.)
        Shuffle: function() as Void
            m.ShuffleWith({
                pick: function(spread as Integer) as Integer
                    return Rnd(spread) - 1
                end function
            })
        end function,

        ' The shuffle law, picker-injected so it is headless-pinnable.
        ' Walks the tail [start..end] downward (start = the row AFTER the
        ' cursor; with no cursor yet, the whole list) and swaps each slot i
        ' with slot start + picker(i - start + 1). The cursor row NEVER
        ' moves — what is playing now (or next up after a pause) stays
        ' put; only the not-yet-played tail reorders. A malformed pick
        ' (invalid / out of range) falls back to start: the shuffle stays
        ' total, never crashes, never drops a row.
        ShuffleWith: function(picker as Object) as Void
            if picker = invalid then return
            start = m.pos + 1
            i = m.items.Count() - 1
            while i > start
                spread = i - start + 1
                pick = picker.pick(spread)
                j = start
                pt = type(pick)
                if pt = "Integer" or pt = "roInt" or pt = "LongInteger" or pt = "roLongInteger" then
                    if pick >= 0 and pick < spread then j = start + pick
                end if
                tmp = m.items[i]
                m.items[i] = m.items[j]
                m.items[j] = tmp
                i = i - 1
            end while
        end function,

        ' The sequence as id text, for pins and debug (belt-lifted).
        IdsOrdered: function() as Object
            out = []
            for each row in m.items
                out.Push(MusicQueueRowId(row))
            end for
            return out
        end function
    }
end function

' Row-id read through the boxed belt. A queue row is either a plain id
' String (the album seeds its sorted id order) or a wire row carrying `id`
' (the track-list append lane pushes whole rows); both shapes resolve here
' and nowhere else, so Contains/SeekToId/IdsOrdered speak one language.
' Hostile shapes (invalid, missing key, boxed number) answer "" so every
' caller's `<> ""` guard is a real gate (RT-092 law).
'
' RETURN SHAPE LAW: declared `as Object`, not `as String`, and the String
' test is inlined rather than routed through TextOrEmpty. TextOrEmpty's own
' return crosses a boxed roString through its `as String` declaration, which
' aborts on the headless brs interpreter (the documented TrackStringifyId
' family wall, Utilities.brs:2605 — brs keeps roString and String distinct
' where the device coerces); an as-Object return crosses it freely. The
' ADMIT/refuse contract is TextOrEmpty's verbatim: a real string passes
' byte-identical, every other shape answers "". Object answers keep the
' value truthful on both venues; no caller crosses a typed String with it
' (all consumption is compare / concat / the <> "" guard).
' @param row Object - a queue row (id string or AA, any shape)
' @return Object - the row's id as String, or "" when it carries none
function MusicQueueRowId(row as Object) as Object
    if row = invalid then return ""
    t = type(row)
    if t = "String" or t = "roString" then return row
    ' Anything that is not an associative array has no member to read - an
    ' roArray/boxed number/Boolean row answers "" instead of a runtime
    ' member-not-found abort inside the sequence walk.
    if t <> "roAssociativeArray" then return ""
    if not row.DoesExist("id") then return ""
    id = row.id
    it = type(id)
    if it = "String" or it = "roString" then return id
    return ""
end function

' The completion gate: the parent's child-player state observer advances the
' sequence ONLY on the natural end ("finished"). Every other state — the
' playing/paused/buffering chatter, and the stopped arm that follows a
' finished in the same dispatch — refuses; the user's BACK never arrives
' through this gate at all (it rides requestClose, which pauses).
' @param state Object - the raw field value from the state event
' @return Boolean - true only for the finished state
function MusicQueueAdvancesOnState(state as Object) as Boolean
    if state = invalid then return false
    t = type(state)
    if t <> "String" and t <> "roString" then return false
    return state = "finished"
end function

' The album tap law: a tap REBUILDS the queue from the album unless the
' queue is live AND already carries the tapped row — that tap RESUMES the
' live sequence (appended rows survive the pause). Pure table so the law is
' convicted headless.
' @param active Boolean - whether a queue is live
' @param known Boolean - whether it already contains the tapped row
' @return Boolean - true when the tap must Reset first
function MusicQueueTapRebuilds(active as Boolean, known as Boolean) as Boolean
    return not (active and known)
end function

' The track-list tap lane: with a live (paused) queue a MusicScene track tap
' joins the sequence ("append"); with none it stays the shipped single-track
' play ("single") — the acceptance's single-track path, unchanged.
' @param active Boolean - whether a queue is live
' @return String - "append" or "single"
function MusicQueueTrackLane(active as Boolean) as String
    if active then return "append"
    return "single"
end function
