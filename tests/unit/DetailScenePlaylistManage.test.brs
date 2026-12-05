' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/DetailScenePlaylistManage.test.brs

' ===============================================================
' S-roku-40b [phlix-roku-037] — the detail page's playlist-manage
' escape is a set of pure laws in components/DetailScene.brs; this
' suite rides the EXTRA_SOURCES door (the part-1
' PlaylistSceneRoutines/DetailSceneYear precedent: product code is
' convicted where it lives, not in a relocated fake). The laws pin
' the sentinel row's index/selection contract, the zero-collections
' escape that replaces the retired dead-end dialog, the manager
' open gate, and the child-identity law that drives cache
' invalidation on return. Every leg prints its 'passed' trailer;
' the suite is TRAILER_REQUIRED_SUITES-armed (S-roku-37 r4 law).
' ===============================================================

sub TestDetailManageIndexOnlyInAddMode()
    ' The manage row is minted as the trailing slot on the FORWARD
    ' (add) path only; its index is the row count by construction.
    assertEqual(DetailPlaylistManageIndex(3, "add"), 3)
    ' Remove mode is membership surgery on lists that already exist —
    ' no sentinel slot, no empowered index (-1).
    assertEqual(DetailPlaylistManageIndex(3, "remove"), -1)
    ' Even the empty-add picker (unreachable after the escape law, but
    ' the pure fn owes the honest answer) indexes 0.
    assertEqual(DetailPlaylistManageIndex(0, "add"), 0)
    print "TestDetailManageIndexOnlyInAddMode passed"
end sub

sub TestDetailManageSelectedLaw()
    ' The sentinel is hit ONLY at its own index — and only when one
    ' was minted at all. A stale/unarmed -1 must never convict a row.
    assertTrue(DetailPlaylistManageSelected(3, 3))
    assertFalse(DetailPlaylistManageSelected(2, 3))
    assertFalse(DetailPlaylistManageSelected(0, -1))
    assertFalse(DetailPlaylistManageSelected(5, -1))
    ' A hostile/negative index cannot impersonate the unarmed state.
    assertFalse(DetailPlaylistManageSelected(3, -2))
    print "TestDetailManageSelectedLaw passed"
end sub

sub TestDetailZeroCollectionsEscape()
    ' The escape fires on the ONE honest empty: no collections at all
    ' AND no usable picker rows — that is the dead-end dialog's old
    ' territory, and the manager speaks instead (part-1 escape law).
    assertTrue(DetailZeroCollectionsEscape(0, 0))
    ' Collections exist but this item is in every one of them (remove
    ' mode drained): NOT the empty-catalog state — no escape.
    assertFalse(DetailZeroCollectionsEscape(2, 0))
    ' A non-empty catalog is never the zero state, rows or no rows.
    assertFalse(DetailZeroCollectionsEscape(0, 2))
    assertFalse(DetailZeroCollectionsEscape(1, 1))
    print "TestDetailZeroCollectionsEscape passed"
end sub

sub TestDetailManageOpenGate()
    ' The manager opens on an idle page and is silently refused while a
    ' mutation is in flight (the page's other gates' belt, reachable or
    ' not — the law is armed, not reworded).
    assertTrue(DetailManageOpenAllowed(false))
    assertFalse(DetailManageOpenAllowed(true))
    print "TestDetailManageOpenGate passed"
end sub

sub TestDetailChildManagerLaw()
    ' Cache invalidation rides the CHILD TYPE, not scene hope: only a
    ' closing PlaylistScene poisons the collection cache. The player
    ' child (PlayItem) and any other node land on the untouched path
    ' (the similar-refocus law stays intact beneath it).
    assertTrue(DetailChildIsPlaylistManager("PlaylistScene"))
    assertFalse(DetailChildIsPlaylistManager("PlayerScene"))
    assertFalse(DetailChildIsPlaylistManager(""))
    assertFalse(DetailChildIsPlaylistManager("DetailScene"))
    print "TestDetailChildManagerLaw passed"
end sub
