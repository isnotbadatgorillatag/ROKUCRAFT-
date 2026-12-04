' ============================================================================
' tick.brs - scheduled block ticks, neighbour updates, fluids, gravity blocks,
'            redstone (dust, torches, repeaters, levers, buttons, pressure
'            plates, lamps, doors/trapdoors/gates, pistons, sticky pistons)
'
' Block changes enqueue neighbour updates (bounded per game tick so a large
' cascade is spread over several ticks instead of freezing the TV).
' Redstone timing follows game ticks (1 redstone tick = 2 game ticks).
' ============================================================================

Sub InitTicks()
    m.sched = {}         ' tick(str) -> [[x,y,z], ...]
    m.schedSet = {}      ' "x,y,z" -> true
    m.updQ = []
    m.updSet = {}
    m.DX = [0, 0, 0, 0, -1, 1]
    m.DY = [-1, 1, 0, 0, 0, 0]
    m.DZ = [0, 0, -1, 1, 0, 0]
    m.OPP = [1, 0, 3, 2, 5, 4]
    m.FACES = ["down", "up", "north", "south", "west", "east"]
    m.WIRE_SIDES = ["", "", "north", "south", "west", "east"]
    k = {}
    For bid = 0 To m.blocks.Count() - 1
        n = m.blocks[bid].n
        kind = ""
        If n = "redstone_wire" Then
            kind = "wire"
        Else If n = "redstone_torch" Then
            kind = "torch"
        Else If n = "redstone_wall_torch" Then
            kind = "walltorch"
        Else If n = "repeater" Then
            kind = "repeater"
        Else If n = "redstone_lamp" Then
            kind = "lamp"
        Else If n = "lever" Then
            kind = "lever"
        Else If Right(n, 7) = "_button" Then
            kind = "button"
        Else If Right(n, 15) = "_pressure_plate" Then
            kind = "plate"
        Else If n = "redstone_block" Then
            kind = "rblock"
        Else If Right(n, 5) = "_door" Then
            kind = "door"
        Else If Right(n, 9) = "_trapdoor" Or Right(n, 11) = "_fence_gate" Then
            kind = "openable"
        Else If n = "piston" Or n = "sticky_piston" Then
            kind = "piston"
        Else If n = "water" Or n = "lava" Then
            kind = "fluid"
        Else If n = "sand" Or n = "red_sand" Or n = "gravel" Or Right(n, 15) = "_concrete_powder" Then
            kind = "gravity"
        Else If n = "tnt" Then
            kind = "tnt"
        End If
        If kind <> "" Then k[IStr(bid)] = kind
    End For
    m.rsKind = k
End Sub

Function KindOf(st as Integer) as String
    key = IStr(BlockOf(st))
    If m.rsKind.DoesExist(key) Then return m.rsKind[key]
    return ""
End Function

Function DirX(d as Integer) as Integer
    return m.DX[d]
End Function
Function DirY(d as Integer) as Integer
    return m.DY[d]
End Function
Function DirZ(d as Integer) as Integer
    return m.DZ[d]
End Function
' 0 down, 1 up, 2 north, 3 south, 4 west, 5 east
Function DirIndex(name as String) as Integer
    If name = "down" Then return 0
    If name = "up" Then return 1
    If name = "north" Then return 2
    If name = "south" Then return 3
    If name = "west" Then return 4
    return 5
End Function
Function OppDir(d as Integer) as Integer
    return m.OPP[d]
End Function

' ---------------------------------------------------------------- scheduling
Sub ScheduleTick(x as Integer, y as Integer, z as Integer, delay as Integer)
    pk = BEKey(x, y, z)
    If m.schedSet.DoesExist(pk) Then return
    m.schedSet[pk] = true
    t = IStr(m.tick + MaxI(1, delay))
    lst = m.sched[t]
    If lst = invalid Then
        lst = []
        m.sched[t] = lst
    End If
    lst.Push([x, y, z])
End Sub

Sub RunScheduledTicks()
    t = IStr(m.tick)
    lst = m.sched[t]
    If lst = invalid Then return
    m.sched.Delete(t)
    For Each q In lst
        m.schedSet.Delete(BEKey(q[0], q[1], q[2]))
        ScheduledTick(q[0], q[1], q[2])
    End For
End Sub

' Called by SetBlock after every gameplay change.
Sub OnBlockChanged(x as Integer, y as Integer, z as Integer, state as Integer, oldState as Integer)
    QueueUpdate(x, y, z)
    For d = 0 To 5
        QueueUpdate(x + DirX(d), y + DirY(d), z + DirZ(d))
    End For
    ' redstone reaches one block further (strong power through blocks,
    ' wires stepping up/down)
    rs = false
    If m.cfg.redstone Then
        k1 = KindOf(state) : k2 = KindOf(oldState)
        rs = (k1 <> "" And k1 <> "fluid" And k1 <> "gravity") Or (k2 <> "" And k2 <> "fluid" And k2 <> "gravity")
        ' an opaque block next to redstone can carry/stop power
        If Not rs And (IsOpaqueState(state) <> IsOpaqueState(oldState)) Then rs = true
    End If
    If rs Then
        For d = 0 To 5
            nx = x + DirX(d) : ny = y + DirY(d) : nz = z + DirZ(d)
            For e = 0 To 5
                QueueUpdate(nx + DirX(e), ny + DirY(e), nz + DirZ(e))
            End For
        End For
    End If
End Sub

Sub QueueUpdate(x as Integer, y as Integer, z as Integer)
    If y < -64 Or y > 319 Then return
    k = BEKey(x, y, z)
    If m.updSet.DoesExist(k) Then return
    m.updSet[k] = true
    m.updQ.Push([x, y, z])
End Sub

Sub ProcessUpdates(budget as Integer)
    n = 0
    While m.updQ.Count() > 0 And n < budget
        q = m.updQ.Shift()
        m.updSet.Delete(BEKey(q[0], q[1], q[2]))
        If PeekBlock(q[0], q[1], q[2]) >= 0 Then BlockUpdate(q[0], q[1], q[2])
        n = n + 1
    End While
    m.stats.updates = m.stats.updates + n
End Sub

' Reaction of a block to a change next to it.
Sub BlockUpdate(x as Integer, y as Integer, z as Integer)
    st = GetBlock(x, y, z)
    If IsAirState(st) Then return
    kind = KindOf(st)
    If kind = "" Then
        If NeedsSupport(st) Then
            below = GetBlock(x, y - 1, z)
            If Not IsSolidState(below) And Not (BlockOf(below) = BlockOf(st)) Then
                b = BlockInfo(st)
                SetBlock(x, y, z, 0)
                If b.dr >= 0 Then SpawnItem(x + 0.5#, y + 0.2#, z + 0.5#, { id: b.dr, c: 1, dmg: 0 }, 10)
            End If
        End If
        return
    End If
    If kind = "fluid" Then
        If m.cfg.fluidFlow Then
            If IsLavaState(st) Then ScheduleTick(x, y, z, 30) Else ScheduleTick(x, y, z, 5)
        End If
        return
    End If
    If kind = "gravity" Then
        below = GetBlock(x, y - 1, z)
        If IsAirState(below) Or IsWaterState(below) Or IsLavaState(below) Then ScheduleTick(x, y, z, 2)
        return
    End If
    If Not m.cfg.redstone Then return
    If kind = "wire" Then
        UpdateWire(x, y, z, st)
    Else If kind = "torch" Or kind = "walltorch" Then
        ScheduleTick(x, y, z, 2)
    Else If kind = "repeater" Then
        want = RepeaterInput(x, y, z, st) > 0
        has = StateProp(st, "powered") = "true"
        If want <> has Then ScheduleTick(x, y, z, StateProp(st, "delay").ToInt() * 2)
    Else If kind = "lamp" Then
        want = BlockPowered(x, y, z, -1)
        If want <> (StateProp(st, "lit") = "true") Then
            If want Then SetBlock(x, y, z, WithProp(st, "lit", "true")) Else ScheduleTick(x, y, z, 4)
        End If
    Else If kind = "door" Or kind = "openable" Then
        want = BlockPowered(x, y, z, -1)
        If kind = "door" Then
            ' a door is powered if either half is
            If StateProp(st, "half") = "upper" Then want = want Or BlockPowered(x, y - 1, z, -1) Else want = want Or BlockPowered(x, y + 1, z, -1)
        End If
        If want <> (StateProp(st, "powered") = "true") Then
            ov = "false"
            If want Then ov = "true"
            ns = WithProp(WithProp(st, "powered", ov), "open", ov)
            SetBlock(x, y, z, ns)
        End If
    Else If kind = "piston" Then
        UpdatePiston(x, y, z, st)
    Else If kind = "plate" Then
        If StateProp(st, "powered") = "true" Then ScheduleTick(x, y, z, 20)
    Else If kind = "tnt" Then
        ' TNT is not simulated (no explosions yet)
    End If
End Sub

Sub ScheduledTick(x as Integer, y as Integer, z as Integer)
    st = GetBlock(x, y, z)
    kind = KindOf(st)
    If kind = "fluid" Then
        FluidTick(x, y, z, st)
    Else If kind = "gravity" Then
        GravityTick(x, y, z, st)
    Else If kind = "button" Then
        If StateProp(st, "powered") = "true" Then SetBlock(x, y, z, WithProp(st, "powered", "false"))
    Else If kind = "plate" Then
        If Not EntityOnBlock(x, y, z) Then
            If StateProp(st, "powered") = "true" Then SetBlock(x, y, z, WithProp(st, "powered", "false"))
        Else
            ScheduleTick(x, y, z, 20)
        End If
    Else If kind = "torch" Or kind = "walltorch" Then
        If kind = "torch" Then
            ad = 0
        Else
            ad = OppDir(DirIndex(StateProp(st, "facing")))
        End If
        powered = WeakPower(x + DirX(ad), y + DirY(ad), z + DirZ(ad)) > 0
        lit = (StateProp(st, "lit") = "true")
        If powered = lit Then
            If powered Then SetBlock(x, y, z, WithProp(st, "lit", "false")) Else SetBlock(x, y, z, WithProp(st, "lit", "true"))
        End If
    Else If kind = "repeater" Then
        want = RepeaterInput(x, y, z, st) > 0
        If want Then SetBlock(x, y, z, WithProp(st, "powered", "true")) Else SetBlock(x, y, z, WithProp(st, "powered", "false"))
        ' notify the block in front and its neighbours
        od = OppDir(DirIndex(StateProp(st, "facing")))
        ost = GetBlock(x + DirX(od), y, z + DirZ(od))
        OnBlockChanged(x + DirX(od), y, z + DirZ(od), ost, ost)
    Else If kind = "lamp" Then
        If Not BlockPowered(x, y, z, -1) Then SetBlock(x, y, z, WithProp(st, "lit", "false"))
    End If
End Sub

' ---------------------------------------------------------------- power model
' Power that the block at (x,y,z) emits directly toward direction d.
Function EmitPower(x as Integer, y as Integer, z as Integer, d as Integer) as Integer
    st = GetBlock(x, y, z)
    kind = KindOf(st)
    If kind = "" Then return 0
    If kind = "rblock" Then return 15
    If kind = "lever" Or kind = "button" Or kind = "plate" Then
        If StateProp(st, "powered") = "true" Then return 15
        return 0
    End If
    If kind = "torch" Then
        If StateProp(st, "lit") = "true" And d <> 0 Then return 15
        return 0
    End If
    If kind = "walltorch" Then
        If StateProp(st, "lit") = "true" And d <> OppDir(DirIndex(StateProp(st, "facing"))) Then return 15
        return 0
    End If
    If kind = "repeater" Then
        If StateProp(st, "powered") = "true" And d = OppDir(DirIndex(StateProp(st, "facing"))) Then return 15
        return 0
    End If
    If kind = "wire" Then
        pw = StateProp(st, "power").ToInt()
        If pw = 0 Or d = 1 Then return 0
        If d = 0 Then return pw
        If WirePointsTo(st, d) Then return pw
        return 0
    End If
    return 0
End Function

Function WirePointsTo(st as Integer, d as Integer) as Boolean
    names = m.WIRE_SIDES
    cn = StateProp(st, names[d]) <> "none"
    co = StateProp(st, names[OppDir(d)]) <> "none"
    ' count connections
    cnt = 0
    For i = 2 To 5
        If StateProp(st, names[i]) <> "none" Then cnt = cnt + 1
    End For
    If cnt = 0 Then return true
    return cn
End Function

' Strong power into a solid block from attached sources (not from wires).
Function StrongPower(x as Integer, y as Integer, z as Integer) as Integer
    best = 0
    For d = 0 To 5
        nx = x + DirX(d) : ny = y + DirY(d) : nz = z + DirZ(d)
        st = GetBlock(nx, ny, nz)
        kind = KindOf(st)
        If kind <> "" And kind <> "wire" Then
            od = OppDir(d)   ' direction from neighbour back to this block
            pw = 0
            If kind = "lever" Or kind = "button" Then
                If StateProp(st, "powered") = "true" And AttachedDir(st) = od Then pw = 15
            Else If kind = "torch" Then
                If od = 1 And StateProp(st, "lit") = "true" Then pw = 15
            Else If kind = "repeater" Or kind = "plate" Then
                pw = EmitPower(nx, ny, nz, od)
                If kind = "plate" And od <> 0 Then pw = 0
            End If
            If pw > best Then best = pw
        End If
    End For
    return best
End Function

' Direction (from a lever/button) toward the block it hangs on.
Function AttachedDir(st as Integer) as Integer
    f = StateProp(st, "face")
    If f = "floor" Then return 0
    If f = "ceiling" Then return 1
    return OppDir(DirIndex(StateProp(st, "facing")))
End Function

' Weak power into a solid block: strong power or a wire on top/pointing in.
Function WeakPower(x as Integer, y as Integer, z as Integer) as Integer
    best = StrongPower(x, y, z)
    For d = 1 To 5
        nx = x + DirX(d) : ny = y + DirY(d) : nz = z + DirZ(d)
        st = GetBlock(nx, ny, nz)
        If KindOf(st) = "wire" Then
            pw = EmitPower(nx, ny, nz, OppDir(d))
            If pw > best Then best = pw
        End If
    End For
    return best
End Function

' Is a component at (x,y,z) receiving power? skipDir: direction not to consider.
Function BlockPowered(x as Integer, y as Integer, z as Integer, skipDir as Integer) as Boolean
    For d = 0 To 5
        If d <> skipDir Then
            nx = x + DirX(d) : ny = y + DirY(d) : nz = z + DirZ(d)
            If EmitPower(nx, ny, nz, OppDir(d)) > 0 Then return true
            nst = GetBlock(nx, ny, nz)
            If IsOpaqueState(nst) Then
                If WeakPower(nx, ny, nz) > 0 Then return true
            End If
        End If
    End For
    return false
End Function

Function RepeaterInput(x as Integer, y as Integer, z as Integer, st as Integer) as Integer
    fd = DirIndex(StateProp(st, "facing"))
    nx = x + DirX(fd) : nz = z + DirZ(fd)
    pw = EmitPower(nx, y, nz, OppDir(fd))
    nst = GetBlock(nx, y, nz)
    If IsOpaqueState(nst) Then pw = MaxI(pw, WeakPower(nx, y, nz))
    return pw
End Function

' ---------------------------------------------------------------- wire
Function RedstoneWireDefault() as Integer
    st = DefaultState("redstone_wire")
    For Each s In ["north", "south", "east", "west"]
        st = WithProp(st, s, "none")
    End For
    return WithProp(st, "power", "0")
End Function

Function ConnectsTo(st as Integer, d as Integer) as Boolean
    kind = KindOf(st)
    If kind = "" Or kind = "fluid" Or kind = "gravity" Or kind = "lamp" Or kind = "door" Or kind = "openable" Or kind = "piston" Or kind = "tnt" Then return false
    If kind = "repeater" Then
        fd = DirIndex(StateProp(st, "facing"))
        return fd = d Or fd = OppDir(d)
    End If
    return true
End Function

Sub UpdateWire(x as Integer, y as Integer, z as Integer, st as Integer)
    names = m.WIRE_SIDES
    aboveOpaque = IsOpaqueState(GetBlock(x, y + 1, z))
    pw = 0
    conn = ["", "", "none", "none", "none", "none"]
    For d = 2 To 5
        nx = x + DirX(d) : nz = z + DirZ(d)
        nst = GetBlock(nx, y, nz)
        nk = KindOf(nst)
        If nk = "wire" Then
            conn[d] = "side"
            pw = MaxI(pw, StateProp(nst, "power").ToInt() - 1)
        Else
            If ConnectsTo(nst, d) Then conn[d] = "side"
            ' step up
            If Not aboveOpaque And IsOpaqueState(nst) Then
                up = GetBlock(nx, y + 1, nz)
                If KindOf(up) = "wire" Then
                    conn[d] = "up"
                    pw = MaxI(pw, StateProp(up, "power").ToInt() - 1)
                End If
            End If
            ' step down
            If Not IsOpaqueState(nst) Then
                dn = GetBlock(nx, y - 1, nz)
                If KindOf(dn) = "wire" Then
                    conn[d] = "side"
                    pw = MaxI(pw, StateProp(dn, "power").ToInt() - 1)
                End If
            End If
        End If
    End For
    ' direct sources and strongly powered blocks
    For d = 0 To 5
        nx = x + DirX(d) : ny = y + DirY(d) : nz = z + DirZ(d)
        nst = GetBlock(nx, ny, nz)
        If KindOf(nst) <> "wire" Then
            pw = MaxI(pw, EmitPower(nx, ny, nz, OppDir(d)))
            If IsOpaqueState(nst) Then pw = MaxI(pw, StrongPower(nx, ny, nz))
        End If
    End For
    If pw < 0 Then pw = 0
    ' a single connection becomes a straight line
    cnt = 0 : only = -1
    For d = 2 To 5
        If conn[d] <> "none" Then
            cnt = cnt + 1 : only = d
        End If
    End For
    If cnt = 1 Then conn[OppDir(only)] = "side"
    ns = st
    For d = 2 To 5 : ns = WithProp(ns, names[d], conn[d]) : End For
    ns = WithProp(ns, "power", IStr(pw))
    If ns <> st Then SetBlock(x, y, z, ns)
End Sub

' ---------------------------------------------------------------- pistons
Function Pushable(st as Integer) as Integer
    ' 0 immovable, 1 pushable, 2 destroyed when pushed
    If IsAirState(st) Then return 2
    b = BlockInfo(st)
    bid = BlockOf(st)
    If b.h < 0 Or bid = m.BID.obsidian Or bid = m.BID.chest Or bid = m.BID.furnace Or bid = m.BID.piston_head Then return 0
    If (bid = m.BID.piston Or bid = m.BID.sticky_piston) And StateProp(st, "extended") = "true" Then return 0
    If b.co = 0 Then return 2
    return 1
End Function

Sub UpdatePiston(x as Integer, y as Integer, z as Integer, st as Integer)
    fd = DirIndex(StateProp(st, "facing"))
    want = BlockPowered(x, y, z, fd)
    ext = StateProp(st, "extended") = "true"
    sticky = (BlockOf(st) = m.BID.sticky_piston)
    dx = DirX(fd) : dy = DirY(fd) : dz = DirZ(fd)
    If want And Not ext Then
        ' find the line of blocks to push
        n = 0
        cx = x + dx : cy = y + dy : cz = z + dz
        While true
            cst = GetBlock(cx, cy, cz)
            pr = Pushable(cst)
            If pr = 0 Then return
            If pr = 2 Then Exit While
            n = n + 1
            If n > 12 Then return
            cx = cx + dx : cy = cy + dy : cz = cz + dz
        End While
        ' destroy the block at the end of the line if it is fragile
        endSt = GetBlock(cx, cy, cz)
        If Not IsAirState(endSt) Then
            b = BlockInfo(endSt)
            SetBlock(cx, cy, cz, 0)
            If b.dr >= 0 Then SpawnItem(cx + 0.5#, cy + 0.5#, cz + 0.5#, { id: b.dr, c: 1, dmg: 0 }, 10)
        End If
        For i = n To 1 Step -1
            sx = x + dx * i : sy = y + dy * i : sz = z + dz * i
            SetBlock(sx + dx, sy + dy, sz + dz, GetBlock(sx, sy, sz))
        End For
        head = WithProp(DefaultState("piston_head"), "facing", StateProp(st, "facing"))
        If sticky Then head = WithProp(head, "type", "sticky") Else head = WithProp(head, "type", "normal")
        head = WithProp(head, "short", "false")
        SetBlock(x, y, z, WithProp(st, "extended", "true"))
        SetBlock(x + dx, y + dy, z + dz, head)
    Else If Not want And ext Then
        SetBlock(x, y, z, WithProp(st, "extended", "false"))
        hx = x + dx : hy = y + dy : hz = z + dz
        If BlockOf(GetBlock(hx, hy, hz)) = m.BID.piston_head Then SetBlock(hx, hy, hz, 0)
        If sticky Then
            px = hx + dx : py = hy + dy : pz = hz + dz
            pst = GetBlock(px, py, pz)
            If Pushable(pst) = 1 Then
                SetBlock(hx, hy, hz, pst)
                SetBlock(px, py, pz, 0)
            End If
        End If
    End If
End Sub

' Breaking a piston head retracts its piston.
Sub PistonHeadBroken(x as Integer, y as Integer, z as Integer, st as Integer)
    bd = OppDir(DirIndex(StateProp(st, "facing")))
    bx = x + DirX(bd) : by = y + DirY(bd) : bz = z + DirZ(bd)
    pst = GetBlock(bx, by, bz)
    If KindOf(pst) = "piston" Then SetBlock(bx, by, bz, WithProp(pst, "extended", "false"))
End Sub

' ---------------------------------------------------------------- plates
Function EntityOnBlock(x as Integer, y as Integer, z as Integer) as Boolean
    For Each k In m.players
        p = m.players[k]
        If Not p.dead And p.gm <> 3 And FloorD(p.x) = x And FloorD(p.z) = z And FloorD(p.y + 0.01#) = y Then return true
    End For
    For Each k In m.entities
        e = m.entities[k]
        If e.kind = "mob" And FloorD(e.x) = x And FloorD(e.z) = z And FloorD(e.y + 0.01#) = y Then return true
    End For
    return false
End Function

Sub CheckPressurePlate(x as Integer, y as Integer, z as Integer)
    st = PeekBlock(x, y, z)
    If st <= 0 Then return
    If KindOf(st) = "plate" And StateProp(st, "powered") = "false" Then
        SetBlock(x, y, z, WithProp(st, "powered", "true"))
        ScheduleTick(x, y, z, 20)
    End If
End Sub

' ---------------------------------------------------------------- gravity
Sub GravityTick(x as Integer, y as Integer, z as Integer, st as Integer)
    ny = y
    While ny > -64
        b = GetBlock(x, ny - 1, z)
        If IsAirState(b) Or IsWaterState(b) Or IsLavaState(b) Or (Not IsSolidState(b) And NeedsSupport(b)) Then
            ny = ny - 1
        Else
            Exit While
        End If
    End While
    If ny = y Then return
    SetBlock(x, y, z, 0)
    SetBlock(x, ny, z, st)
End Sub

' ---------------------------------------------------------------- fluids
Function FluidAmount(st as Integer, water as Boolean) as Integer
    If water Then
        If Not IsWaterState(st) Then return 0
    Else
        If Not IsLavaState(st) Then return 0
    End If
    lv = StateProp(st, "level").ToInt()
    If lv = 0 Or lv >= 8 Then return 8
    return 8 - lv
End Function

Function FluidState(water as Boolean, amount as Integer, falling as Boolean) as Integer
    If water Then base = m.S.WATER Else base = m.S.LAVA
    If falling Then return WithProp(base, "level", "8")
    If amount >= 8 Then return base
    return WithProp(base, "level", IStr(8 - amount))
End Function

Sub ScheduleFluid(x as Integer, y as Integer, z as Integer)
    st = GetBlock(x, y, z)
    If IsLavaState(st) Then ScheduleTick(x, y, z, 30) Else ScheduleTick(x, y, z, 5)
End Sub

Sub NotifyFluidNeighbors(x as Integer, y as Integer, z as Integer)
    For d = 0 To 5
        QueueUpdate(x + DirX(d), y + DirY(d), z + DirZ(d))
    End For
End Sub

Sub FluidTick(x as Integer, y as Integer, z as Integer, st as Integer)
    water = IsWaterState(st)
    lv = StateProp(st, "level").ToInt()
    source = (lv = 0)
    drop = 1
    delay = 5
    If Not water Then
        drop = 2 : delay = 30
    End If

    ' lava meets water
    If Not water Then
        For d = 1 To 5
            If IsWaterState(GetBlock(x + DirX(d), y + DirY(d), z + DirZ(d))) Then
                If source Then SetBlock(x, y, z, DefaultState("obsidian")) Else SetBlock(x, y, z, DefaultState("cobblestone"))
                return
            End If
        End For
    End If

    amount = 8
    If Not source Then
        above = GetBlock(x, y + 1, z)
        falling = (FluidAmount(above, water) > 0)
        If falling Then
            newAmt = 8
        Else
            mx = 0 : sources = 0
            For d = 2 To 5
                nst = GetBlock(x + DirX(d), y, z + DirZ(d))
                a = FluidAmount(nst, water)
                If a > mx Then mx = a
                If a > 0 And StateProp(nst, "level") = "0" Then sources = sources + 1
            End For
            newAmt = mx - drop
            ' infinite water source
            If water And sources >= 2 Then
                bl = GetBlock(x, y - 1, z)
                If IsSolidState(bl) Or bl = m.S.WATER Then
                    newAmt = 8
                    falling = false
                    source = true
                End If
            End If
        End If
        If newAmt <= 0 Then
            SetBlock(x, y, z, 0)
            return
        End If
        If source Then
            ns = FluidState(water, 8, false)
        Else
            ns = FluidState(water, newAmt, falling)
        End If
        If ns <> st Then
            SetBlock(x, y, z, ns)
            st = ns
        End If
        amount = newAmt
    End If

    ' flow down first
    below = GetBlock(x, y - 1, z)
    If y > -64 And CanFlowInto(below, water) Then
        If Not water And IsWaterState(below) Then
            SetBlock(x, y - 1, z, DefaultState("stone"))
        Else If FluidAmount(below, water) = 0 Or StateProp(below, "level").ToInt() < 8 And StateProp(below, "level") <> "0" Then
            SetBlock(x, y - 1, z, FluidState(water, 8, true))
            ScheduleTick(x, y - 1, z, delay)
        End If
        If Not source Then return
    End If
    ' then sideways
    nxt = amount - drop
    If amount >= 8 Then nxt = 8 - drop
    If nxt <= 0 Then return
    For d = 2 To 5
        nx = x + DirX(d) : nz = z + DirZ(d)
        nst = GetBlock(nx, y, nz)
        If CanFlowInto(nst, water) And FluidAmount(nst, water) < nxt Then
            If Not water And IsWaterState(nst) Then
                SetBlock(nx, y, nz, DefaultState("cobblestone"))
            Else
                If Not IsAirState(nst) And FluidAmount(nst, water) = 0 Then
                    b = BlockInfo(nst)
                    If b.dr >= 0 Then SpawnItem(nx + 0.5#, y + 0.2#, nz + 0.5#, { id: b.dr, c: 1, dmg: 0 }, 10)
                End If
                SetBlock(nx, y, nz, FluidState(water, nxt, false))
                ScheduleTick(nx, y, nz, delay)
            End If
        End If
    End For
End Sub

Function CanFlowInto(st as Integer, water as Boolean) as Boolean
    If IsAirState(st) Then return true
    If FluidAmount(st, water) > 0 Then return true
    If Not water And IsWaterState(st) Then return true
    If IsSolidState(st) Then return false
    k = KindOf(st)
    If k = "lever" Or k = "button" Or k = "door" Or k = "openable" Then return false
    b = BlockOf(st)
    If b = m.BID.water Or b = m.BID.lava Then return false
    return NeedsSupport(st)
End Function
