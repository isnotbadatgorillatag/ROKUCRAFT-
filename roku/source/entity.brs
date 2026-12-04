' ============================================================================
' entity.brs - dropped items, mobs (AI, spawning, combat), player health,
'              hunger, eating, environmental damage, death and respawn
' ============================================================================

Sub InitEntities()
    m.entities = {}
    m.itemCount = 0
    m.hostileCount = 0
    m.passiveCount = 0
    I = m.IID
    m.MOBS = {
        zombie: { hp: 20, hostile: true, speed: 0.115#, dmg: 3, burns: true, drops: [[I.rotten_flesh, 0, 2]] },
        spider: { hp: 16, hostile: true, speed: 0.15#, dmg: 2, burns: false, drops: [[I["string"], 0, 2], [I.spider_eye, 0, 1]] },
        cow: { hp: 10, hostile: false, speed: 0.06#, dmg: 0, burns: false, drops: [[I.beef, 1, 3], [I.leather, 0, 2]] },
        pig: { hp: 10, hostile: false, speed: 0.06#, dmg: 0, burns: false, drops: [[I.porkchop, 1, 3]] },
        sheep: { hp: 8, hostile: false, speed: 0.06#, dmg: 0, burns: false, drops: [[I.mutton, 1, 2], [I.white_wool, 1, 1]] },
        chicken: { hp: 4, hostile: false, speed: 0.05#, dmg: 0, burns: false, drops: [[I.chicken, 1, 1], [I.feather, 0, 2]] }
    }
End Sub

Function Atan2(y as Double, x as Double) as Double
    If x > 0 Then return Atn(y / x)
    If x < 0 And y >= 0 Then return Atn(y / x) + 3.14159265#
    If x < 0 And y < 0 Then return Atn(y / x) - 3.14159265#
    If y > 0 Then return 1.5707963#
    If y < 0 Then return -1.5707963#
    return 0#
End Function

' ------------------------------------------------------------- spawn / despawn
Function SpawnItem(x as Double, y as Double, z as Double, s as Object, delay as Integer) as Object
    If s = invalid Then return invalid
    If s.c <= 0 Then return invalid
    If m.itemCount >= m.cfg.maxItemEntities Then RemoveOldestItem()
    e = {
        eid: NextEid(), uuid: RandomUUID(), kind: "item", etype: m.ids.entity.item, dead: false, blocked: false,
        x: x, y: y, z: z, vx: (Rnd(0) - 0.5#) * 0.2#, vy: 0.2#, vz: (Rnd(0) - 0.5#) * 0.2#,
        yaw: 0#, pitch: 0#, onGround: false, age: 0, pickup: delay, stack: CopyStack(s),
        sx: x, sy: y, sz: z, syaw: 0#
    }
    m.entities[IStr(e.eid)] = e
    m.itemCount = m.itemCount + 1
    Broadcast(SpawnEntityPacket(e), invalid)
    Broadcast(ItemMetaPacket(e), invalid)
    return e
End Function

Sub RemoveOldestItem()
    oldest = invalid
    For Each k In m.entities
        e = m.entities[k]
        If e.kind = "item" Then
            If oldest = invalid Then
                oldest = e
            Else If e.age > oldest.age Then
                oldest = e
            End If
        End If
    End For
    If oldest <> invalid Then RemoveEntity(oldest)
End Sub

Function SpawnMob(name as String, x as Double, y as Double, z as Double) as Object
    def = m.MOBS[name]
    e = {
        eid: NextEid(), uuid: RandomUUID(), kind: "mob", name: name, def: def,
        etype: m.ids.entity[name], dead: false, blocked: false, x: x, y: y, z: z, vx: 0#, vy: 0#, vz: 0#,
        yaw: Rnd(0) * 360#, pitch: 0#, onGround: false, age: 0, hp: def.hp * 1#,
        target: invalid, wanderT: 0, dirx: 0#, dirz: 0#, cooldown: 0, dying: -1,
        burning: false, hurtTick: -100, sx: x, sy: y, sz: z, syaw: 0#
    }
    m.entities[IStr(e.eid)] = e
    If def.hostile Then m.hostileCount = m.hostileCount + 1 Else m.passiveCount = m.passiveCount + 1
    Broadcast(SpawnEntityPacket(e), invalid)
    return e
End Function

Sub RemoveEntity(e as Object)
    k = IStr(e.eid)
    If Not m.entities.DoesExist(k) Then return
    m.entities.Delete(k)
    If e.kind = "item" Then
        m.itemCount = m.itemCount - 1
    Else If e.def.hostile Then
        m.hostileCount = m.hostileCount - 1
    Else
        m.passiveCount = m.passiveCount - 1
    End If
    Broadcast(DestroyPacket([e.eid]), invalid)
End Sub

Function SpawnEntityPacket(e as Object) as Object
    pk = NewBA()
    W_VarInt(pk, &h01)
    W_VarInt(pk, e.eid)
    W_UUID(pk, e.uuid)
    W_VarInt(pk, e.etype)
    W_Double(pk, e.x) : W_Double(pk, e.y) : W_Double(pk, e.z)
    W_Angle(pk, e.pitch) : W_Angle(pk, e.yaw) : W_Angle(pk, e.yaw)
    W_VarInt(pk, 0)
    W_Short(pk, Int(e.vx * 8000#)) : W_Short(pk, Int(e.vy * 8000#)) : W_Short(pk, Int(e.vz * 8000#))
    return pk
End Function

Function ItemMetaPacket(e as Object) as Object
    pk = NewBA()
    W_VarInt(pk, &h58)
    W_VarInt(pk, e.eid)
    pk.Push(8) : W_VarInt(pk, 7) : W_Slot(pk, e.stack)
    pk.Push(255)
    return pk
End Function

Function FlagsMetaPacket(eid as Integer, flags as Integer) as Object
    pk = NewBA()
    W_VarInt(pk, &h58)
    W_VarInt(pk, eid)
    pk.Push(0) : W_VarInt(pk, 0) : pk.Push(flags)
    pk.Push(255)
    return pk
End Function

' Sends every existing entity to a newly joined player.
Sub SendExistingEntities(p as Object)
    For Each k In m.entities
        e = m.entities[k]
        Send(p.conn, SpawnEntityPacket(e))
        If e.kind = "item" Then Send(p.conn, ItemMetaPacket(e))
    End For
End Sub

' ---------------------------------------------------------------- physics
' Moves an entity with gravity and simple block collision (point + height).
Sub MoveEntity(e as Object, height as Double)
    e.vy = e.vy - 0.04#
    fx = FloorD(e.x) : fz = FloorD(e.z)
    feet = PeekBlock(fx, FloorD(e.y), fz)
    If feet < 0 Then
        ' chunk not loaded: freeze
        e.vx = 0# : e.vy = 0# : e.vz = 0#
        return
    End If
    inWater = IsWaterState(feet) Or IsLavaState(feet)
    If inWater Then
        e.vy = e.vy * 0.8# + 0.035#
        If e.vy > 0.1# Then e.vy = 0.1#
    End If
    ny = e.y + e.vy
    e.onGround = false
    If e.vy <= 0 Then
        below = PeekBlock(fx, FloorD(ny), fz)
        If below > 0 And IsSolidState(below) Then
            ny = FloorD(ny) + 1#
            e.vy = 0#
            e.onGround = true
        End If
    Else
        head = PeekBlock(fx, FloorD(ny + height), fz)
        If head > 0 And IsSolidState(head) Then
            ny = e.y
            e.vy = 0#
        End If
    End If
    nx = e.x + e.vx : nz = e.z + e.vz
    hb = PeekBlock(FloorD(nx), FloorD(ny + 0.05#), FloorD(nz))
    hb2 = PeekBlock(FloorD(nx), FloorD(ny + height * 0.9#), FloorD(nz))
    blocked = false
    If hb > 0 Then blocked = IsSolidState(hb)
    If hb2 > 0 And Not blocked Then blocked = IsSolidState(hb2)
    If blocked Then
        nx = e.x : nz = e.z
        e.blocked = true
    Else
        e.blocked = false
    End If
    ' pushed out of a block we are stuck in
    cur = PeekBlock(FloorD(nx), FloorD(ny + 0.01#), FloorD(nz))
    If cur > 0 And IsSolidState(cur) Then
        ny = FloorD(ny) + 1#
        e.vy = 0#
    End If
    e.x = nx : e.y = ny : e.z = nz
    f = 0.98#
    If e.onGround Then f = 0.588#
    e.vx = e.vx * f : e.vz = e.vz * f
    e.vy = e.vy * 0.98#
    If ny < -128 Then e.dead = true
End Sub

Sub SyncEntity(e as Object)
    dx = Int((e.x - e.sx) * 4096#)
    dy = Int((e.y - e.sy) * 4096#)
    dz = Int((e.z - e.sz) * 4096#)
    rot = (e.yaw <> e.syaw)
    If dx = 0 And dy = 0 And dz = 0 And Not rot Then return
    pk = NewBA()
    If Abs(dx) < 32000 And Abs(dy) < 32000 And Abs(dz) < 32000 And (e.age Mod 100) <> 0 Then
        W_VarInt(pk, &h2F)
        W_VarInt(pk, e.eid)
        W_Short(pk, dx) : W_Short(pk, dy) : W_Short(pk, dz)
        W_Angle(pk, e.yaw) : W_Angle(pk, e.pitch)
        W_Bool(pk, e.onGround)
        e.sx = e.sx + dx / 4096# : e.sy = e.sy + dy / 4096# : e.sz = e.sz + dz / 4096#
    Else
        W_VarInt(pk, &h70)
        W_VarInt(pk, e.eid)
        W_Double(pk, e.x) : W_Double(pk, e.y) : W_Double(pk, e.z)
        W_Angle(pk, e.yaw) : W_Angle(pk, e.pitch)
        W_Bool(pk, e.onGround)
        e.sx = e.x : e.sy = e.y : e.sz = e.z
    End If
    Broadcast(pk, invalid)
    If rot And e.kind = "mob" Then
        hp = NewBA() : W_VarInt(hp, &h48) : W_VarInt(hp, e.eid) : W_Angle(hp, e.yaw)
        Broadcast(hp, invalid)
        e.syaw = e.yaw
    End If
End Sub

' ---------------------------------------------------------------- tick
Sub TickEntities()
    dead = []
    For Each k In m.entities
        e = m.entities[k]
        e.age = e.age + 1
        If e.kind = "item" Then
            TickItem(e)
        Else
            TickMob(e)
        End If
        If e.dead Then dead.Push(e)
    End For
    For Each e In dead : RemoveEntity(e) : End For
End Sub

Sub TickItem(e as Object)
    If e.age > 6000 Then
        e.dead = true
        return
    End If
    If e.pickup > 0 Then e.pickup = e.pickup - 1
    If Not e.onGround Or AbsD(e.vx) + AbsD(e.vz) > 0.001# Or (e.age Mod 20) = 0 Then MoveEntity(e, 0.25#)
    If (e.age Mod 2) = 0 Then SyncEntity(e)
    If e.pickup = 0 Then
        For Each pk In m.players
            p = m.players[pk]
            If Not p.dead And p.gm <> 3 Then
                dx = p.x - e.x : dz = p.z - e.z : dy = e.y - p.y
                If dx * dx + dz * dz < 1.2# And dy > -0.7# And dy < 2.2# Then
                    before = e.stack.c
                    rest = AddToInventory(p, CopyStack(e.stack))
                    taken = before - rest
                    If taken > 0 Then
                        cp = NewBA()
                        W_VarInt(cp, &h6F) : W_VarInt(cp, e.eid) : W_VarInt(cp, p.eid) : W_VarInt(cp, taken)
                        Broadcast(cp, invalid)
                        SendWindowContents(p)
                        BroadcastEquipment(p)
                        If rest <= 0 Then
                            e.dead = true
                            return
                        End If
                        e.stack.c = rest
                        Broadcast(ItemMetaPacket(e), invalid)
                    End If
                End If
            End If
        End For
    End If
End Sub

Function IsDay() as Boolean
    t = m.world.time
    return t < 12500 Or t > 23500
End Function

Function NearestPlayer(x as Double, y as Double, z as Double, maxD as Double, survivalOnly as Boolean) as Object
    best = invalid
    bd = maxD * maxD
    For Each k In m.players
        p = m.players[k]
        ok = Not p.dead And p.gm <> 3
        If survivalOnly Then ok = ok And (p.gm = 0 Or p.gm = 2)
        If ok Then
            dx = p.x - x : dy = p.y - y : dz = p.z - z
            d = dx * dx + dy * dy + dz * dz
            If d < bd Then
                bd = d
                best = p
            End If
        End If
    End For
    return best
End Function

Sub TickMob(e as Object)
    def = e.def
    If e.dying >= 0 Then
        e.dying = e.dying - 1
        If e.dying <= 0 Then
            MobDrops(e)
            e.dead = true
        End If
        return
    End If
    ' only simulate near players
    anyNear = NearestPlayer(e.x, e.y, e.z, m.cfg.simulationDistance * 16#, false)
    If anyNear = invalid Then
        If def.hostile And e.age > 600 Then e.dead = true
        return
    End If
    If e.cooldown > 0 Then e.cooldown = e.cooldown - 1

    ' AI
    tgt = invalid
    If def.hostile Then
        If Not (IsDay() And e.name = "spider") Then tgt = NearestPlayer(e.x, e.y, e.z, 16#, true)
    End If
    If tgt <> invalid Then
        dx = tgt.x - e.x : dz = tgt.z - e.z
        dist = Sqr(dx * dx + dz * dz)
        If dist > 0.01# Then
            e.dirx = dx / dist : e.dirz = dz / dist
        End If
        sp = def.speed
        If dist < 1.3# And AbsD(tgt.y - e.y) < 1.6# Then
            sp = 0#
            If e.cooldown = 0 Then
                e.cooldown = 20
                DamagePlayer(tgt, def.dmg * 1#, "mob_attack", e.eid)
                KnockPlayer(tgt, e.dirx * 0.4#, 0.3#, e.dirz * 0.4#)
            End If
        End If
    Else
        e.wanderT = e.wanderT - 1
        If e.wanderT <= 0 Then
            e.wanderT = 60 + Rnd(120)
            If Rnd(0) < 0.5# Then
                a = Rnd(0) * 6.2831853#
                e.dirx = Cos(a) : e.dirz = Sin(a)
            Else
                e.dirx = 0# : e.dirz = 0#
            End If
        End If
        sp = def.speed
    End If
    If e.dirx <> 0 Or e.dirz <> 0 Then
        e.vx = e.vx * 0.5# + e.dirx * sp
        e.vz = e.vz * 0.5# + e.dirz * sp
        e.yaw = Atan2(-e.dirx, e.dirz) * 57.29578#
    End If
    MoveEntity(e, 1.8#)
    ' step up one block when blocked
    If e.blocked And e.onGround Then e.vy = 0.42#
    ' burn in daylight
    If def.burns And IsDay() And (e.age Mod 20) = 0 Then
        ch = PeekChunk(FloorDiv(FloorD(e.x), 16), FloorDiv(FloorD(e.z), 16))
        If ch <> invalid Then
            lx = FloorD(e.x) - ch.x * 16 : lz = FloorD(e.z) - ch.z * 16
            exposed = e.y > ch.h[lz * 16 + lx]
            If exposed <> e.burning Then
                e.burning = exposed
                If exposed Then Broadcast(FlagsMetaPacket(e.eid, 1), invalid) Else Broadcast(FlagsMetaPacket(e.eid, 0), invalid)
            End If
            If exposed Then HurtMob(e, 1#, "on_fire", invalid)
        End If
    End If
    If e.dead Then return
    SyncEntity(e)
End Sub

Sub HurtMob(e as Object, dmg as Double, src as String, attacker as Object)
    If e.dying >= 0 Then return
    If m.tick - e.hurtTick < 10 Then return
    e.hurtTick = m.tick
    e.hp = e.hp - dmg
    pk = NewBA()
    W_VarInt(pk, &h1A)
    W_VarInt(pk, e.eid)
    W_VarInt(pk, DamageTypeId(src))
    If attacker = invalid Then
        W_VarInt(pk, 0) : W_VarInt(pk, 0)
    Else
        W_VarInt(pk, attacker.eid + 1) : W_VarInt(pk, attacker.eid + 1)
    End If
    W_Bool(pk, false)
    Broadcast(pk, invalid)
    If e.hp <= 0 Then
        e.dying = 20
        st = NewBA() : W_VarInt(st, &h1F) : W_Int(st, e.eid) : st.Push(3)
        Broadcast(st, invalid)
    End If
End Sub

Sub MobDrops(e as Object)
    For Each d In e.def.drops
        n = d[1] + Rnd(d[2] - d[1] + 1) - 1
        If n > 0 Then SpawnItem(e.x, e.y + 0.5#, e.z, { id: d[0], c: n, dmg: 0 }, 10)
    End For
End Sub

Function DamageTypeId(name as String) as Integer
    If m.ids.damage.DoesExist(name) Then return m.ids.damage[name]
    return m.ids.damage["generic"]
End Function

' ---------------------------------------------------------------- spawning
Sub SpawnMobs()
    If Not m.cfg.spawnMobs Or m.players.Count() = 0 Then return
    keys = m.players.Keys()
    p = m.players[keys[Rnd(keys.Count()) - 1]]
    If p.dead Then return
    ' hostile: surface at night, or underground at any time
    If m.hostileCount < m.cfg.maxHostileMobs Then
        a = Rnd(0) * 6.2831853#
        d = 18# + Rnd(0) * 20#
        x = FloorD(p.x + Cos(a) * d) : z = FloorD(p.z + Sin(a) * d)
        ch = PeekChunk(FloorDiv(x, 16), FloorDiv(z, 16))
        If ch <> invalid Then
            lx = x - ch.x * 16 : lz = z - ch.z * 16
            top = ch.h[lz * 16 + lx]
            y = -999
            If p.y < top - 8 Then
                ' cave spawn: scan near the player's height for air with floor
                For dy = 6 To -6 Step -1
                    yy = FloorD(p.y) + dy
                    If yy < top - 4 And IsAirState(GetBlock(x, yy, z)) And IsAirState(GetBlock(x, yy + 1, z)) And IsSolidState(GetBlock(x, yy - 1, z)) Then
                        y = yy
                        Exit For
                    End If
                End For
            Else If Not IsDay() Then
                st = GetBlock(x, top, z)
                If IsSolidState(st) And IsAirState(GetBlock(x, top + 1, z)) Then y = top + 1
            End If
            If y > -999 Then
                If Rnd(0) < 0.75# Then nm = "zombie" Else nm = "spider"
                SpawnMob(nm, x + 0.5#, y * 1#, z + 0.5#)
            End If
        End If
    End If
    ' passive: grass in daylight near players
    If m.passiveCount < m.cfg.maxPassiveMobs And IsDay() And Rnd(0) < 0.25# Then
        a = Rnd(0) * 6.2831853#
        d = 16# + Rnd(0) * 24#
        x = FloorD(p.x + Cos(a) * d) : z = FloorD(p.z + Sin(a) * d)
        ch = PeekChunk(FloorDiv(x, 16), FloorDiv(z, 16))
        If ch <> invalid Then
            lx = x - ch.x * 16 : lz = z - ch.z * 16
            top = ch.h[lz * 16 + lx]
            If GetBlock(x, top, z) = m.S.GRASS Then
                names = ["cow", "pig", "sheep", "chicken"]
                nm = names[Rnd(4) - 1]
                For i = 1 To 2 + Rnd(2) - 1
                    If m.passiveCount < m.cfg.maxPassiveMobs Then SpawnMob(nm, x + 0.5# + Rnd(0), top + 1#, z + 0.5# + Rnd(0))
                End For
            End If
        End If
    End If
End Sub

' ---------------------------------------------------------------- combat
Sub OnAttack(p as Object, targetEid as Integer)
    If p.dead Or p.gm = 3 Then return
    dmg = 1#
    held = p.inv[36 + p.held]
    If held <> invalid Then
        t = m.items[held.id].t
        If t <> invalid Then dmg = t.d * 1#
    End If
    ' falling critical hit
    If Not p.onGround And p.fallDist > 0 Then dmg = dmg * 1.5#
    yr = p.yaw * 0.0174532925#
    kx = -Sin(yr) * 0.4# : kz = Cos(yr) * 0.4#
    e = m.entities[IStr(targetEid)]
    If e <> invalid Then
        If e.kind = "mob" Then
            dx = e.x - p.x : dz = e.z - p.z
            If dx * dx + dz * dz > 49# Then return
            HurtMob(e, dmg, "player_attack", p)
            e.vx = e.vx + kx : e.vz = e.vz + kz : e.vy = 0.36#
            DamageHeldTool(p, 1)
            p.exh = p.exh + 0.1#
        End If
        return
    End If
    t = m.players[IStr(targetEid)]
    If t <> invalid And m.cfg.pvp Then
        DamagePlayer(t, dmg, "player_attack", p.eid)
        KnockPlayer(t, kx, 0.36#, kz)
        DamageHeldTool(p, 1)
    End If
End Sub

Sub KnockPlayer(p as Object, vx as Double, vy as Double, vz as Double)
    If p.gm = 1 Or p.gm = 3 Then return
    pk = NewBA()
    W_VarInt(pk, &h5A)
    W_VarInt(pk, p.eid)
    W_Short(pk, Int(vx * 8000#)) : W_Short(pk, Int(vy * 8000#)) : W_Short(pk, Int(vz * 8000#))
    Send(p.conn, pk)
End Sub

' ------------------------------------------------------------- player health
Sub SendHealth(p as Object)
    pk = NewBA()
    W_VarInt(pk, &h5D)
    W_Float(pk, p.health)
    W_VarInt(pk, p.food)
    W_Float(pk, p.sat)
    Send(p.conn, pk)
End Sub

Sub SendXp(p as Object)
    pk = NewBA()
    W_VarInt(pk, &h5C)
    W_Float(pk, 0#)
    W_VarInt(pk, p.xpLevel)
    W_VarInt(pk, 0)
    Send(p.conn, pk)
End Sub

Function ArmorPoints(p as Object) as Integer
    pts = 0
    For i = 5 To 8
        s = p.inv[i]
        If s <> invalid Then
            ar = m.items[s.id].ar
            If ar <> invalid Then pts = pts + ar.pts
        End If
    End For
    return pts
End Function

Sub DamagePlayer(p as Object, amount as Double, src as String, attackerEid as Integer)
    If p.dead Then return
    kill = (src = "generic_kill")
    If (p.gm = 1 Or p.gm = 3) And Not kill Then return
    If m.tick - p.hurtTick < 10 And Not kill Then return
    If src = "mob_attack" Or src = "player_attack" Or src = "explosion" Then
        pts = ArmorPoints(p)
        If pts > 20 Then pts = 20
        amount = amount * (1# - pts / 25#)
        ' armor wears out
        For i = 5 To 8
            s = p.inv[i]
            If s <> invalid Then
                it = m.items[s.id]
                If it.DoesExist("md") Then
                    md = it.md
                    s.dmg = s.dmg + 1
                    If s.dmg >= md Then p.inv[i] = invalid
                End If
            End If
        End For
    End If
    p.hurtTick = m.tick
    p.health = p.health - amount
    p.exh = p.exh + 0.1#
    pk = NewBA()
    W_VarInt(pk, &h1A)
    W_VarInt(pk, p.eid)
    W_VarInt(pk, DamageTypeId(src))
    If attackerEid >= 0 Then
        W_VarInt(pk, attackerEid + 1) : W_VarInt(pk, attackerEid + 1)
    Else
        W_VarInt(pk, 0) : W_VarInt(pk, 0)
    End If
    W_Bool(pk, false)
    Broadcast(pk, invalid)
    If p.health <= 0 Then
        p.health = 0#
        SendHealth(p)
        PlayerDied(p, src, attackerEid)
    Else
        SendHealth(p)
    End If
End Sub

Function DeathMessage(p as Object, src as String, attackerEid as Integer) as String
    who = ""
    If attackerEid >= 0 Then
        a = m.entities[IStr(attackerEid)]
        If a <> invalid Then who = a.name
        o = m.players[IStr(attackerEid)]
        If o <> invalid Then who = o.name
    End If
    If src = "fall" Then return p.name + " hit the ground too hard"
    If src = "drown" Then return p.name + " drowned"
    If src = "lava" Then return p.name + " tried to swim in lava"
    If src = "starve" Then return p.name + " starved to death"
    If src = "out_of_world" Then return p.name + " fell out of the world"
    If src = "generic_kill" Then return p.name + " was killed"
    If who <> "" Then return p.name + " was slain by " + who
    return p.name + " died"
End Function

Sub PlayerDied(p as Object, src as String, attackerEid as Integer)
    p.dead = true
    p.eating = invalid
    msg = DeathMessage(p, src, attackerEid)
    pk = NewBA()
    W_VarInt(pk, &h3C)
    W_VarInt(pk, p.eid)
    W_NbtText(pk, msg)
    Send(p.conn, pk)
    ' others see the death animation via health = 0
    mp = NewBA()
    W_VarInt(mp, &h58)
    W_VarInt(mp, p.eid)
    mp.Push(9) : W_VarInt(mp, 3) : W_Float(mp, 0#)
    mp.Push(255)
    Broadcast(mp, p)
    BroadcastChat(msg, "white")
    CloseWindow(p, false)
    ReturnTransient(p)
    If Not m.cfg.keepInventory Then
        For i = 1 To 45
            s = p.inv[i]
            If s <> invalid Then
                e = SpawnItem(p.x, p.y + 1#, p.z, s, 40)
                If e <> invalid Then
                    e.vx = (Rnd(0) - 0.5#) * 0.5# : e.vz = (Rnd(0) - 0.5#) * 0.5#
                End If
                p.inv[i] = invalid
            End If
        End For
        p.xpLevel = 0
    End If
End Sub

Sub Respawn(p as Object)
    w = m.world
    p.dead = false
    p.health = 20# : p.food = 20 : p.sat = 5# : p.exh = 0#
    p.fallDist = 0# : p.air = 300
    pk = NewBA()
    W_VarInt(pk, &h47)
    W_VarInt(pk, m.ids.dimension.overworld)
    W_String(pk, "minecraft:overworld")
    W_Long(pk, w.seed)
    pk.Push(p.gm)
    pk.Push(255)
    W_Bool(pk, false) : W_Bool(pk, false)
    W_Bool(pk, false)
    W_VarInt(pk, 0)
    pk.Push(0)
    Send(p.conn, pk)
    SendAbilities(p)
    hp = NewBA() : W_VarInt(hp, &h53) : hp.Push(p.held) : Send(p.conn, hp)
    p.sent = {}
    SendGameEvent(p.conn, 13, 0#)
    p.ccx = 999999
    TeleportPlayer(p, w.spawnX + 0.5#, w.spawnY * 1#, w.spawnZ + 0.5#)
    SendTime(p.conn)
    SendFullInventory(p)
    SendHealth(p)
    SendXp(p)
    Broadcast(DestroyPacket([p.eid]), p)
    p.sx = p.x : p.sy = p.y : p.sz = p.z
    For Each k In m.players
        o = m.players[k]
        If o.eid <> p.eid Then
            Send(o.conn, SpawnPlayerPacket(p))
            Send(o.conn, PlayerMetaPacket(p))
            SendEquipmentTo(o.conn, p)
        End If
    End For
End Sub

' Starts eating (food) or uses a bucket.
Sub OnUseItem(p as Object, hand as Integer, seq as Integer)
    AckSequence(p, seq)
    s = HeldStack(p, hand)
    If s = invalid Or p.dead Then return
    it = m.items[s.id]
    If it.f <> invalid Then
        If p.food < 20 Or p.gm = 1 Or it.n = "golden_apple" Or it.n = "chorus_fruit" Then
            p.eating = { hand: hand, ticks: 32, id: s.id }
            If it.n = "dried_kelp" Then p.eating.ticks = 16
        End If
        return
    End If
    If s.id = m.IID.bucket Then
        ' raycast for a fluid source along the look vector
        yr = p.yaw * 0.0174532925# : pr = p.pitch * 0.0174532925#
        dx = -Sin(yr) * Cos(pr) : dy = -Sin(pr) : dz = Cos(yr) * Cos(pr)
        ex = p.x : ey = p.y + 1.62# : ez = p.z
        For i = 1 To 50
            ex = ex + dx * 0.1# : ey = ey + dy * 0.1# : ez = ez + dz * 0.1#
            bx = FloorD(ex) : by = FloorD(ey) : bz = FloorD(ez)
            st = GetBlock(bx, by, bz)
            If st = m.S.WATER Or st = m.S.LAVA Then
                SetBlock(bx, by, bz, 0)
                NotifyFluidNeighbors(bx, by, bz)
                If p.gm <> 1 Then
                    If st = m.S.WATER Then nid = m.IID.water_bucket Else nid = m.IID.lava_bucket
                    If s.c = 1 Then
                        SetHeld(p, hand, { id: nid, c: 1, dmg: 0 })
                    Else
                        s.c = s.c - 1
                        GiveItem(p, nid, 1)
                    End If
                End If
                return
            End If
            If IsSolidState(st) Then return
        End For
    End If
End Sub

' Per-tick survival bookkeeping for one player.
Sub TickPlayerSurvival(p as Object)
    If p.dead Then return
    ' eating
    If p.eating <> invalid Then
        s = HeldStack(p, p.eating.hand)
        If s = invalid Then
            p.eating = invalid
        Else If s.id <> p.eating.id Then
            p.eating = invalid
        Else
            p.eating.ticks = p.eating.ticks - 1
            If p.eating.ticks <= 0 Then
                f = m.items[s.id].f
                p.food = MinI(20, p.food + f[0])
                p.sat = p.sat + f[1]
                If p.sat > p.food Then p.sat = p.food * 1#
                pk = NewBA() : W_VarInt(pk, &h1F) : W_Int(pk, p.eid) : pk.Push(9) : Send(p.conn, pk)
                If p.gm <> 1 Then
                    n = m.items[s.id].n
                    If n = "mushroom_stew" Or n = "rabbit_stew" Or n = "beetroot_soup" Or n = "suspicious_stew" Then
                        SetHeld(p, p.eating.hand, { id: ItemIdByName("bowl"), c: 1, dmg: 0 })
                    Else
                        ConsumeHeld(p, p.eating.hand, 1)
                    End If
                End If
                p.eating = invalid
                SendHealth(p)
            End If
        End If
    End If
    If p.gm = 1 Or p.gm = 3 Then return

    ' hunger
    changed = false
    If p.exh >= 4# Then
        p.exh = p.exh - 4#
        If p.sat > 0 Then
            p.sat = p.sat - 1#
            If p.sat < 0 Then p.sat = 0#
        Else If p.food > 0 Then
            p.food = p.food - 1
        End If
        changed = true
    End If
    If p.food >= 18 And p.health < 20 Then
        p.regenTimer = p.regenTimer + 1
        If p.regenTimer >= 80 Then
            p.regenTimer = 0
            p.health = p.health + 1#
            If p.health > 20 Then p.health = 20#
            p.exh = p.exh + 6#
            changed = true
        End If
    Else If p.food = 0 Then
        p.starveTimer = p.starveTimer + 1
        If p.starveTimer >= 80 Then
            p.starveTimer = 0
            If p.health > 1 Or m.cfg.difficulty >= 3 Then DamagePlayer(p, 1#, "starve", -1)
        End If
    End If
    If changed Then SendHealth(p)

    ' environment (every 10 ticks)
    If (m.tick Mod 10) = 0 Then
        fx = FloorD(p.x) : fz = FloorD(p.z)
        feet = PeekBlock(fx, FloorD(p.y), fz)
        head = PeekBlock(fx, FloorD(p.y + 1.6#), fz)
        If feet >= 0 Then
            If IsLavaState(feet) Then DamagePlayer(p, 4#, "lava", -1)
        End If
        If head >= 0 Then
            If IsWaterState(head) Then
                p.air = p.air - 10
                If p.air <= -20 Then
                    p.air = 0
                    DamagePlayer(p, 2#, "drown", -1)
                End If
                SendAir(p)
            Else If p.air < 300 Then
                p.air = MinI(300, p.air + 40)
                SendAir(p)
            End If
        End If
        If p.y < -128 Then DamagePlayer(p, 4#, "out_of_world", -1)
    End If
End Sub

Sub SendAir(p as Object)
    pk = NewBA()
    W_VarInt(pk, &h58)
    W_VarInt(pk, p.eid)
    a = p.air
    If a < 0 Then a = 0
    pk.Push(1) : W_VarInt(pk, 1) : W_VarInt(pk, a)
    pk.Push(255)
    Send(p.conn, pk)
End Sub
