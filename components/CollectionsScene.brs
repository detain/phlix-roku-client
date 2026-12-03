'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/CollectionsScene.brs

' copyright 2026 Joe Huss
'

'
' Collections browser: a one-shot LabelList of collection NAMES (collections have
' no artwork). Mirrors MusicScene's LabelList + ApiTask + OnApiResponse idiom,
' minus the mode buttons - the load fires once on Init via the `getCollections`
' op (ApiClient.getCollections -> GET /collections). Selecting a row opens that
' collection's items in a CollectionScene (PosterGrid, type-routed). HomeScene
' self-creates + focuses this scene, so it has NO <interface>.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list (collections have no artwork).
    m.collectionsList = m.top.FindNode("collectionsList")
    if m.collectionsList <> invalid then
        m.collectionsList.ObserveField("itemSelected", "OnRowSelected")
        m.collectionsList.ObserveField("itemFocused", "OnRowFocused")
        m.collectionsList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.collections = []

    SetStatus(Translate("common_loading"))

    ' One-shot load on Init.
    m.apiTask.request = { op: "getCollections" }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getCollections" then
        m.collections = []
        if resp.ok and resp.data <> invalid and resp.data.collections <> invalid and type(resp.data.collections) = "roArray" then
            m.collections = resp.data.collections
        end if

        content = CreateObject("roSGNode", "ContentNode")
        for each collection in m.collections
            if collection <> invalid then
                title = ""
                if collection.DoesExist("name") and collection.name <> invalid then title = collection.name
                content.AddChild({ title: title })
            end if
        end for

        if m.collectionsList <> invalid then m.collectionsList.content = content

        if m.collections.Count() = 0 then
            SetStatus(Translate("collections_empty"))
        else
            SetStatus("")
        end if
    end if
end sub

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

sub OnRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.collections.Count() then return

    collection = m.collections[index]
    if collection = invalid then return

    id = ""
    if collection.DoesExist("id") and collection.id <> invalid then id = collection.id
    name = ""
    if collection.DoesExist("name") and collection.name <> invalid then name = collection.name

    if id <> "" then ShowCollection(id, name)
end sub

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.collections.Count() then return

    collection = m.collections[index]
    if collection = invalid then return

    ' Coerce to String before SetStatus (its param is `as String`); the contract
    ' guarantees a String name but a non-String would otherwise crash the call.
    if collection.DoesExist("name") and collection.name <> invalid then
        nm = collection.name
        if type(nm) = "String" or type(nm) = "roString" then SetStatus(nm)
    end if
end sub

sub ShowCollection(collectionId as String, collectionName as String)
    name = collectionName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "CollectionScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadCollection(collectionId, name)
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.collectionsList <> invalid then
        m.collectionsList.UnObserveField("itemSelected")
        m.collectionsList.UnObserveField("itemFocused")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
end sub

' requestClose contract (docs/navigation.md): the OBSERVING parent removes the
' child that raised the signal and takes focus back - the mirror of
' PhlixApp.PopScreen. The old one-line bubble re-set this scene's own
' requestClose, a signal that dies below HomeScene, leaving Back a silent
' no-op on the Home-opened screens [review roku__casualgamer C1].
' PopScreen tolerates its pre-removal unobserve because its removal runs
' in the very arm doing the unobserving - pruning can never roll back an
' already-committed RemoveChild. These handlers run INSIDE the child's
' requestClose dispatch, and a scene must never unobserve the field from
' an arm registered before its parent's (its own Teardown): the parent's
' removal arm could be pruned mid-dispatch (C03-r2; CHECK27 R6). A
' detached child's observers are freed with its subtree anyway.
sub OnChildRequestClose(event as Object)
    child = event.GetNode()
    if child = invalid or child.GetParent() <> m.top then return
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
    n = m.top.findNode("headerLabel")
    if n <> invalid then n.text = Translate("common_collections")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
