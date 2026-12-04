' ============================================================================
' RokuCraft - a Minecraft Java Edition 1.21.1 server running on Roku OS
' main.brs - entry point, 20 TPS game loop, status screen
' ============================================================================

Sub Main(args as Dynamic)
    screen = CreateObject("roSGScreen")
    port = CreateObject("roMessagePort")
    screen.SetMessagePort(port)
    scene = screen.CreateScene("MainScene")
    screen.Show()
    scene.ObserveField("saveRequest", port)
    m.scene = scene
    m.port = port
    m.logLines = []
    m.ip = ""

    m.stats = {
        chunksGenerated: 0, chunksEncoded: 0, genMs: 0, encodeMs: 0, bytesIn: 0, bytesOut: 0,
        packetsIn: 0, connections: 0, pings: 0, updates: 0, tickMsTotal: 0, tickMsMax: 0,
        ticks: 0, tps: 20, lagSkips: 0, lastSave: "never", loadedFrom: "", saveBytes: 0,
        regComplete: true, startup: 0
    }
    t0 = CreateObject("roTimespan")
    SetStatus("Loading registries...")
    LoadConfig()
    InitGenConsts()
    LoadRegistries()
    InitWorld()
    InitEntities()
    InitTicks()
    InitSmelting()
    m.players = {}
    m.conns = {}
    m.dead = []
    m.nextEid = 0
    m.tick = 0
    SetStatus("Loading world...")
    LoadWorld()
    If m.world.spawnY = 80 And m.stats.loadedFrom = "new world" Then FindSpawn()
    SetStatus("Pre-generating spawn chunks...")
    sx = FloorDiv(m.world.spawnX, 16) : sz = FloorDiv(m.world.spawnZ, 16)
    For dx = -1 To 1
        For dz = -1 To 1
            ch = GetChunk(sx + dx, sz + dz)
            If ch <> invalid Then EncodeChunk(ch)
        End For
    End For
    m.stats.startup = t0.TotalMilliseconds()
    LogMsg("startup took " + IStr(m.stats.startup) + " ms; spawn " + IStr(m.world.spawnX) + "," + IStr(m.world.spawnY) + "," + IStr(m.world.spawnZ))

    If Not StartServer(port) Then
        SetStatus("ERROR: could not listen on TCP port " + IStr(m.cfg.port))
        While true
            msg = wait(0, port)
            If type(msg) = "roSGScreenEvent" Then
                If msg.IsScreenClosed() Then return
            End If
        End While
    End If

    clock = CreateObject("roTimespan")
    nextTick = 0
    lastSave = 0
    secT = 0 : secTicks = 0
    While true
        timeout = nextTick - clock.TotalMilliseconds()
        If timeout < 1 Then timeout = 1
        msg = wait(timeout, port)
        If msg <> invalid Then
            mt = type(msg)
            If mt = "roSocketEvent" Then
                HandleSocketEvent(msg)
            Else If mt = "roSGScreenEvent" Then
                If msg.IsScreenClosed() Then
                    SaveWorld(false)
                    return
                End If
            Else If mt = "roSGNodeEvent" Then
                If msg.GetField() = "saveRequest" Then SaveWorld(true)
            End If
        End If
        now = clock.TotalMilliseconds()
        If now >= nextTick Then
            ts = CreateObject("roTimespan")
            GameTick()
            ms = ts.TotalMilliseconds()
            m.stats.tickMsTotal = m.stats.tickMsTotal + ms
            If ms > m.stats.tickMsMax Then m.stats.tickMsMax = ms
            secTicks = secTicks + 1
            nextTick = nextTick + 50
            If now - nextTick > 2000 Then
                ' too far behind: drop the backlog instead of fast-forwarding
                nextTick = now + 50
                m.stats.lagSkips = m.stats.lagSkips + 1
            End If
            If now - secT >= 1000 Then
                m.stats.tps = secTicks * 1000 \ MaxI(1, now - secT)
                secT = now : secTicks = 0
                UpdateScreen()
                m.stats.tickMsMax = 0
            End If
            If m.world.dirty And (now - lastSave) >= m.cfg.autosaveSeconds * 1000 Then
                SaveWorld(false)
                lastSave = now
            End If
        End If
        ReapConns()
        FlushAll()
    End While
End Sub

Sub GameTick()
    m.tick = m.tick + 1
    w = m.world
    w.age = w.age + 1
    If m.cfg.daylightCycle Then w.time = (w.time + 1) Mod 24000
    If (m.tick Mod 20) = 0 Then
        For Each k In m.players : SendTime(m.players[k].conn) : End For
    End If
    If m.cfg.weatherCycle Then
        w.weatherTimer = w.weatherTimer - 1
        If w.weatherTimer <= 0 Then
            SetRain(Not w.raining)
            If w.raining Then w.weatherTimer = 3600 + Rnd(6000) Else w.weatherTimer = 12000 + Rnd(24000)
        End If
    End If

    RunScheduledTicks()
    ProcessUpdates(800)

    For Each k In m.players
        p = m.players[k]
        If Not p.conn.closed Then
            SyncPlayerMovement(p)
            TickPlayerSurvival(p)
            If Not p.dead And (m.tick Mod 4) = 0 Then CheckPressurePlate(FloorD(p.x), FloorD(p.y + 0.01#), FloorD(p.z))
            If p.pending.Count() > 0 Then StreamChunks(p, m.cfg.chunksPerTickPerPlayer)
        End If
    End For

    TickEntities()
    TickFurnaces()
    If (m.tick Mod 40) = 0 Then SpawnMobs()
    KeepAlives()
    If (m.tick Mod 200) = 0 Then UnloadFarChunks()
    If (m.tick Mod 40) = 0 Then SendTabFooter()
    m.stats.ticks = m.stats.ticks + 1
End Sub

Sub SendTabFooter()
    If m.players.Count() = 0 Then return
    pk = NewBA()
    W_VarInt(pk, &h6D)
    W_NbtColorText(pk, "RokuCraft on Roku TV", "gold")
    W_NbtColorText(pk, "TPS " + IStr(m.stats.tps) + "  chunks " + IStr(m.world.loaded) + "  entities " + IStr(m.entities.Count()), "gray")
    Broadcast(pk, invalid)
End Sub

' ------------------------------------------------------------------ status
Sub LogMsg(s as String)
    print "[RokuCraft] "; s
    m.logLines.Push(s)
    If m.logLines.Count() > 12 Then m.logLines.Shift()
End Sub

Sub SetStatus(s as String)
    print "[RokuCraft] "; s
    m.scene.status = s
End Sub

Function LocalIP() as String
    di = CreateObject("roDeviceInfo")
    ips = di.GetIPAddrs()
    For Each k In ips
        return ips[k]
    End For
    return "?"
End Function

Function StatsLine() as String
    st = m.stats
    avg = 0
    If st.ticks > 0 Then avg = st.tickMsTotal \ st.ticks
    return "TPS " + IStr(st.tps) + " | avg tick " + IStr(avg) + " ms | players " + IStr(m.players.Count()) + " | chunks loaded " + IStr(m.world.loaded) + " gen " + IStr(st.chunksGenerated) + " | entities " + IStr(m.entities.Count()) + " | block changes " + IStr(m.world.modCount)
End Function

Sub UpdateScreen()
    If m.ip = "" Then m.ip = LocalIP()
    st = m.stats
    names = []
    For Each k In m.players
        p = m.players[k]
        names.Push(p.name + " (" + IStr(FloorD(p.x)) + "," + IStr(FloorD(p.y)) + "," + IStr(FloorD(p.z)) + ")")
    End For
    If names.Count() = 0 Then names.Push("nobody yet")
    genAvg = 0 : encAvg = 0
    If st.chunksGenerated > 0 Then genAvg = st.genMs \ st.chunksGenerated
    If st.chunksEncoded > 0 Then encAvg = st.encodeMs \ st.chunksEncoded
    day = "day"
    If Not IsDay() Then day = "night"
    lines = [
        "Server address:  " + m.ip + ":" + IStr(m.cfg.port) + "     (Minecraft Java 1.21.1, offline mode)",
        "Players " + IStr(m.players.Count()) + "/" + IStr(m.cfg.maxPlayers) + ": " + names.Join(", "),
        StatsLine(),
        "Max tick " + IStr(st.tickMsMax) + " ms | chunk gen avg " + IStr(genAvg) + " ms | encode avg " + IStr(encAvg) + " ms | lag skips " + IStr(st.lagSkips),
        "Net in " + IStr(st.bytesIn \ 1024) + " KB / out " + IStr(st.bytesOut \ 1024) + " KB | packets in " + IStr(st.packetsIn) + " | connections " + IStr(st.connections) + " | pings " + IStr(st.pings),
        "World: seed " + IStr(m.world.seed) + " | time " + IStr(m.world.time) + " (" + day + ") | loaded from " + st.loadedFrom + " | startup " + IStr(st.startup) + " ms",
        "Last save: " + st.lastSave,
        "Remote: [*] save now.  Leave this app open - pressing Home stops the server."
    ]
    m.scene.status = lines.Join(Chr(10))
    m.scene.log = m.logLines.Join(Chr(10))
End Sub
