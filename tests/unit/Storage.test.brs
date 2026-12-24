' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/Storage.test.brs

' copyright 2026 Joe Huss
'


' ===========================================
' Storage Unit Tests
' ===========================================

sub TestStorageInit()
    ' Test initialization
    fixture = Storage()
    assertTrue(fixture <> invalid)
    print "TestStorageInit passed"
end sub

sub TestStorageSetAndGet()
    ' Test set and get
    fixture = Storage()
    fixture.set("test_key", "test_value")
    value = fixture.get("test_key")
    assertEqual(value, "test_value")
    fixture.delete("test_key")
    print "TestStorageSetAndGet passed"
end sub

sub TestStorageDelete()
    ' Test delete
    fixture = Storage()
    fixture.set("delete_test", "value")
    fixture.delete("delete_test")
    value = fixture.get("delete_test")
    assertEqual(value, "")
    print "TestStorageDelete passed"
end sub

sub TestStorageClear()
    ' Test clear all
    fixture = Storage()
    fixture.set("key1", "value1")
    fixture.set("key2", "value2")
    fixture.clear()
    assertEqual(fixture.get("key1"), "")
    assertEqual(fixture.get("key2"), "")
    print "TestStorageClear passed"
end sub

' [S-roku-073 / roku-082] The budget vector the finding asks for: a key that
' is PRESENT ON DISK but ABSENT FROM CACHE — written straight through the
' registry carrier so neither _cache nor _dirty ever saw it.  The old walk
' (cache + dirty only) reported such a key as 0 bytes; the GetKeys walk must
' measure it at its true on-disk size.
sub TestStorageSizeEstimateCountsDiskPresentCacheAbsentKeys()
    fixture = Storage()
    probeKey = "roku082_budget_probe"
    probeVal = "0123456789012345678901234567890123456789" ' 40 chars
    ' Idempotent start on a device (the section persists across runs): make
    ' sure the probe is NOT on disk before the baseline measurement.
    fixture.registry.Delete(probeKey)
    fixture.registry.Flush()
    before = fixture.sizeEstimate()
    ' Plant through the carrier directly: no set(), so no _cache/_dirty entry.
    wrote = fixture.registry.Write(probeKey, probeVal)
    assertTrue(wrote)
    fixture.registry.Flush()
    ' Prove the plant is invisible to the thread's maps.
    assertFalse(fixture._cache.DoesExist(probeKey))
    assertFalse(fixture._dirty.DoesExist(probeKey))
    ' Touch nothing else — the only delta is the planted key.
    after = fixture.sizeEstimate()
    assertEqual(after - before, Len(probeKey) + Len(probeVal) + 16)
    ' And it is measured at the DISK value, not an empty string: a cache-miss
    ' read of the same key would have cost Len(key)+0+16.
    assertTrue(after - before > Len(probeKey) + 16)
    ' Clean up so a real device registry is not polluted between legs.
    fixture.registry.Delete(probeKey)
    fixture.registry.Flush()
    print "TestStorageSizeEstimateCountsDiskPresentCacheAbsentKeys passed"
end sub

' [S-roku-073 / roku-082] Write failures are noticed, not dropped: set() and
' flush() check the Boolean return of registry.Write() (the platform's only
' persist-failure signal — Flush() is a void commit) and log on false.  The
' observable contract here is the branch itself: with a carrier whose Write
' always returns false, set() and flush() must complete without crashing,
' keep the value in _cache, and still drain _dirty.
sub TestStorageWriteFailureIsNoticedNotThrown()
    fixture = Storage()
    ' Swap in a failing carrier for this leg (fresh process per test headless;
    ' the singleton is per-thread by the roku-081 coherence law — on a device
    ' the legs share one thread, so the carrier is restored at the end).
    origRegistry = fixture.registry
    fixture.registry = {
        Write: function(key as String, value as String) as Boolean
            return false
        end function,
        Read: function(key as String) as String
            return ""
        end function,
        Delete: function(key as String) as Boolean
            return false
        end function,
        GetKeys: function() as Object
            return []
        end function,
        DeleteAll: sub()
        end sub,
        Flush: sub()
        end sub
    }
    ' A non-immediate key: its Write failure must not abort set(), and the
    ' key must stay queued in _dirty for a later retry.
    fixture.set("roku082_failing_key", "pending")
    assertEqual(fixture.get("roku082_failing_key"), "pending")
    assertTrue(fixture._dirty.DoesExist("roku082_failing_key"))
    ' flush() walks the dirty map through the same log-on-false branch and
    ' still returns (void Flush commit, dirty drained).
    flushed = fixture.flush()
    assertTrue(flushed)
    assertEqual(fixture._dirty.Count(), 0)
    ' Restore the real carrier and drop this leg's cache residue so later
    ' legs on the same thread (device runs share one process) see the
    ' untouched singleton shape.
    fixture._cache.Delete("roku082_failing_key")
    fixture.registry = origRegistry
    print "TestStorageWriteFailureIsNoticedNotThrown passed"
end sub