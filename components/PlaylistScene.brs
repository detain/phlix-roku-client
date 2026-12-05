'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/PlaylistScene.brs

' copyright 2026 Joe Huss

'
' Playlist manager [phlix-roku-037, S-roku-40 part 1]. On the server a
' playlist IS a collection: POST /playlists is the router alias of the
' collection creator and there is no separate playlist read surface, so
' this scene rides the collections routes for everything (the @phlix/ui
' playlist client mirrors the same shapes). Lists playlists (LabelList of
' names - collections have no artwork), opens one in a CollectionScene,
' and manages them: New (library picker + on-screen Keyboard + Create),
' Rename (Keyboard prefilled with the current name), Delete (confirm
' panel routed through scene-level keys). Ops dispatch through the
' ApiTask node (M-ROKU-55: never dot-call ApiClient from the render
' thread); the single task runs one op at a time (callback-chained
' serialization, the CollectionsScene exempt_files pattern).
'
' Focus hops to/from the rosg Keyboard grid are DEVICE-UNVERIFIABLE for
' the same reason SearchScene documents its keyboard->results hop: where
' the firmware does not bubble the edge, the hop silently no-ops; the
' panel states stay recoverable with Back.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Playlist list (playlists are collections: text rows).
    m.playlistList = m.top.FindNode("playlistList")
    if m.playlistList <> invalid then
        m.playlistList.ObserveField("itemSelected", "OnRowSelected")
        m.playlistList.ObserveField("itemFocused", "OnRowFocused")
        m.playlistList.SetFocus(true)
    end if

    ' Action panel (Options on the list).
    m.actionPanel = m.top.FindNode("actionPanel")
    m.actionList = m.top.FindNode("actionList")
    if m.actionList <> invalid then
        m.actionList.ObserveField("itemSelected", "OnActionSelected")
    end if

    ' Create/rename panel: two stages inside one panel.
    m.createPanel = m.top.FindNode("createPanel")
    m.libList = m.top.FindNode("libList")
    if m.libList <> invalid then
        m.libList.ObserveField("itemSelected", "OnLibrarySelected")
    end if
    m.keyboard = m.top.FindNode("keyboard")
    m.createButton = m.top.FindNode("createButton")
    if m.createButton <> invalid then
        m.createButton.ObserveField("pressed", "OnCreatePressed")
    end if

    ' Delete confirmation panel (scene-level key routing, no focusable child).
    m.confirmPanel = m.top.FindNode("confirmPanel")

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.playlists = []
    m.libraries = []
    m.mode = "list"          ' list | actions | createLib | createName | renameName | confirmDelete
    m.targetIndex = -1        ' row the current panel action applies to
    m.busy = false            ' single-op serialization guard (one task, one op in flight)
    m.flash = ""              ' success toast kept across the reload's status write

    SetStatus(Translate("common_loading"))

    ' One-shot load on Init.
    RunOp({ op: "getCollections" })
end sub

' One task, one op in flight: the callback-chained serialization arm the
' CollectionsScene family rides (exempt_files). Refuses while busy instead
' of queueing a second dispatch on the same node.
sub RunOp(request as Object)
    if m.apiTask = invalid then return
    if m.busy then return
    m.busy = true
    m.apiTask.request = request
    m.apiTask.control = "run"
end sub

' ---- pure request-shape laws (tests/unit/PlaylistSceneRoutines.test.brs) ---
' The submit path is a named pure function so the headless harness convicts
' the op shapes the ApiTask arms and ApiClient trio expect (the same
' FavoritesSceneRoutines RT-094 door: product code rides EXTRA_SOURCES,
' the fake never relocates law out of the component).

function PlaylistSubmitRequest(mode as String, name as String, libraryId as String, collectionId as String) as Object
    if mode = "createName" then return { op: "createPlaylist", name: name, libraryId: libraryId }
    if mode = "renameName" then return { op: "updatePlaylist", collectionId: collectionId, name: name }
    return invalid
end function

function PlaylistDeleteRequest(collectionId as String) as Object
    return { op: "deletePlaylist", collectionId: collectionId }
end function

' Rename/Delete act on the focused row only when that row exists; New is
' always available (an empty list must stay escapable into the create flow).
function PlaylistWriteActionsAllowed(count as Integer, focusedIndex as Integer) as Boolean
    return count > 0 and focusedIndex >= 0 and focusedIndex < count
end function

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return
    m.busy = false

    if resp.op = "getCollections" then
        m.playlists = []
        if resp.ok and resp.data <> invalid and resp.data.collections <> invalid and type(resp.data.collections) = "roArray" then
            m.playlists = resp.data.collections
        end if

        content = CreateObject("roSGNode", "ContentNode")
        for each playlist in m.playlists
            if playlist <> invalid then
                title = ""
                if playlist.DoesExist("name") and playlist.name <> invalid then title = playlist.name
                content.AddChild({ title: title })
            end if
        end for

        if m.playlistList <> invalid then m.playlistList.content = content

        if m.flash <> "" then
            SetStatus(m.flash)
            m.flash = ""
        else if m.playlists.Count() = 0 then
            SetStatus(Translate("playlists_empty"))
        else
            SetStatus("")
        end if
    else if resp.op = "getLibraries" then
        m.libraries = []
        if resp.ok and resp.data <> invalid and type(resp.data) = "roArray" then
            m.libraries = resp.data
        end if
        if m.libraries.Count() = 0 then
            ' Nothing to pick: back to the list with an honest status.
            CloseCreatePanel()
            SetStatus(Translate("common_error"))
            return
        end if
        content = CreateObject("roSGNode", "ContentNode")
        for each library in m.libraries
            if library <> invalid then
                title = ""
                if library.DoesExist("name") and library.name <> invalid then title = library.name
                content.AddChild({ title: title })
            end if
        end for
        if m.libList <> invalid then
            m.libList.content = content
            m.libList.SetFocus(true)
        end if
        SetStatus(Translate("playlists_choose_library"))
    else if resp.op = "createPlaylist" then
        CloseCreatePanel()
        if resp.ok then
            m.flash = Translate("playlists_created")
            Reload()
        else
            SetStatus(Translate("playlists_create_failed"))
        end if
    else if resp.op = "updatePlaylist" then
        CloseCreatePanel()
        if resp.ok then
            m.flash = Translate("playlists_renamed")
            Reload()
        else
            SetStatus(Translate("playlists_rename_failed"))
        end if
    else if resp.op = "deletePlaylist" then
        CloseConfirmPanel()
        if resp.ok then
            m.flash = Translate("playlists_deleted")
            Reload()
        else
            SetStatus(Translate("playlists_delete_failed"))
        end if
    end if
end sub

sub Reload()
    RunOp({ op: "getCollections" })
end sub

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

' ---- list mode -------------------------------------------------------------

sub OnRowSelected(event as Object)
    if m.mode <> "list" then return
    index = event.GetData()
    if index = invalid then return
    if index < 0 or index >= m.playlists.Count() then return

    playlist = m.playlists[index]
    if playlist = invalid then return

    id = ""
    if playlist.DoesExist("id") and playlist.id <> invalid then id = id_of(playlist)
    name = ""
    if playlist.DoesExist("name") and playlist.name <> invalid then name = id_name(playlist)

    if id <> "" then ShowPlaylist(id, name)
end sub

' Coerce to String before SetStatus (its param is `as String`); the contract
' guarantees a String name but a non-String would otherwise crash the call.
sub OnRowFocused(event as Object)
    index = event.GetData()
    if index = invalid then return
    if index < 0 or index >= m.playlists.Count() then return

    playlist = m.playlists[index]
    if playlist = invalid then return

    if playlist.DoesExist("name") and playlist.name <> invalid then
        nm = playlist.name
        if type(nm) = "String" or type(nm) = "roString" then SetStatus(nm)
    end if
end sub

' Reads a row value defensively for the open path (non-String values stay ""
' rather than crashing the String-typed parameters they flow into).
function id_of(playlist as Object) as String
    pid = playlist.id
    if type(pid) = "String" or type(pid) = "roString" then return pid
    return ""
end function

function id_name(playlist as Object) as String
    nm = playlist.name
    if type(nm) = "String" or type(nm) = "roString" then return nm
    return ""
end function

sub ShowPlaylist(collectionId as String, collectionName as String)
    name = collectionName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "CollectionScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadCollection(collectionId, name)
end sub

' ---- actions mode ----------------------------------------------------------

sub ShowActionsPanel()
    m.targetIndex = -1
    if m.playlistList <> invalid then
        m.targetIndex = m.playlistList.focusedIndex
    end if

    content = CreateObject("roSGNode", "ContentNode")
    content.AddChild({ title: Translate("playlists_new") })
    if PlaylistWriteActionsAllowed(m.playlists.Count(), m.targetIndex) then
        content.AddChild({ title: Translate("playlists_rename") })
        content.AddChild({ title: Translate("playlists_delete") })
    end if
    if m.actionList <> invalid then m.actionList.content = content

    m.mode = "actions"
    if m.actionPanel <> invalid then m.actionPanel.visible = true
    if m.actionList <> invalid then m.actionList.SetFocus(true)
    SetStatus(Translate("playlists_header"))
end sub

sub CloseActionsPanel()
    if m.actionPanel <> invalid then m.actionPanel.visible = false
    m.mode = "list"
    if m.playlistList <> invalid then m.playlistList.SetFocus(true)
end sub

sub OnActionSelected(event as Object)
    index = event.GetData()
    if index = invalid then return
    if index = 0 then
        CloseActionsPanel()
        StartCreate()
        return
    end if
    if index = 1 then
        CloseActionsPanel()
        StartRename()
        return
    end if
    if index = 2 then
        CloseActionsPanel()
        StartDelete()
    end if
end sub

' ---- create / rename panel -------------------------------------------------

sub StartCreate()
    if m.createPanel = invalid then return
    m.createPanel.visible = true
    if m.libList <> invalid then
        m.libList.visible = true
        m.libList.content = invalid
    end if
    if m.keyboard <> invalid then m.keyboard.visible = false
    if m.createLabel <> invalid then m.createLabel.visible = false
    if m.createButton <> invalid then m.createButton.visible = false
    m.mode = "createLib"
    SetStatus(Translate("common_loading"))
    RunOp({ op: "getLibraries" })
end sub

sub OnLibrarySelected(event as Object)
    if m.mode <> "createLib" then return
    index = event.GetData()
    if index = invalid then return
    if index < 0 or index >= m.libraries.Count() then return

    library = m.libraries[index]
    if library = invalid then return
    id = ""
    if library.DoesExist("id") and library.id <> invalid then
        lid = library.id
        if type(lid) = "String" or type(lid) = "roString" then id = lid
    end if
    if id = "" then
        SetStatus(Translate("common_error"))
        return
    end if
    m.pendingLibraryId = id
    EnterNameStage("", "createName")
end sub

sub StartRename()
    if not PlaylistWriteActionsAllowed(m.playlists.Count(), m.targetIndex) then
        SetStatus(Translate("playlists_empty"))
        return
    end if
    playlist = m.playlists[m.targetIndex]
    if playlist = invalid then return
    id = ""
    if playlist.DoesExist("id") and playlist.id <> invalid then id = id_of(playlist)
    if id = "" then
        SetStatus(Translate("common_error"))
        return
    end if
    m.pendingCollectionId = id

    ' The rename panel is the create panel's name stage, prefilled.
    if m.createPanel <> invalid then m.createPanel.visible = true
    if m.libList <> invalid then m.libList.visible = false
    current = ""
    if playlist.DoesExist("name") and playlist.name <> invalid then current = id_name(playlist)
    EnterNameStage(current, "renameName")
end sub

' Pre-fill note: assigning keyboard.text fires the observed "text" field, so
' no text observer is armed (the value is read fresh on submit) - mirroring
' the SearchScene caution that programmatic sets and user edits share one
' event path.
sub EnterNameStage(prefill as String, nextMode as String)
    if m.libList <> invalid then m.libList.visible = false
    if m.keyboard <> invalid then
        m.keyboard.visible = true
        m.keyboard.text = prefill
        m.keyboard.SetFocus(true)
    end if
    if m.createLabel <> invalid then m.createLabel.visible = true
    if m.createButton <> invalid then m.createButton.visible = true
    m.mode = nextMode
    SetStatus(Translate("playlists_type_name"))
end sub

sub CloseCreatePanel()
    if m.createPanel <> invalid then m.createPanel.visible = false
    if m.libList <> invalid then m.libList.visible = false
    if m.keyboard <> invalid then m.keyboard.visible = false
    if m.createLabel <> invalid then m.createLabel.visible = false
    if m.createButton <> invalid then m.createButton.visible = false
    m.mode = "list"
    if m.playlistList <> invalid then m.playlistList.SetFocus(true)
end sub

sub OnCreatePressed(event as Object)
    SubmitName()
end sub

sub SubmitName()
    if m.mode <> "createName" and m.mode <> "renameName" then return
    name = ""
    if m.keyboard <> invalid then
        raw = m.keyboard.text
        if type(raw) = "String" or type(raw) = "roString" then name = raw.Trim()
    end if
    if name = "" then
        ' Honest re-prompt: the type hint doubles as the empty-name error.
        SetStatus(Translate("playlists_type_name"))
        return
    end if

    req = PlaylistSubmitRequest(m.mode, name, m.pendingLibraryId, m.pendingCollectionId)
    if req <> invalid then RunOp(req)
end sub

' ---- delete confirm ---------------------------------------------------------

sub StartDelete()
    if not PlaylistWriteActionsAllowed(m.playlists.Count(), m.targetIndex) then
        SetStatus(Translate("playlists_empty"))
        return
    end if
    playlist = m.playlists[m.targetIndex]
    if playlist = invalid then return
    id = ""
    if playlist.DoesExist("id") and playlist.id <> invalid then id = id_of(playlist)
    if id = "" then
        SetStatus(Translate("common_error"))
        return
    end if
    m.pendingCollectionId = id
    m.mode = "confirmDelete"
    if m.confirmPanel <> invalid then m.confirmPanel.visible = true
    m.top.SetFocus(true)
end sub

sub CloseConfirmPanel()
    if m.confirmPanel <> invalid then m.confirmPanel.visible = false
    m.mode = "list"
    if m.playlistList <> invalid then m.playlistList.SetFocus(true)
end sub

sub SubmitDelete()
    RunOp(PlaylistDeleteRequest(m.pendingCollectionId))
end sub

' ---- lifecycle ---------------------------------------------------------------

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.playlistList <> invalid then
        m.playlistList.UnObserveField("itemSelected")
        m.playlistList.UnObserveField("itemFocused")
    end if
    if m.actionList <> invalid then m.actionList.UnObserveField("itemSelected")
    if m.libList <> invalid then m.libList.UnObserveField("itemSelected")
    if m.createButton <> invalid then m.createButton.UnObserveField("pressed")
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
end sub

' requestClose contract (docs/navigation.md): the OBSERVING parent removes
' the child that raised the signal and takes focus back - the CollectionsScene
' mirror. A scene must never unobserve the field from an arm registered
' before its parent's (its own Teardown): the parent's removal arm could be
' pruned mid-dispatch (C03-r2; CHECK27 R6).
sub OnChildRequestClose(event as Object)
    child = event.GetNode()
    if child = invalid or child.GetParent() <> m.top then return
    m.top.RemoveChild(child)
    m.top.SetFocus(true)
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false

    if press then
        if m.mode = "list" then
            if key = "back" then
                Teardown()
                m.top.requestClose = true
                handled = true
            else if key = "options" then
                ShowActionsPanel()
                handled = true
            end if
        else if m.mode = "actions" then
            if key = "back" or key = "options" then
                CloseActionsPanel()
                handled = true
            end if
        else if m.mode = "createLib" then
            if key = "back" then
                CloseCreatePanel()
                handled = true
            end if
        else if m.mode = "createName" or m.mode = "renameName" then
            if key = "back" then
                CloseCreatePanel()
                handled = true
            else if key = "right" or key = "down" then
                ' Keyboard-grid edge hop (SearchScene precedent; the exact
                ' bubble is DEVICE-UNVERIFIABLE - where the firmware consumes
                ' the edge the hop no-ops and Back stays the exit).
                if m.createButton <> invalid then
                    m.createButton.SetFocus(true)
                    handled = true
                end if
            end if
        else if m.mode = "confirmDelete" then
            if key = "back" then
                CloseConfirmPanel()
                handled = true
            else if key = "ok" then
                SubmitDelete()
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
' mirroring the CollectionsScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("headerLabel")
    if n <> invalid then n.text = Translate("playlists_header")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("createLabel")
    if n <> invalid then n.text = Translate("playlists_type_name")
    n = m.top.findNode("createButton")
    if n <> invalid then n.text = Translate("playlists_create")
    n = m.top.findNode("confirmLabel")
    if n <> invalid then n.text = Translate("playlists_delete_confirm")
    n = m.top.findNode("confirmHint")
    if n <> invalid then n.text = Translate("playlists_delete_hint")
end sub
