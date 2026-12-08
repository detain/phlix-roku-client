' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PlaylistSceneRoutines.test.brs

' ===============================================================
' S-roku-40 [phlix-roku-037] — the playlist scene's request shapes
' and action gating are pure laws in components/PlaylistScene.brs;
' this suite rides the EXTRA_SOURCES door (the FavoritesSceneRoutines
' RT-094 precedent: product code is convicted where it lives, not in
' a relocated fake). The wire trio itself is pinned device-side by
' tests/unit/ApiClient.test.brs::TestPlaylistRequestShapes (the
' ApiClient suite is the runner's EXCLUDED census — construction
' attaches state brs cannot carry); these legs pin the scene->op
' layer that feeds it.
' ===============================================================

sub TestPlaylistCreateRequestShape()
    ' Create rides the server's playlist alias op with BOTH body inputs
    ' carried on distinct fields: name and the picked library id.
    req = PlaylistSubmitRequest("createName", "My List", "lib-1", "")
    assertEqual(req.op, "createPlaylist")
    assertEqual(req.name, "My List")
    assertEqual(req.libraryId, "lib-1")
    ' A create must not smuggle a collection id (no path to interpolate).
    assertFalse(req.DoesExist("collectionId"))
    print "TestPlaylistCreateRequestShape passed"
end sub

sub TestPlaylistRenameRequestShape()
    ' Rename is the partial-body update: collectionId + name, NO libraryId
    ' (the server keeps library_id untouched on a rename).
    req = PlaylistSubmitRequest("renameName", "New Name", "ignored", "abc-123")
    assertEqual(req.op, "updatePlaylist")
    assertEqual(req.collectionId, "abc-123")
    assertEqual(req.name, "New Name")
    assertFalse(req.DoesExist("libraryId"))
    print "TestPlaylistRenameRequestShape passed"
end sub

sub TestPlaylistSubmitRequestRefusesForeignModes()
    ' List/actions/confirm modes have no submit shape; an invented mode
    ' must answer invalid so SubmitName's RunOp gate drops it whole.
    assertEqual(PlaylistSubmitRequest("list", "x", "l", "c"), invalid)
    assertEqual(PlaylistSubmitRequest("actions", "x", "l", "c"), invalid)
    assertEqual(PlaylistSubmitRequest("confirmDelete", "x", "l", "c"), invalid)
    print "TestPlaylistSubmitRequestRefusesForeignModes passed"
end sub

sub TestPlaylistDeleteRequestShape()
    req = PlaylistDeleteRequest("col-9")
    assertEqual(req.op, "deletePlaylist")
    assertEqual(req.collectionId, "col-9")
    print "TestPlaylistDeleteRequestShape passed"
end sub

sub TestPlaylistWriteActionsGating()
    ' New is always available; Rename/Delete need a valid focused row.
    assertTrue(PlaylistWriteActionsAllowed(3, 0))
    assertTrue(PlaylistWriteActionsAllowed(3, 2))
    ' Empty list: no row to mutate.
    assertFalse(PlaylistWriteActionsAllowed(0, -1))
    ' Focused past the end (stale index after a delete): refused.
    assertFalse(PlaylistWriteActionsAllowed(2, 2))
    assertFalse(PlaylistWriteActionsAllowed(2, -1))
    print "TestPlaylistWriteActionsGating passed"
end sub
