'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/MusicAlbumScene.brs

' copyright 2026 Joe Huss
'

'
' Track listing for one album. Created + appended by MusicScene, which calls the
' cross-component LoadAlbum (declared in the <interface>). Fetches the album via
' getAlbum(name); album.tracks are RAW media rows, so each is flattened by
' Utilities.NormalizeAlbumTrack and sorted by Utilities.SortByTrackOrder before
' being shown in a text LabelList (music has no artwork).
'
' Track playback reuses the proven getItem -> getItemPlaybackInfo ->
' PlayerScene.Show chain, serialized through the single m.apiTask and guarded
' against double-select by m.pendingPlay (mirrors MusicScene / HomeScene).
'
' [S-roku-030 phlix-roku-034] The album is the playlist. A track tap seeds
' the client-side queue (source/lib/MusicQueue.brs, thread singleton) with
' this album's track order, parks the cursor on the tapped row and launches
' it; the natural end ("finished" on the child's videoPlayer, read before
' requestClose) advances the sequence to the next row. BACK pauses: the
' queue survives the scene, and a later tap on a row it carries resumes the
' tail from that row. Options (*) shuffles the not-yet-played tail. The
' no-background-audio divergence that makes BACK a pause is documented in
' docs/wire-contract-gaps.md (DN-4).

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    m.titleLabel = m.top.FindNode("titleLabel")
    m.statusLabel = m.top.FindNode("statusLabel")

    m.trackList = m.top.FindNode("trackList")
    if m.trackList <> invalid then
        m.trackList.ObserveField("itemSelected", "OnTrackSelected")
        m.trackList.ObserveField("itemFocused", "OnTrackFocused")
        m.trackList.SetFocus(true)
    end if

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.albumName = ""
    m.tracks = []
    m.pendingPlay = invalid
    ' [S-roku-030 phlix-roku-034] Queue custody: the ONE live child player
    ' and the videoPlayer node its completion is observed on. The sequence
    ' itself is the shared thread singleton (source/lib/MusicQueue.brs) —
    ' custody is per-scene, content is per-thread.
    m.queuePlayer = invalid
    m.queuePlayerVideo = invalid

    ' Observe our own requestClose so a child can ask us to close.
    m.top.ObserveField("requestClose", "OnChildRequestClose")
end sub

' Cross-component callable (declared in the <interface>). Loads one album's tracks.
sub LoadAlbum(albumName as String)
    m.albumName = albumName
    if albumName = invalid then m.albumName = ""

    if m.titleLabel <> invalid then m.titleLabel.text = m.albumName
    if m.statusLabel <> invalid then m.statusLabel.text = Translate("common_loading")

    if m.albumName = "" then return

    m.apiTask.request = { op: "getAlbum", albumName: m.albumName }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getAlbum" then
        OnAlbumResponse(resp)
    else if resp.op = "getItem" then
        OnPlayItemResponse(resp)
    else if resp.op = "getItemPlaybackInfo" then
        OnPlayPlaybackInfoResponse(resp)
    end if
end sub

sub OnAlbumResponse(resp as Object)
    if not resp.ok or resp.data = invalid or resp.data.album = invalid then
        m.tracks = []
        if m.trackList <> invalid then m.trackList.content = CreateObject("roSGNode", "ContentNode")
        if m.statusLabel <> invalid then m.statusLabel.text = Translate("musicalbum_no_tracks")
        return
    end if

    album = resp.data.album

    ' Richer header: "<name> — <artist> (<year>)".
    if m.titleLabel <> invalid then m.titleLabel.text = AlbumCaption(album)

    ' album.tracks are RAW media rows: flatten each, then sort by disc/track.
    normalized = []
    if album.DoesExist("tracks") and album.tracks <> invalid and type(album.tracks) = "roArray" then
        for each raw in album.tracks
            normalized.Push(NormalizeAlbumTrack(raw))
        end for
    end if
    m.tracks = SortByTrackOrder(normalized)

    content = CreateObject("roSGNode", "ContentNode")
    for each track in m.tracks
        content.AddChild({ title: TrackCaption(track) })
    end for
    if m.trackList <> invalid then m.trackList.content = content

    if m.statusLabel <> invalid then
        if m.tracks.Count() = 0 then
            m.statusLabel.text = Translate("musicalbum_no_tracks")
        else
            m.statusLabel.text = ""
        end if
    end if
end sub

sub OnTrackSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.tracks.Count() then return

    track = m.tracks[index]
    if track = invalid then return

    id = ""
    if track.DoesExist("id") and track.id <> invalid then id = track.id
    if id = "" then return

    ' [S-roku-030 phlix-roku-034] The album IS the playlist: seed the shared
    ' sequence with this album's shown order and park the cursor on the
    ' tapped row. A tap on a row the live (paused) sequence already carries
    ' RESUMES that sequence — rows appended from the track list survive the
    ' pause — so the queue is only rebuilt when the tap is not part of it
    ' (MusicQueueTapRebuilds, pinned headless).
    ' The same busy-door refusal PlayTrack enforces, judged BEFORE the
    ' sequence moves: a tap dropped by the in-flight chain must never leave
    ' the cursor parked on a row that was not launched.
    if m.pendingPlay <> invalid then return

    q = GetMusicQueue()
    if MusicQueueTapRebuilds(q.Active(), q.Contains(id)) then
        q.Reset(QueueTrackIds())
    end if
    q.SeekToId(id)
    PlayTrack(id)
end sub

' The queue payload for this album: every track row's id in the shown
' (disc/track-sorted) order. The sequence carries ids, not full rows — the
' play chain fetches the item by id anyway, and an id-only row keeps
' MusicQueueRowId's boxed belt as the only shape judgment in play.
function QueueTrackIds() as Object
    out = []
    for each track in m.tracks
        rowId = MusicQueueRowId(track)
        if rowId <> "" then out.Push(rowId)
    end for
    return out
end function

sub OnTrackFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.tracks.Count() then return

    track = m.tracks[index]
    if track = invalid then return

    if m.statusLabel <> invalid then m.statusLabel.text = TrackCaption(track)
end sub

' Start the serialized play chain for a track id. Guarded so a rapid second
' select never leaves two control="run" outstanding on the single task.
sub PlayTrack(trackId as String)
    if m.pendingPlay <> invalid then return

    m.pendingPlay = { id: trackId, item: invalid }
    m.apiTask.request = { op: "getItem", itemId: trackId }
    m.apiTask.control = "run"
end sub

sub OnPlayItemResponse(resp as Object)
    if m.pendingPlay = invalid then return

    if not resp.ok or resp.data = invalid then
        m.pendingPlay = invalid
        return
    end if

    m.pendingPlay.item = resp.data
    m.apiTask.request = { op: "getItemPlaybackInfo", itemId: m.pendingPlay.id }
    m.apiTask.control = "run"
end sub

sub OnPlayPlaybackInfoResponse(resp as Object)
    if m.pendingPlay = invalid then return

    playbackInfo = invalid
    if resp.ok then playbackInfo = resp.data

    scene = CreateObject("roSGNode", "PlayerScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")

    ' [S-roku-030 phlix-roku-034] Queue custody: observe the child's OWN
    ' videoPlayer state so the natural end reaches this scene before the
    ' requestClose dispatch removes the child. The node is read as the
    ' child-id property SceneGraph exposes on every parent node — the
    ' PhlixApp.GetTopSceneState precedent (it reads a PlayerScene's
    ' videoPlayer.state from the app scope the same way), not a FindNode:
    ' the lookup crosses a component boundary and CHECK7 pairs FindNode
    ' ids with the CALLER's own XML. Only a LIVE sequence attaches, and
    ' only ONE player is ever owned: a fresh launch releases any older
    ' custody first so a stale player's finish can never double-advance the
    ' shared sequence.
    DetachQueuePlayer()
    if GetMusicQueue().Active() then
        video = scene.videoPlayer
        if video <> invalid then
            video.ObserveField("state", "OnQueuePlayerState")
            m.queuePlayer = scene
            m.queuePlayerVideo = video
        end if
    end if

    scene.Show(m.pendingPlay.id, {
        item: m.pendingPlay.item
        playbackInfo: playbackInfo
    })

    m.pendingPlay = invalid
end sub

' [S-roku-030 phlix-roku-034] The completion hook. The gate is pure
' (MusicQueueAdvancesOnState, pinned headless): ONLY the natural end
' ("finished") advances. PlayerScene's finished arm keeps its scene open
' for the Up Next card, so for a music row — which has no next-up to
' present — the finished player is dead backdrop: this arm retires it the
' way the requestClose law lets the observing parent retire a child
' (RemoveChild + focus, never a bubble), then launches the next row.
' A refused state (playing/paused/buffering/stopped chatter) changes
' nothing.
sub OnQueuePlayerState(event as Object)
    if not MusicQueueAdvancesOnState(event.getData()) then return

    q = GetMusicQueue()
    ' Retire the finished player FIRST: its "finished" arm deliberately
    ' keeps the scene open for the Up Next card, which a music row never
    ' answers — left appended it is an invisible dead backdrop (the
    ' "stack of invisible finished players" class PlayerScene's own handoff
    ' law refuses). The removal runs inside the very dispatch doing it, the
    ' PopScreen-tolerance case: the child's own state arm registered
    ' upstream has already committed, and DetachQueuePlayer unobserves only
    ' THIS scene's late-registered arm.
    player = m.queuePlayer
    DetachQueuePlayer()
    if player <> invalid and player.GetParent() = m.top then
        m.top.RemoveChild(player)
    end if
    if not q.Active() then return

    nxt = q.Next()
    if nxt <> invalid then
        rowId = MusicQueueRowId(nxt)
        if rowId <> "" then
            PlayTrack(rowId)
            return
        end if
    end if

    ' Spent sequence (or a belt-refused row): the album finished. Clear so
    ' the next tap seeds a fresh run — single-track semantics resume.
    q.Clear()
    m.top.SetFocus(true)
end sub

' Tear the completion observer + custody down. Idempotent; runs from the
' advance arm, the child-close arm (BACK = pause: the queue survives) and
' Teardown (the scene itself closing).
sub DetachQueuePlayer()
    if m.queuePlayerVideo <> invalid then
        m.queuePlayerVideo.UnObserveField("state")
        m.queuePlayerVideo = invalid
    end if
    m.queuePlayer = invalid
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.trackList <> invalid then
        m.trackList.UnObserveField("itemSelected")
        m.trackList.UnObserveField("itemFocused")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
    ' [S-roku-030] The child-player completion observer rides the same
    ' pairing law; the queue content survives (pause, not stop).
    DetachQueuePlayer()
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
    ' [S-roku-030 phlix-roku-034] A closing child player releases the
    ' completion custody. The sequence itself is NOT cleared here: BACK on
    ' the player is a PAUSE (Roku tears the child's audio down with the
    ' scene — the DN-4 divergence row), and a later tap on a row the queue
    ' carries resumes the tail from that row.
    if child = m.queuePlayer then DetachQueuePlayer()
    m.top.RemoveChild(child)
    m.top.SetFocus(true)
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    if press then
        if key = "back" then
            Teardown()
            m.top.requestClose = true
            handled = true
        ' "options" (*) shuffles the live sequence.
        else if key = "options" then
            ' [S-roku-030 phlix-roku-034] Options shuffles the not-yet-
            ' played tail of the live sequence (the cursor row stays put —
            ' what is playing now is never re-ordered away). With no live
            ' queue there is nothing to shuffle and the key passes through
            ' unconsumed (the S-roku-55 refusal law).
            q = GetMusicQueue()
            if q.Active() then
                q.Shuffle()
                if m.statusLabel <> invalid then m.statusLabel.text = Translate("player_party_queue_updated")
                handled = true
            end if
        end if
    end if

    return handled
end function

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("titleLabel")
    if n <> invalid then n.text = Translate("common_album")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
