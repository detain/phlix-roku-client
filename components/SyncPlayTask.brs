'@copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/SyncPlayTask.brs

' copyright 2026 Joe Huss
'

'
' ===========================================
' SyncPlayTask - long-lived SceneGraph Task owning the hand-rolled WebSocket
' SyncPlay connection. Socket I/O MUST be off the render thread, so the whole
' connection lives here on its own task thread running a single wait() loop on a
' SHARED roMessagePort that receives BOTH:
'   - roSocketEvent      (the roStreamSocket is readable)
'   - roSGNodeEvent      (the scene wrote m.top.command, observed into the port)
' A wait(PING_INTERVAL_MS, port) returning invalid = the periodic tick -> send a
' time_ping. Since the MJ-8 era the thread OUTLIVES a transient drop: every
' dial runs inside a bounded reconnect ladder (the rung table is shared with
' HubCommandTask in source/lib/SyncPlayProtocol.brs) and the learned group is
' re-joined behind each fresh handshake; "closed"/"error" reach the scene only
' at true terminal or an explicit leave/close.
'
' THREAD RULE: this code runs on the task thread. It may ONLY read m.top.config /
' m.top.command and WRITE m.top.event / m.top.connectionState. It must NEVER
' touch UI/parent nodes. Only assocarray/string/number cross the boundary.
'
' Transport law (claims rotated to truth by M-ROKU-22): this component rides
' roStreamSocket - PLAINTEXT TCP, no TLS - so it speaks ws:// only and never
' dials wss://. That is a BUILD limitation, not a platform one: Roku's TLS
' client socket roSecureSocket exists and a wss migration stays a deferred
' option (docs/static-checks.md, Check 46 scope note). Custody therefore rests
' on the shipped law, never on the transport being unable to do TLS: an https
' server origin is refused UPSTREAM (PlayerScene.SyncPlayWsRefusedForOrigin —
' M-ROKU-14): the account JWT must never be offered on a cleartext handshake
' behind a TLS-restored origin. Once dialled, the 101 alone proves nothing:
' every session here additionally requires the RFC6455 Sec-WebSocket-Accept
' hash to match our offered key (SyncPlayProtocol.VerifyHandshakeAccept,
' fail-closed). Built to the canonical FLAT
' syncplay_* wire (README "Wire contract") against the MERGED + shipped :8097
' SyncPlay WS worker. Server law since phlix-server 424c14d0: dual-carrier handshake, the
' two-entry ['bearer', jwt] subprotocol preferred and the legacy ?token= query
' retiring. This task offers the bearer pair via the BearerSubprotocolOffer law
' in source/lib/SyncPlayProtocol.brs (carrier flip landed at 07eef68).
'
' RE-VERIFY-BY 2027-12-23 (GHSA-style dated duty, review roku-070 / queue
' S-roku-061): the owner-ratified cleartext ws:// deferral above is a DATED
' risk record, not a permanent state. On or before that date re-verify the
' posture - the roSecureSocket wss migration decision, the https-origin
' refusal law (M-ROKU-14), and the M-ROKU-15 consent gate that keeps off-LAN
' http:// unpersisted - then either rotate the date with a fresh owner
' ratification or land the migration. A lapsed RE-VERIFY-BY with no
' re-verify is itself a finding; this line is what stops "deferred by owner"
' from rotting into "forgotten".
' ===========================================

sub Init()
    m.top.functionName = "RunSocket"
end sub

' Periodic time_ping cadence (ms). Also the wait() timeout that drives the tick.
function PingIntervalMs() as Integer
    return 4000
end function

sub RunSocket()
    cfg = m.top.config
    if cfg = invalid then
        EmitError("local.no_config")
        return
    end if

    host = ""
    port = 8097
    path = "/syncplay"
    bearerToken = ""
    if cfg.DoesExist("host") and cfg.host <> invalid then host = cfg.host
    if cfg.DoesExist("port") and cfg.port <> invalid then port = Int(cfg.port)
    if cfg.DoesExist("path") and cfg.path <> invalid then path = cfg.path
    ' The JWT rides the handshake (two-entry bearer subprotocol), NEVER the
    ' path query — estate policy WEBSOCKET_URL_QUERY_REFUSED, server law since
    ' phlix-server 424c14d0 (docs/dev/WEBSOCKET_AUTH_CARRIERS.md).
    if cfg.DoesExist("bearerToken") and cfg.bearerToken <> invalid then bearerToken = cfg.bearerToken

    if host = "" then
        EmitError("local.no_host")
        return
    end if

    ' [S-roku-063] review roku-072: the operator seam. Two OPTIONAL Storage
    ' keys (server_ws_url / ws_path) move this dial to the listener the
    ' operator actually runs; absent/invalid pins keep the parts above, so
    ' the shipped :8097 / /syncplay law is byte-unchanged. The read is a
    ' cross-thread read (the keys are written outside this task thread):
    ' ResetCachedStorage(false) at Task entry is the shipped reader form
    ' (roku-081 Storage coherence law). Grammar + fallback law: the seam
    ' section below RunSocket.
    ResetCachedStorage(false)
    dial = SyncPlayDialParts(host, port, path)
    host = dial.host
    port = dial.port
    path = dial.path

    m.proto = SyncPlayProtocol()
    m.yourId = ""
    m.lastPingT1 = 0&
    m.buffer = CreateObject("roByteArray")
    m.handshakeDone = false
    m.handshakeText = ""
    ' M-ROKU-14: set only when the upgrade got its 101 but the Sec-WebSocket-
    ' Accept proof failed — RunSocket reports that distinctly from a timeout.
    m.wsAcceptFailed = false

    SetState("connecting")

    ' Shared port: socket events AND the observed `command` field both arrive here.
    m.port = CreateObject("roMessagePort")
    m.top.ObserveField("command", m.port)

    ' MJ-6: a scene field-write BEFORE this attach produces no event and is
    ' never replayed - the first tap on a group used to be silently lost while
    ' the thread was still spawning. Funnel law: catch up on the field's
    ' current value here, drain port-queued command events in both pre-loop
    ' waits, and replay the funnel at the main-loop gate (after the handshake,
    ' so every command rides a live upgraded socket). A roSGNodeEvent carries
    ' the same AA reference the scene wrote, so BrightScript object identity on
    ' m.lastCommand dedups the write-between-attach-and-read micro-race exactly.
    m.pendingCommands = []
    m.lastCommand = invalid
    catchUp = m.top.command
    if catchUp <> invalid then m.pendingCommands.Push(catchUp)

    ' MJ-8 (review roku__asphp): the party leg must survive a transient drop.
    ' RunSocket was single-shot (one dead dial or one socket death ended the
    ' party permanently) while its sibling HubCommandTask shipped a full 5-rung
    ' ladder - the asymmetry WAS the defect. Ladder law below: every dial runs
    ' DialAndConsume; unexpected failures back off on the shared port with the
    ' SHARED rungs and re-dial, re-joining the learned group (m.replayCmd) so
    ' the scene contract stays open/closed-only.
    m.stopped = false
    m.attempt = 0
    m.needsRejoin = false
    m.replayCmd = invalid
    ' [phlix-roku-059] S-roku-35: the last transport intent (play/pause/seek)
    ' that fully left this task for the CURRENT group, remembered so the
    ' reconnect ladder can replay it behind the re-join. Invalid until the
    ' first such send; invalidated with the membership on leave/close.
    m.lastTransport = invalid
    m.missedPings = 0
    m.wasEverOpen = false
    m.dialConnectFailed = false

    ' MJ-8: the open-whenever ladder - the shape its sibling has always shipped.
    ' A dial failure or socket death backs off on the shared port and re-dials;
    ' a command that arrives mid-backoff rides the funnel (see the local
    ' BackoffAndCheckSpent), and the learned group is re-joined behind every
    ' fresh handshake. Terminal reporting is DEFERRED to exhaustion so the
    ' scene keeps its honest open/closed law (MJ-7 stop custody unchanged).
    outcome = ""
    while not m.stopped
        if m.attempt > 0 then SetState("reconnecting")
        outcome = DialAndConsume(host, port, path, bearerToken)
        if m.stopped then exit while
        if outcome = "terminal" then exit while
        if outcome = "connected" then
            ' A full session lived since the last failure: the ladder restarts
            ' from rung 1 (a hub that accepts-then-drops still spends it).
            m.attempt = 0
            m.needsRejoin = true
        end if
        if BackoffAndCheckSpent() then exit while
    end while

    if not m.stopped then
        if outcome = "terminal" then
            EmitError("local.socket_unavailable")
        else if outcome = "connected" or m.wasEverOpen then
            ' Ladder spent AFTER a live connection: the party is genuinely
            ' over - the scene's closed arm owns the chrome reset (exactly the
            ' pre-MJ-8 socket-death contract, once the retries gave up).
            SetState("closed")
            EmitEvent({ kind: "closed" })
        else if m.wsAcceptFailed then
            ' The last dial got its 101 without the accept proof landing: the
            ' honest class stays separate from a timeout (M-ROKU-14).
            EmitError("local.ws_accept_invalid")
        else if m.dialConnectFailed then
            EmitError("local.connect_failed")
        else
            EmitError("local.connect_timeout")
        end if
    end if

    Cleanup()
end sub

' ===========================================
' WS ENDPOINT SEAM (S-roku-063, review roku-072)
' ===========================================
' Two OPTIONAL Storage keys move the dial to an operator's real listener:
'   server_ws_url  "ws://" + host + optional ":port" — the SyncPlay worker
'                  authority (NO path: that is ws_path's job). Grammar twin
'                  of the estate seam (phlix-hub HUB_WS_URL ->
'                  window.__PHLIX__.wsUrl; @phlix-ui's wsUrl option).
'   ws_path        a single absolute path (leading "/", path-safe
'                  characters) the listener mounts the worker on — twin of
'                  HUB_WS_PATH / __PHLIX__.wsPath.
' Absent/blank keys keep today's literal law (:8097 / "/syncplay") byte-
' unchanged. A MALFORMED pin fails SOFT back to that law with a loud notice —
' the hub twin's posture: the dial must never die on operator hygiene, and a
' half-parsed value must never be repainted onto the wire. ADOPTION LAW: each
' leg adopts the value its parser VALIDATED, never the raw pin — whitespace
' and trailing CR/LF around a pin are normalized away before the splice, so
' no seam value ever reaches the builder carrying padding or a terminator.
' wss:// is malformed HERE (this build's transport is roStreamSocket —
' plaintext TCP, no TLS): a TLS pin is refused as grammar, NEVER silently
' downgraded to a cleartext dial of the same host; the credential-custody
' refusal law stays where M-ROKU-14 put it, upstream at the scene.
' Cleartext posture of a pin: this seam carries no consent predicate of its
' own — writing "ws://host[:port]" into server_ws_url IS the operator's
' consent to dial that authority in cleartext, the same trust model as the
' hub twin's HUB_WS_URL. The seam does not widen that consent: only the
' literal ws:// authority the operator wrote is adopted, and the scene-side
' chokes that gate the DERIVED dial (SyncPlayWsRefusedForOrigin upstream of
' PlayerScene.SyncPlayDialSpec, and the M-ROKU-15 cleartext-consent gate
' ServerUrlUsesCleartextToRemoteHost at the server_url persist site) stay
' exactly where they are — the seam relocates the target, never the trust.
' Custody law: the seam validates BEFORE the splice, and the accepted values
' still ride the ONE handshake builder — BuildHandshakeRequest's CR/LF choke
' (phlix-roku-036) remains the last line of defense exactly as it is for the
' scene-derived parts. The scene-side refusal, the hub-mode panel choke and
' the single-instantiation census (CHECK54) are all UPSTREAM of this seam
' and unchanged: the seam relocates the dial target, it never opens a second
' dial site.

' Resolve the dial parts against the operator seam. Reads the two keys
' through Storage (the caller has just invalidated this thread's cache) and
' answers { host, port, path }: each pin that parses wins its leg, anything
' absent/blank/malformed leaves that leg on the passed-in default.
' @param host String - the scene-derived host (fallback)
' @param port Integer - the scene-derived port, today always 8097 (fallback)
' @param path String - the scene-derived path, today always "/syncplay" (fallback)
' @return Object - { host: String, port: Integer, path: String }
function SyncPlayDialParts(host as String, port as Integer, path as String) as Object
    store = GetStorage()

    urlPin = store.get("server_ws_url")
    if urlPin <> invalid and urlPin <> "" then
        seam = SyncPlayParseWsAuthority(urlPin)
        if seam = invalid then
            ' Loud notice, honest fallback: the operator sees the pin did not
            ' take; the party still dials the law it has always dialed.
            print "[SyncPlay] server_ws_url pin refused (malformed for this build); dialing the derived origin"
        else
            host = seam.host
            if seam.port > 0 then port = seam.port
        end if
    end if

    pathPin = store.get("ws_path")
    if pathPin <> invalid and pathPin <> "" then
        ' Adopt the NORMALIZED pin, not the raw one: the grammar below runs
        ' against the trimmed value, so that value is the only form
        ' guaranteed choke-clean. Taking the raw pin instead let " /syncplay "
        ' ride out as a request line padded on both sides, and let a CR/LF-
        ' padded pin pass the charset check only to be refused by the
        ' handshake builder — burning the reconnect ladder on a pin that
        ' should have failed soft, loudly, right here.
        cleanPath = SyncPlayWsPathNormalized(pathPin)
        if cleanPath <> "" then
            path = cleanPath
        else
            print "[SyncPlay] ws_path pin refused (malformed); dialing " + path
        end if
    end if

    return { host: host, port: port, path: path }
end function

' Parse the seam authority: "ws://" + host + optional ":port", nothing else.
' The host runs through the canonical single-source parser (Utilities.brs
' HostOfUrl — the same choke RT-037 pins for the scene side: IPv6 bracket
' literals survive, userinfo "user@evil" is refused with ""). A lone CR or
' LF anywhere in the pin is refused up front — the same pair of bytes the
' handshake choke convicts at splice time (phlix-roku-036) — so no seam
' value ever reaches the builder carrying a header terminator. The host then
' runs its OWN charset (SyncPlayWsHostValid): the authority refusals below
' speak "/", "?", "#" and CR/LF only, which a space-bearing "host" and a
' bare (unbracketed) IPv6 literal walk straight through.
' @param wsUrl Object - the raw pin (typed Dynamic at the door: Storage
'        answers String, but a seam parser must CONVICT junk shapes, not
'        abort on them)
' @return Object - { host: String, port: Integer } with port 0 meaning "no
'         explicit port; keep the default", or invalid when the pin is
'         malformed for this seam (including any non-ws:// scheme)
function SyncPlayParseWsAuthority(wsUrl as Object) as Object
    if wsUrl = invalid then return invalid
    tp = type(wsUrl)
    if tp <> "String" and tp <> "roString" then return invalid
    v = LCase(wsUrl.Trim())
    if v = "" then return invalid
    if Instr(1, v, Chr(13)) > 0 or Instr(1, v, Chr(10)) > 0 then return invalid
    ' ws:// only, and the check is PREFIX-shaped so "wss://…" (whose first
    ' five bytes are "wss:/") cannot sneak through a sloppy compare: a TLS
    ' pin is refused as grammar, never downgraded.
    if Left(v, 5) <> "ws://" then return invalid
    authority = Mid(v, 6)
    if authority = "" then return invalid
    ' No path/query/fragment may ride the authority leg.
    if Instr(1, authority, "/") > 0 then return invalid
    if Instr(1, authority, "?") > 0 then return invalid
    if Instr(1, authority, "#") > 0 then return invalid

    host = HostOfUrl(v)
    if host = "" then return invalid
    ' The host leg is adopted verbatim by the resolver, so it is refused here
    ' rather than repaired: "ws://a b:9001" (a space inside a Host header is
    ' malformed HTTP no listener takes) and "ws://::1:9001" (HostOfUrl hands
    ' back the whole blob for a multi-colon authority, so the pin would dial
    ' a nonsense name while silently keeping the default port).
    if not SyncPlayWsHostValid(host) then return invalid

    ' HostOfUrl answers the authority MINUS the port, bracket literals
    ' included ("[::1]"), so whatever trails it is either empty or ":port".
    rest = Mid(authority, Len(host) + 1)
    port = 0
    if rest <> "" then
        if Left(rest, 1) <> ":" then return invalid
        portText = Mid(rest, 2)
        if portText = "" then return invalid
        for i = 1 to Len(portText)
            c = Mid(portText, i, 1)
            if c < "0" or c > "9" then return invalid
        end for
        port = Val(portText)
        if port < 1 or port > 65535 then return invalid
    end if
    return { host: host, port: port }
end function

' Seam grammar for the authority host: the hub twin's charset (letters,
' digits, "." "_" "-") — the set HUB_WS_URL validates with — plus the one
' shape that twin never needs and this client does: a BRACKETED IPv6 literal
' ("[::1]"), whose body may carry hex digits, ":" and "." (the embedded-IPv4
' form). Everything else is refused as grammar, which is also how a bare
' IPv6 ("::1:9001") is refused: it is not bracketed, so the colons fall
' outside the charset instead of being guessed at. Bracket characters inside
' a non-bracketed host are refused too (the charset convicts them).
' @param host Object - the host the parser extracted (Dynamic at the door:
'        convict junk shapes, never abort on them)
' @return Boolean
function SyncPlayWsHostValid(host as Object) as Boolean
    if host = invalid then return false
    tp = type(host)
    if tp <> "String" and tp <> "roString" then return false
    h = host
    if Len(h) = 0 then return false
    if Left(h, 1) = "[" then
        ' "[" must be answered by a trailing "]" with a real body between:
        ' "[" / "[]" / "[::1" are all shapes no address is.
        if Len(h) < 4 then return false
        if Right(h, 1) <> "]" then return false
        body = Mid(h, 2, Len(h) - 2)
        for i = 1 to Len(body)
            c = Mid(body, i, 1)
            ok = (c >= "0" and c <= "9") or (c >= "a" and c <= "f") or (c >= "A" and c <= "F") or c = ":" or c = "."
            if not ok then return false
        end for
        return true
    end if
    for i = 1 to Len(h)
        c = Mid(h, i, 1)
        ok = (c >= "A" and c <= "Z") or (c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c = "." or c = "_" or c = "-"
        if not ok then return false
    end for
    return true
end function

' Normalized adoption value for ws_path: the pin with surrounding whitespace
' trimmed, run through the grammar, and handed BACK — so the caller splices
' the exact string that was validated instead of repainting the raw pin
' (SyncPlayDialParts). "" means refused; a valid path is never empty (the
' grammar minimum is 2 bytes), so the sentinel cannot collide with a value.
' @param wsPath Object - the raw pin (Dynamic at the door, convict-not-abort)
' @return String - the validated, trimmed path, or "" when the pin is refused
function SyncPlayWsPathNormalized(wsPath as Object) as String
    if wsPath = invalid then return ""
    tp = type(wsPath)
    if tp <> "String" and tp <> "roString" then return ""
    v = wsPath.Trim()
    if Len(v) < 2 then return ""
    if Left(v, 1) <> "/" then return ""
    if Len(v) > 200 then return ""
    for i = 1 to Len(v)
        c = Mid(v, i, 1)
        ok = (c >= "A" and c <= "Z") or (c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c = "." or c = "_" or c = "~" or c = "/" or c = "-"
        if not ok then return ""
    end for
    return v
end function

' The Boolean door over SyncPlayWsPathNormalized, kept because a grammar
' refusal reads as a predicate: it answers true for exactly the pins the
' normalizer hands a value back for, so the two can never disagree.
' A single absolute path — leading "/", at least one character past it, and
' only path-safe bytes (letters, digits, and "._~/-"). Same charset the hub
' twin validates (HUB_WS_PATH), and the range-compare idiom is the repo's own
' IsCanonicalPasswordHash/IsHex40 shape: the ranges are ASCII-ordered, so the
' compares ARE the test — identically on brs and firmware. CR/LF, spaces, "?"
' and "#" all fall outside the charset, so the NORMALIZED value a pin yields
' can never splice a header or a query — the promise the resolver keeps by
' adopting that value, never the raw pin. Bounded at 200 chars: a mount point
' is short by nature; anything longer is a payload, not a path.
' @param wsPath Object - the raw pin (Dynamic at the door, convict-not-abort)
' @return Boolean
function SyncPlayWsPathValid(wsPath as Object) as Boolean
    return SyncPlayWsPathNormalized(wsPath) <> ""
end function

' MJ-8: ONE dial lifecycle - socket (with OS keepalive), WS handshake, the
' post-handshake group re-join and funnel replay, then the consume loop.
' Returns:
'   "terminal"   no socket object at all (device class - honest terminal)
'   "dial"       connect or handshake failed (the ladder decides)
'   "connected"  a session lived and ended (re-dial must re-join the group)
function DialAndConsume(host as String, port as Integer, path as String, bearerToken as String) as String
    m.sock = CreateObject("roStreamSocket")
    if m.sock = invalid then return "terminal"
    m.sock.SetMessagePort(m.port)
    ' MJ-8 (review roku__asphp): OS-level keepalive probes were NEVER called
    ' on this socket - a black-holed route (packets vanish without RST) then
    ' hangs TCP-side; the pong watchdog below is the application-side partner.
    m.sock.SetKeepAlive(true)
    addr = CreateObject("roSocketAddress")
    addr.SetHostName(host)
    addr.SetPort(port)
    m.sock.SetSendToAddress(addr)
    m.sock.NotifyReadable(true)
    m.sock.NotifyWritable(true)
    ' Fresh dial, fresh framing state: the old buffer may hold half a frame
    ' from the dead connection (stale bytes would desync the new one), and
    ' the tick must not ping before THIS handshake completes.
    m.handshakeDone = false
    m.buffer = CreateObject("roByteArray")
    m.missedPings = 0
    ' MJ-12: a fresh dial's byte stream starts unfragmented.
    m.proto.fragOpcode = invalid
    m.proto.fragBytes = invalid
    m.dialConnectFailed = false
    if not m.sock.Connect() then
        m.dialConnectFailed = true
        m.sock.Close()
        m.sock = invalid
        return "dial"
    end if
    if not WaitForConnect(host, port, path, bearerToken) then
        m.sock.Close()
        m.sock = invalid
        return "dial"
    end if

    ' MJ-8: a re-dial RE-JOINS before anything else rides the new socket -
    ' group membership is per-connection on the server, so the party chrome
    ' and MJ-9's anchor adoption (through the fresh "open" event below) resume
    ' exactly as if the member had joined again. A failed re-join send leaves
    ' m.needsRejoin armed; the fresh socket will die fast and re-ladder.
    if m.replayCmd <> invalid and m.needsRejoin then
        m.yourId = ""
        if SendMessage(m.replayCmd.type, m.replayCmd.payload) then
            m.needsRejoin = false
            ' [phlix-roku-059] S-roku-35: the re-join restores MEMBERSHIP, but
            ' the transport intent the scene declared around the drop died with
            ' the old socket's write — the group then waited on stale state.
            ' Re-queue the remembered intent behind the join so the funnel drain
            ' below re-sends it (fresh server_time stamped at send time); a
            ' fresher scene command already queued supersedes it inside the seam.
            MaybeQueueTransportReplay()
        end if
    end if

    SetState("open")
    EmitEvent({ kind: "open" })
    m.wasEverOpen = true
    ' Prime the time-sync with an immediate ping.
    SendTimePing()

    ' MJ-6: replay the funnel in scene order now that the socket is upgraded.
    running = true
    while m.pendingCommands.Count() > 0 and running
        rc = m.pendingCommands.Shift()
        if rc <> m.lastCommand then
            m.lastCommand = rc
            if not HandleCommand(rc) then running = false
        end if
    end while

    ' Main loop: tick (time_ping) on timeout, else dispatch socket/command events.
    while running
        msg = wait(PingIntervalMs(), m.port)

        if msg = invalid then
            ' Periodic tick: send a time_ping (only once the handshake completed).
            if m.handshakeDone then
                if m.missedPings >= 3 then
                    ' MJ-8 pong watchdog: three consecutive ticks with no
                    ' syncplay_time_pong means the route is black-holed. Drop
                    ' the socket into the ladder instead of pinging into the
                    ' void for the TCP-retransmit horizon (review finding).
                    running = false
                else if not SendTimePing() then
                    ' MN-11: a send shortfall = a desynced stream. Same drop.
                    running = false
                end if
            end if
        else if type(msg) = "roSocketEvent" then
            if not HandleSocketEvent() then running = false
        else if type(msg) = "roSGNodeEvent" then
            if msg.getField() = "command" then
                ' MJ-6: identity dedup - the same write may have reached us
                ' through the catch-up read or a pre-loop drain already.
                cd = msg.getData()
                if cd <> m.lastCommand then
                    m.lastCommand = cd
                    if not HandleCommand(cd) then running = false
                end if
            end if
        end if
    end while
    return "connected"
end function

' Count one failure on the reconnect ladder, wait the SHARED rung on the
' shared port, and report whether the ladder is spent. Unlike the hub
' consumer's sibling, a command event arriving DURING the wait joins the
' MJ-6 funnel instead of executing immediately: the socket is down, and
' HandleCommand would consume the write into a dead SendMessage.
' @return Boolean - true when the RunSocket loop must stop
function BackoffAndCheckSpent() as Boolean
    if m.stopped then return true
    m.attempt = m.attempt + 1
    if m.attempt > SyncPlayMaxAttempts() then
        return true
    end if
    ev = wait(SyncPlayBackoffMs(m.attempt - 1), m.port)
    ' MJ-6 funnel law, third window (nested shape on purpose: Check 79
    ' counts the two PRE-LOOP drain arms by their single-line form).
    if type(ev) = "roSGNodeEvent" then
        if ev.GetField() = "command" then
            bc = ev.GetData()
            if bc <> invalid then m.pendingCommands.Push(bc)
        end if
    end if
    return m.stopped
end function

' Block (bounded) until the socket reports connected, then send the WS upgrade
' request and read until "\r\n\r\n", validating the 101 response AND the
' RFC6455 Sec-WebSocket-Accept proof (fail-closed; m.wsAcceptFailed tells the
' two classes apart for the caller). Returns true on a verified upgrade.
' Runs on EVERY ladder dial (the consume loop lives behind it in
' DialAndConsume - MJ-8 era).
' `bearerToken` is the JWT for the two-entry bearer subprotocol carrier
' ("Sec-WebSocket-Protocol: bearer, <jwt>" — :8097 server law since phlix-server
' 424c14d0); "" sends no offer (the dial then fails server-side unauthenticated,
' exactly as an empty ?token= did under the retired query carrier).
function WaitForConnect(host as String, port as Integer, path as String, bearerToken as String) as Boolean
    ' Fresh handshake attempt: the accept-proof flag speaks only for THIS dial.
    m.wsAcceptFailed = false
    ' Up to ~10s for the TCP connect to complete.
    deadline = 0
    while deadline < 100
        if m.sock.IsConnected() then exit while
        ' Drain any writable/readable notification; ignore - we only poll.
        ev = wait(100, m.port)
        if type(ev) = "roSGNodeEvent" and ev.GetField() = "command" then
            ' MJ-6: a command queued during the connect poll belongs to this
            ' session - funnel it for the post-handshake replay instead of
            ' discarding it. (The old 'the scene only sends commands after
            ' open' prose was false: the first tap IS this exact window.)
            dc = ev.GetData()
            if dc <> invalid then m.pendingCommands.Push(dc)
        end if
        deadline = deadline + 1
    end while

    if not m.sock.IsConnected() then return false

    ' The socket is connected: stop writable notifications so the loop is not woken
    ' for would-block writes; keep readable on for the handshake + frame reads.
    m.sock.NotifyWritable(false)

    ' Send the upgrade request. The JWT rides the two-entry bearer subprotocol
    ' offer header when present (SyncPlayProtocol.BearerSubprotocolOffer); an
    ' empty token sends no offer (illegal empty protocol-id) and the handshake
    ' then fails unauthenticated server-side.
    keyB64 = m.proto.NewWebSocketKey()
    ' M-ROKU-11: the channel version rides EVERY server dial, the raw RFC6455
    ' handshake included (extraHeaders is the sanctioned carrier - see
    ' SyncPlayProtocol.BuildHandshakeRequest). Firmware-derived via
    ' ProtocolChannelVersion (the roAppInfo.GetVersion() leaf this scope
    ' already includes - AppContext is deliberately NOT in task scope);
    ' unknown request headers are inert for the :8097 worker (it reads the
    ' specific fields it knows). CHECK44 R2 pins this site.
    extraHeaders = { "X-Phlix-Client-Version": ProtocolChannelVersion() }
    offer = m.proto.BearerSubprotocolOffer(bearerToken)
    if offer <> "" then
        extraHeaders.AddReplace("Sec-WebSocket-Protocol", offer)
    end if
    req = m.proto.BuildHandshakeRequest(host, port, path, keyB64, extraHeaders)
    ' [phlix-roku-036] typed refusal: a dial field carried CR/LF — send
    ' NOTHING on the wire; the ladder treats this as a dial failure.
    if req = invalid then return false
    sent = m.sock.SendStr(req)
    ' MJ-8/MN-11: a SHORT write desyncs the server-side parser exactly like
    ' a negative one (the upgrade request is one atomic message) - refuse
    ' the dial; the ladder re-sends it whole on a fresh socket.
    if sent < 0 or sent < req.Len() then return false

    ' Read the HTTP response into a BYTE accumulator and locate the "\r\n\r\n"
    ' header terminator BY BYTES (0x0D 0x0A 0x0D 0x0A). The 101 response and the
    ' first WS frame can arrive in the SAME TCP segment, and a frame byte >=0x80
    ' would be mangled if round-tripped through an ASCII String - so we validate
    ' the header (ASCII) on its byte slice and append the BYTE remainder directly
    ' to the frame accumulator (never through a String).
    headerBytes = CreateObject("roByteArray")
    termIdx = -1
    tries = 0
    while tries < 100
        ev = wait(100, m.port)
        if type(ev) = "roSocketEvent" then
            chunk = CreateObject("roByteArray")
            n = m.sock.Receive(chunk, 0, 4096)
            if n > 0 then
                headerBytes.Append(chunk)
                ' [minors W-min95 M-ROKU-24, review roku__exploiter m3] a peer
                ' that drip-feeds without ever sending "\r\n\r\n" used to inflate
                ' this accumulator for the whole tries budget (~400KB). No
                ' honest 101 response exceeds the canonical header cap; refuse
                ' the dial beyond it instead of waiting the loop out.
                if headerBytes.Count() > m.proto.MaxHandshakeHeaderBytes then return false
                termIdx = FindHeaderTerminator(headerBytes)
                if termIdx >= 0 then exit while
            else if n = 0 then
                ' Peer closed during handshake.
                return false
            end if
        else if type(ev) = "roSGNodeEvent" and ev.GetField() = "command" then
            ' MJ-6: same funnel law while reading the 101 header.
            hc = ev.GetData()
            if hc <> invalid then m.pendingCommands.Push(hc)
        end if
        tries = tries + 1
    end while

    if termIdx < 0 then return false

    ' Header portion = bytes [0 .. termIdx+3] (the 4 terminator bytes inclusive);
    ' header is ASCII so ToAsciiString of just the header slice is safe.
    ' A bearer-offering handshake is answered with a `Sec-WebSocket-Protocol:
    ' bearer` echo line (phlix-server 424c14d0): HandshakeAccepted inspects only
    ' the status line and the byte-scan above keys off \r\n\r\n, so the echo is
    ' parsed and tolerated by design — never tighten this to exact-header
    ' matching without re-proving the echo path.
    headerText = HeaderSliceToString(headerBytes, termIdx + 4)
    if not m.proto.HandshakeAccepted(headerText) then return false

    ' M-ROKU-14 (review roku__exploiter M3): the 101 says a server answered;
    ' ONLY the accept hash says it saw OUR key. Fail-closed — an absent
    ' header, a non-computable expectation, or any mismatch refuses the dial
    ' before a single frame byte is treated as session traffic.
    if not m.proto.VerifyHandshakeAccept(headerText, keyB64) then
        m.wsAcceptFailed = true
        return false
    end if

    ' Byte remainder = everything AFTER the 4 terminator bytes -> the first WS
    ' frame bytes. Append raw to the frame accumulator (no String round-trip).
    AppendRemainderBytes(headerBytes, termIdx + 4)

    m.handshakeDone = true
    ' MJ-8: the open trio lives in DialAndConsume now - the group re-join
    ' must land behind the fresh handshake BEFORE the scene sees "open".
    return true
end function

' Locate the first "\r\n\r\n" (0x0D 0x0A 0x0D 0x0A) in a byte accumulator. Returns
' the index of the FIRST terminator byte (0x0D), or -1 if not yet present.
function FindHeaderTerminator(ba as Object) as Integer
    if ba = invalid then return -1
    total = ba.Count()
    if total < 4 then return -1
    i = 0
    last = total - 4
    while i <= last
        if ba[i] = 13 and ba[i + 1] = 10 and ba[i + 2] = 13 and ba[i + 3] = 10 then
            return i
        end if
        i = i + 1
    end while
    return -1
end function

' ASCII-decode the first `count` bytes of a byte accumulator (the HTTP header is
' ASCII, so this is safe; we never decode frame payload bytes this way).
function HeaderSliceToString(ba as Object, count as Integer) as String
    slice = CreateObject("roByteArray")
    i = 0
    while i < count and i < ba.Count()
        slice.Push(ba[i])
        i = i + 1
    end while
    return slice.ToAsciiString()
end function

' Append the byte remainder (everything from `startIdx` to the end) of the
' handshake accumulator DIRECTLY to the frame accumulator m.buffer - the first WS
' frame bytes, never round-tripped through a String.
sub AppendRemainderBytes(ba as Object, startIdx as Integer)
    total = ba.Count()
    i = startIdx
    while i < total
        m.buffer.Push(ba[i])
        i = i + 1
    end while
end sub

' Read EVERY available byte of one socket event, parse complete frames, route
' each. Returns false when the connection should close (server close frame,
' peer death, a rejected declared length, or a residual-cap breach). Returns
' true otherwise.
'
' [finding roku-025 / S-roku-022] ONE roSocketEvent can cover a burst larger
' than a single Receive: the old body read exactly one 4096-byte chunk per
' event and returned, and the rest of the burst sat in the socket buffer with
' no guarantee of a follow-up event — a frame split across the chunk boundary
' stalled as a permanent partial read (party traffic behind any busy relay
' died silently mid-frame). Cure: adopt the documented drain pattern
' DiscoveryTask.brs:169-181 already ships — IsReadable() is the non-blocking
' probe so Receive never stalls the thread, and the read stops at would-block
' (an empty drain ends the loop, no spin).
'
' MN-14 batching law intact: the whole drain is ONE recv pass — every frame
' decoded across chunks is collected and exactly ONE scene event field write
' lands at the end of the pass, and on every death path what already decoded
' ships before the drop.
function HandleSocketEvent() as Boolean
    ' A drained burst can yield MULTIPLE complete frames across MULTIPLE
    ' Receives. Rapid same-field writes to m.top.event can coalesce under
    ' SceneGraph, so collect ALL scene events from this pass and emit ONE
    ' batch field write at the end. Control-frame responses (pong) and
    ' connectionState writes stay direct.
    pending = []
    closed = false

    while m.sock.IsReadable()
        chunk = CreateObject("roByteArray")
        n = m.sock.Receive(chunk, 0, 4096)
        if n < 0 then
            ' Would-block / transient - the burst is drained. Nothing read is
            ' nothing lost; the connection stays up (the old single-read
            ' posture for a negative receive).
            exit while
        else if n = 0 then
            ' Peer closed. MJ-8: the LADDER decides terminality - a death
            ' mid-session backs off and re-dials; "closed" reaches the scene
            ' only at exhaustion, so a transient drop never resets the party
            ' chrome. MN-14: what already decoded ships before the death.
            FlushBatchedEvents(pending)
            return false
        end if

        m.buffer.Append(chunk)

        res = m.proto.ParseFrames(m.buffer)
        ' [W-min93 M-ROKU-16 (part)] ParseFrames rejects declared lengths it cannot
        ' safely consume (negative-overflow / beyond-sane-max classes, review
        ' roku__crossfe m8) - and since phlix-roku-005 also fragmented-control
        ' (FIN=0 opcode >= 8) protocol errors, reported under the same key.
        ' A rejection means the peer is desynced or hostile:
        ' drop the socket; the reconnect ladder (MJ-8 era) re-dials from a fresh
        ' handshake, and the scene's closed-arm chrome fires only at exhaustion.
        if res.rejectedOversize = true then
            ' MJ-8: desynced/hostile stream - drop into the ladder.
            FlushBatchedEvents(pending)
            return false
        end if
        if res.consumed > 0 then
            m.buffer = m.proto.RemainderBuffer(m.buffer, res.consumed)
        end if
        ' [minors W-min95 M-ROKU-39, review roku__secnet m3] a peer that declares an
        ' honest-looking frame then slow-drips it (or dribbles fewer bytes than a
        ' full 126/127 extended header, which ParseFrames cannot even reject yet)
        ' grew this accumulator WITHOUT bound between receives — ParseFrames bounds
        ' declared lengths, not arrival volume. The post-consumption residual of an
        ' honest stream is one incomplete frame (<= MaxFrameBytes + 14-byte header)
        ' plus at most one already-sent follow-on chunk; anything beyond that cap
        ' can never complete legitimately, so drop the socket; the ladder
        ' re-dials (MJ-8) and the scene sees "closed" only at exhaustion.
        ' S-roku-022: the drain makes per-event arrival volume real, so the
        ' cap is re-checked after every drained chunk, not once per event.
        if m.buffer.Count() > m.proto.MaxFrameBytes + 4096 + 64 then
            FlushBatchedEvents(pending)
            return false
        end if

        for each frame in res.frames
            op = frame.opcode
            if op = m.proto.OP_CLOSE then
                closed = true
                exit for
            else if op = m.proto.OP_PING then
                ' Echo the payload bytes in a pong (direct, not batched).
                ' MN-11: a short pong write desyncs the stream - drop to the
                ' ladder, and MN-14: ship what already decoded first.
                pong = m.proto.BuildPongFrame(frame.payloadBytes)
                sent = m.sock.Send(pong, 0, pong.Count())
                if sent < pong.Count() then
                    FlushBatchedEvents(pending)
                    return false
                end if
            else if op = m.proto.OP_PONG then
                ' Ignore unsolicited pongs.
            else if op = m.proto.OP_TEXT then
                ' [S-roku-36] the raw frame bytes ride along (invalid-tolerant):
                ' the chat leg carries them untouched as messageBytes for UTF-8
                ' custody per [phlix-roku-066]; every other arm ignores them.
                one = BuildSceneEvent(frame.payload, frame.payloadBytes)
                if one <> invalid then pending.Push(one)
            end if
        end for

        if closed then exit while
    end while

    ' Flush collected events as a single batch (the scene loops .items).
    FlushBatchedEvents(pending)

    if closed then
        ' MJ-8: the server said goodbye - the ladder re-dials (a
        ' rolling restart is exactly this frame); "closed" fires at exhaustion.
        return false
    end if

    return true
end function

' MN-14 coalescing sink (S-roku-022): every scene event decoded across ONE
' recv pass — since the drain, that pass may span several readable chunks —
' rides a single m.top.event write: direct when there is one event, the
' {kind:"batch"} envelope when there are several, nothing when there are
' none. Callers run it at the end of the pass and on every death path, so a
' mid-drain drop never strands already-decoded party traffic.
sub FlushBatchedEvents(events as Object)
    if events.Count() = 1 then
        EmitEvent(events[0])
    else if events.Count() > 1 then
        EmitEvent({ kind: "batch", items: events })
    end if
end sub

' Decode one text frame and BUILD the corresponding scene-event assoc (returned to
' the caller, which batches all events from one ParseFrames pass into a single
' field write). Returns invalid for an undecodable / unhandled frame. Side effects
' that must happen at decode time (TimeSync.AddPong, learning our member id) run
' here. [S-roku-36] gains an optional second formal: the UNTOUCHED frame bytes
' (frame.payloadBytes, or invalid), carried so the chat leg can hand a device
' consumer UTF-8 custody per [phlix-roku-066]; every other arm ignores it.
function BuildSceneEvent(jsonText as String, wireBytes as Object) as Object
    msg = m.proto.Decode(jsonText)
    if msg = invalid then return invalid
    if not msg.DoesExist("type") then return invalid
    t = msg.type
    if type(t) <> "String" and type(t) <> "roString" then return invalid

    if t = "syncplay_time_pong" then
        ' t1 echoed client_time, t2 server_time (server receive). t4 = NowMs().
        ' MJ-15: t1 is OUR monotonic stamp echoed verbatim; t4 rides the same
        ' base, so rtt = t4 - t1 cannot be forged by an NTP step mid-flight.
        ' [phlix-roku-024] S-roku-006: t2 is a STAMP, not a position — it is
        ' read through the epoch trust windows (SPEC §4.5: the pong's
        ' server_time is epoch MILLISECONDS on both carriers) and an unsane
        ' one never reaches the sampler. The old `ReadLong(..., 0&)` handed a
        ' missing/zero server_time straight to AddPong, where offset = t2 - t1
        ' + rtt/2 stored -t1-scale garbage that then rode the weighted mean,
        ' the variance gate and every adjusted_ms for the whole rolling
        ' window; a seconds-scaled stamp passed the same way and teleported
        ' the group clock ~1000x. The sampler refuses both shapes at its own
        ' door now (AddPong), so this arm's flag is the announcement, not the
        ' only defence.
        t1 = ReadLong(msg, "client_time", m.lastPingT1)
        t2Reported = ReadStampReported(msg, "server_time", 0&)
        pongSane = (not t2Reported.degraded)
        if pongSane then
            m.proto.AddPong(t1, t2Reported.value, m.proto.NowMonoMs())
        else
            print "SyncPlay warning: time_pong carries no sane server_time - the offset sampler skipped this sample [phlix-roku-024]"
        end if
        ' MJ-8: the route answered - the pong watchdog restarts.
        m.missedPings = 0
        return { kind: "timesync", offset: m.proto.GetOffset(), stable: m.proto.IsStable(), clock_fallback: not pongSane }

    else if t = "syncplay_group_state" then
        yourId = ""
        if msg.DoesExist("your_id") and msg.your_id <> invalid then yourId = StringifyId(msg.your_id)
        m.yourId = yourId
        group = invalid
        if msg.DoesExist("group") and type(msg.group) = "roAssociativeArray" then group = msg.group
        ' MJ-8: upgrade the ladder's re-join payload to THIS server-learned
        ' group id the moment it arrives (a create must come back as a join;
        ' the group is only reachable by id on the next connection).
        if group <> invalid and m.replayCmd <> invalid then
            gid = ""
            if group.DoesExist("group_id") and group.group_id <> invalid then gid = StringifyId(group.group_id)
            if gid <> "" then
                replayPayload = { group_id: gid }
                AddMemberName(replayPayload)
                m.replayCmd = { type: "syncplay_group_join", payload: replayPayload }
            end if
        end if
        return { kind: "group_state", group: group, your_id: yourId }

    else if t = "syncplay_playback_play" or t = "syncplay_playback_pause" or t = "syncplay_playback_seek" then
        memberId = ""
        if msg.DoesExist("member_id") and msg.member_id <> invalid then memberId = StringifyId(msg.member_id)
        positionMs = ReadLong(msg, "position", 0&)
        toMs = ReadLong(msg, "to_position", 0&)
        ' [phlix-roku-061] S-roku-35: SPEC §4 - the server echoes server_time
        ' verbatim (or stamps its own), so a playback frame arriving WITHOUT a
        ' usable one is non-conformant (a relay in the middle, e.g.), and the
        ' drift math silently degrades to the LOCAL wall clock. Announce it
        ' (content-free, MN-22 family) and flag the event at the node boundary
        ' instead of letting the substitution hide.
        ' [phlix-roku-038] S-roku-006: the STAMP reader, not the position one.
        ' The dial path (SyncPlayProtocol.SpecSceneEvent) already ran this
        ' field through the epoch trust windows; these three arms passed the
        ' raw stamped value, so a seconds-scale server_time landed ~1000x
        ' small and every group correction computed against a bogus 'now'.
        serverStamp = ReadStampReported(msg, "server_time", NowMs())
        serverTimeMs = serverStamp.value
        if serverStamp.degraded then
            print "SyncPlay warning: playback frame carries no usable server_time - drift math rides local wall clock [phlix-roku-061]"
        end if

        ' Precompute the drift-corrected position so the scene can apply directly.
        ' For a seek the authoritative target is to_position; for play/pause it is
        ' position. We adjust the relevant one.
        basePos = positionMs
        if t = "syncplay_playback_seek" then basePos = toMs
        adjusted# = m.proto.GetAdjustedPositionMs(basePos, serverTimeMs)

        return {
            kind: "playback"
            type: t
            member_id: memberId
            position_ms: positionMs
            to_ms: toMs
            server_time_ms: serverTimeMs
            adjusted_ms: adjusted#
            ' [phlix-roku-061]: the degradation is announced at the node
            ' boundary too (the scene reads known fields only; the extra key
            ' is inert for consumers that ignore it).
            clock_fallback: serverStamp.degraded
        }

    else if t = "syncplay_info" then
        ev = { kind: "info", message: ReadStr(msg, "message", "") }
        if msg.DoesExist("member_id") and msg.member_id <> invalid then ev.member_id = StringifyId(msg.member_id)
        if msg.DoesExist("member_name") and msg.member_name <> invalid then ev.member_name = ReadStr(msg, "member_name", "")
        return ev

    else if t = "syncplay_host_elect" then
        electedId = ""
        if msg.DoesExist("elected_id") and msg.elected_id <> invalid then electedId = StringifyId(msg.elected_id)
        return { kind: "host_elect", elected_id: electedId }

    else if m.proto.IsSpecInboundType(t) then
        ' [S-roku-36] 2026-12-04 SPEC §3 decoder passthrough ([phlix-roku-040]):
        ' the four server->group broadcasts get their scene events built in
        ' the protocol (pure, headless-testable builders); this arm wires the
        ' task-side custody the SPEC demands.
        ev = m.proto.SpecSceneEvent(msg)
        if ev <> invalid then
            if ev.kind = "playback_sync" then
                ' Scene-side drift math, mirroring the play/pause/seek arms.
                ev.adjusted_ms = m.proto.GetAdjustedPositionMs(ev.position_ms, ev.server_time_ms)
            end if
            if ev.kind = "chat" and wireBytes <> invalid then
                ' [phlix-roku-066] UTF-8 custody: the untouched frame bytes
                ' ride along for the device consumer; the ASCII-decoded
                ' message stays the fallback and the frame-path ToUTF8String
                ' swap remains gated on the S-34 device probe.
                ev.messageBytes = wireBytes
            end if
            return ev
        end if

    else if t = "syncplay_error" then
        ' SP2 emits error_code; read it for logging, fall back to code.
        codeStr = ""
        if msg.DoesExist("error_code") and msg.error_code <> invalid then
            codeStr = StringifyId(msg.error_code)
        else if msg.DoesExist("code") and msg.code <> invalid then
            codeStr = StringifyId(msg.code)
        end if
        ' MN-22: only the bounded code alphabet may reach the log;
        ' message-sized wire text gets a count, never content.
        if IsErrorCodeToken(codeStr) then
            print "SyncPlay error_code: " + codeStr
        else
            print "SyncPlay error_code: <wire text " + Str(Len(codeStr)).Trim() + " chars suppressed>"
        end if
        ' W5 error-code-first: a recognized code resolves to the localized catalog
        ' line; the server message is only the debug fallback for unknown codes.
        ' Utilities.brs is in this component's script closure (SyncPlayTask.xml).
        localized = LocalizeSyncPlayError(codeStr, ReadStr(msg, "message", ""))
        ' M-ROKU-20: even the unknown-code fallback rides the catalog - the
        ' party banner is user-visible UI copy, not a debug line.
        if localized = "" then localized = Translate("player_party_error_fallback")
        return { kind: "error", message: localized }
    end if

    ' [S-roku-36] 2026-12-04 [phlix-roku-040] decision record: the SPEC §3
    ' inbound set (chat/typing/playback_queue/playback_sync) is dispatched
    ' above. Reaching here for syncplay_member_joined / member_left /
    ' position_report is CORRECT, not an omission: those names are §7
    ' client-side inventions and are not wire types (§6 member events ride
    ' syncplay_info, roster truth rides syncplay_group_state diffs, position
    ' cadence rides syncplay_playback_sync). syncplay_host_transfer is
    ' client->server only, so an inbound frame using it is off-spec. The
    ' silent drop below is the conformant decision.
    return invalid
end function

' Handle a scene->task command. Returns false when the loop should exit (close).
function HandleCommand(cmd as Object) as Boolean
    if cmd = invalid then return true
    if not cmd.DoesExist("kind") then return true
    kind = cmd.kind

    if kind = "create" then
        groupName = ""
        if cmd.DoesExist("group_name") and cmd.group_name <> invalid then groupName = cmd.group_name
        payload = { group_name: groupName }
        AddMemberName(payload)
        ' MJ-8: remember the join recipe the ladder must replay (the
        ' group_state arm upgrades a create to the learned id).
        m.replayCmd = { type: "syncplay_group_create", payload: payload }
        if not SendMessage("syncplay_group_create", payload) then return false

    else if kind = "join" then
        groupId = ""
        if cmd.DoesExist("group_id") and cmd.group_id <> invalid then groupId = StringifyId(cmd.group_id)
        payload = { group_id: groupId }
        AddMemberName(payload)
        ' MJ-2: a password-protected join presents the SPEC §4 digest, never
        ' the gate string itself (the plaintext never rides this socket). The
        ' scene computed it; a present-but-malformed carry is DROPPED here -
        ' the server refuses non-canonical shapes outright (fail-closed twice).
        if cmd.DoesExist("password_hash") and type(cmd.password_hash) = "roString" then
            if IsCanonicalPasswordHash(cmd.password_hash) then
                payload.password_hash = cmd.password_hash
            end if
        end if
        ' MJ-8: the ladder replays exactly this join after a re-dial.
        m.replayCmd = { type: "syncplay_group_join", payload: payload }
        if not SendMessage("syncplay_group_join", payload) then return false

    else if kind = "leave" then
        ' MJ-7/MJ-8: the goodbye is best-effort, the STOP is authoritative -
        ' m.stopped keeps the reconnect ladder from re-joining a left group.
        m.replayCmd = invalid
        ' [phlix-roku-059]: a left group must never receive a post-reconnect
        ' transport echo - the remembered intent dies with the membership.
        m.lastTransport = invalid
        m.stopped = true
        SendMessage("syncplay_group_leave", { group_id: GroupIdOf(cmd), member_id: m.yourId })
        SendCloseAndDie()
        return false

    else if kind = "play" then
        posMs = 0&
        if cmd.DoesExist("position_ms") and cmd.position_ms <> invalid then posMs = cmd.position_ms
        if not SendMessage("syncplay_playback_play", { group_id: GroupIdOf(cmd), member_id: m.yourId, position: posMs, server_time: NowMs() }) then return false
        ' [phlix-roku-059]: remember the DECLARED intent, stored as a copy in
        ' scene-command shape so the ladder replays it through this same arm
        ' (short writes return false above and spend nothing - an intent that
        ' never fully left the task is not a committed group decision).
        m.lastTransport = { kind: "play", group_id: GroupIdOf(cmd), position_ms: posMs }

    else if kind = "pause" then
        posMs = 0&
        if cmd.DoesExist("position_ms") and cmd.position_ms <> invalid then posMs = cmd.position_ms
        if not SendMessage("syncplay_playback_pause", { group_id: GroupIdOf(cmd), member_id: m.yourId, position: posMs, server_time: NowMs() }) then return false
        ' [phlix-roku-059]: same custody law as the play arm above.
        m.lastTransport = { kind: "pause", group_id: GroupIdOf(cmd), position_ms: posMs }

    else if kind = "seek" then
        fromMs = 0&
        toMs = 0&
        if cmd.DoesExist("from_ms") and cmd.from_ms <> invalid then fromMs = cmd.from_ms
        if cmd.DoesExist("to_ms") and cmd.to_ms <> invalid then toMs = cmd.to_ms
        if not SendMessage("syncplay_playback_seek", { group_id: GroupIdOf(cmd), member_id: m.yourId, from_position: fromMs, to_position: toMs, server_time: NowMs() }) then return false
        ' [phlix-roku-059]: same custody law; the seek carries BOTH endpoints so
        ' the replay's drift math (to_position authoritative) is unchanged.
        m.lastTransport = { kind: "seek", group_id: GroupIdOf(cmd), from_ms: fromMs, to_ms: toMs }

    else if kind = "host_transfer" then
        ' [S-roku-36] SPEC §3 voluntary hand-off — CLIENT->SERVER only (no
        ' inbound arm by design; see the §7 decision record in
        ' BuildSceneEvent). Wire custody mirrors the play/pause write law;
        ' the UI trigger leg is sibling S-roku-36b.
        if not SendMessage("syncplay_host_transfer", m.proto.HostTransferPayload(cmd)) then return false

    else if kind = "chat" then
        ' [S-roku-36c] SPEC §3 outbound chat. member_id is the task-held
        ' id (the wire ignores a self-asserted one — S289); an unsendable
        ' message is a CONFORMANT SILENT DROP by spec (the server drops
        ' blanks in silence too), so invalid from the builder spends no
        ' frame and keeps the loop alive.
        payload = m.proto.ChatPayload(cmd, GroupIdOf(cmd), m.yourId)
        if payload <> invalid then
            if not SendMessage("syncplay_chat", payload) then return false
        end if

    else if kind = "typing" then
        ' [S-roku-36c] SPEC §3 outbound typing announcement (strict-Boolean
        ' write law; fan-out excludes the sender, so peers never see our
        ' own indicator through the wire — the scene owns self-retract).
        if not SendMessage("syncplay_typing", m.proto.TypingPayload(cmd, GroupIdOf(cmd), m.yourId)) then return false

    else if kind = "close" then
        ' MJ-8: latch the stop BEFORE the close - the ladder must never
        ' outlive an explicit scene close (Check 79's stop custody contract).
        m.replayCmd = invalid
        ' [phlix-roku-059]: same custody law as leave - no membership, no echo.
        m.lastTransport = invalid
        m.stopped = true
        SendCloseAndDie()
        return false
    end if

    return true
end function

' [phlix-roku-059] S-roku-35: post-re-join transport replay decision. The
' ladder has just restored group membership on the fresh socket; if the scene
' had committed a transport intent (play/pause/seek) before the drop, it rides
' the funnel queue now so the drain immediately behind this call re-sends it
' through HandleCommand - which stamps a FRESH server_time at send time (the
' wire law: SPEC §4, the server echoes-or-stamps and ignores member_id/group_id
' identity carries, S289). Suppression: a fresher scene-declared transport
' command already sitting in the queue (written while the socket was down)
' outranks the remembered one, so the older intent never stomps it. The replay
' re-saves m.lastTransport via HandleCommand, so a later drop replies again.
sub MaybeQueueTransportReplay()
    if m.lastTransport = invalid then return
    for each queued in m.pendingCommands
        if queued <> invalid and queued.DoesExist("kind") then
            if queued.kind = "play" or queued.kind = "pause" or queued.kind = "seek" then
                return
            end if
        end if
    end for
    m.pendingCommands.Push(m.lastTransport)
end sub

' Pull an optional group_id from a command (the scene tracks the joined group id
' and may echo it; the server authorizes by connection regardless).
function GroupIdOf(cmd as Object) as String
    if cmd <> invalid and cmd.DoesExist("group_id") and cmd.group_id <> invalid then
        return StringifyId(cmd.group_id)
    end if
    return ""
end function

' Add member_name to an outbound payload from config.memberName when present.
sub AddMemberName(payload as Object)
    cfg = m.top.config
    if cfg <> invalid and cfg.DoesExist("memberName") and cfg.memberName <> invalid and cfg.memberName <> "" then
        payload.member_name = cfg.memberName
    end if
end sub

 ' Send the periodic time_ping (t1 = NowMonoMs(), MJ-15 - the server echoes
' client_time verbatim, so the base only has to be stable CLIENT-side).
' [phlix-roku-005] The ping is sent for the WHOLE life of a handshaked
' socket, joined or not: the server answers syncplay_time_ping without any
' group gate (SyncPlayManager::handleTimePing -> a pure TimeSync::processPing
' echo), so the old "skip while not joined" early-return — which counted NO
' miss pre-join — left a poisoned parser (or a black-holed route) completely
' undroppable before the first group_state ever landed: yourId never
' arrived, missedPings never grew, and the tick loop pinged nothing into
' the void forever. Counting every SENT ping from the handshake onward
' makes pre-join silence trip the same MJ-8 ladder as post-join silence,
' and a healthy pre-join session simply keeps getting pongs reset. The
' return reports the MN-11 send custody so the main loop can drop a dead
' dial into the ladder.
 function SendTimePing() as Boolean
     t1 = m.proto.NowMonoMs()
    m.lastPingT1 = t1
    m.missedPings = m.missedPings + 1
    return SendMessage("syncplay_time_ping", { client_time: t1 })
end function

' Encode + frame + send a SyncPlay message. MJ-8/MN-11: TRUE ONLY ON A
' COMPLETE WRITE. roStreamSocket on a full non-blocking buffer returns a short
' count - the frame then sits half-emitted and desyncs the byte stream with no
' wire-level resync point, so a shortfall IS a dead socket: every caller
' routes false to the reconnect ladder. Gone-socket returns false for the
' same reason (the dial is already dying). SendCloseAndDie stays best-effort:
' it is the intentional-death path where the ladder is latched off.
function SendMessage(typeStr as String, payload as Object) as Boolean
    if m.sock = invalid then return false
    json = m.proto.Encode(typeStr, payload)
    frame = m.proto.BuildTextFrame(json)
    sent = m.sock.Send(frame, 0, frame.Count())
    return sent = frame.Count()
end function

' Send a WS close frame, close the socket, emit closed.
sub SendCloseAndDie()
    if m.sock <> invalid then
        closeFrame = m.proto.BuildCloseFrame()
        m.sock.Send(closeFrame, 0, closeFrame.Count())
    end if
    SetState("closed")
    EmitEvent({ kind: "closed" })
end sub

' Read a possibly-numeric JSON field as a LongInteger with a default. Guards
' DoesExist + invalid; coerces via the numeric value (never an Integer<>String
' compare). A String value falls back to the default.
' [phlix-roku-061] S-roku-35: delegates to ReadLongReported (ONE coercion
' table). The widening arithmetic the reported helper applies is the shape
' firmware performed at this function's LongInteger return boundary before the
' extraction (Integer -> Long promotion; Float/Double truncation), so VALUES
' are unchanged for every existing caller; it simply happens one level down,
' where brs (which ENFORCES the declared return type at runtime - the era
' return-custody class) and firmware agree. The 64-bit narrowing now rides the
' SSOT's AsLong64 parameter boundary (truncation toward zero on both engines,
' measured on brs 0.45), not an Int() hop — and the fractional-input case that
' difference could show is unreachable on the wire anyway: position/
' server_time/client_time fields are non-negative ms.
function ReadLong(msg as Object, key as String, dflt as LongInteger) as LongInteger
    reported = ReadLongReported(msg, key, dflt)
    return reported.value
end function

' [phlix-roku-061] S-roku-35: the same numeric coercion as ReadLong, but the
' result CARRIES WHETHER the default was taken. The playback arm's default is
' the local wall clock (NowMs()), so a silent substitution there degrades the
' server-clocked drift math to client time — the caller must be able to tell.
' Value field: LongInteger-promoted exactly as the old ReadLong return was.
function ReadLongReported(msg as Object, key as String, dflt as LongInteger) as Object
    return ReadMsReported(msg, key, dflt, false)
end function

' [phlix-roku-038] S-roku-006: the STAMP sibling of ReadLongReported — the
' same reported shape, but the value passes the epoch trust windows first.
' A server_time is NOT a position: SPEC §4.2 lets the :8097 server stamp its
' own time() SECONDS on a server-written playback frame (phlix-server
' src/Session/SyncPlay/SyncPlayManager.php echoes the client stamp when the
' payload carries one and stamps time() when it does not), so a plain widen
' lands ~1000x small and every group correction computes against a bogus
' 'now'. The dial path already read through that window
' (SyncPlayProtocol.ProtoServerTimeMs); the play/pause/seek arms did not —
' this is the same table, reached with the degraded carrier S-roku-35's
' clock_fallback law needs.
function ReadStampReported(msg as Object, key as String, dflt as LongInteger) as Object
    return ReadMsReported(msg, key, dflt, true)
end function

' ONE coercion table for both readers, delegating to the module-level SSOT in
' source/lib/SyncPlayProtocol.brs (this component's XML carries that file in
' its script closure, so the party leg and the protocol share one home). The
' old body's Float/Double arm ended `Int(v) + 0&`: Roku Int() is a SIGNED
' 32-BIT Integer, so an epoch-ms float (1.764e12) low-32-wraps on firmware to
' -1231558656 while the carrier still answered degraded:false — finding
' roku-006, the High this step exists for. Values are unchanged for every
' magnitude the old table handled right; the wrap class is where it bites.
' @param epochWindow Boolean - true for a server_time stamp (scale decided by
'        magnitude), false for a position/duration (already ms, plain widen)
function ReadMsReported(msg as Object, key as String, dflt as LongInteger, epochWindow as Boolean) as Object
    if not msg.DoesExist(key) then return { value: dflt, degraded: true }
    reported = NormalizeMsReported(msg[key], epochWindow)
    if reported.degraded then return { value: dflt, degraded: true }
    return { value: AsLong64(reported.value), degraded: false }
end function

' Read a string JSON field with a default. Guards DoesExist + invalid + type.
function ReadStr(msg as Object, key as String, dflt as String) as String
    if not msg.DoesExist(key) then return dflt
    v = msg[key]
    if v = invalid then return dflt
    if type(v) = "String" or type(v) = "roString" then return v
    return dflt
end function

' Stringify an id that may arrive as a JSON number OR string (ids must never be
' concatenated raw - an Integer concat crashes). Returns "" for invalid.
function StringifyId(v as Object) as String
    if v = invalid then return ""
    tp = type(v)
    ' [S-roku-36c] brs enforces the DECLARED return type against the STATIC
    ' type of the returned expression, so a bare `return v` on an Object
    ' parameter aborts headless ("Attempting to return value of type
    ' Object") whenever a string flows through; firmware coerces it. toStr()
    ' is the identity on strings and declares String - identical values on
    ' both engines (the 36b SyncIdOf fix2-family cure, applied at source).
    if tp = "String" or tp = "roString" then return v.toStr()
    if tp = "Integer" or tp = "roInt" then return str(v).Trim()
    if tp = "LongInteger" or tp = "roLongInteger" then return (str(v)).Trim()
    if tp = "Float" or tp = "roFloat" or tp = "Double" or tp = "roDouble" then return str(Int(v)).Trim()
    return ""
end function

' Set m.top.connectionState (thread-safe field write).
sub SetState(s as String)
    m.top.connectionState = s
end sub

' Emit a task->scene event assoc.
sub EmitEvent(ev as Object)
    m.top.event = ev
end sub

' Emit an error event + error state for a CLIENT-GENERATED failure. The
' argument is a "local.*" census code (SyncPlayLocalErrorCodes in
' Utilities.brs), never a display literal and never a wire code - this task
' minted the string, so it resolves through the shared mapping law to an
' errors_local_* catalog line in the device language. Check 23 pins the
' call-site law; the wire family keeps its own route (LocalizeSyncPlayError
' in BuildSceneEvent, pinned by Check 22).
sub EmitError(code as String)
    SetState("error")
    m.top.event = { kind: "error", message: LocalizeSyncPlayLocalError(code) }
end sub

' Tear down: unobserve the command field, close the socket. Pairs the ObserveField
' from RunSocket.
sub Cleanup()
    m.top.UnObserveField("command")
    if m.sock <> invalid then
        m.sock.Close()
        m.sock = invalid
    end if
end sub