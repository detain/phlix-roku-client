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

    ' Restore saved position if available
    if m.savedPositionMs > 0 then
        savedSeconds = m.savedPositionMs / 1000
        m.audioPlayer.seek = savedSeconds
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
    currentPos = m.audioPlayer.position
    m.audioPlayer.seek = currentPos - 30
end sub

sub OnForwardPressed()
    OnForward()
end sub

sub OnForward()
    currentPos = m.audioPlayer.position
    m.audioPlayer.seek = currentPos + 30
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
            m.audioPlayer.seek = ch.start_seconds
        end if
    end if
end sub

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
