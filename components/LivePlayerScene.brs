' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
' components/LivePlayerScene.brs

' copyright 2026 Joe Huss
'

'
' Dedicated lightweight LIVE video player. A live channel has NO media item, NO
' transcode, NO progress reporting, NO skip markers and NO session - so it does
' NOT reuse the VOD PlayerScene (whose on-error path fires startTranscode with an
' empty itemId). This scene is just a Video node + a title + a status label; its
' on-error path only shows a message, never a transcode.
'
' The Video node configuration (EnableCookies + SetCertificatesFile + the state
' observer) mirrors PlayerScene. LiveTvScene creates + appends this scene and
' calls LoadStream(url,title) across the component boundary, so LoadStream is
' declared in the XML <interface>.
'
' DEVICE-UNVERIFIABLE: the stream url is the resolved (unauthenticated) tuner/HLS
' target of a Bearer-gated 302 (see ApiClient.resolveLocation). Whether the Roku
' Video node can play a raw MPEG-TS tuner stream (streamFormat "mpegts") vs an
' "hls" .m3u8 is firmware/model + tuner dependent; the streamFormat heuristic
' below is best-effort and can only be confirmed on a device. See the worklog.

sub Init()
    m.top.SetFocus(true)

    ' Create video player (mirror PlayerScene's Video node configuration).
    m.videoPlayer = m.top.FindNode("videoPlayer")
    m.videoPlayer.EnableCookies()
    m.videoPlayer.SetCertificatesFile("common:/certs/ca-bundle.crt")

    ' Observe playback state for the error / playing status messages.
    m.videoPlayer.ObserveField("state", "OnPlayerStateChange")

    m.titleLabel = m.top.FindNode("titleLabel")
    m.statusLabel = m.top.FindNode("statusLabel")
end sub

' Interface fn: called by LiveTvScene with the resolved stream url + display
' title. Coerce an invalid title to "". A missing url shows a status and returns.
' streamFormat is a best-effort heuristic: an .m3u8 target is HLS, otherwise a
' raw tuner stream is MPEG-TS.
sub LoadStream(streamUrl as String, title as String)
    name = title
    if name = invalid then name = ""
    if m.titleLabel <> invalid then m.titleLabel.text = name

    if streamUrl = invalid or streamUrl = "" then
        SetStatus(Translate("player_err_no_stream"))
        return
    end if

    ' MJ-19: the tuner lane's raw 302 Location crosses here unchecked at
    ' the wire boundary - same media-lane TLS-boundary law. A refused URL
    ' shows the existing no-stream status (refusal copy owner-gated).
    if not IsStreamUrlAdmissible(GetServerUrl(), streamUrl) then
        print "[MJ-19] live: refusing cleartext or malformed stream URL"
        SetStatus(Translate("player_err_no_stream"))
        return
    end if

    ' MN-24 (review roku__qa): a root-relative survivor of the MJ-19 gate
    ' (the tuner's relative Location, if it ever reaches here) cannot be
    ' fetched by the Video node - same no-stream status, never silence.
    if Left(LCase(streamUrl), 6) <> "https:" and Left(LCase(streamUrl), 5) <> "http:" then
        print "[MN-24] live: refusing scheme-less stream URL"
        SetStatus(Translate("player_err_no_stream"))
        return
    end if

    fmt = "mpegts"
    if Instr(1, streamUrl, ".m3u8") > 0 then fmt = "hls"

    stream = CreateObject("roSGNode", "ContentNode")
    stream.url = streamUrl
    stream.streamformat = fmt

    if m.videoPlayer <> invalid then
        m.videoPlayer.content = stream
        m.videoPlayer.control = "play"
        m.videoPlayer.SetFocus(true)
    end if
end sub

' On-error path is status-only: a live stream has no transcode fallback.
sub OnPlayerStateChange(event as Object)
    state = event.getData()
    if state = "error" then
        SetStatus(Translate("player_err_playback_failed"))
    else if state = "playing" then
        SetStatus("")
    end if
end sub

sub SetStatus(text as String)
    if m.statusLabel <> invalid then m.statusLabel.text = text
end sub

' Stop playback and pair the state ObserveField with an UnObserveField so the
' scene does not leak.
sub Teardown()
    if m.videoPlayer <> invalid then
        m.videoPlayer.control = "stop"
        m.videoPlayer.UnObserveField("state")
    end if
end sub

' [S-roku-046 phlix-roku-053] The live surface is no longer a video wall with
' one exit. The key set is DATA, not an inline ladder: LivePlayerKeyArm() in
' source/lib/LiveTvLaws.brs owns which key drives which arm and every headless
' conviction sits there (tests/unit/LivePlayerKeys.test.brs), so the map cannot
' drift from what the tests pin. This handler stays a thin dispatcher.
'
' The boundary law from S-roku-55 is honoured first: legacy/ECP alias
' spellings fold through NormalizeTransportKeyAlias (components/RemoteKeys.brs,
' included by this component's XML) before the arms, so an alias-delivering
' remote or ECP client drives the same code.
'
' What the arms DO: Back is untouched behaviour (Teardown + requestClose).
' channelup/channeldown (and the arrows, which this full-screen surface has no
' list to spend them on) raise a STEP REQUEST on the parent — the roster and
' the tune chain live in LiveTvScene, which is the only place that has ever
' held the channel list, so the player asks rather than growing a second
' source of truth. info asks the same parent for the airing program and the
' answer lands on this scene's own status line.
'
' An unarmed key returns handled=false exactly as it always did, so the press
' keeps bubbling. play/pause/rewind/fastforward/replay/left/right are
' deliberately NOT armed: a live tuner stream has no position to move — the
' finding's own Roku-inherent-unsupported half — and the Video node keeps
' whatever native handling firmware gives it. Minting a fake seek here would
' be the S-roku-55 invention the refusal law forbids.
'
' DEVICE HONESTY (the seat's NOTE gate): the map and the arithmetic are
' headless-pinned; whether a real stick delivers channelup/channeldown (vs
' only the arrows) and how the tuner answers a re-tune cannot be confirmed off
' a build box, so the on-device feel of the result stays device-confirmed.
function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false
    arm = LivePlayerKeyArm(NormalizeTransportKeyAlias(key))

    if press then
        if arm = "back" then
            Teardown()
            m.top.requestClose = true
            handled = true
        else if arm = "channelup" then
            m.top.requestChannelStep = 1
            handled = true
        else if arm = "channeldown" then
            m.top.requestChannelStep = -1
            handled = true
        else if arm = "info" then
            m.top.requestProgramInfo = true
            handled = true
        end if
    end if

    return handled
end function

' Interface fn: the parent's answer to an info request, landing on this
' scene's own status label (the viewer is looking at the picture, not at the
' list behind it). An empty line clears the label rather than printing a
' placeholder. Coerced through the same belt the rest of this file uses so a
' boxed payload can never Type-mismatch the label write.
sub ShowProgramInfo(text as String)
    line = text
    if line = invalid then line = ""
    SetStatus(line)
end sub