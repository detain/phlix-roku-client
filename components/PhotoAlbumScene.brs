' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/PhotoAlbumScene.brs

' copyright 2026 Joe Huss
'

'
' Photo thumbnail grid for one date album. Created + appended by PhotosScene,
' which calls the cross-component LoadAlbum (declared in the <interface>).
' Fetches the album via getPhotoAlbum(albumId, libraryId); album.photos carry
' SIGNED thumbnail_url fields that drop straight into the PosterGrid
' HDPosterUrl (NO Bearer, NO URL building). Selecting a photo opens
' PhotoViewerScene, passing the WHOLE photos array (by reference within the
' render thread) plus the selected start index. Mirrors LibraryScene /
' MusicAlbumScene structure; the m.photos backing array maps the grid index to
' the right object.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Photo thumbnail grid.
    m.photosGrid = m.top.FindNode("photosGrid")
    if m.photosGrid <> invalid then
        m.photosGrid.ObserveField("itemSelected", "OnPhotoSelected")
        m.photosGrid.ObserveField("itemFocused", "OnPhotoFocused")
        ' [S-roku-013] ROK-3 windowed lazy activation: posters load only inside
        ' the visible band (shared Utilities leaf, same law as CollectionScene).
        m.photosGrid.ObserveField("visibleRect", "OnGridVisibleRectChange")
        ' [S-roku-04 phlix-roku-004] Focus doctrine: hand focus to the grid so
        ' itemSelected/itemFocused fire - m.top alone receives no list events.
        m.photosGrid.SetFocus(true)
    end if

    ' UI nodes.
    m.titleLabel = m.top.FindNode("titleLabel")
    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.albumId = ""
    m.libraryId = ""
    m.photos = []
    ' [S-roku-013] ROK-S3 windowing cursor: how many grid nodes are built.
    m.builtCount = 0

    ' Observe our own requestClose so a child can ask us to close.
    m.top.ObserveField("requestClose", "OnChildRequestClose")
end sub

' Cross-component callable (declared in the <interface>). Loads one album's
' photos.
sub LoadAlbum(albumId as String, libraryId as String, title as String)
    m.albumId = albumId
    if albumId = invalid then m.albumId = ""

    m.libraryId = libraryId
    if libraryId = invalid then m.libraryId = ""

    name = title
    if name = invalid then name = ""
    if m.titleLabel <> invalid then m.titleLabel.text = name
    if m.statusLabel <> invalid then m.statusLabel.text = Translate("common_loading")

    if m.albumId = "" or m.libraryId = "" then return

    ' [S-roku-013] Bounded request: the photos op carries a limit so one album
    ' is never fetched as an unbounded list (see ApiClient.getPhotoAlbum).
    m.apiTask.request = { op: "getPhotoAlbum", albumId: m.albumId, libraryId: m.libraryId, limit: PHOTO_REQUEST_LIMIT() }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getPhotoAlbum" then
        OnPhotoAlbumResponse(resp)
    end if
end sub

sub OnPhotoAlbumResponse(resp as Object)
    if not resp.ok or resp.data = invalid or resp.data.album = invalid then
        m.photos = []
        m.builtCount = 0
        if m.photosGrid <> invalid then m.photosGrid.content = CreateObject("roSGNode", "ContentNode")
        if m.statusLabel <> invalid then m.statusLabel.text = Translate("common_no_photos")
        return
    end if

    album = resp.data.album

    photos = []
    if album.DoesExist("photos") and album.photos <> invalid and type(album.photos) = "roArray" then
        photos = album.photos
    end if
    m.photos = photos

    ' [S-roku-013] ROK-S3 (CollectionScene template): the full photo list
    ' stays in m.photos but only one page of ContentNodes is built now;
    ' OnPhotoFocused appends the next page as focus nears the built tail, so
    ' a large album never materialises every node (and its poster slot) in
    ' one pass.
    content = CreateObject("roSGNode", "ContentNode")
    m.builtCount = 0
    AppendPhotoPage(content)

    if m.photosGrid <> invalid then m.photosGrid.content = content

    if m.statusLabel <> invalid then
        if m.photos.Count() = 0 then
            m.statusLabel.text = Translate("common_no_photos")
        else
            m.statusLabel.text = ""
        end if
    end if
end sub

' [S-roku-013] Grid nodes built per append (page size). Mirrors
' COLLECTION_PAGE_SIZE: three-up of the 6x3 visible cell budget — the grid
' is numColumns=6 x numRows=3 = 18 cells and 54 = 3 x 18. (The template it
' mirrors is four-up: COLLECTION_PAGE_SIZE 60 over a 5x3 = 15-cell budget.)
function PHOTO_PAGE_SIZE() as Integer
    return 54
end function

' [S-roku-013] Focus within this many items (two 6-col rows) of the built
' tail pulls the next page.
function PHOTO_LOOKAHEAD_ITEMS() as Integer
    return 12
end function

' [S-roku-013] The bound the photos request carries. The server's getAlbum
' answers the whole grouped array TODAY (see ApiClient.getPhotoAlbum); the
' limit states the bound on the wire and pre-shapes the server-side window.
function PHOTO_REQUEST_LIMIT() as Integer
    return 100
end function

' [S-roku-013] Build the next page of grid nodes from m.photos into content.
' Posters ride the ROK-3 lazy family: the URL is parked on _lazyPosterUrl by
' SetLazyPosterUrl and only the visible band (OnGridVisibleRectChange) hands
' it to HDPosterUrl, so a page append never decodes an off-screen poster.
sub AppendPhotoPage(content as Object)
    total = m.photos.Count()
    stopAt = m.builtCount + PHOTO_PAGE_SIZE()
    if stopAt > total then stopAt = total
    for i = m.builtCount to stopAt - 1
        photo = m.photos[i]
        if photo <> invalid then
            row = NormalizePhotoRow(photo)
            contentItem = content.AddChild({
                Title: row.title
                accessibleLabel: row.title
                ShortDescriptionLine1: row.title
            })
            SetLazyPosterUrl(contentItem, row, "poster_url")
        end if
    end for
    m.builtCount = stopAt
end sub

' [S-roku-013] Pure row read: name -> title, signed thumbnail_url -> the
' admissible-URL choke (the pre-existing SafeImageUrl law). A photo with no
' usable thumbnail falls back to the local placeholder, exactly as before.
function NormalizePhotoRow(photo as Object) as Object
    title = ""
    if photo.DoesExist("name") and photo.name <> invalid then title = photo.name

    posterUrl = "pkg:/images/placeholder.png"
    if photo.DoesExist("thumbnail_url") and photo.thumbnail_url <> invalid and photo.thumbnail_url <> "" then
        posterUrl = SafeImageUrl(GetServerUrl(), photo.thumbnail_url)
    end if

    return { title: title, poster_url: posterUrl }
end function

sub OnPhotoSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.photos.Count() then return

    ShowViewer(index)
end sub

sub OnPhotoFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.photos.Count() then return

    photo = m.photos[index]
    if photo = invalid then return

    ' [S-roku-013] ROK-S3: focus within two rows of the built tail pulls the
    ' next page, so the grid grows ahead of the cursor instead of all at once.
    if m.builtCount < m.photos.Count() and index >= m.builtCount - PHOTO_LOOKAHEAD_ITEMS() and m.photosGrid <> invalid then
        AppendPhotoPage(m.photosGrid.content)
    end if

    if m.statusLabel <> invalid then
        name = ""
        if photo.DoesExist("name") and photo.name <> invalid then name = photo.name
        m.statusLabel.text = name
    end if
end sub

sub ShowViewer(startIndex as Integer)
    ' The photos array is passed as a render-thread function argument
    ' (by-reference), NOT a node field write across a Task boundary.
    scene = CreateObject("roSGNode", "PhotoViewerScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadPhotos(m.photos, startIndex)
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.photosGrid <> invalid then
        m.photosGrid.UnObserveField("itemSelected")
        m.photosGrid.UnObserveField("itemFocused")
        m.photosGrid.UnObserveField("visibleRect")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
end sub

' requestClose contract (docs/navigation.md): the OBSERVING parent removes the
' child that raised the signal and takes focus back (mirror of PhlixApp.
' PopScreen). The old bubble-up died below HomeScene - Back was a silent no-op
' on every Home-opened screen [review roku__casualgamer C1]. Init also
' self-observes this handler on m.top: when our OWN requestClose fires, our
' parent owns the removal and we only tear down.
' PopScreen tolerates its pre-removal unobserve because its removal runs
' in the very arm doing the unobserving - pruning can never roll back an
' already-committed RemoveChild. These handlers run INSIDE the child's
' requestClose dispatch, and a scene must never unobserve the field from
' an arm registered before its parent's (its own Teardown): the parent's
' removal arm could be pruned mid-dispatch (C03-r2; CHECK27 R6). A
' detached child's observers are freed with its subtree anyway.
sub OnChildRequestClose(event as Object)
    child = event.GetNode()
    if child = invalid then return
    if child = m.top then
        Teardown()
        return
    end if
    if child.GetParent() <> m.top then return
    m.top.RemoveChild(child)
    m.top.SetFocus(true)
    ' [S-roku-04 phlix-roku-004] With the viewer child gone, hand focus back to
    ' the live grid so navigation and selection work again.
    if m.photosGrid <> invalid then
        m.photosGrid.SetFocus(true)
    end if
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    if press then
        if key = "back" then
            Teardown()
            m.top.requestClose = true
            handled = true
        end if
    end if

    return handled
end function

' ApplyXmlChrome - localize the XML chrome literals (titles and labels that
' ship as component markup) at scene init. CHECK25 in scripts/verify-runtime.sh
' requires every user-facing string in components/*.xml to have a
' programmatic Translate() override path; this sub is that path. The XML
' keeps its English values as the en-fallback default, mirroring the
' DetailScene action-button precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("titleLabel")
    if n <> invalid then n.text = Translate("common_album")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub

' [S-roku-013] ROK-3: windowed lazy poster activation via the shared
' Utilities leaf - the CollectionScene/SeasonScene mirror. The grid is 6
' columns of 180px cells with 16px spacing (pitch 196) and 196 row pitch;
' the activator walks only the visible band plus one column of margin.
sub OnGridVisibleRectChange(event as Object)
    vr = event.getData()
    if vr = invalid then return
    if m.photosGrid = invalid then return
    content = m.photosGrid.content
    if content = invalid then return
    ActivateVisibleRange(content, vr, 6, 180, 196)
end sub
