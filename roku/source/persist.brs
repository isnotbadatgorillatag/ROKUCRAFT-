' ============================================================================
' persist.brs - world saving / loading
'
' Roku storage facts that shape this design:
'   tmp:      erased when the channel exits
'   cachefs:  survives channel restarts, but lives in RAM: lost on reboot and
'             may be evicted by the OS when another app needs space
'   ext1:     USB is mounted read-only
'   registry: survives reboots, but only ~16-32 KB per channel
'
' So the world is never stored as chunks. Terrain is regenerated from the seed
' and only *differences* are saved: per-chunk block modifications, block
' entities (chest/furnace contents), players and world metadata. The same
' compact blob goes to the registry (durable; trimmed to registryBudgetBytes,
' chunks nearest spawn first) and to cachefs (complete). On load, the newer
' complete copy wins.
' ============================================================================

Function ZigZag(n as Integer) as Integer
    If n >= 0 Then return n * 2
    return -n * 2 - 1
End Function

Function UnZigZag(v as Integer) as Integer
    If (v And 1) = 0 Then return v \ 2
    return -((v + 1) \ 2)
End Function

Sub W_Items(b as Object, items as Object)
    n = 0
    For Each s In items
        If s <> invalid Then n = n + 1
    End For
    W_VarInt(b, n)
    For i = 0 To items.Count() - 1
        s = items[i]
        If s <> invalid Then
            b.Push(i)
            W_VarInt(b, s.id)
            b.Push(MinI(s.c, 255))
            W_VarInt(b, s.dmg)
        End If
    End For
End Sub

Sub R_Items(r as Object, items as Object)
    n = R_VarInt(r)
    For k = 1 To n
        i = R_Byte(r)
        id = R_VarInt(r)
        c = R_Byte(r)
        dmg = R_VarInt(r)
        If i < items.Count() And id > 0 And id < m.items.Count() Then items[i] = { id: id, c: c, dmg: dmg }
    End For
End Sub

' ------------------------------------------------------------------ players
Sub SavePlayerData(p as Object)
    m.world.pdata[p.uuid] = {
        x: p.x, y: p.y, z: p.z, yaw: p.yaw, gm: p.gm, health: p.health, food: p.food,
        sat: p.sat, xpLevel: p.xpLevel, inv: p.inv, dead: p.dead
    }
    m.world.dirty = true
End Sub

Sub LoadPlayerData(p as Object)
    d = m.world.pdata[p.uuid]
    If d = invalid Then
        p.y = m.world.spawnY * 1#
        return
    End If
    p.x = d.x : p.y = d.y : p.z = d.z : p.yaw = d.yaw
    p.gm = d.gm : p.health = d.health : p.food = d.food : p.sat = d.sat
    p.xpLevel = d.xpLevel
    For i = 0 To 45 : p.inv[i] = d.inv[i] : End For
    If d.dead Or p.health <= 0 Then
        p.health = 20# : p.food = 20
        p.x = m.world.spawnX + 0.5# : p.y = m.world.spawnY * 1# : p.z = m.world.spawnZ + 0.5#
    End If
    ' never spawn inside the ground
    If IsSolidState(GetBlock(FloorD(p.x), FloorD(p.y), FloorD(p.z))) Then p.y = p.y + 1#
End Sub

' ------------------------------------------------------------------ serialise
Function SerializeWorld(budget as Integer) as Object
    w = m.world
    b = NewBA()
    b.Push(82) : b.Push(67) : b.Push(87) : b.Push(49)    ' "RCW1"
    W_Int(b, w.saveCounter)
    W_Int(b, w.seed)
    W_Int(b, w.time)
    W_Int(b, w.age)
    W_VarInt(b, ZigZag(w.spawnX)) : W_VarInt(b, ZigZag(w.spawnY)) : W_VarInt(b, ZigZag(w.spawnZ))

    ' players
    W_VarInt(b, w.pdata.Count())
    For Each u In w.pdata
        d = w.pdata[u]
        W_UUID(b, u)
        W_VarInt(b, ZigZag(Int(d.x * 100#))) : W_VarInt(b, ZigZag(Int(d.y * 100#))) : W_VarInt(b, ZigZag(Int(d.z * 100#)))
        W_VarInt(b, ZigZag(Int(d.yaw)))
        b.Push(d.gm)
        b.Push(MaxI(0, MinI(255, Int(d.health * 10#))))
        b.Push(d.food)
        b.Push(Int(d.sat * 10#))
        W_VarInt(b, d.xpLevel)
        W_Items(b, d.inv)
    End For

    ' block entities
    W_VarInt(b, w.be.Count())
    For Each k In w.be
        be = w.be[k]
        If be.kind = "chest" Then b.Push(1) Else b.Push(2)
        W_VarInt(b, ZigZag(be.x)) : W_VarInt(b, ZigZag(be.y)) : W_VarInt(b, ZigZag(be.z))
        W_Items(b, be.items)
        If be.kind = "furnace" Then
            W_VarInt(b, be.burn) : W_VarInt(b, be.burnMax) : W_VarInt(b, be.cook)
        End If
    End For

    ' chunk modifications, nearest to spawn first (so trimming keeps those)
    keys = []
    For Each k In w.mods : keys.Push(k) : End For
    scx = FloorDiv(w.spawnX, 16) + w.R : scz = FloorDiv(w.spawnZ, 16) + w.R
    order = []
    For Each k In keys
        ci = k.ToInt()
        dx = (ci \ w.W) - scx : dz = (ci Mod w.W) - scz
        order.Push({ k: k, d: dx * dx + dz * dz })
    End For
    order.SortBy("d")
    chunkPos = b.Count()
    W_VarInt(b, 0)            ' placeholder byte for small counts; rewritten below
    written = 0
    body = NewBA()
    complete = true
    For Each o In order
        mods = w.mods[o.k]
        idx = []
        For Each li In mods : idx.Push(li.ToInt()) : End For
        idx.Sort()
        cb = NewBA()
        W_VarInt(cb, o.k.ToInt())
        W_VarInt(cb, idx.Count())
        prev = 0
        For Each li In idx
            W_VarInt(cb, li - prev)
            prev = li
            W_VarInt(cb, mods[IStr(li)])
        End For
        If budget > 0 And b.Count() + body.Count() + cb.Count() + 8 > budget Then
            complete = false
            Exit For
        End If
        body.Append(cb)
        written = written + 1
    End For
    ' rebuild with the real chunk count
    out = NewBA()
    For i = 0 To chunkPos - 1 : out.Push(b[i]) : End For
    W_VarInt(out, written)
    out.Append(body)
    out.Push(255)              ' end marker
    return { data: out, complete: complete, chunks: written }
End Function

Function DeserializeWorld(b as Object) as Boolean
    If b.Count() < 24 Then return false
    If b[0] <> 82 Or b[1] <> 67 Or b[2] <> 87 Or b[3] <> 49 Then return false
    r = NewReader(b, 4, b.Count())
    w = m.world
    w.saveCounter = R_Int(r)
    seed = R_Int(r)
    If seed <> w.seed Then
        LogMsg("save belongs to seed " + IStr(seed) + ", ignoring")
        return false
    End If
    w.time = R_Int(r)
    w.age = R_Int(r)
    w.spawnX = UnZigZag(R_VarInt(r)) : w.spawnY = UnZigZag(R_VarInt(r)) : w.spawnZ = UnZigZag(R_VarInt(r))
    n = R_VarInt(r)
    For i = 1 To n
        u = ""
        t = NewBA()
        For j = 0 To 15 : t.Push(R_Byte(r)) : End For
        u = LCase(t.ToHexString())
        d = {}
        d.x = UnZigZag(R_VarInt(r)) / 100# : d.y = UnZigZag(R_VarInt(r)) / 100# : d.z = UnZigZag(R_VarInt(r)) / 100#
        d.yaw = UnZigZag(R_VarInt(r)) * 1#
        d.gm = R_Byte(r)
        d.health = R_Byte(r) / 10#
        d.food = R_Byte(r)
        d.sat = R_Byte(r) / 10#
        d.xpLevel = R_VarInt(r)
        d.inv = NewSlots(46)
        R_Items(r, d.inv)
        d.dead = false
        w.pdata[u] = d
    End For
    n = R_VarInt(r)
    For i = 1 To n
        kind = "chest"
        If R_Byte(r) = 2 Then kind = "furnace"
        x = UnZigZag(R_VarInt(r)) : y = UnZigZag(R_VarInt(r)) : z = UnZigZag(R_VarInt(r))
        be = NewBlockEntity(x, y, z, kind)
        R_Items(r, be.items)
        If kind = "furnace" Then
            be.burn = R_VarInt(r) : be.burnMax = R_VarInt(r) : be.cook = R_VarInt(r)
        End If
        w.be[BEKey(x, y, z)] = be
    End For
    n = R_VarInt(r)
    cnt = 0
    For i = 1 To n
        ci = R_VarInt(r)
        k = R_VarInt(r)
        mods = {}
        li = 0
        For j = 1 To k
            li = li + R_VarInt(r)
            mods[IStr(li)] = R_VarInt(r)
            cnt = cnt + 1
        End For
        w.mods[IStr(ci)] = mods
    End For
    w.modCount = cnt
    If r.err Then
        LogMsg("save data truncated")
        return false
    End If
    return true
End Function

' ------------------------------------------------------------------ storage
Function ReadRegistryBlob() as Object
    sec = CreateObject("roRegistrySection", "rokucraft_world")
    If Not sec.Exists("parts") Then return invalid
    n = sec.Read("parts").ToInt()
    s = ""
    For i = 0 To n - 1
        s = s + sec.Read("p" + IStr(i))
    End For
    b = NewBA()
    b.FromBase64String(s)
    return b
End Function

Function WriteRegistryBlob(b as Object) as Boolean
    sec = CreateObject("roRegistrySection", "rokucraft_world")
    old = 0
    If sec.Exists("parts") Then old = sec.Read("parts").ToInt()
    s = b.ToBase64String()
    partLen = 4000
    n = (Len(s) + partLen - 1) \ partLen
    ok = true
    For i = 0 To n - 1
        If Not sec.Write("p" + IStr(i), Mid(s, i * partLen + 1, partLen)) Then ok = false
    End For
    For i = n To old - 1
        sec.Delete("p" + IStr(i))
    End For
    If Not sec.Write("parts", IStr(n)) Then ok = false
    If Not sec.Flush() Then ok = false
    return ok
End Function

Sub LoadWorld()
    w = m.world
    w.pdata = {}
    w.saveCounter = 0
    w.dirty = false
    best = invalid
    bestCounter = -1
    src = ""
    cb = NewBA()
    If cb.ReadFile("cachefs:/rokucraft_world.bin") Then
        If cb.Count() > 8 Then
            c = (cb[4] << 24) Or (cb[5] << 16) Or (cb[6] << 8) Or cb[7]
            best = cb : bestCounter = c : src = "cachefs"
        End If
    End If
    rb = ReadRegistryBlob()
    If rb <> invalid Then
        If rb.Count() > 8 Then
            c = (rb[4] << 24) Or (rb[5] << 16) Or (rb[6] << 8) Or rb[7]
            If c > bestCounter Then
                best = rb : bestCounter = c : src = "registry"
            End If
        End If
    End If
    If best <> invalid Then
        If DeserializeWorld(best) Then
            LogMsg("loaded world from " + src + " (save #" + IStr(w.saveCounter) + ", " + IStr(w.modCount) + " block changes)")
            m.stats.loadedFrom = src
            return
        End If
        ' fall back to the other copy if the preferred one is bad
        w.pdata = {} : w.mods = {} : w.be = {}
        If src = "cachefs" And rb <> invalid Then
            If DeserializeWorld(rb) Then
                m.stats.loadedFrom = "registry"
                return
            End If
        End If
        w.pdata = {} : w.mods = {} : w.be = {}
    End If
    m.stats.loadedFrom = "new world"
    LogMsg("no saved world; generating seed " + IStr(w.seed))
End Sub

Sub SaveWorld(announce as Boolean)
    t0 = CreateObject("roTimespan")
    w = m.world
    For Each k In m.players : SavePlayerData(m.players[k]) : End For
    w.saveCounter = w.saveCounter + 1
    full = SerializeWorld(0)
    okCache = full.data.WriteFile("cachefs:/rokucraft_world.bin")
    ' registry: base64 inflates by 4/3
    budget = Int(m.cfg.registryBudgetBytes * 3 / 4)
    reg = full
    If full.data.Count() > budget Then reg = SerializeWorld(budget)
    okReg = WriteRegistryBlob(reg.data)
    w.dirty = false
    msg = "World saved (" + IStr(full.data.Count()) + " bytes, " + IStr(w.modCount) + " block changes"
    If Not reg.complete Then
        msg = msg + "; durable copy holds " + IStr(reg.chunks) + " of " + IStr(full.chunks) + " chunks"
    End If
    If Not okReg Then msg = msg + "; REGISTRY WRITE FAILED"
    If Not okCache Then msg = msg + "; cache write failed"
    msg = msg + ", " + IStr(t0.TotalMilliseconds()) + " ms)"
    m.stats.lastSave = msg
    m.stats.saveBytes = full.data.Count()
    m.stats.regComplete = reg.complete
    LogMsg(msg)
    If announce Or Not reg.complete Or Not okReg Then BroadcastChat(msg, "gray")
End Sub
