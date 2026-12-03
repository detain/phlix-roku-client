'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/LibraryAdminScene.brs

' copyright 2026 Joe Huss
'

'
' Libraries admin list: a one-shot LabelList of the server's libraries. Mirrors
' CollectionsScene's LabelList + ApiTask + OnApiResponse idiom - the load fires
' once on Init via the `getLibraries` op. Selecting a row opens that library's
' per-library actions (Scan / Rescan / Match Metadata / Refresh Status) in a
' LibraryAdminActionsScene. AdminScene self-creates + focuses this scene, so it
' has NO <interface>.
'
' NOTE: ApiClient.getLibraries() returns the libraries ARRAY directly (NOT a
' {libraries} envelope - it unwraps server-side), so OnApiResponse reads
' resp.data directly and checks type(resp.data) = "roArray" (different from
' CollectionsScene, which reads resp.data.collections).

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list of libraries.
    m.libraryList = m.top.FindNode("libraryList")
    if m.libraryList <> invalid then
        m.libraryList.ObserveField("itemSelected", "OnRowSelected")
        m.libraryList.ObserveField("itemFocused", "OnRowFocused")
        m.libraryList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.libraries = []

    SetStatus(Translate("common_loading"))

    ' One-shot load on Init.
    m.apiTask.request = { op: "getLibraries" }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getLibraries" then
        ' getLibraries() returns the ARRAY directly (NOT {libraries}).
        m.libraries = []
        if resp.ok and resp.data <> invalid and type(resp.data) = "roArray" then
            m.libraries = resp.data
        end if

        content = CreateObject("roSGNode", "ContentNode")
        for each library in m.libraries
            if library <> invalid then
                content.AddChild({ title: LibraryRowCaption(library) })
            end if
        end for

        if m.libraryList <> invalid then m.libraryList.content = content

        if m.libraries.Count() = 0 then
            SetStatus(Translate("libraryadmin_empty"))
        else
            SetStatus("")
        end if
    end if
end sub

' Caption for a library row: "<name>  (<type>)" when a type is present, else
' just the name. All fields here are Strings - guard DoesExist + invalid + "".
function LibraryRowCaption(lib as Object) as String
    if lib = invalid then return ""

    name = ""
    if lib.DoesExist("name") and lib.name <> invalid then name = lib.name

    if lib.DoesExist("type") and lib.type <> invalid and lib.type <> "" then
        return name + "  (" + lib.type + ")"
    end if

    return name
end function

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

sub OnRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.libraries.Count() then return

    library = m.libraries[index]
    if library = invalid then return

    id = ""
    if library.DoesExist("id") and library.id <> invalid then id = library.id
    name = ""
    if library.DoesExist("name") and library.name <> invalid then name = library.name

    if id <> "" then ShowActions(id, name)
end sub

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.libraries.Count() then return

    library = m.libraries[index]
    if library = invalid then return

    SetStatus(LibraryRowCaption(library))
end sub

' Open the per-library actions surface (Scan/Rescan/Match/Refresh). Coerce an
' invalid name to "" before crossing the interface (LoadLibrary is typed String).
sub ShowActions(libraryId as String, libraryName as String)
    name = libraryName
    if name = invalid then name = ""

    scene = CreateObject("roSGNode", "LibraryAdminActionsScene")
    m.top.Append(scene)
    scene.ObserveField("requestClose", "OnChildRequestClose")
    scene.LoadLibrary(libraryId, name)
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.libraryList <> invalid then
        m.libraryList.UnObserveField("itemSelected")
        m.libraryList.UnObserveField("itemFocused")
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
    if n <> invalid then n.text = Translate("common_libraries")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
