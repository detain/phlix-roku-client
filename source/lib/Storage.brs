' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' source/lib/Storage.brs

' copyright 2026 Joe Huss
'
'

' ===========================================
' Persistent Storage for Roku
' Uses roRegistry for key-value storage with:
' - Singleton cache: one roRegistrySection instance per thread, shared by
'   all callers on that thread (GetGlobalAA is thread-local — see the
'   PER-THREAD CACHE COHERENCE LAW at GetStorage below)
' - Batch flush: writes accumulate in memory, flushed on explicit flush() call
'   OR on any key in the immediate-flush set (auth_token, refresh_token,
'   session_id, device_id — durability matters more than batching for these)
' - Write-failure notice: registry.Write's Boolean return is logged on false
'   at every call site (set/flush) — registry.Flush() is a void commit on the
'   platform, so the per-key Write verdict is the only persist-failure signal
'   there is (finding roku-082)
' - Invalidation: ResetCachedStorage() clears all cached reads
' - Budget tracking: sizeEstimate() reports bytes across the FULL registry
'   key set (GetKeys walk deduped against the thread's cache/dirty maps);
'   warns past 12 KB threshold
' - Custody law: bearer tokens held here are device-class BY DESIGN, not a
'   deferral — a Roku channel has no cookie jar and never participates in
'   browser-session cookie semantics, so these registry values plus the
'   Authorization header (and the two-entry bearer subprotocol on the SyncPlay
'   socket) are their permanent carrier shape (estate cookie-auth design,
'   COOKIE-DESIGN §2.1/§4.6, owner ruling D6c, 2026-11-05).
'
' Registry per-channel limit: 16 KB.  We warn at 12 KB to leave headroom.
'
' R1.6: The singleton instance is stashed on the global associative array
' (BrightScript has no module-level variables; GetGlobalAA() is the shared
' mutable-state carrier, with the same per-thread isolation the previous
' function-object property had).  The factory no longer probes itself via a
' function-object property: reading an unset property off a FUNCTION object
' aborts the interpreter thread ("Attempting to retrieve property from
' non-iterable value"), while the global AA reads missing keys as invalid —
' that abort was the headless-CI killer behind the wholesale exclusion of the
' auth/session suites (finding phlix-roku-019, step S-roku-17).
' ===========================================

' Returns true if the given key should be flushed immediately (not batched).
' These keys affect auth/session state — losing them on crash forces re-login.
function _isImmediateFlushKey(key as String) as Boolean
    if key = "auth_token" then return true
    if key = "refresh_token" then return true
    if key = "session_id" then return true
    if key = "device_id" then return true
    return false
end function

' Returns the singleton Storage instance, creating it on first call.
' All code paths ON ONE THREAD — AppContext, ApiClient, scenes, tasks — get
' the SAME object.
'
' PER-THREAD CACHE COHERENCE LAW (finding roku-081):
' The singleton rides GetGlobalAA(), and the global associative array is
' THREAD-LOCAL in BrightScript — so "singleton" means one instance per
' thread (render thread, each Task thread), each with its own _cache and
' _dirty views of the same registry keys.  There is no push coherence
' across threads: one thread's set()/delete() never touches another
' thread's _cache.
'   Writer discipline: a writer flushes then re-reads through the SAME
'   Storage instance (set() updates _cache itself, and the flush()/
'   immediate-key path in set() commits the registry write) — no thread
'   may rely on a cross-thread read to see an unflushed write.  Every
'   write site follows this: set()+flush() pairs in the scenes, the
'   immediate-flush key set in _isImmediateFlushKey.
'   Reader discipline: a reader that must observe another thread's writes
'   first invalidates its own per-thread cache — ResetCachedStorage(false)
'   at Task entry (ApiTask.ExecRequest, ListTask, EpisodeListTask) is the
'   shipped form; single-key reads use invalidate().
' Cross-thread staleness boundary: a fresh cross-thread read is guaranteed
' only after the writer's Flush has completed AND the reader has
' invalidated; before both, the reader's get() returns its own thread's
' last-cached value.  A new cross-thread key must adopt both disciplines or
' it can serve stale reads (the law exists so the next feature does not
' step on it).
' @return Object - the per-thread shared storage object
function GetStorage() as Object
    return Storage()
end function

' Invalidate all cached reads and optionally wipe auth/session keys.
' Call this on server switch (fullReset=false) or logout (fullReset=true).
' fullReset=true deletes EXACTLY the six auth/session keys (auth_token,
' refresh_token, session_id, connection_kind, active_server_id,
' active_server_name). Connection identity and device convenience state —
' server_url above all — SURVIVE: the README law is that logging out
' "keeps server_url, so you return to the login screen on the same
' hub/server". The R1.6 DeleteAll() over-widened the wipe to the whole
' section, erasing server_url too; the next login then POSTed to an empty
' base, its transport failure surfaced as "Cannot connect to server.
' Check your network", and logout dead-ended the app on that fake network
' error (review M-ROKU-03). registry.Delete() is buffered until Flush, so
' the six deletes still land as ONE NVRAM write (R1.6 perf intent kept).
' @param fullReset Boolean - if true also deletes auth/session keys
sub ResetCachedStorage(fullReset = false as Boolean)
    s = GetStorage()
    s._cache.Clear()
    s._dirty.Clear()
    if fullReset then
        s.registry.Delete("auth_token")
        s.registry.Delete("refresh_token")
        s.registry.Delete("session_id")
        s.registry.Delete("connection_kind")
        s.registry.Delete("active_server_id")
        s.registry.Delete("active_server_name")
        s.registry.Flush()
    end if
end sub

' The persistent carrier behind Storage(): a real roRegistrySection on a Roku
' device.  The headless BrightScript interpreter used by
' tests/scripts/run-headless-unit.mjs has no registry component — CreateObject
' returns invalid there (same absent-component class as its missing
' roByteArray) — so headless runs fall back to a volatile in-memory stand-in
' exposing the identical Read/Write/Delete/GetKeys/DeleteAll/Flush surface.
' The
' fallback announces itself loudly once per creation so a green headless run
' can never be mistaken for persisted-to-NVRAM.
' @return Object - registry-section component (device) or stand-in (headless)
function _phlixStorageRegistry() as Object
    registry = CreateObject("roRegistrySection", "phlix")
    if registry <> invalid then
        return registry
    end if

    print "[Storage] headless interpreter: roRegistrySection unavailable; volatile in-memory stand-in in use (writes do not survive the process)"
    return {
        values: {},

        Read: function(key as String) as String
            value = m.values[key]
            if value = invalid then return ""
            return value
        end function,

        Write: function(key as String, value as String) as Boolean
            m.values[key] = value
            return true
        end function,

        Delete: function(key as String) as Boolean
            if m.values.DoesExist(key) then
                m.values.Delete(key)
                return true
            end if
            return false
        end function,

        ' Mirrors roRegistrySection.GetKeys() as String — the enumeration the
        ' device component provides and sizeEstimate() walks (finding roku-082).
        GetKeys: function() as Object
            return m.values.Keys()
        end function,

        DeleteAll: sub()
            m.values.Clear()
        end sub,

        Flush: sub()
        end sub
    }
end function

' Factory function — returns the SINGLETON Storage instance on all subsequent
' calls.  The instance is stashed on the global associative array (BrightScript
' has no module-level variable support) so all callers share the same
' _cache / _dirty.
' @return Object - storage object with get/set/delete/clear/flush/invalidate/sizeEstimate
function Storage() as Object
    globals = GetGlobalAA()
    if globals.phlixStorageSingleton <> invalid then
        return globals.phlixStorageSingleton
    end if

    obj = {
        registry: _phlixStorageRegistry(),

        ' In-memory cache of registry values read via get().
        ' Key: registry key name (String). Value: last read String.
        ' PER-THREAD state (see the GetStorage coherence law): this map is
        ' one thread's view of the registry; another thread's writes are
        ' invisible here until this thread flushes-and-rereads or
        ' invalidates. _dirty is per-thread for the same reason.
        _cache: {},

        ' Keys written via set() but not yet flushed to registry (non-immediate).
        ' Value: the string to write. Presence in this map = dirty.
        _dirty: {},

        ' Read a key. First call stores the value in _cache; subsequent calls
        ' within the same process lifetime return the cached value (no NVRAM hit).
        ' @param key String - registry key
        ' @return String - stored value or "" if absent
        get: function(key as String) as String
            if m._cache.DoesExist(key) then
                return m._cache[key]
            end if
            val = m.registry.Read(key)
            m._cache[key] = val
            return val
        end function,

        ' Write a value. Immediate keys (auth_token / refresh_token / session_id /
        ' device_id) are flushed immediately; all others are cached and flushed
        ' only on explicit flush() or on GetStorage().delete/clear.
        ' @param key String - registry key
        ' @param value String - value to store
        ' The Write return is checked and logged on false (finding roku-082):
        ' roRegistrySection.Write() answers Boolean — false when the value
        ' could not be stored (registry full) — and Flush() is a void commit,
        ' so this is the only persist-failure signal the platform offers.
        set: function(key as String, value as String)
            m._cache[key] = value
            m._dirty[key] = value
            if not m.registry.Write(key, value) then
                print "[Storage] WARNING: registry Write failed for key '"; key; "' (not persisted; registry may be full)"
            end if
            if _isImmediateFlushKey(key) then
                m.registry.Flush()
                m._dirty.Delete(key)
            end if
        end function,

        ' Delete a key. Always Flush() immediately to commit the deletion.
        ' @param key String - registry key
        delete: function(key as String)
            m._cache.Delete(key)
            m.registry.Delete(key)
            m.registry.Flush()
            m._dirty.Delete(key)
        end function,

        ' Delete all keys. Always Flush() immediately.
        clear: function()
            m._cache.Clear()
            m._dirty.Clear()
            m.registry.DeleteAll()
            m.registry.Flush()
        end function,

        ' Flush all pending writes (non-immediate keys) to the registry now.
        ' Call at deliberate points: after login, before channel exit, after a
        ' settings change, etc.
        flush: function()
            if m._dirty.Count() = 0 then return true
            for each key in m._dirty
                ' Same log-on-false discipline as set() (finding roku-082):
                ' a dropped batched write must not pass silently.
                if not m.registry.Write(key, m._dirty[key]) then
                    print "[Storage] WARNING: registry Write failed for key '"; key; "' during flush (not persisted; registry may be full)"
                end if
            end for
            m.registry.Flush()
            m._dirty.Clear()
            return true
        end function,

        ' Invalidate one cached key so the next get() re-reads from registry.
        ' @param key String - the key to invalidate
        invalidate: function(key as String)
            m._cache.Delete(key)
        end function,

        ' Invalidate all cached keys.
        invalidateAll: function()
            m._cache.Clear()
            m._dirty.Clear()
        end function,

        ' Estimate total registry bytes used by this channel.  Walks the FULL
        ' registry key set via roRegistrySection.GetKeys() (finding roku-082):
        ' keys persisted on disk but never read on this thread are invisible to
        ' _cache/_dirty, and the old cache+dirty-only walk under-reported the
        ' set the 12 KB budget guards.  Dedup rules: a key present in _dirty
        ' is measured at its PENDING value (the write flush() is about to
        ' commit — a conservative upper bound), otherwise the value is read
        ' straight from the registry (the on-disk truth, bypassing this
        ' thread's cache).  _cache/_dirty keys the registry does not (yet)
        ' answer are added on top.  Each entry costs key + value strings plus
        ' a per-entry overhead; warns when the total exceeds 12 KB (Roku hard
        ' limit is 16 KB per channel).  GetKeys() is a documented
        ' roRegistrySection method; the headless stand-in in
        ' _phlixStorageRegistry mirrors it over its in-memory map.
        ' @return Integer - estimated total bytes
        sizeEstimate: function() as Integer
            total = 0
            counted = {}
            ' 1) The persisted set — the registry itself is the authority.
            keys = m.registry.GetKeys()
            if keys <> invalid then
                for each key in keys
                    counted[key] = true
                    if m._dirty.DoesExist(key) then
                        val = m._dirty[key]
                    else
                        val = m.registry.Read(key)
                    end if
                    total = total + Len(key) + Len(val) + 16
                end for
            end if
            ' 2) Keys this thread knows about that the walk did not answer
            ' (headless stand-ins or a registry without GetKeys support).
            for each key in m._cache
                if not counted.DoesExist(key) then
                    counted[key] = true
                    total = total + Len(key) + Len(m._cache[key]) + 16
                end if
            end for
            for each key in m._dirty
                if not counted.DoesExist(key) then
                    counted[key] = true
                    total = total + Len(key) + Len(m._dirty[key]) + 16
                end if
            end for
            ' Fixed overhead fudge for registry metadata
            total = total + 256
            ' Warn at 12 KB threshold (Roku hard limit is 16 KB per channel)
            if total > 12288 then
                print "[Storage] WARNING: registry size estimate "; total; " bytes past 12288 byte threshold (hard limit 16384)"
            end if
            return total
        end function
    }

    globals.phlixStorageSingleton = obj
    return obj
end function
