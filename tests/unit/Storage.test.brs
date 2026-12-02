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