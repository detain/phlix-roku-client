' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/SeriesRulesScene.brs

' copyright 2026 Joe Huss
'

'
' Series Rules list: a one-shot LabelList of the server's live-TV series recording
' rules. Mirrors GuideScene's LabelList + ApiTask + OnApiResponse idiom - the load
' fires once on Init via the `getSeriesRules` op (active rules). Selecting a row
' opens a Delete dialog [S-roku-39c phlix-roku-073]: DELETE /livetv/series-rules
' rides rule_id (the LANDMINE below - never rule.id) through the same ApiTask,
' serialized by m.pendingOp, and the list is RE-FETCHED from the server after the
' verdict either way (the RecordingsScene server-truth law), never spliced
' locally. AdminScene self-creates + focuses this scene, so it has NO <interface>.
'
' NOTE: getSeriesRules() returns the WHOLE envelope {success,rules:[...]} (admin
' getters do not unwrap), so OnApiResponse reads resp.data.rules and checks
' resp.data.DoesExist("rules") AND type(resp.data.rules) = "roArray"; the key's
' absence = Live TV unavailable / not configured (routes 404, or a non-admin
' 403/JSON {error} body).
'
' LANDMINE: a rule has NO top-level `id` field (its identifier is `rule_id`); this
' scene never reads `rule.id`. priority is an INTEGER -> guard DoesExist + invalid
' only (NEVER an Integer<>String compare), then stringify via str(Int(...)).trim().

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Text list of series rules.
    m.ruleList = m.top.FindNode("ruleList")
    if m.ruleList <> invalid then
        m.ruleList.ObserveField("itemSelected", "OnRowSelected")
        m.ruleList.ObserveField("itemFocused", "OnRowFocused")
        m.ruleList.SetFocus(true)
    end if

    m.statusLabel = m.top.FindNode("statusLabel")

    ' Route all data access through the ApiTask node (off the render thread).
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    ' State. m.rules is the raw payload rows (index-aligned with the
    ' ContentNode's children - the landed list-build law). m.pendingOp
    ' serializes the ONE outstanding op (load / delete / re-load) so a row
    ' select while a request is in flight is ignored; m.pendingAction carries
    ' the dialog choice's payload across the modal callback.
    ' [S-roku-39c phlix-roku-073]
    m.rules = []
    m.pendingOp = invalid
    m.pendingAction = invalid

    SetStatus(Translate("common_loading"))

    ' One-shot load on Init (active series rules).
    m.pendingOp = "getSeriesRules"
    m.apiTask.request = { op: "getSeriesRules" }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getSeriesRules" then
        ' The load (or the post-delete re-load) completed - clear the guard
        ' FIRST so a later select is a fresh serialized request.
        m.pendingOp = invalid

        ' getSeriesRules() returns the WHOLE envelope {rules:[...]}.
        m.rules = []
        if resp.ok and resp.data <> invalid and resp.data.DoesExist("rules") and type(resp.data.rules) = "roArray" then
            m.rules = resp.data.rules

            content = CreateObject("roSGNode", "ContentNode")
            for each rule in m.rules
                if rule <> invalid then
                    content.AddChild({ title: RuleRowCaption(rule) })
                end if
            end for

            if m.ruleList <> invalid then m.ruleList.content = content

            if m.rules.Count() = 0 then
                SetStatus(Translate("seriesrules_no_rules"))
            else
                SetStatus("")
            end if
        else
            ' resp.data invalid / no rules key -> Live TV not configured or
            ' unavailable (routes 404, or a non-admin 403/JSON {error} body).
            SetStatus(Translate("livetv_unavailable"))
        end if
    else if resp.op = "deleteLiveTvSeriesRule" then
        ' [S-roku-39c phlix-roku-073] The delete verdict. The guard was
        ' cleared at the top of the delete arm below before the re-fetch was
        ' armed, so a second answer here is already impossible - the re-fetch
        ' owns the single outstanding op. Status copy on the verdict, then
        ' the LIST RE-FETCHES FROM THE SERVER either way (server-truth law;
        ' the row never gets spliced out locally): a refused delete must show
        ' the still-standing rule, and a successful one must show what the
        ' server actually holds.
        m.pendingOp = invalid
        if resp.ok and resp.data <> invalid then
            SetStatus(Translate("seriesrules_deleted"))
        else
            SetStatus(Translate("seriesrules_delete_failed"))
        end if

        m.pendingOp = "getSeriesRules"
        m.apiTask.request = { op: "getSeriesRules" }
        m.apiTask.control = "run"
    end if
end sub

' Caption for a series-rule row: "<title>  (priority <n>)". title guards DoesExist
' + invalid + "" with fallback to series_id then "(rule)". priority is an INTEGER
' -> guard DoesExist + invalid only (NEVER an Integer<>String compare), then
' stringify via str(Int(...)).trim(); the suffix is appended only when present.
' A rule has NO `id` field - never read it.
function RuleRowCaption(rule as Object) as String
    if rule = invalid then return ""

    title = ""
    if rule.DoesExist("title") and rule.title <> invalid and rule.title <> "" then
        title = rule.title
    else if rule.DoesExist("series_id") and rule.series_id <> invalid and rule.series_id <> "" then
        title = rule.series_id
    else
        title = "(rule)"
    end if

    if rule.DoesExist("priority") and rule.priority <> invalid then
        return title + "  (priority " + str(Int(rule.priority)).trim() + ")"
    end if

    return title
end function

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

sub OnRowFocused(event as Object)
    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.rules.Count() then return

    rule = m.rules[index]
    if rule = invalid then return

    SetStatus(RuleRowCaption(rule))
end sub

' [S-roku-39c phlix-roku-073] Selecting a rule opens the Delete dialog (the
' family's ShowErrorDialog + m.pendingAction idiom). The id that must ride the
' DELETE is rule_id - SeriesRuleManager::deleteRule keys WHERE rule_id = ? and a
' rule has NO top-level `id` field at all (LANDMINE header). The identifier goes
' through SeriesRuleDeleteIdText first: a row whose rule_id stringifies empty
' refuses the dialog with the honest failed-status copy, pre-wire - the task's
' LiveTvWriteRequestRefused guard would reject it anyway, but the user deserves
' the status line, not a silent dead button.
sub OnRowSelected(event as Object)
    if m.pendingOp <> invalid then return

    index = event.getData()
    if index = invalid then return
    if index < 0 or index >= m.rules.Count() then return

    rule = m.rules[index]
    if rule = invalid then return

    ruleId = SeriesRuleDeleteIdText(rule)
    if ruleId = "" then
        SetStatus(Translate("seriesrules_delete_failed"))
        return
    end if

    m.pendingAction = { ruleId: ruleId }
    buttons = [Translate("seriesrules_delete"), Translate("common_cancel")]
    ShowErrorDialog(m.top, Translate("seriesrules_actions_title"), RuleRowCaption(rule), buttons, OnRuleActionChoice)
end sub

' Dialog choice: 0 Delete, 1 Cancel (no arm). Payload cleared first so a late
' second callback can never double-fire the delete.
sub OnRuleActionChoice(index as Integer)
    pa = m.pendingAction
    m.pendingAction = invalid
    if pa = invalid then return

    if index = 0 then
        m.pendingOp = "deleteLiveTvSeriesRule"
        SetStatus(Translate("common_loading"))
        m.apiTask.request = { op: "deleteLiveTvSeriesRule", id: pa.ruleId }
        m.apiTask.control = "run"
    end if
end sub

' Pair every ObserveField with an UnObserveField so the scene does not leak.
sub Teardown()
    if m.ruleList <> invalid then
        m.ruleList.UnObserveField("itemSelected")
        m.ruleList.UnObserveField("itemFocused")
    end if
    if m.apiTask <> invalid then m.apiTask.UnObserveField("response")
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
    if n <> invalid then n.text = Translate("seriesrules_title")
    n = m.top.findNode("statusLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
