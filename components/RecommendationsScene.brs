' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/RecommendationsScene.brs

' copyright 2026 Joe Huss


sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    m.recommendationsList = m.top.FindNode("recommendationsList")
    m.loadingLabel = m.top.FindNode("loadingLabel")
    m.emptyLabel = m.top.FindNode("emptyLabel")

    if m.recommendationsList <> invalid then
        m.recommendationsList.ObserveField("itemSelected", "OnItemSelected")
        m.recommendationsList.ObserveField("itemFocused", "OnItemFocused")
        ' [S-roku-04 phlix-roku-004] Focus doctrine: hand focus to the list so
        ' itemSelected/itemFocused fire - m.top alone receives no list events.
        m.recommendationsList.SetFocus(true)
    end if

    ' Route through ApiTask like other scenes
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    LoadRecommendations()
end sub

sub LoadRecommendations()
    m.loadingLabel.visible = true
    m.emptyLabel.visible = false

    m.apiTask.request = { op: "getRecommendations", limit: 20 }
    m.apiTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getRecommendations" then
        OnRecommendationsResponse(resp)
    end if
end sub

sub OnRecommendationsResponse(resp as Object)
    m.loadingLabel.visible = false

    if resp.ok and resp.data <> invalid then
        ' RT-092 [finding roku-005]: the old loop called .count() on whatever
        ' the wire placed at recommendations and wrote rec.title/.year/.score/
        ' .id raw into typed ContentNode fields — a boxed number title or an
        ' object "array" aborted the RENDER thread. NormalizeRecommendationRows
        ' below is the belt; the loop only ever sees clean rows.
        recommendations = NormalizeRecommendationRows(resp.data)

        if recommendations.Count() = 0 then
            m.emptyLabel.visible = true
            return
        end if

        content = CreateObject("roSGNode", "ContentNode")
        for each rec in recommendations
            item = CreateObject("roSGNode", "ContentNode")
            item.Title = rec.title
            ' year/score ride the NormalizeCollectionItem law: numeric or the
            ' "no value" invalid sentinel (the field keeps its default).
            if rec.year <> invalid then item.Year = rec.year
            ' ROK-S3: lazy poster - URL stored now, HDPosterUrl set by the focus-window activator
            SetLazyPosterUrl(item, rec, "posterUrl")
            if rec.score <> invalid then item.Score = rec.score
            item.Id = rec.id
            content.AppendChild(item)
        end for

        if m.recommendationsList <> invalid then
            m.recommendationsList.content = content
            ActivateLazyPosterWindow(content, 0, 5)
        end if
    else
        m.emptyLabel.visible = true
    end if
end sub

' Normalize the recommendations envelope payload into display rows. Pure:
' no node, no m state (headless-reachable through the component door).
' `payload` may be any decoded shape: a non-assoc or a payload whose
' recommendations is not a real roArray answers [] (the caller's empty
' state) — never a .count() abort. Per row: title/id ride TextOrEmpty (real
' strings byte-identical, every other shape answers the "" sentinel);
' year/score ride IsBoxedNumber (numeric passes as the NATIVE member, any
' other shape answers invalid = "no value"); posterUrl rides TextOrEmpty so
' SetLazyPosterUrl's typed _lazyPosterUrl write never meets a boxed number.
' The formal is named `payload`, not `data`, on purpose: CHECK26's envelope
' fingerprint table convicts `<envelope-var>.<server-key>` reads, and this
' argument is by contract the ALREADY-UNWRAPPED `resp.data` the caller hands
' in behind its ok guard (envelope law, docs/api-envelope.md) — a `data.`
' prefix here would re-read as a second unwrap site.
' @param payload Object - resp.data from the getRecommendations envelope (any shape)
' @return Object - roArray of normalized row assocarrays ([] when no usable list)
function NormalizeRecommendationRows(payload as Object) as Object
    rows = []
    if payload = invalid or type(payload) <> "roAssociativeArray" then return rows
    recs = payload.recommendations
    if recs = invalid or type(recs) <> "roArray" then return rows
    for each rec in recs
        if rec <> invalid and type(rec) = "roAssociativeArray" then
            year = invalid
            if IsBoxedNumber(rec.year) then year = rec.year
            score = invalid
            if IsBoxedNumber(rec.score) then score = rec.score
            rows.Push({
                title: TextOrEmpty(rec.title),
                year: year,
                score: score,
                id: TextOrEmpty(rec.id),
                posterUrl: TextOrEmpty(rec.posterUrl)
            })
        end if
    end for
    return rows
end function

' ROK-S3: activate the posters around the focused row (windowed, O(window)).
sub OnItemFocused(event as Object)
    index = event.getData()
    if index = invalid or m.recommendationsList = invalid then return
    ActivateLazyPosterWindow(m.recommendationsList.content, index, 5)
end sub

sub OnItemSelected(event as Object)
    index = event.getData()
    if m.recommendationsList.content <> invalid then
        item = m.recommendationsList.content.GetChild(index)
        if item <> invalid then
            ' Navigate to player/detail with item.Id
            print "Selected recommendation: "; item.Title; " id: "; item.Id
        end if
    end if
end sub

function OnKeyEvent(key as String, press as Boolean) as Boolean
    if press then
        if key = "back" then
            ' requestClose contract (docs/navigation.md): HomeScene opened us
            ' and observes our requestClose - fire the signal it removes us
            ' on (the field is declared in RecommendationsScene.xml with
            ' alwaysNotify). Swallowing back here left "For You" soft-locked
            ' on every Home-opened path [review roku__casualgamer C03-r2].
            m.top.requestClose = true
            return true
        end if
    end if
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
    if n <> invalid then n.text = Translate("common_for_you")
    n = m.top.findNode("loadingLabel")
    if n <> invalid then n.text = Translate("common_loading")
    n = m.top.findNode("emptyLabel")
    if n <> invalid then n.text = Translate("recommendations_empty")
end sub
