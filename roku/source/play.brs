' ============================================================================
' play.brs - play state: join, chunk streaming, movement, digging, placing,
'            chat/commands, keep-alive, player list
' ============================================================================

' ------------------------------------------------------------------ join
Sub JoinGame(c as Object)
    w = m.world
    cfg = m.cfg
    p = {
        conn: c, eid: NextEid(), uuid: c.uuid, name: c.name,
        x: w.spawnX + 0.5#, y: w.spawnY * 1#, z: w.spawnZ + 0.5#, yaw: 0#, pitch: 0#,
        onGround: true, gm: GamemodeId(cfg.defaultGamemode),
        health: 20#, food: 20, sat: 5#, exh: 0#, fallDist: 0#, lastY: 0#,
        held: 0, inv: NewSlots(46), cursor: invalid, win: invalid, winSeq: 0, stateId: 1,
        cgrid: NewSlots(9), ccx: 0, ccz: 0, sent: {}, pending: [], vis: {},
        sx: 0#, sy: 0#, sz: 0#, syaw: 0#, spitch: 0#, moved: true, tpId: 0, tpPending: false,
        kaId: 0, kaSent: m.tick, kaOk: true, dead: false, eating: invalid,
        sneaking: false, sprinting: false, regenTimer: 0, starveTimer: 0, hurtTick: -100,
        skin: 127, air: 300, digStart: invalid, xpLevel: 0, xp: 0#, joinedTick: m.tick, chunksSent: 0
    }
    p.skin = c.skinParts
    LoadPlayerData(p)
    p.lastY = p.y
    c.player = p
    m.players[IStr(p.eid)] = p

    ' Login (play)
    pk = NewBA()
    W_VarInt(pk, &h2B)
    W_Int(pk, p.eid)
    W_Bool(pk, false)                  ' hardcore
    W_VarInt(pk, 1)
    W_String(pk, "minecraft:overworld")
    W_VarInt(pk, cfg.maxPlayers)
    W_VarInt(pk, cfg.viewDistance)
    W_VarInt(pk, cfg.simulationDistance)
    W_Bool(pk, false)                  ' reduced debug info
    W_Bool(pk, true)                   ' enable respawn screen
    W_Bool(pk, false)                  ' limited crafting
    W_VarInt(pk, m.ids.dimension.overworld)
    W_String(pk, "minecraft:overworld")
    W_Long(pk, w.seed)                 ' hashed seed (only used for biome noise)
    pk.Push(p.gm)
    pk.Push(255)                       ' previous gamemode: none
    W_Bool(pk, false)                  ' debug world
    W_Bool(pk, false)                  ' flat world
    W_Bool(pk, false)                  ' no death location
    W_VarInt(pk, 0)                    ' portal cooldown
    W_Bool(pk, false)                  ' enforces secure chat
    Send(c, pk)

    pk = NewBA() : W_VarInt(pk, &h0B) : pk.Push(cfg.difficulty) : W_Bool(pk, false) : Send(c, pk)
    SendAbilities(p)
    pk = NewBA() : W_VarInt(pk, &h53) : pk.Push(p.held) : Send(c, pk)
    SendCommandTree(c)

    ' World border
    R = w.R * 16
    pk = NewBA()
    W_VarInt(pk, &h25)
    W_Double(pk, 0#) : W_Double(pk, 0#)
    W_Double(pk, R * 2#) : W_Double(pk, R * 2#)
    W_VarInt(pk, 0)
    W_VarInt(pk, 29999984)
    W_VarInt(pk, 5)
    W_VarInt(pk, 15)
    Send(c, pk)

    pk = NewBA() : W_VarInt(pk, &h56) : W_Position(pk, w.spawnX, w.spawnY, w.spawnZ) : W_Float(pk, 0#) : Send(c, pk)

    ' Player list: everyone (including self) to the newcomer, newcomer to everyone else
    all = []
    For Each k In m.players : all.Push(m.players[k]) : End For
    Send(c, PlayerInfoAdd(all))
    Broadcast(PlayerInfoAdd([p]), p)

    SendTime(c)
    If w.raining Then
        SendGameEvent(c, 1, 0#)
        SendGameEvent(c, 7, 1#)
    End If
    SendGameEvent(c, 13, 0#)           ' start waiting for level chunks

    p.ccx = FloorDiv(FloorD(p.x), 16)
    p.ccz = FloorDiv(FloorD(p.z), 16)
    SendCenterChunk(p)
    QueueChunks(p)
    StreamChunks(p, 9)                 ' a few immediately so the spawn area exists
    TeleportPlayer(p, p.x, p.y, p.z)

    SendFullInventory(p)
    SendHealth(p)
    SendXp(p)

    ' Other players' entities to the newcomer, newcomer's entity to them
    For Each k In m.players
        o = m.players[k]
        If o.eid <> p.eid And Not o.dead Then
            Send(c, SpawnPlayerPacket(o))
            Send(c, PlayerMetaPacket(o))
            SendEquipmentTo(c, o)
            Send(o.conn, SpawnPlayerPacket(p))
            Send(o.conn, PlayerMetaPacket(p))
            SendEquipmentTo(o.conn, p)
        End If
    End For
    p.sx = p.x : p.sy = p.y : p.sz = p.z
    SendExistingEntities(p)

    BroadcastChat(p.name + " joined the game", "yellow")
    SendChat(c, "Welcome to RokuCraft! Running on a Roku TV. Type /help", "gold")
    LogMsg(p.name + " joined (eid " + IStr(p.eid) + ")")
End Sub

Function NextEid() as Integer
    m.nextEid = m.nextEid + 1
    return m.nextEid
End Function

Function GamemodeId(s as Dynamic) as Integer
    If type(s) = "roInt" Or type(s) = "Integer" Then return s
    s = LCase(s)
    If s = "creative" Or s = "c" Or s = "1" Then return 1
    If s = "adventure" Or s = "a" Or s = "2" Then return 2
    If s = "spectator" Or s = "sp" Or s = "3" Then return 3
    If s = "survival" Or s = "s" Or s = "0" Then return 0
    return -1
End Function

Sub PlayerLeft(p as Object)
    If m.players[IStr(p.eid)] = invalid Then return
    CloseWindow(p, false)
    ' return crafting grid / cursor contents to inventory (or drop them)
    ReturnTransient(p)
    SavePlayerData(p)
    m.players.Delete(IStr(p.eid))
    pk = NewBA()
    W_VarInt(pk, &h3D)
    W_VarInt(pk, 1)
    W_UUID(pk, p.uuid)
    Broadcast(pk, invalid)
    Broadcast(DestroyPacket([p.eid]), invalid)
    BroadcastChat(p.name + " left the game", "yellow")
    LogMsg(p.name + " left")
End Sub

' ------------------------------------------------------------------ helpers
Sub Broadcast(pk as Object, except as Object)
    For Each k In m.players
        o = m.players[k]
        If except = invalid Then
            Send(o.conn, pk)
        Else If o.eid <> except.eid Then
            Send(o.conn, pk)
        End If
    End For
End Sub

Sub SendGameEvent(c as Object, ev as Integer, v as Double)
    pk = NewBA() : W_VarInt(pk, &h22) : pk.Push(ev) : W_Float(pk, v) : Send(c, pk)
End Sub

Sub SendTime(c as Object)
    w = m.world
    pk = NewBA()
    W_VarInt(pk, &h64)
    W_Long(pk, w.age)
    t = w.time
    If Not m.cfg.daylightCycle Then t = -t - 1
    W_Long(pk, t)
    Send(c, pk)
End Sub

Sub SendAbilities(p as Object)
    f = 0
    If p.gm = 1 Then f = &h0D
    If p.gm = 3 Then f = &h07
    pk = NewBA() : W_VarInt(pk, &h38) : pk.Push(f) : W_Float(pk, 0.05#) : W_Float(pk, 0.1#)
    Send(p.conn, pk)
End Sub

Sub SendCenterChunk(p as Object)
    pk = NewBA() : W_VarInt(pk, &h54) : W_VarInt(pk, p.ccx) : W_VarInt(pk, p.ccz)
    Send(p.conn, pk)
End Sub

Sub TeleportPlayer(p as Object, x as Double, y as Double, z as Double)
    p.x = x : p.y = y : p.z = z
    p.tpId = p.tpId + 1
    p.tpPending = true
    p.fallDist = 0#
    pk = NewBA()
    W_VarInt(pk, &h40)
    W_Double(pk, x) : W_Double(pk, y) : W_Double(pk, z)
    W_Float(pk, p.yaw) : W_Float(pk, p.pitch)
    pk.Push(0)
    W_VarInt(pk, p.tpId)
    Send(p.conn, pk)
    newCx = FloorDiv(FloorD(x), 16) : newCz = FloorDiv(FloorD(z), 16)
    If newCx <> p.ccx Or newCz <> p.ccz Then
        p.ccx = newCx : p.ccz = newCz
        SendCenterChunk(p)
        QueueChunks(p)
    End If
    p.moved = true
End Sub

Function PlayerInfoAdd(list as Object) as Object
    pk = NewBA()
    W_VarInt(pk, &h3E)
    pk.Push(&h01 Or &h04 Or &h08 Or &h10)   ' add, gamemode, listed, latency
    W_VarInt(pk, list.Count())
    For Each p In list
        W_UUID(pk, p.uuid)
        W_String(pk, p.name)
        W_VarInt(pk, 0)
        W_VarInt(pk, p.gm)
        W_Bool(pk, true)
        W_VarInt(pk, 5)
    End For
    return pk
End Function

Function SpawnPlayerPacket(p as Object) as Object
    pk = NewBA()
    W_VarInt(pk, &h01)
    W_VarInt(pk, p.eid)
    W_UUID(pk, p.uuid)
    W_VarInt(pk, m.ids.entity.player)
    W_Double(pk, p.x) : W_Double(pk, p.y) : W_Double(pk, p.z)
    W_Angle(pk, p.pitch) : W_Angle(pk, p.yaw) : W_Angle(pk, p.yaw)
    W_VarInt(pk, 0)
    W_Short(pk, 0) : W_Short(pk, 0) : W_Short(pk, 0)
    return pk
End Function

Function PlayerMetaPacket(p as Object) as Object
    pk = NewBA()
    W_VarInt(pk, &h58)
    W_VarInt(pk, p.eid)
    flags = 0
    If p.sneaking Then flags = flags Or 2
    If p.sprinting Then flags = flags Or 8
    pk.Push(0) : W_VarInt(pk, 0) : pk.Push(flags)          ' entity flags
    pose = 0
    If p.sneaking Then pose = 5
    pk.Push(6) : W_VarInt(pk, 21) : W_VarInt(pk, pose)     ' pose
    pk.Push(17) : W_VarInt(pk, 0) : pk.Push(p.skin)        ' displayed skin parts
    pk.Push(255)
    return pk
End Function

Function DestroyPacket(eids as Object) as Object
    pk = NewBA()
    W_VarInt(pk, &h42)
    W_VarInt(pk, eids.Count())
    For Each e In eids : W_VarInt(pk, e) : End For
    return pk
End Function

Sub SendChat(c as Object, text as String, color as String)
    pk = NewBA()
    W_VarInt(pk, &h6C)
    W_NbtColorText(pk, text, color)
    W_Bool(pk, false)
    Send(c, pk)
End Sub

Sub SendActionBar(c as Object, text as String)
    pk = NewBA() : W_VarInt(pk, &h6C) : W_NbtText(pk, text) : W_Bool(pk, true)
    Send(c, pk)
End Sub

Sub BroadcastChat(text as String, color as String)
    pk = NewBA()
    W_VarInt(pk, &h6C)
    W_NbtColorText(pk, text, color)
    W_Bool(pk, false)
    Broadcast(pk, invalid)
    LogMsg("[chat] " + text)
End Sub

Sub BroadcastBlockChange(x as Integer, y as Integer, z as Integer, state as Integer)
    pk = NewBA()
    W_VarInt(pk, &h09)
    W_Position(pk, x, y, z)
    W_VarInt(pk, state)
    cx = FloorDiv(x, 16) : cz = FloorDiv(z, 16)
    key = IStr(ChunkIndex(cx, cz))
    For Each k In m.players
        o = m.players[k]
        If o.sent.DoesExist(key) Then Send(o.conn, pk)
    End For
End Sub

Sub SendBlockTo(p as Object, x as Integer, y as Integer, z as Integer)
    pk = NewBA() : W_VarInt(pk, &h09) : W_Position(pk, x, y, z) : W_VarInt(pk, GetBlock(x, y, z))
    Send(p.conn, pk)
End Sub

Sub AckSequence(p as Object, seq as Integer)
    pk = NewBA() : W_VarInt(pk, &h05) : W_VarInt(pk, seq) : Send(p.conn, pk)
End Sub

Sub WorldEvent(ev as Integer, x as Integer, y as Integer, z as Integer, data as Integer, except as Object)
    pk = NewBA()
    W_VarInt(pk, &h28)
    W_Int(pk, ev)
    W_Position(pk, x, y, z)
    W_Int(pk, data)
    W_Bool(pk, false)
    Broadcast(pk, except)
End Sub

' ------------------------------------------------------------- chunk streaming
Sub QueueChunks(p as Object)
    V = m.cfg.viewDistance
    ' unload chunks now out of range
    drop = []
    For Each k In p.sent
        ci = k.ToInt()
        cx = (ci \ m.world.W) - m.world.R
        cz = (ci Mod m.world.W) - m.world.R
        If Abs(cx - p.ccx) > V + 1 Or Abs(cz - p.ccz) > V + 1 Then drop.Push(k)
    End For
    For Each k In drop
        ci = k.ToInt()
        cx = (ci \ m.world.W) - m.world.R
        cz = (ci Mod m.world.W) - m.world.R
        pk = NewBA() : W_VarInt(pk, &h21) : W_Int(pk, cz) : W_Int(pk, cx)
        Send(p.conn, pk)
        p.sent.Delete(k)
    End For
    ' wanted chunks, nearest first
    want = []
    For d = 0 To V
        For dx = -d To d
            For dz = -d To d
                If Abs(dx) = d Or Abs(dz) = d Then
                    ci = ChunkIndex(p.ccx + dx, p.ccz + dz)
                    If ci >= 0 Then
                        If Not p.sent.DoesExist(IStr(ci)) Then want.Push(ci)
                    End If
                End If
            End For
        End For
    End For
    p.pending = want
End Sub

Sub StreamChunks(p as Object, budget as Integer)
    If p.pending.Count() = 0 Then return
    c = p.conn
    pk = NewBA() : W_VarInt(pk, &h0D) : Send(c, pk)
    n = 0
    While n < budget And p.pending.Count() > 0
        ci = p.pending.Shift()
        k = IStr(ci)
        If Not p.sent.DoesExist(k) Then
            cx = (ci \ m.world.W) - m.world.R
            cz = (ci Mod m.world.W) - m.world.R
            ch = GetChunk(cx, cz)
            Send(c, EncodeChunk(ch))
            p.sent[k] = true
            n = n + 1
            p.chunksSent = p.chunksSent + 1
        End If
    End While
    pk = NewBA() : W_VarInt(pk, &h0C) : W_VarInt(pk, n) : Send(c, pk)
    FlushConn(c)
End Sub

' ------------------------------------------------------------- play packets
Sub HandlePlay(c as Object, pid as Integer, r as Object)
    p = c.player
    If p = invalid Then return
    If pid = &h1A Then
        x = R_Double(r) : y = R_Double(r) : z = R_Double(r)
        OnMove(p, x, y, z, p.yaw, p.pitch, R_Bool(r), true)
    Else If pid = &h1B Then
        x = R_Double(r) : y = R_Double(r) : z = R_Double(r)
        yaw = R_Float(r) : pitch = R_Float(r)
        OnMove(p, x, y, z, yaw, pitch, R_Bool(r), true)
    Else If pid = &h1C Then
        yaw = R_Float(r) : pitch = R_Float(r)
        OnMove(p, p.x, p.y, p.z, yaw, pitch, R_Bool(r), false)
    Else If pid = &h1D Then
        OnMove(p, p.x, p.y, p.z, p.yaw, p.pitch, R_Bool(r), false)
    Else If pid = &h00 Then
        If R_VarInt(r) = p.tpId Then p.tpPending = false
    Else If pid = &h18 Then
        R_LongLow(r)
        p.kaOk = true
        p.ping = (m.tick - p.kaSent) * 50
    Else If pid = &h24 Then
        status = R_VarInt(r)
        bpos = R_Position(r)
        face = R_SByte(r)
        seq = R_VarInt(r)
        OnDig(p, status, bpos[0], bpos[1], bpos[2], face, seq)
    Else If pid = &h38 Then
        hand = R_VarInt(r)
        bpos = R_Position(r)
        face = R_VarInt(r)
        cx = R_Float(r) : cy = R_Float(r) : cz = R_Float(r)
        R_Bool(r)
        seq = R_VarInt(r)
        OnUseItemOn(p, hand, bpos[0], bpos[1], bpos[2], face, cy, seq)
    Else If pid = &h39 Then
        hand = R_VarInt(r)
        seq = R_VarInt(r)
        OnUseItem(p, hand, seq)
    Else If pid = &h2F Then
        s = R_Short(r)
        If s >= 0 And s <= 8 Then
            p.held = s
            p.eating = invalid
            BroadcastEquipment(p)
        End If
    Else If pid = &h0E Then
        OnWindowClick(p, r)
    Else If pid = &h0F Then
        R_Byte(r)
        CloseWindow(p, true)
    Else If pid = &h32 Then
        OnCreativeSlot(p, r)
    Else If pid = &h36 Then
        hand = R_VarInt(r)
        pk = NewBA() : W_VarInt(pk, &h03) : W_VarInt(pk, p.eid)
        If hand = 0 Then pk.Push(0) Else pk.Push(3)
        Broadcast(pk, p)
    Else If pid = &h25 Then
        R_VarInt(r)
        act = R_VarInt(r)
        If act = 0 Then p.sneaking = true
        If act = 1 Then p.sneaking = false
        If act = 3 Then p.sprinting = true
        If act = 4 Then p.sprinting = false
        If act <= 1 Or act = 3 Or act = 4 Then Broadcast(PlayerMetaPacket(p), p)
    Else If pid = &h16 Then
        target = R_VarInt(r)
        mouse = R_VarInt(r)
        If mouse = 1 Then OnAttack(p, target)
    Else If pid = &h09 Then
        If R_VarInt(r) = 0 And p.dead Then Respawn(p)
    Else If pid = &h06 Then
        msg = R_String(r, 256)
        If Not r.err Then OnChat(p, msg)
    Else If pid = &h04 Or pid = &h05 Then
        cmd = R_String(r, 256)
        If Not r.err Then OnCommand(p, cmd)
    Else If pid = &h0A Then
        ReadClientInfo(c, r)
        p.skin = c.skinParts
        Broadcast(PlayerMetaPacket(p), p)
    Else If pid = &h21 Then
        pk = NewBA() : W_VarInt(pk, &h36)
        For i = 0 To 7 : pk.Push(R_Byte(r)) : End For
        Send(c, pk)
    Else If pid = &h20 Then
        OnPickItem(p, R_VarInt(r))
    End If
    ' 0x08 chunk batch received, 0x12 plugin, 0x23 abilities: nothing to do
End Sub

' ------------------------------------------------------------------ movement
Sub OnMove(p as Object, x as Double, y as Double, z as Double, yaw as Double, pitch as Double, onGround as Boolean, hasPos as Boolean)
    If p.tpPending Or p.dead Then return
    If hasPos Then
        ' sanity: reject absurd moves (teleport back)
        dx = x - p.x : dy = y - p.y : dz = z - p.z
        If dx * dx + dy * dy + dz * dz > 400# And p.gm <> 3 Then
            TeleportPlayer(p, p.x, p.y, p.z)
            return
        End If
        If p.gm = 0 Or p.gm = 2 Then
            ' fall damage bookkeeping
            If y < p.y And Not onGround Then p.fallDist = p.fallDist + (p.y - y)
            If y > p.y Then p.fallDist = 0#
            fx = FloorD(x) : fy = FloorD(y) : fz = FloorD(z)
            feet = PeekBlock(fx, fy, fz)
            If feet >= 0 Then
                If IsWaterState(feet) Then p.fallDist = 0#
            End If
            If onGround And p.fallDist > 3# Then
                dmg = Int(p.fallDist - 3# + 0.5#)
                If dmg > 0 Then DamagePlayer(p, dmg * 1#, "fall", -1)
            End If
            If onGround Then p.fallDist = 0#
            ' exhaustion: sprinting 0.1 / walking 0.0 per metre, jumping 0.05
            hd = Sqr(dx * dx + dz * dz)
            If p.sprinting Then p.exh = p.exh + 0.1# * hd
            If dy > 0.3# And p.onGround And Not onGround Then
                If p.sprinting Then p.exh = p.exh + 0.2# Else p.exh = p.exh + 0.05#
            End If
        End If
        p.x = x : p.y = y : p.z = z
        ncx = FloorDiv(FloorD(x), 16) : ncz = FloorDiv(FloorD(z), 16)
        If ncx <> p.ccx Or ncz <> p.ccz Then
            p.ccx = ncx : p.ccz = ncz
            SendCenterChunk(p)
            QueueChunks(p)
        End If
    End If
    p.yaw = yaw : p.pitch = pitch
    p.onGround = onGround
    p.moved = true
End Sub

' Called every tick: broadcasts movement deltas of players to others.
Sub SyncPlayerMovement(p as Object)
    If Not p.moved Then return
    p.moved = false
    dx = Int((p.x - p.sx) * 4096#)
    dy = Int((p.y - p.sy) * 4096#)
    dz = Int((p.z - p.sz) * 4096#)
    rotChanged = (p.yaw <> p.syaw Or p.pitch <> p.spitch)
    If dx = 0 And dy = 0 And dz = 0 And Not rotChanged Then return
    pk = NewBA()
    If Abs(dx) < 32000 And Abs(dy) < 32000 And Abs(dz) < 32000 Then
        W_VarInt(pk, &h2F)
        W_VarInt(pk, p.eid)
        W_Short(pk, dx) : W_Short(pk, dy) : W_Short(pk, dz)
        W_Angle(pk, p.yaw) : W_Angle(pk, p.pitch)
        W_Bool(pk, p.onGround)
        p.sx = p.sx + dx / 4096# : p.sy = p.sy + dy / 4096# : p.sz = p.sz + dz / 4096#
    Else
        W_VarInt(pk, &h70)
        W_VarInt(pk, p.eid)
        W_Double(pk, p.x) : W_Double(pk, p.y) : W_Double(pk, p.z)
        W_Angle(pk, p.yaw) : W_Angle(pk, p.pitch)
        W_Bool(pk, p.onGround)
        p.sx = p.x : p.sy = p.y : p.sz = p.z
    End If
    Broadcast(pk, p)
    If rotChanged Then
        hp = NewBA() : W_VarInt(hp, &h48) : W_VarInt(hp, p.eid) : W_Angle(hp, p.yaw)
        Broadcast(hp, p)
        p.syaw = p.yaw : p.spitch = p.pitch
    End If
End Sub

' ------------------------------------------------------------------- digging
Sub OnDig(p as Object, status as Integer, x as Integer, y as Integer, z as Integer, face as Integer, seq as Integer)
    If status = 0 Or status = 2 Then
        If p.dead Or p.gm = 2 Or p.gm = 3 Or Not InReach(p, x, y, z) Then
            SendBlockTo(p, x, y, z)
            AckSequence(p, seq)
            return
        End If
        st = GetBlock(x, y, z)
        If status = 0 Then
            If p.gm = 1 Then
                BreakBlock(p, x, y, z, false)
            Else If BreakProgressPerTick(p, st) >= 1# Then
                BreakBlock(p, x, y, z, true)
            Else
                ' interactive blocks react to left click too (buttons, levers don't; note blocks etc. skipped)
                p.digStart = { x: x, y: y, z: z, t: m.tick }
            End If
        Else
            BreakBlock(p, x, y, z, true)
            p.digStart = invalid
        End If
        AckSequence(p, seq)
    Else If status = 1 Then
        p.digStart = invalid
        AckSequence(p, seq)
    Else If status = 3 Or status = 4 Then
        DropHeld(p, status = 3)
    Else If status = 5 Then
        p.eating = invalid
    Else If status = 6 Then
        a = p.inv[36 + p.held]
        p.inv[36 + p.held] = p.inv[45]
        p.inv[45] = a
        SendFullInventory(p)
        BroadcastEquipment(p)
    End If
End Sub

Function InReach(p as Object, x as Integer, y as Integer, z as Integer) as Boolean
    dx = x + 0.5# - p.x : dy = y + 0.5# - (p.y + 1.62#) : dz = z + 0.5# - p.z
    return dx * dx + dy * dy + dz * dz <= 64#
End Function

' Vanilla-style dig speed: progress per tick (>= 1 means instant break).
Function BreakProgressPerTick(p as Object, st as Integer) as Double
    b = BlockInfo(st)
    If b.h < 0 Then return 0#
    If b.h = 0 Then return 1#
    speed = 1#
    held = p.inv[36 + p.held]
    canHarvest = (b.nt = 0)
    If held <> invalid Then
        it = m.items[held.id]
        If it.t <> invalid Then
            If it.t.k = b.tk And b.tk <> "" Then
                speed = it.t.s
                If it.t.t >= b.nt Then canHarvest = true
            Else If it.t.k = "shears" And (Instr(1, b.n, "leaves") > 0 Or b.n = "cobweb") Then
                speed = 15#
            Else If it.t.k = "sword" And b.n = "cobweb" Then
                speed = 15#
            End If
        End If
    End If
    If canHarvest Then div = 30# Else div = 100#
    return speed / b.h / div
End Function

Function CanHarvest(p as Object, st as Integer) as Boolean
    b = BlockInfo(st)
    If b.nt = 0 Then return true
    held = p.inv[36 + p.held]
    If held = invalid Then return false
    it = m.items[held.id]
    If it.t = invalid Then return false
    return it.t.k = b.tk And it.t.t >= b.nt
End Function

Sub BreakBlock(p as Object, x as Integer, y as Integer, z as Integer, survival as Boolean)
    st = GetBlock(x, y, z)
    If IsAirState(st) Then return
    b = BlockInfo(st)
    If survival And b.h < 0 Then
        SendBlockTo(p, x, y, z)
        return
    End If
    bid = BlockOf(st)
    If bid = m.BID.water Or bid = m.BID.lava Then
        SendBlockTo(p, x, y, z)
        return
    End If
    ' two-block structures (doors, tall plants, beds share "half"/"part")
    half = StateProp(st, "half")
    If half = "upper" Or half = "lower" Then
        oy = y + 1
        If half = "upper" Then oy = y - 1
        If BlockOf(GetBlock(x, oy, z)) = bid Then SetBlock(x, oy, z, 0)
    End If
    If bid = m.BID.piston_head Then
        PistonHeadBroken(x, y, z, st)
    End If
    DropBlockEntity(x, y, z)
    SetBlock(x, y, z, 0)
    WorldEvent(2001, x, y, z, st, p)
    If survival Then
        If b.dr >= 0 And CanHarvest(p, st) Then
            SpawnItem(x + 0.5#, y + 0.3#, z + 0.5#, { id: b.dr, c: 1, dmg: 0 }, 10)
        End If
        DamageHeldTool(p, 1)
        p.exh = p.exh + 0.005#
    End If
    BreakUnsupported(x, y + 1, z, survival)
End Sub

' Plants/torches/redstone on top of a removed block pop off.
Sub BreakUnsupported(x as Integer, y as Integer, z as Integer, drops as Boolean)
    st = GetBlock(x, y, z)
    If IsAirState(st) Then return
    If NeedsSupport(st) Then
        b = BlockInfo(st)
        half = StateProp(st, "half")
        If half = "lower" Then SetBlock(x, y + 1, z, 0)
        SetBlock(x, y, z, 0)
        If drops And b.dr >= 0 Then SpawnItem(x + 0.5#, y + 0.2#, z + 0.5#, { id: b.dr, c: 1, dmg: 0 }, 10)
        BreakUnsupported(x, y + 1, z, drops)
    End If
End Sub

Function NeedsSupport(st as Integer) as Boolean
    b = BlockInfo(st)
    If b.co = 1 Then
        ' a few collidable blocks also need a floor
        n = b.n
        return Right(n, 5) = "_door" Or n = "cactus" Or Right(n, 15) = "_pressure_plate" Or n = "repeater" Or n = "comparator"
    End If
    bid = BlockOf(st)
    If bid = m.BID.water Or bid = m.BID.lava Or bid = m.BID.fire Then return false
    n = b.n
    If Instr(1, n, "wall_") > 0 Then return false
    If Right(n, 7) = "_button" Or n = "lever" Then return false
    return true
End Function

' ------------------------------------------------------------- use item on block
Sub OnUseItemOn(p as Object, hand as Integer, x as Integer, y as Integer, z as Integer, face as Integer, cursorY as Double, seq as Integer)
    If p.dead Or p.gm = 3 Or Not InReach(p, x, y, z) Then
        AckSequence(p, seq)
        return
    End If
    clicked = GetBlock(x, y, z)
    ' interact with the block unless sneaking with an item
    held = HeldStack(p, hand)
    If Not (p.sneaking And held <> invalid) Then
        If InteractBlock(p, x, y, z, clicked) Then
            AckSequence(p, seq)
            return
        End If
    End If
    If hand = 1 Then
        held = p.inv[45]
    End If
    If held = invalid Then
        AckSequence(p, seq)
        return
    End If
    it = m.items[held.id]
    ' slab on slab -> double slab
    If it.b >= 0 And face = 1 And Right(it.n, 5) = "_slab" Then
        If BlockOf(clicked) = it.b And StateProp(clicked, "type") = "bottom" Then
            SetBlock(x, y, z, WithProp(clicked, "type", "double"))
            If p.gm <> 1 Then ConsumeHeld(p, hand, 1)
            AckSequence(p, seq)
            return
        End If
    End If
    ' target position
    tx = x : ty = y : tz = z
    If Not IsReplaceable(clicked) Then
        If face = 0 Then ty = y - 1
        If face = 1 Then ty = y + 1
        If face = 2 Then tz = z - 1
        If face = 3 Then tz = z + 1
        If face = 4 Then tx = x - 1
        If face = 5 Then tx = x + 1
    End If

    ' buckets
    If held.id = m.IID.water_bucket Or held.id = m.IID.lava_bucket Then
        If IsReplaceable(GetBlock(tx, ty, tz)) Then
            If held.id = m.IID.water_bucket Then SetBlock(tx, ty, tz, m.S.WATER) Else SetBlock(tx, ty, tz, m.S.LAVA)
            ScheduleFluid(tx, ty, tz)
            If p.gm <> 1 Then SetHeld(p, hand, { id: m.IID.bucket, c: 1, dmg: 0 })
        End If
        AckSequence(p, seq)
        return
    End If
    If held.id = m.IID.bucket Then
        AckSequence(p, seq)
        return
    End If
    If held.id = m.IID.flint_and_steel Then
        If IsAirState(GetBlock(tx, ty, tz)) Then SetBlock(tx, ty, tz, DefaultState("fire"))
        DamageHeldTool(p, 1)
        AckSequence(p, seq)
        return
    End If
    ' food is eaten via use_item, nothing to place
    If it.b < 0 Then
        If it.f <> invalid Then OnUseItem(p, hand, seq) Else AckSequence(p, seq)
        return
    End If

    If ty < -64 Or ty > 319 Or Not InWorld(FloorDiv(tx, 16), FloorDiv(tz, 16)) Then
        AckSequence(p, seq)
        return
    End If
    cur = GetBlock(tx, ty, tz)
    If Not IsReplaceable(cur) Then
        SendBlockTo(p, tx, ty, tz)
        AckSequence(p, seq)
        return
    End If
    st = PlacementState(p, it.b, face, cursorY, tx, ty, tz)
    If st < 0 Then
        SendBlockTo(p, tx, ty, tz)
        AckSequence(p, seq)
        return
    End If
    If IsSolidState(st) And BlockIntersectsPlayer(tx, ty, tz) Then
        SendBlockTo(p, tx, ty, tz)
        AckSequence(p, seq)
        return
    End If
    If Not SetBlock(tx, ty, tz, st) Then
        SendBlockTo(p, tx, ty, tz)
        AckSequence(p, seq)
        return
    End If
    ' second half for doors / tall blocks
    If StateProp(st, "half") = "lower" Then
        up = WithProp(st, "half", "upper")
        If IsReplaceable(GetBlock(tx, ty + 1, tz)) Then SetBlock(tx, ty + 1, tz, up)
    End If
    CreateBlockEntity(tx, ty, tz, st)
    If p.gm <> 1 Then ConsumeHeld(p, hand, 1)
    AckSequence(p, seq)
End Sub

Function BlockForItem(iid as Integer) as Integer
    b = m.items[iid].b
    If b < 0 Then return -1
    return m.blocks[b].d
End Function

Function BlockIntersectsPlayer(x as Integer, y as Integer, z as Integer) as Boolean
    For Each k In m.players
        o = m.players[k]
        If Not o.dead And o.gm <> 3 Then
            If o.x + 0.3# > x And o.x - 0.3# < x + 1 And o.z + 0.3# > z And o.z - 0.3# < z + 1 And o.y + 1.8# > y And o.y < y + 1 Then return true
        End If
    End For
    return false
End Function

' Horizontal facing the player looks toward.
Function LookFacing(p as Object) as String
    yaw = p.yaw - Int(p.yaw / 360#) * 360#
    If yaw < 0 Then yaw = yaw + 360#
    If yaw >= 45# And yaw < 135# Then return "west"
    If yaw >= 135# And yaw < 225# Then return "north"
    If yaw >= 225# And yaw < 315# Then return "east"
    return "south"
End Function

Function Opposite(f as String) as String
    If f = "north" Then return "south"
    If f = "south" Then return "north"
    If f = "east" Then return "west"
    If f = "west" Then return "east"
    If f = "up" Then return "down"
    return "up"
End Function

Function FaceName(face as Integer) as String
    return m.FACES[face]
End Function

' Computes the block state for a placement (orientation, wall variants...).
Function PlacementState(p as Object, bid as Integer, face as Integer, cursorY as Double, x as Integer, y as Integer, z as Integer) as Integer
    b = m.blocks[bid]
    n = b.n
    st = b.d
    ' torches on walls
    If face >= 2 And (n = "torch" Or n = "redstone_torch" Or n = "soul_torch") Then
        wn = "wall_torch"
        If n = "redstone_torch" Then wn = "redstone_wall_torch"
        If n = "soul_torch" Then wn = "soul_wall_torch"
        st = WithProp(DefaultState(wn), "facing", FaceName(face))
        return st
    End If
    If face = 0 And (n = "torch" Or n = "redstone_torch") Then return -1
    look = LookFacing(p)
    If HasProp(st, "axis") Then
        If face <= 1 Then
            st = WithProp(st, "axis", "y")
        Else If face <= 3 Then
            st = WithProp(st, "axis", "z")
        Else
            st = WithProp(st, "axis", "x")
        End If
    End If
    If HasProp(st, "facing") Then
        fv = ""
        For Each pv In b.p
            If pv[0] = "facing" Then fv = pv[1]
        End For
        sixWay = (fv.Count() = 6)
        lookTowards = (Right(n, 7) = "_stairs" Or Right(n, 5) = "_door" Or Right(n, 11) = "_fence_gate" Or n = "repeater" Or n = "comparator" Or Right(n, 4) = "_bed")
        If n = "lever" Or Right(n, 7) = "_button" Then
            If face <= 1 Then
                st = WithProp(st, "face", "floor")
                If face = 0 Then st = WithProp(st, "face", "ceiling")
                st = WithProp(st, "facing", look)
            Else
                st = WithProp(st, "face", "wall")
                st = WithProp(st, "facing", FaceName(face))
            End If
        Else If sixWay Then
            ' pistons, dispensers, observers face away from the player
            pitch = p.pitch
            If pitch > 50# Then
                f = "up"
            Else If pitch < -50# Then
                f = "down"
            Else
                f = Opposite(look)
            End If
            If n = "observer" Then f = Opposite(f)
            st = WithProp(st, "facing", f)
        Else If lookTowards Then
            st = WithProp(st, "facing", look)
            If n = "repeater" Or n = "comparator" Then st = WithProp(st, "facing", Opposite(look))
        Else If Right(n, 9) = "_trapdoor" Then
            If face >= 2 Then st = WithProp(st, "facing", FaceName(face)) Else st = WithProp(st, "facing", Opposite(look))
        Else
            st = WithProp(st, "facing", Opposite(look))
        End If
    End If
    ' slabs / stairs / trapdoors: top or bottom half
    If HasProp(st, "type") And Right(n, 5) = "_slab" Then
        If face = 0 Or (face >= 2 And cursorY > 0.5#) Then st = WithProp(st, "type", "top")
    End If
    If HasProp(st, "half") And (Right(n, 7) = "_stairs" Or Right(n, 9) = "_trapdoor") Then
        If face = 0 Or (face >= 2 And cursorY > 0.5#) Then st = WithProp(st, "half", "top") Else st = WithProp(st, "half", "bottom")
    End If
    If n = "redstone_wire" Then st = RedstoneWireDefault()
    ' blocks that need a floor
    If NeedsSupport(st) And Instr(1, n, "wall_") = 0 Then
        below = GetBlock(x, y - 1, z)
        If Not IsSolidState(below) Then return -1
    End If
    return st
End Function

' Right-click interactions. Returns true if the click was consumed.
Function InteractBlock(p as Object, x as Integer, y as Integer, z as Integer, st as Integer) as Boolean
    bid = BlockOf(st)
    n = m.blocks[bid].n
    If bid = m.BID.crafting_table Then
        OpenCrafting(p)
        return true
    Else If bid = m.BID.chest Then
        OpenChest(p, x, y, z)
        return true
    Else If bid = m.BID.furnace Then
        OpenFurnace(p, x, y, z)
        return true
    Else If n = "lever" Then
        np = "true"
        If StateProp(st, "powered") = "true" Then np = "false"
        SetBlock(x, y, z, WithProp(st, "powered", np))
        return true
    Else If Right(n, 7) = "_button" Then
        If StateProp(st, "powered") = "false" Then
            SetBlock(x, y, z, WithProp(st, "powered", "true"))
            dly = 30
            If n = "stone_button" Or n = "polished_blackstone_button" Then dly = 20
            ScheduleTick(x, y, z, dly)
        End If
        return true
    Else If (Right(n, 5) = "_door" And n <> "iron_door") Or (Right(n, 9) = "_trapdoor" And n <> "iron_trapdoor") Or Right(n, 11) = "_fence_gate" Then
        nv = "true"
        If StateProp(st, "open") = "true" Then nv = "false"
        SetBlock(x, y, z, WithProp(st, "open", nv))
        half = StateProp(st, "half")
        If Right(n, 5) = "_door" Then
            oy = y + 1
            If half = "upper" Then oy = y - 1
            o = GetBlock(x, oy, z)
            If BlockOf(o) = bid Then SetBlock(x, oy, z, WithProp(o, "open", nv))
        End If
        return true
    Else If n = "repeater" Then
        d = StateProp(st, "delay").ToInt() + 1
        If d > 4 Then d = 1
        SetBlock(x, y, z, WithProp(st, "delay", IStr(d)))
        return true
    Else If n = "comparator" Then
        md = "subtract"
        If StateProp(st, "mode") = "subtract" Then md = "compare"
        SetBlock(x, y, z, WithProp(st, "mode", md))
        return true
    End If
    return false
End Function

' ------------------------------------------------------------------ chat
Sub OnChat(p as Object, msg as String)
    BroadcastChat("<" + p.name + "> " + msg, "white")
End Sub

Sub SendCommandTree(c as Object)
    cmds = ["help", "gamemode", "time", "weather", "tp", "give", "spawn", "save", "kill", "list", "seed", "stats", "setspawn", "clear"]
    pk = NewBA()
    W_VarInt(pk, &h11)
    n = 1 + cmds.Count() * 2
    W_VarInt(pk, n)
    ' root
    pk.Push(0)
    W_VarInt(pk, cmds.Count())
    For i = 0 To cmds.Count() - 1 : W_VarInt(pk, 1 + i * 2) : End For
    For i = 0 To cmds.Count() - 1
        ' literal, executable, child = greedy string argument
        pk.Push(1 Or 4)
        W_VarInt(pk, 1)
        W_VarInt(pk, 2 + i * 2)
        W_String(pk, cmds[i])
        ' argument "args": brigadier:string greedy
        pk.Push(2 Or 4)
        W_VarInt(pk, 0)
        W_String(pk, "args")
        W_VarInt(pk, 5)
        W_VarInt(pk, 2)
    End For
    W_VarInt(pk, 0)
    Send(c, pk)
End Sub

Sub OnCommand(p as Object, line as String)
    parts = line.Trim().Split(" ")
    If parts.Count() = 0 Then return
    cmd = LCase(parts[0])
    c = p.conn
    LogMsg(p.name + " issued /" + line)
    If cmd = "help" Then
        SendChat(c, "Commands: /gamemode <mode> [player], /time set <day|night|noon|midnight|n>, /weather <clear|rain>, /tp <x y z|player>, /give <item> [count], /spawn, /setspawn, /save, /kill, /clear, /list, /seed, /stats", "aqua")
    Else If cmd = "gamemode" Then
        If parts.Count() < 2 Then
            SendChat(c, "Usage: /gamemode <survival|creative|adventure|spectator> [player]", "red")
            return
        End If
        g = GamemodeId(parts[1])
        If g < 0 Then
            SendChat(c, "Unknown game mode", "red")
            return
        End If
        t = p
        If parts.Count() >= 3 Then t = FindPlayer(parts[2])
        If t = invalid Then
            SendChat(c, "Player not found", "red")
            return
        End If
        SetGamemode(t, g)
        gmNames = ["Survival", "Creative", "Adventure", "Spectator"]
        SendChat(c, "Set " + t.name + "'s game mode to " + gmNames[g], "gray")
    Else If cmd = "time" Then
        If parts.Count() >= 3 And LCase(parts[1]) = "set" Then
            v = LCase(parts[2])
            t = -1
            If v = "day" Then t = 1000
            If v = "noon" Then t = 6000
            If v = "night" Then t = 13000
            If v = "midnight" Then t = 18000
            If t < 0 Then t = v.ToInt()
            m.world.time = t Mod 24000
            For Each k In m.players : SendTime(m.players[k].conn) : End For
            SendChat(c, "Set the time to " + IStr(m.world.time), "gray")
        Else
            SendChat(c, "Time is " + IStr(m.world.time), "gray")
        End If
    Else If cmd = "weather" Then
        If parts.Count() >= 2 Then SetRain(LCase(parts[1]) <> "clear")
    Else If cmd = "tp" Then
        If parts.Count() = 4 Then
            TeleportPlayer(p, parts[1].ToFloat() * 1#, parts[2].ToFloat() * 1#, parts[3].ToFloat() * 1#)
        Else If parts.Count() = 2 Then
            t = FindPlayer(parts[1])
            If t <> invalid Then TeleportPlayer(p, t.x, t.y, t.z) Else SendChat(c, "Player not found", "red")
        End If
    Else If cmd = "give" Then
        If parts.Count() < 2 Then return
        id = ItemIdByName(LCase(parts[1]))
        If id <= 0 Then
            SendChat(c, "Unknown item " + parts[1], "red")
            return
        End If
        cnt = 1
        If parts.Count() >= 3 Then cnt = parts[2].ToInt()
        If cnt < 1 Then cnt = 1
        If cnt > 640 Then cnt = 640
        GiveItem(p, id, cnt)
        SendChat(c, "Gave " + IStr(cnt) + " " + m.items[id].n, "gray")
    Else If cmd = "spawn" Then
        w = m.world
        TeleportPlayer(p, w.spawnX + 0.5#, w.spawnY * 1#, w.spawnZ + 0.5#)
    Else If cmd = "setspawn" Then
        w = m.world
        w.spawnX = FloorD(p.x) : w.spawnY = FloorD(p.y) : w.spawnZ = FloorD(p.z)
        w.dirty = true
        SendChat(c, "World spawn set", "gray")
    Else If cmd = "save" Then
        SaveWorld(true)
    Else If cmd = "kill" Then
        DamagePlayer(p, 1000#, "generic_kill", -1)
    Else If cmd = "clear" Then
        For i = 0 To 45 : p.inv[i] = invalid : End For
        SendFullInventory(p)
    Else If cmd = "list" Then
        names = []
        For Each k In m.players : names.Push(m.players[k].name) : End For
        SendChat(c, IStr(names.Count()) + "/" + IStr(m.cfg.maxPlayers) + " online: " + names.Join(", "), "gray")
    Else If cmd = "seed" Then
        SendChat(c, "Seed: " + IStr(m.world.seed), "gray")
    Else If cmd = "stats" Then
        SendChat(c, StatsLine(), "gray")
    Else
        SendChat(c, "Unknown command. Type /help", "red")
    End If
End Sub

Function FindPlayer(name as String) as Object
    For Each k In m.players
        If LCase(m.players[k].name) = LCase(name) Then return m.players[k]
    End For
    return invalid
End Function

Sub SetGamemode(p as Object, g as Integer)
    p.gm = g
    SendGameEvent(p.conn, 3, g * 1#)
    SendAbilities(p)
    pk = NewBA()
    W_VarInt(pk, &h3E)
    pk.Push(&h04)
    W_VarInt(pk, 1)
    W_UUID(pk, p.uuid)
    W_VarInt(pk, g)
    Broadcast(pk, invalid)
End Sub

Sub SetRain(isOn as Boolean)
    w = m.world
    w.raining = isOn
    For Each k In m.players
        c = m.players[k].conn
        If isOn Then
            SendGameEvent(c, 1, 0#)
            SendGameEvent(c, 7, 1#)
        Else
            SendGameEvent(c, 2, 0#)
            SendGameEvent(c, 7, 0#)
        End If
    End For
End Sub

' ------------------------------------------------------------------ keep alive
Sub KeepAlives()
    For Each k In m.players
        p = m.players[k]
        If m.tick - p.kaSent >= 300 Then
            If Not p.kaOk Then
                Kick(p.conn, "Timed out")
            Else
                p.kaOk = false
                p.kaSent = m.tick
                pk = NewBA() : W_VarInt(pk, &h26) : W_Long(pk, m.tick) : Send(p.conn, pk)
            End If
        End If
    End For
End Sub
