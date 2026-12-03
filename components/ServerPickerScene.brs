' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/ServerPickerScene.brs

' copyright 2026 Joe Huss
'

'
' F12b hub mode: a one-shot LabelList of the hub user's servers
' (GET /me/servers via the ApiTask `getMyServers` op). Mirrors UserAdminScene's
' LabelList + ApiTask + OnApiResponse idiom - the load fires once on Init.
' Selecting a row persists active_server_id (camelCase serverId, stringify-
' guarded) + active_server_name and fires the observed `serverPicked` field;
' PhlixApp then rebuilds m.api against the relay base and shows Home.
'
' PhlixApp self-creates + focuses this scene and observes `serverPicked`, so the
' interface is an observed FIELD, not a function (mirrors ConnectScene's
' `connected`).
'
' LANDMINES: /me/servers is CAMELCASE (serverId/serverName/relayActive/
' libraryCount/status). serverId may arrive as a JSON number -> stringify-guard
' before "/" + concat (String+Integer concat CRASHES). NEVER `<> ""` on
' libraryCount (numeric) - guard DoesExist + type then str(Int()). status is a
' string (safe compare).

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list of servers.
    m.serverList = m.top.FindNode("serverList")
    if m.serverList <> invalid then
        m.serverList.ObserveField("itemSelected", "OnRowSelected")
        m.serverList.ObserveField("itemFocused", "OnRowFocused")
        m.serverList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    m.servers = []

    SetStatus(Translate("common_loading"))

    ' One-shot load on Init. active_server_id is empty at this point, so the
    ' ApiTask's GetApiClient binds to the bare hub url -> the call hits the hub.
    m.apiTask.request = { op: "getMyServers" }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getMyServers" then
        ' ENVELOPE LAW (docs/api-envelope.md): the ApiTask getMyServers
        ' branch unwrapped the transport envelope - resp.data is the server
        ' payload {servers:[...]} here.
        if not resp.ok then
            ' Request failed - show error dialog.
            ' M-ROKU-12 (review roku__exploiter M1): resp.error used to be
            ' assigned RAW into the `message as String` sink of
            ' ShowErrorDialog - a non-String wire value is a runtime
            ' type-mismatch on the render thread. SafeErrorMessage types it
            ' (with the generic caption as fallback) before the dialog call.
            ' M-ROKU-03 (review roku__webux): the dialog no longer prefers the
            ' raw wire value - it shows the friendly caption and the detail is
            ' printed for diagnostics only. SafeErrorMessage still types the
            ' value before the print (the M-ROKU-12 non-String law holds).
            detail = SafeErrorMessage(resp.error, "")
            if detail <> "" then print "ServerPicker load failed: " detail
            ShowErrorDialog(m.top, Translate("common_error"), Translate("serverpicker_load_failed"))
            m.servers = []
        else
            m.servers = []
            if resp.data <> invalid and resp.data.DoesExist("servers") and type(resp.data.servers) = "roArray" then
                m.servers = resp.data.servers
            end if
        end if

        content = CreateObject("roSGNode", "ContentNode")
        for each server in m.servers
            if server <> invalid then
                content.AddChild({ title: ServerRowCaption(server) })
            end if
        end for

        if m.serverList <> invalid then m.serverList.content = content

        if m.servers.Count() = 0 then
            SetStatus(Translate("serverpicker_no_servers"))
        else
            SetStatus("")
        end if
    end if
end sub

' Caption for a server row: "<name>  (<status>, <n> libs)" - the tags are only
' appended when present. name = serverName (fallback "(server)"). status is a
' STRING (safe compare; it already conveys online/offline). libraryCount is
' NUMERIC -> str(Int()) behind a DoesExist + type guard, NEVER a `<> ""` compare.
function ServerRowCaption(server as Object) as String
    if server = invalid then return ""

    name = ""
    if server.DoesExist("serverName") and server.serverName <> invalid and server.serverName <> "" then
        name = server.serverName
    else
        name = "(server)"
    end if

    tags = []

    if server.DoesExist("status") and server.status <> invalid and server.status <> "" then
        tags.Push(server.status)
    end if

    if server.DoesExist("libraryCount") and server.libraryCount <> invalid then
        lc = server.libraryCount
        t = type(lc)
        if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
            tags.Push(str(Int(lc)).trim() + " lib(s)")
        end if
    end if

    ' (No separate "offline" tag - the status tag above already conveys it.)

    if tags.Count() = 0 then return name

    suffix = ""
    for i = 0 to tags.Count() - 1
        if i > 0 then suffix = suffix + ", "
        suffix = suffix + tags[i]
    end for

    return name + "  (" + suffix + ")"
end function

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

sub OnRowSelected(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.servers.Count() then return

    server = m.servers[index]
    if server = invalid then return

    ' Stringify the serverId BEFORE persisting / building the relay path - a
    ' serverId may arrive as a JSON number, and "/api/v1/servers/" + an Integer
    ' would CRASH. Use a String as-is; coerce a numeric via str(Int()).
    id = ""
    if server.DoesExist("serverId") and server.serverId <> invalid then
        rawId = server.serverId
        t = type(rawId)
        if t = "roString" then
            id = rawId
        else if t = "Integer" or t = "roInt" or t = "LongInteger" or t = "roLongInteger" or t = "Float" or t = "roFloat" or t = "Double" or t = "roDouble" then
            id = str(Int(rawId)).trim()
        end if
    end if

    if id = "" then return

    ' [MJ-18, review roku__secnet] The hub's serverId is untrusted wire input:
    ' it rides into the mint URL, the VERBATIM WS upgrade request line and the
    ' media-proxy prefix. The M-ROKU-13 shape law that guards mediaIds at the
    ' play choke extends here - persist only a trimmed id whose every byte is
    ' [0-9A-Za-z_-], or refuse the pick entirely (nothing downstream can see
    ' a CRLF-bearing or path-shaped id).
    id = id.Trim()
    if not IsSafeContentId(id) then return
    if id = "" then return

    name = ""
    if server.DoesExist("serverName") and server.serverName <> invalid and server.serverName <> "" then
        name = server.serverName
    end if

    GetStorage().set("active_server_id", id)
    GetStorage().set("active_server_name", name)
    GetStorage().flush()  ' R1.6: batched flush after user picks a server

    ' Notify PhlixApp (observes `serverPicked`) -> rebuild m.api + Home.
    m.top.serverPicked = true
end sub

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.servers.Count() then return

    server = m.servers[index]
    if server = invalid then return

    SetStatus(ServerRowCaption(server))
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.serverList <> invalid then
        m.serverList.UnObserveField("itemSelected")
        m.serverList.UnObserveField("itemFocused")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    ' M-ROKU-16 (review roku__gameux M1): the "keep it simple - eat back" trap
    ' is deleted. Back on this screen must behave exactly like Back on every
    ' other bootstrap surface: consumed nowhere here, it bubbles to
    ' PhlixApp.OnKeyEvent, which at the empty stack raises exitChannel for a
    ' clean main.brs exit (CHECK31; docs/navigation.md root-back law). A
    ' disabled Back is a certification blocker, not a simplification.
    ' Pinned by CHECK47 R1 (bootstrap OnKeyEvent must not consume back).
    return false
end function

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("headerLabel")
    if n <> invalid then n.text = Translate("serverpicker_choose")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
