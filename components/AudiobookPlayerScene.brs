' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/AudiobookPlayerScene.brs

' Audiobook player scene using the Audio node (R7.6).
' Audio playback with chapter navigation and progress write-back.

sub Init()
    ApplyXmlChrome()
    m.top.SetFocus(true)

    ' Find all UI nodes
    m.audioPlayer = m.top.FindNode("audioPlayer")
    m.backButton = m.top.FindNode("backButton")
    m.titleLabel = m.top.FindNode("titleLabel")
    m.coverImage = m.top.FindNode("coverImage")
    m.titleLabel2 = m.top.FindNode("titleLabel2")
    m.authorLabel = m.top.FindNode("authorLabel")
    m.chapterLabel = m.top.FindNode("chapterLabel")
    m.progressBar = m.top.FindNode("progressBar")
    m.timeLabel = m.top.FindNode("timeLabel")
    m.durationLabel = m.top.FindNode("durationLabel")
    m.chapterList = m.top.FindNode("chapterList")
    m.prevChapterButton = m.top.FindNode("prevChapterButton")
    m.rewindButton = m.top.FindNode("rewindButton")
    m.playPauseButton = m.top.FindNode("playPauseButton")
    m.forwardButton = m.top.FindNode("forwardButton")
    m.nextChapterButton = m.top.FindNode("nextChapterButton")
    m.loadingLabel = m.top.FindNode("loadingLabel")

    ' Observe audio player fields
    m.audioPlayer.ObserveField("state", "OnPlayerStateChange")
    m.audioPlayer.ObserveField("position", "OnPositionUpdate")

    ' Observe button fields
    m.backButton.ObserveField("buttonSelected", "OnBackPressed")
    m.prevChapterButton.ObserveField("buttonSelected", "OnPrevChapterPressed")
    m.rewindButton.ObserveField("buttonSelected", "OnRewindPressed")
    m.playPauseButton.ObserveField("buttonSelected", "OnPlayPausePressed")
    m.forwardButton.ObserveField("buttonSelected", "OnForwardPressed")
    m.nextChapterButton.ObserveField("buttonSelected", "OnNextChapterPressed")
    m.chapterList.ObserveField("itemSelected", "OnChapterSelected")

    ' Observe top-level requestClose
    m.top.ObserveField("requestClose", "OnRequestClose")

    ' Create progress task for saving progress
    m.progressTask = CreateObject("roSGNode", "ApiTask")
    m.progressTask.ObserveField("response", "OnProgressResponse")
    m.top.Append(m.progressTask)

    ' Initialize state variables
    m.itemId = ""
    m.isPlaying = false
    m.chapters = []
    m.currentChapterIndex = 0
    m.pendingAudiobook = invalid
    m.chaptersLoaded = false
    m.progressLoaded = false
    m.savedPositionMs = 0
    m.savedChapterIndex = 0

    ' [S-roku-020 phlix-roku-021] Resume-law state (the S-roku-27 law,
    ' mirrored from PlayerScene): the resume seek parks here and rides the
    ' FIRST "playing" transition instead of racing the content load.
    m.resumeSeconds = 0
    m.resumeApplied = false

    ' Throttled-report baseline (the periodic progress POST law). invalid is
    ' the "report the next tick" sentinel every accepted seek stamps.
    m.lastReportedPosition = 0

    ' Progress failure tracking
    m.progressConsecutiveFailures = 0
    m.progressFailuresBeforeWarning = 3

    ' [S-roku-04 phlix-roku-004] Focus doctrine: hand focus to the primary
    ' transport control so OK works on arrival - m.top alone receives no
    ' buttonSelected. (The Audio node itself is not a focusable node; the
    ' estate focuses players only where the node is Video.)
    if m.playPauseButton <> invalid then
        m.playPauseButton.SetFocus(true)
    end if
end sub

sub LoadAudiobook(audiobook as Object)
    m.pendingAudiobook = audiobook

    ' Show loading indicator
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = true
    end if

    ' Set basic info from audiobook object
    m.itemId = audiobook.id

    ' RT-092 [review roku__exploiter #1]: the audiobook payload is wire-shaped;
    ' title/author cross into typed String .text fields. TextOrEmpty keeps real
    ' strings byte-identical and answers "" for a malformed box instead of
    ' crashing the write.
    if m.titleLabel <> invalid then
        m.titleLabel.text = TextOrEmpty(audiobook.title)
    end if

    if m.titleLabel2 <> invalid then
        m.titleLabel2.text = TextOrEmpty(audiobook.title)
    end if

    if m.authorLabel <> invalid then
        m.authorLabel.text = TextOrEmpty(audiobook.author)
    end if

    if m.coverImage <> invalid and audiobook.cover_url <> invalid then
        m.coverImage.uri = audiobook.cover_url
    end if

    ' Reset state
    m.chaptersLoaded = false
    m.progressLoaded = false
    m.chapters = []
    m.currentChapterIndex = 0

    ' [S-roku-020 phlix-roku-021] A fresh load re-arms the resume law: the
    ' saved position parks again for the first "playing" transition and the
    ' throttled-report baseline restarts from zero.
    m.resumeSeconds = 0
    m.resumeApplied = false
    m.lastReportedPosition = 0

    ' Fire API tasks to get chapters and progress
    m.apiTask = CreateObject("roSGNode", "ApiTask")
    m.apiTask.ObserveField("response", "OnApiResponse")
    m.top.Append(m.apiTask)

    ' Get audiobook chapters
    m.apiTask.request = { op: "getAudiobookChapters", audiobookId: m.itemId }
    if m.apiTask.state = "run" then return
    m.apiTask.control = "run"

    ' Get saved progress
    m.progressTask.request = { op: "getAudiobookProgress", audiobookId: m.itemId }
    if m.progressTask.state = "run" then return
    m.progressTask.control = "run"
end sub

sub OnApiResponse(event as Object)
    resp = event.getData()
    if resp = invalid then return

    if resp.op = "getAudiobookChapters" then
        if resp.ok and resp.data <> invalid then
            ' RT-092 [review roku__exploiter #1]: resp.data.chapters is a wire
            ' shape - on server drift it can arrive as a boxed scalar or an
            ' assocarray, and m.chapters is immediately Count()-ed and for-each-ed
            ' (OnPositionUpdate, SeekToChapterStart, UpdateChapterLabel,
            ' BuildChapterListContent) plus compared against savedChapterIndex.
            ' roArray-gate at the boundary: a malformed container keeps the []
            ' initialized in LoadAudiobook, so playback proceeds with an honest
            ' empty chapter list instead of crashing Count() on a String.
            chaptersValue = resp.data.chapters
            if type(chaptersValue) = "roArray" then m.chapters = chaptersValue
            m.chaptersLoaded = true
            BuildChapterListContent()
        end if
    end if

    ' Start playback when both chapters and progress are loaded
    if m.chaptersLoaded and m.progressLoaded then
        StartPlayback()
    end if
end sub

' Start/resume playback from the signed stream URL the server mints inside the
' GET /audiobooks/{id} PAYLOAD (phlix-server AudiobookController attaches
' stream_url + read_url from the URL signer to the audiobook detail response;
' AudiobookScene handed that payload to LoadAudiobook as m.pendingAudiobook).
' The previous dispatch of op "getAudiobookPlaybackInfo" targeted a route the
' server does not register and an ApiTask branch that never existed, so the
' response was always ok=false, the handler fell through, and the scene hung on
' its loading label forever - the silent-failure class the envelope law
' (source/lib/ApiClient.brs) exists to kill. A missing/blank URL now fails
' loudly instead.
sub StartPlayback()
    streamUrl = ""
    if m.pendingAudiobook <> invalid and type(m.pendingAudiobook) = "roAssociativeArray" then
        if m.pendingAudiobook.DoesExist("stream_url") and m.pendingAudiobook.stream_url <> invalid then
            streamUrl = m.pendingAudiobook.stream_url
        end if
    end if

    ' MJ-19: same media-lane TLS-boundary law as PlayerScene; a refused
    ' URL falls into the existing no-stream dialog (refusal copy is
    ' owner-gated; no new locale keys this era).
    if not IsStreamUrlAdmissible(GetServerUrl(), streamUrl) then
        print "[MJ-19] audiobook: refusing cleartext or malformed stream URL"
        streamUrl = ""
    end if

    ' MN-24 (review roku__qa): a root-relative survivor of the MJ-19 gate
    ' still cannot be fetched by the Audio node - refuse it through the
    ' same no-stream dialog.
    if streamUrl <> "" and Left(LCase(streamUrl), 6) <> "https:" and Left(LCase(streamUrl), 5) <> "http:" then
        print "[MN-24] refusing scheme-less stream URL at the Audio boundary"
        streamUrl = ""
    end if
    if streamUrl = "" then
        if m.loadingLabel <> invalid then
            m.loadingLabel.visible = false
        end if
        ShowErrorDialog(m.top, Translate("player_playback_error"), Translate("audiobookplayer_error_no_stream"))
        return
    end if

    StartPlaybackWithUrl(streamUrl)
end sub

sub StartPlaybackWithUrl(streamUrl as String)
    ' Hide loading indicator
    if m.loadingLabel <> invalid then
        m.loadingLabel.visible = false
    end if

    ' Build audio content
    audioContent = {
        url: streamUrl
        title: m.pendingAudiobook.title
        artist: m.pendingAudiobook.author
    }

    m.audioPlayer.audioContent = audioContent
    m.audioPlayer.control = "play"
    m.isPlaying = true

    if m.playPauseButton <> invalid then
        m.playPauseButton.text = Translate("common_pause")
    end if

    ' Restore saved position - PARKED, not written. S-roku-27 [phlix-roku-027]
    ' law mirrored from PlayerScene (the finding roku-021: this scene wrote
    ' control="play" and seek in the SAME call, and the seek raced the content
    ' load - the node discards a seek issued before its first "playing"
    ' transition, so the resume point was silently lost and the book restarted
    ' from zero). The seek now rides the FIRST "playing" transition in
    ' OnPlayerStateChange, where the content is loaded and the write lands.
    m.resumeApplied = false
    m.resumeSeconds = 0
    if m.savedPositionMs > 0 then
        m.resumeSeconds = m.savedPositionMs / 1000
    end if

    ' Set initial chapter if saved
    if m.savedChapterIndex > 0 and m.savedChapterIndex < m.chapters.Count() then
        m.currentChapterIndex = m.savedChapterIndex
    end if

    UpdateChapterLabel()
end sub

sub OnPlayerStateChange(event as Object)
    state = event.getData()

    if state = "playing" then
        m.isPlaying = true
        if m.playPauseButton <> invalid then
            m.playPauseButton.text = Translate("common_pause")
        end if

        ' [S-roku-020 phlix-roku-021] The S-roku-27 resume law: the parked
        ' seek lands on the FIRST "playing" transition only (reliable Roku
        ' resume pattern - content is loaded), one-shot behind the
        ' resumeApplied guard exactly like PlayerScene's. The seek is a seek,
        ' so it invalidates the throttled-report baseline (the S-roku-27
        ' sentinel law): the first genuine tick after the resume re-reports
        ' the true playhead instead of waiting out the stale baseline.
        if m.resumeSeconds > 0 and not m.resumeApplied then
            m.audioPlayer.seek = m.resumeSeconds
            m.resumeApplied = true
            m.lastReportedPosition = invalid
        end if
    else if state = "paused" then
        m.isPlaying = false
        if m.playPauseButton <> invalid then
            m.playPauseButton.text = Translate("common_play")
        end if
    else if state = "stopped" or state = "finished" then
        m.isPlaying = false
        ClosePlayer()
    end if
end sub

sub OnPositionUpdate(event as Object)
    position = event.getData()
    duration = m.audioPlayer.duration

    if duration > 0 then
        ' Update time label
        if m.timeLabel <> invalid then
            m.timeLabel.text = FormatTime(position) + " / " + FormatTime(duration)
        end if

        ' Update duration label
        if m.durationLabel <> invalid then
            m.durationLabel.text = FormatTime(duration)
        end if

        ' Update progress bar width
        if m.progressBar <> invalid then
            progress = (position / duration) * 100
            maxWidth = 840
            m.progressBar.width = Int(maxWidth * progress / 100)
        end if

        ' Determine current chapter from position
        if m.chapters.Count() > 0 then
            for i = 0 to m.chapters.Count() - 1
                ch = m.chapters[i]
                if ch <> invalid then
                    ' RT-092 [review roku__exploiter #1]: ch.start_seconds /
                    ' ch.end_seconds are boxed wire values; the old `<> invalid`
                    ' guard waved a boxed String through to `position >= startSec`
                    ' and `position < endSec` (Float >= String raises). Gate both
                    ' shapes first, then compare the NATIVE members.
                    if IsBoxedNumber(ch.start_seconds) and IsBoxedNumber(ch.end_seconds) then
                        if position >= ch.start_seconds and position < ch.end_seconds then
                            if m.currentChapterIndex <> i then
                                m.currentChapterIndex = i
                                UpdateChapterLabel()
                            end if
                            exit for
                        end if
                    end if
                end if
            end for
        end if

        ' [S-roku-020 phlix-roku-021] Periodic progress POST (the finding:
        ' progress reached the server ONLY from ClosePlayer, so a crash or a
        ' power pull lost the resume point). Mirror the PlayerScene throttle
        ' law: report at most once every 10 seconds, tracked in POSITION
        ' seconds (no 32-bit tick math). invalid is the "report the next
        ' tick" sentinel every accepted seek stamps; BrightScript `or` is NOT
        ' short-circuit, so the sentinel test branches - the throttle arm
        ' would evaluate position minus invalid and Type Mismatch on device.
        ' The leg lives inside the duration > 0 guard on purpose: a tick
        ' before the length is known is the S-roku-019 clobber window, and a
        ' POST there could overwrite the stored resume point with a
        ' pre-manifest near-zero position.
        if m.lastReportedPosition = invalid then
            SaveProgress()
            m.lastReportedPosition = position
        else if position - m.lastReportedPosition > 10 then
            SaveProgress()
            m.lastReportedPosition = position
        end if
    end if
end sub

sub OnPlayPausePressed()
    OnPlayPause()
end sub

sub OnPlayPause()
    if m.isPlaying then
        m.audioPlayer.control = "pause"
    else
        m.audioPlayer.control = "resume"
    end if
end sub

sub OnRewindPressed()
    OnRewind()
end sub

sub OnRewind()
    SeekRelative(-30!)
end sub

sub OnForwardPressed()
    OnForward()
end sub

sub OnForward()
    SeekRelative(30!)
end sub

' [S-roku-020 phlix-roku-021] The single seek choke, mirroring PlayerScene's
' SeekRelative law (the finding roku-021: the old OnRewind/OnForward wrote
' position ± 30 with no clamp - a rewind at the head of the book seeked to a
' negative position and a forward jump past the tail seeked past the end).
' Two arms mirror the sibling:
'   - the S-roku-019 [phlix-roku-020] pre-manifest guard: an Audio node
'     reports duration 0 until its stream metadata lands, and the clamp below
'     takes that 0 as the ceiling - every jump would land the playhead at
'     exactly 0 and the first tick behind a now-known length would POST
'     position 0 over the stored resume point. The jump is ignored while the
'     length is unknown.
'   - the S-roku-27 [phlix-roku-027] baseline law: an accepted seek stamps
'     the "report the next tick" sentinel so the server learns the seeked
'     position immediately instead of waiting for the stale baseline plus ten
'     seconds.
' The advisory route (PlayerScene's SetProgressWarning toast) is deliberately
' not mirrored: this scene has no status label/toast lane and the finding's
' cure is the clamp itself (device confirmation of the silent refusal is the
' seat's NOTE gate).
sub SeekRelative(seconds as Float)
    if m.audioPlayer = invalid then return

    position = m.audioPlayer.position
    duration = m.audioPlayer.duration

    if duration <= 0 then return

    newPosition = position + seconds
    if newPosition < 0 then newPosition = 0
    if newPosition > duration then newPosition = duration

    m.audioPlayer.seek = newPosition
    m.lastReportedPosition = invalid
end sub

sub OnPrevChapterPressed()
    OnPrevChapter()
end sub

sub OnPrevChapter()
    if m.currentChapterIndex > 0 then
        m.currentChapterIndex = m.currentChapterIndex - 1
        SeekToChapterStart()
    end if
end sub

sub OnNextChapterPressed()
    OnNextChapter()
end sub

sub OnNextChapter()
    if m.currentChapterIndex < m.chapters.Count() - 1 then
        m.currentChapterIndex = m.currentChapterIndex + 1
        SeekToChapterStart()
    end if
end sub

sub OnChapterSelected(index as Integer)
    m.currentChapterIndex = index
    SeekToChapterStart()
    UpdateChapterLabel()
end sub

sub SeekToChapterStart()
    if m.currentChapterIndex >= 0 and m.currentChapterIndex < m.chapters.Count() then
        ch = m.chapters[m.currentChapterIndex]
        ' RT-092 [review roku__exploiter #1]: ch.start_seconds crosses into the
        ' Audio node's typed Float `seek` field; a boxed String raises the write.
        ' Gate the shape, then seek on the NATIVE member.
        if ch <> invalid and IsBoxedNumber(ch.start_seconds) then
            ' [S-roku-020 phlix-roku-021] "seeks clamped against known
            ' duration": the chapter target comes from the row, not the
            ' length, so it is clamped only when the duration IS known (a
            ' server row whose start runs past a short stream must not seek
            ' past the end). With the length still unknown the raw start is
            ' the honest target - this is the S-roku-019 distinction (the
            ' collapse-to-zero class lives in the relative-jump clamp, not
            ' here). The jump is a seek, so it stamps the S-roku-27 report
            ' sentinel like every other accepted seek.
            target = ch.start_seconds
            duration = m.audioPlayer.duration
            if duration > 0 and target > duration then target = duration
            m.audioPlayer.seek = target
            m.lastReportedPosition = invalid
        end if
    end if
end sub

' [S-roku-020 phlix-roku-021] Remote transport keys. The finding (roku-021,
' merged TV-002): grep OnKeyEvent in this file was zero - play/pause, rewind/
' fastforward and the ±10 s directional jumps were dead on this surface and
' only the on-screen buttons moved audio. The arm set copies PlayerScene's
' shipped transport map (the "VideoDIALOG" key map): transport keys jump 30 s,
' directional keys 10 s, replay rewinds 10 s (R6.9 magnitudes), pause is a
' dedicated arm, back routes through the scene's own OnBackPressed choke (the
' requestClose contract - a Scene owns no Close member; calling one raises
' &hF4). S-roku-55 [phlix-roku-057]
' boundary law: legacy/ECP alias spellings (rev/fwd/instantreplay/playpause)
' are normalized ONCE through the shared RemoteKeys.brs map before the arms,
' so an alias-delivering remote or ECP client drives the same code (its XML
' script include rides this component's XML). info/options arms are NOT
' minted: this scene has no detail overlay or SyncPlay panel to open, and
' inventing semantics the handlers never chose is the S-roku-55 refusal law.
function OnKeyEvent(key as String, press as Boolean) as Boolean
    handled = false
    key = NormalizeTransportKeyAlias(key)

    if press then
        if key = "back" then
            OnBackPressed()
            handled = true
        else if key = "play" then
            OnPlayPause()
            handled = true
        else if key = "pause" then
            if m.isPlaying then
                m.audioPlayer.control = "pause"
            end if
            handled = true
        else if key = "rewind" then
            SeekRelative(-30!)
            handled = true
        else if key = "fastforward" then
            SeekRelative(30!)
            handled = true
        else if key = "left" then
            SeekRelative(-10!)
            handled = true
        else if key = "right" then
            SeekRelative(10!)
            handled = true
        else if key = "replay" then
            SeekRelative(-10!)
            handled = true
        end if
    end if

    return handled
end function

sub OnBackPressed()
    m.top.requestClose = true
end sub

sub OnRequestClose(event as Object)
    data = event.getData()
    if data = true then
        ClosePlayer()
    end if
end sub

sub ClosePlayer()
    ' Save progress before closing
    SaveProgress()

    ' Unobserve audio player fields
    if m.audioPlayer <> invalid then
        m.audioPlayer.UnObserveField("state")
        m.audioPlayer.UnObserveField("position")
        m.audioPlayer.control = "stop"
    end if

    ' Unobserve button fields
    if m.backButton <> invalid then
        m.backButton.UnObserveField("buttonSelected")
    end if
    if m.prevChapterButton <> invalid then
        m.prevChapterButton.UnObserveField("buttonSelected")
    end if
    if m.rewindButton <> invalid then
        m.rewindButton.UnObserveField("buttonSelected")
    end if
    if m.playPauseButton <> invalid then
        m.playPauseButton.UnObserveField("buttonSelected")
    end if
    if m.forwardButton <> invalid then
        m.forwardButton.UnObserveField("buttonSelected")
    end if
    if m.nextChapterButton <> invalid then
        m.nextChapterButton.UnObserveField("buttonSelected")
    end if
    if m.chapterList <> invalid then
        m.chapterList.UnObserveField("itemSelected")
    end if

    ' Unobserve top-level requestClose
    m.top.UnObserveField("requestClose")

    ' Unobserve API task
    if m.apiTask <> invalid then
        m.apiTask.UnObserveField("response")
    end if

    ' Unobserve progress task
    if m.progressTask <> invalid then
        m.progressTask.UnObserveField("response")
    end if

    ' Request close
    m.top.requestClose = true
end sub

sub SaveProgress()
    ' Skip if progress task is already running
    if m.progressTask.state = "run" then return

    if m.itemId = "" or m.itemId = invalid then return

    positionMs = 0
    if m.audioPlayer.position <> invalid then
        positionMs = Int(m.audioPlayer.position * 1000)
    end if

    m.progressTask.request = {
        op: "saveAudiobookProgress"
        audiobookId: m.itemId
        positionMs: positionMs
        currentChapterIndex: m.currentChapterIndex
    }
    if m.progressTask.state = "run" then return
    m.progressTask.control = "run"
end sub

sub OnProgressResponse(event as Object)
    resp = event.getData()

    if resp = invalid then
        print "OnProgressResponse: invalid response"
        m.progressConsecutiveFailures = m.progressConsecutiveFailures + 1
        return
    end if

    ' Handle getAudiobookProgress response
    if resp.op = "getAudiobookProgress" then
        if resp.ok and resp.data <> invalid then
            ' RT-092 [review roku__exploiter #1]: position_ms and
            ' current_chapter_index are boxed wire values. savedPositionMs is
            ' later compared `> 0` and divided by 1000 (:200), and
            ' savedChapterIndex is compared against m.chapters.Count() and used
            ' as an index (:206) - a boxed String raises on `>` (and Int()-ing a
            ' non-numeric raises). Gate the shape then store the NATIVE member
            ' directly into the field (a lift helper's boxed return would carry
            ' the wrap forward into those compares); 0 is the declared "nothing
            ' saved" shape (init at :60-61), so a malformed box degrades to
            ' no-restore rather than a crash.
            m.savedPositionMs = 0
            if IsBoxedNumber(resp.data.position_ms) then m.savedPositionMs = resp.data.position_ms
            m.savedChapterIndex = 0
            if IsBoxedNumber(resp.data.current_chapter_index) then m.savedChapterIndex = Int(resp.data.current_chapter_index)
            m.progressLoaded = true
            m.progressConsecutiveFailures = 0

            ' Start playback when both are ready
            if m.chaptersLoaded then
                StartPlayback()
            end if
        else
            ' Auth/session error (resp.data = invalid)
            print "OnProgressResponse: getAudiobookProgress auth/session error"
            m.progressLoaded = true
            m.progressConsecutiveFailures = m.progressConsecutiveFailures + 1
        end if
        return
    end if

    ' Handle saveAudiobookProgress response (3-outcome pattern)
    if resp.op = "saveAudiobookProgress" then
        if resp.ok and resp.data <> invalid then
            ' Success - do nothing, clear any warning
            m.progressConsecutiveFailures = 0
            return
        end if

        if resp.data = invalid then
            ' Auth/session error
            print "OnProgressResponse: saveAudiobookProgress auth/session error"
            m.progressConsecutiveFailures = m.progressConsecutiveFailures + 1
            return
        end if

        ' Other failure
        print "OnProgressResponse: saveAudiobookProgress failed"
        m.progressConsecutiveFailures = m.progressConsecutiveFailures + 1
        return
    end if
end sub

sub BuildChapterListContent()
    if m.chapterList = invalid then return

    content = CreateObject("roSGNode", "ContentNode")

    for each ch in m.chapters
        if ch = invalid then goto nextChapterBuild
        child = CreateObject("roSGNode", "ContentNode")
        ' RT-092 [review roku__exploiter #1]: ch.title is a boxed wire value
        ' crossing into ContentNode.Title (a String field); lift at the boundary.
        child.Title = TextOrEmpty(ch.title)
        content.appendChild(child)
        nextChapterBuild:
    end for

    m.chapterList.content = content
end sub

sub UpdateChapterLabel()
    if m.chapterLabel = invalid then return

    if m.currentChapterIndex >= 0 and m.currentChapterIndex < m.chapters.Count() then
        ch = m.chapters[m.currentChapterIndex]
        ' RT-092: ch.title crosses into a typed String .text field.
        if ch <> invalid then
            title = TextOrEmpty(ch.title)
            if title <> "" then m.chapterLabel.text = title
        end if
    end if
end sub

' ApplyXmlChrome - localize the XML chrome literals (titles/labels that
' ship as component markup) at scene init. CHECK25 in
' scripts/verify-runtime.sh requires every user-facing components/*.xml
' string to have a programmatic Translate() override path; this sub is
' that path. The XML keeps English values as the en-fallback default,
' mirroring the DetailScene precedent.
sub ApplyXmlChrome()
    n = m.top.findNode("backButton")
    if n <> invalid then n.text = Translate("common_back")
    n = m.top.findNode("prevChapterButton")
    if n <> invalid then n.text = Translate("common_prev")
    n = m.top.findNode("rewindButton")
    if n <> invalid then n.text = Translate("audiobookplayer_skip_backward")
    n = m.top.findNode("playPauseButton")
    if n <> invalid then n.text = Translate("common_play")
    n = m.top.findNode("forwardButton")
    if n <> invalid then n.text = Translate("audiobookplayer_skip_forward")
    n = m.top.findNode("nextChapterButton")
    if n <> invalid then n.text = Translate("common_next")
    n = m.top.findNode("loadingLabel")
    if n <> invalid then n.text = Translate("common_loading")
end sub
