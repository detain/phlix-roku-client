' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' tests/unit/PhotoAlbumSceneRoutines.test.brs

' ===============================================================
' S-roku-013 [roku-013 H] - the photo album grid must build in a
' windowed append-on-focus pattern (the ROK-S3 CollectionScene
' template) and its request must carry a limit. components/
' PhotoAlbumScene.brs rides the EXTRA_SOURCES door. The bug class:
' the whole album's ContentNodes (and every poster slot) were
' materialised in one pass over the signed thumbnail urls.
' The brs mock has no roSGNode AddChild (the documented HomeScene
' gap), so the windowing legs drive a fake content object that
' records each append, and the law asserted is the CALL SEQUENCE:
' page size, cursor advance, tail clamp, and the lookahead gate.
' ===============================================================

sub seedAlbum(g, count)
    photos = []
    for i = 1 to count
        photos.Push({ name: "p" + str(i).trim(), thumbnail_url: "pkg:/images/placeholder.png" })
    end for
    g.photos = photos
    g.builtCount = 0
    g.statusLabel = invalid
    g.photosGrid = invalid
end sub

function fakeContent() as Object
    return {
        items: []
        AddChild: function(item as Object) as Object
            m.items.Push(item)
            return item
        end function
    }
end function

sub TestPhotoPageAppendSequence()
    ' One append builds exactly PHOTO_PAGE_SIZE nodes and moves the cursor.
    g = GetGlobalAA()
    seedAlbum(g, 130)
    content = fakeContent()

    AppendPhotoPage(content)
    assertEqual(g.builtCount, 54)
    assertEqual(content.items.Count(), 54)

    ' The second page continues from the cursor - never rebuilds the head.
    AppendPhotoPage(content)
    assertEqual(g.builtCount, 108)
    assertEqual(content.items.Count(), 108)

    ' The tail append clamps at the album size: no phantom nodes.
    AppendPhotoPage(content)
    assertEqual(g.builtCount, 130)
    assertEqual(content.items.Count(), 130)

    ' An exhausted cursor appends nothing further (idempotent tail).
    AppendPhotoPage(content)
    assertEqual(g.builtCount, 130)
    assertEqual(content.items.Count(), 130)
    print "TestPhotoPageAppendSequence passed"
end sub

sub TestPhotoPageCarriesLazyPosterNotEagerUrl()
    ' The ROK-3 law: an appended row parks its URL on _lazyPosterUrl and
    ' never sets HDPosterUrl at build time - decode is the visible band's
    ' job (ActivateVisibleRange), so a page append costs no poster decode.
    g = GetGlobalAA()
    seedAlbum(g, 3)
    content = fakeContent()
    AppendPhotoPage(content)
    assertEqual(content.items.Count(), 3)
    row = content.items[0]
    assertTrue(row.DoesExist("_lazyPosterUrl"))
    assertEqual(row._lazyPosterUrl, "pkg:/images/placeholder.png")
    assertFalse(row.DoesExist("HDPosterUrl"))
    print "TestPhotoPageCarriesLazyPosterNotEagerUrl passed"
end sub

sub TestPhotoFocusLookaheadPullsNextPage()
    ' Focus within PHOTO_LOOKAHEAD_ITEMS (two 6-col rows) of the built tail
    ' pulls the next page; focus far from the tail never does. This is the
    ' bounded-window call sequence the finding asks to be pinned.
    g = GetGlobalAA()
    seedAlbum(g, 130)
    content = fakeContent()
    AppendPhotoPage(content)
    g.photosGrid = { content: content }

    fakeEventFar = { getData: function() as Integer
        return 0
    end function }
    OnPhotoFocused(fakeEventFar)
    assertEqual(g.builtCount, 54)

    ' index 42 = 54 - 12: the lookahead edge - pulls page two.
    fakeEventEdge = { getData: function() as Integer
        return 42
    end function }
    OnPhotoFocused(fakeEventEdge)
    assertEqual(g.builtCount, 108)

    ' index 107 = 108 - 1: inside the lookahead of the new tail - page three.
    fakeEventTail = { getData: function() as Integer
        return 107
    end function }
    OnPhotoFocused(fakeEventTail)
    assertEqual(g.builtCount, 130)

    ' Exhausted list: focus anywhere is inert, no append past the total.
    OnPhotoFocused(fakeEventEdge)
    assertEqual(g.builtCount, 130)
    print "TestPhotoFocusLookaheadPullsNextPage passed"
end sub

sub TestPhotoLoadAlbumRequestCarriesLimit()
    ' The bounded-request half of the finding: the getPhotoAlbum dispatch
    ' carries a limit key so the op is never an unbounded list fetch.
    g = GetGlobalAA()
    g.titleLabel = invalid
    g.statusLabel = invalid
    g.apiTask = { request: invalid, control: "" }

    LoadAlbum("abc123", "lib1", "Holiday")
    assertTrue(g.apiTask.request <> invalid)
    assertEqual(g.apiTask.request.op, "getPhotoAlbum")
    assertEqual(g.apiTask.request.albumId, "abc123")
    assertEqual(g.apiTask.request.libraryId, "lib1")
    assertEqual(g.apiTask.request.limit, PHOTO_REQUEST_LIMIT())
    assertEqual(g.apiTask.control, "run")
    print "TestPhotoLoadAlbumRequestCarriesLimit passed"
end sub

sub TestPhotoNormalizeRowShape()
    ' Pure row read: name -> title, admissible thumbnail -> poster_url,
    ' missing/refused url -> the pkg:/ placeholder (the pre-existing
    ' SafeImageUrl law, unchanged by the windowing cure).
    '
    ' The two direct calls below are deliberate closure seeds: the symbol
    ' walker chases what the SUITE references, and NormalizePhotoRow's own
    ' GetServerUrl/SafeImageUrl uses live in the component door file, which
    ' the index does not walk. Pinning the boundary here loads AppContext
    ' and Utilities and states the precondition the hostile leg leans on.
    assertEqual(GetServerUrl(), "")
    assertEqual(SafeImageUrl("pkg:/images/placeholder.png", "pkg:/images/placeholder.png"), "pkg:/images/placeholder.png")

    row = NormalizePhotoRow({ name: "beach.jpg", thumbnail_url: "pkg:/images/placeholder.png" })
    assertEqual(row.title, "beach.jpg")
    assertEqual(row.poster_url, "pkg:/images/placeholder.png")

    bare = NormalizePhotoRow({})
    assertEqual(bare.title, "")
    assertEqual(bare.poster_url, "pkg:/images/placeholder.png")

    ' A foreign-shape string (file://) is refused by the admissibility
    ' choke (OriginOfUrl answers "") and degrades to the placeholder. An
    ' off-origin http:// thumbnail STAYS admissible (signed TMDB-style
    ' urls are the normal case) — the law this leg pins is the refusal of
    ' non-web schemes, unchanged by the windowing cure.
    hostile = NormalizePhotoRow({ name: "x", thumbnail_url: "file:///etc/passwd" })
    assertEqual(hostile.poster_url, "pkg:/images/placeholder.png")
    print "TestPhotoNormalizeRowShape passed"
end sub
