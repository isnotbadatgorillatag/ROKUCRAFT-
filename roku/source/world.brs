' ============================================================================
' world.brs - chunk storage, block access, heightmaps, chunk/light encoding
'
' World: bounded square of (2R x 2R) chunks centred on 0,0 (R = worldRadiusChunks).
' Height: vanilla overworld, y = -64 .. 319, 24 sections.
'
' Section = { pal: [stateIds], d: roByteArray(4096) | invalid }
'   d == invalid  -> whole section is pal[0]
'   d holds palette indices (1 byte each) stored in *network order*: the
'   protocol packs 8-bit entries into big-endian longs, so entry i lives at
'   byte (i - (i mod 8)) + 7 - (i mod 8). Storing in that order lets chunk
'   encoding append the array directly.
'
' Persistence model: chunks are regenerated from the seed; only player
' modifications ("mods") and block entities are saved (see persist.brs).
' ============================================================================

Sub InitWorld()
    cfg = m.cfg
    R = cfg.worldRadiusChunks
    w = {}
    w.R = R
    w.W = R * 2
    w.chunks = CreateObject("roArray", w.W * w.W, true)
    For i = 0 To w.W * w.W - 1
        w.chunks[i] = invalid
    End For
    w.loaded = 0
    w.seed = cfg.seed
    w.seedOff = (cfg.seed Mod 100000) * 0.01337#
    w.mods = {}        ' chunkIndex(str) -> { localIdx(str): state }
    w.be = {}          ' "x,y,z" -> block entity
    w.time = 1000      ' day time 0..23999
    w.age = 0
    w.raining = false
    w.weatherTimer = 12000
    w.spawnX = 0 : w.spawnY = 80 : w.spawnZ = 0
    w.modCount = 0
    m.world = w

    z = CreateObject("roByteArray")
    z[4095] = 0
    m.ZERO4096 = z
    f = CreateObject("roByteArray")
    For i = 0 To 2047 : f.Push(255) : End For
    m.FULLLIGHT = f
End Sub

Function ChunkIndex(cx as Integer, cz as Integer) as Integer
    w = m.world
    If cx < -w.R Or cx >= w.R Or cz < -w.R Or cz >= w.R Then return -1
    return (cx + w.R) * w.W + (cz + w.R)
End Function

Function InWorld(cx as Integer, cz as Integer) as Boolean
    return ChunkIndex(cx, cz) >= 0
End Function

' Returns the chunk, generating/loading it if needed (invalid if outside border).
Function GetChunk(cx as Integer, cz as Integer) as Object
    ci = ChunkIndex(cx, cz)
    If ci < 0 Then return invalid
    ch = m.world.chunks[ci]
    If ch = invalid Then
        ch = GenerateChunk(cx, cz)
        ch.ci = ci
        ApplyMods(ch)
        m.world.chunks[ci] = ch
        m.world.loaded = m.world.loaded + 1
        m.stats.chunksGenerated = m.stats.chunksGenerated + 1
    End If
    ch.touched = m.tick
    return ch
End Function

Function PeekChunk(cx as Integer, cz as Integer) as Object
    ci = ChunkIndex(cx, cz)
    If ci < 0 Then return invalid
    return m.world.chunks[ci]
End Function

Function NewChunk(cx as Integer, cz as Integer) as Object
    ch = { x: cx, z: cz, biome: 0, net: invalid, touched: 0, ci: -1 }
    s = CreateObject("roArray", 24, false)
    For i = 0 To 23 : s[i] = invalid : End For
    ch.sec = s
    h = CreateObject("roArray", 256, false)
    For i = 0 To 255 : h[i] = -65 : End For
    ch.h = h
    return ch
End Function

Function NewSection(baseState as Integer, filled as Boolean) as Object
    sec = { pal: [baseState], d: invalid }
    If filled Then
        d = CreateObject("roByteArray")
        d.Append(m.ZERO4096)
        sec.d = d
    End If
    return sec
End Function

' Palette index for a state within a section, adding it if needed (-1 if full).
Function SecPal(sec as Object, state as Integer) as Integer
    pal = sec.pal
    n = pal.Count()
    For i = 0 To n - 1
        If pal[i] = state Then return i
    End For
    If n >= 256 Then
        CompactPalette(sec)
        n = pal.Count()
        If n >= 256 Then return -1
    End If
    pal.Push(state)
    return n
End Function

Sub CompactPalette(sec as Object)
    d = sec.d
    If d = invalid Then return
    used = CreateObject("roArray", 256, false)
    For i = 0 To 255 : used[i] = -1 : End For
    For i = 0 To 4095
        used[d[i]] = 0
    End For
    newPal = []
    For i = 0 To sec.pal.Count() - 1
        If used[i] = 0 Then
            used[i] = newPal.Count()
            newPal.Push(sec.pal[i])
        End If
    End For
    For i = 0 To 4095
        d[i] = used[d[i]]
    End For
    sec.pal = newPal
End Sub

' Network-order byte index for local coords.
Function SecIndex(lx as Integer, ly as Integer, lz as Integer) as Integer
    i = (ly * 16 + lz) * 16 + lx
    return i + 7 - 2 * (i And 7)
End Function

Function GetBlock(x as Integer, y as Integer, z as Integer) as Integer
    If y < -64 Or y > 319 Then return 0
    cx = FloorDiv(x, 16) : cz = FloorDiv(z, 16)
    ch = GetChunk(cx, cz)
    If ch = invalid Then return 0
    sec = ch.sec[(y + 64) >> 4]
    If sec = invalid Then return 0
    If sec.d = invalid Then return sec.pal[0]
    i = ((((y + 64) And 15) * 16 + (z - cz * 16)) * 16) + (x - cx * 16)
    return sec.pal[sec.d[i + 7 - 2 * (i And 7)]]
End Function

' Like GetBlock but never generates chunks (returns -1 if not loaded).
Function PeekBlock(x as Integer, y as Integer, z as Integer) as Integer
    If y < -64 Or y > 319 Then return 0
    cx = FloorDiv(x, 16) : cz = FloorDiv(z, 16)
    ch = PeekChunk(cx, cz)
    If ch = invalid Then return -1
    sec = ch.sec[(y + 64) >> 4]
    If sec = invalid Then return 0
    If sec.d = invalid Then return sec.pal[0]
    i = ((((y + 64) And 15) * 16 + (z - cz * 16)) * 16) + (x - cx * 16)
    return sec.pal[sec.d[i + 7 - 2 * (i And 7)]]
End Function

' Low-level write inside a chunk (local coords). Returns false if impossible.
Function ChunkSet(ch as Object, lx as Integer, y as Integer, lz as Integer, state as Integer) as Boolean
    si = (y + 64) >> 4
    sec = ch.sec[si]
    If sec = invalid Then
        If state = 0 Then return true
        sec = NewSection(0, false)
        ch.sec[si] = sec
    End If
    If sec.d = invalid Then
        If sec.pal[0] = state Then return true
        sec.d = CreateObject("roByteArray")
        sec.d.Append(m.ZERO4096)
    End If
    pi = SecPal(sec, state)
    If pi < 0 Then return false
    i = (((y + 64) And 15) * 16 + lz) * 16 + lx
    sec.d[i + 7 - 2 * (i And 7)] = pi
    ' heightmap (top opaque block)
    k = lz * 16 + lx
    h = ch.h[k]
    If m.opaque[state] = 1 Then
        If y > h Then ch.h[k] = y
    Else If y = h Then
        ch.h[k] = ScanHeight(ch, lx, lz, y - 1)
    End If
    return true
End Function

Function ScanHeight(ch as Object, lx as Integer, lz as Integer, fromY as Integer) as Integer
    op = m.opaque
    y = fromY
    While y >= -64
        sec = ch.sec[(y + 64) >> 4]
        If sec = invalid Then
            y = ((((y + 64) >> 4) * 16) - 64) - 1
        Else If sec.d = invalid Then
            If op[sec.pal[0]] = 1 Then return y
            y = ((((y + 64) >> 4) * 16) - 64) - 1
        Else
            i = (((y + 64) And 15) * 16 + lz) * 16 + lx
            If op[sec.pal[sec.d[i + 7 - 2 * (i And 7)]]] = 1 Then return y
            y = y - 1
        End If
    End While
    return -65
End Function

Sub RecomputeHeights(ch as Object)
    top = 319
    For si = 23 To 0 Step -1
        If ch.sec[si] <> invalid Then
            top = si * 16 - 64 + 15
            Exit For
        End If
    End For
    For lz = 0 To 15
        For lx = 0 To 15
            ch.h[lz * 16 + lx] = ScanHeight(ch, lx, lz, top)
        End For
    End For
End Sub

' Gameplay block change: records a persistent modification, invalidates caches,
' broadcasts to clients and notifies neighbours (redstone/fluids/support).
Function SetBlock(x as Integer, y as Integer, z as Integer, state as Integer) as Boolean
    If y < -64 Or y > 319 Then return false
    cx = FloorDiv(x, 16) : cz = FloorDiv(z, 16)
    ch = GetChunk(cx, cz)
    If ch = invalid Then return false
    lx = x - cx * 16 : lz = z - cz * 16
    old = LocalGet(ch, lx, y, lz)
    If old = state Then return true
    If Not ChunkSet(ch, lx, y, lz, state) Then return false
    ch.net = invalid
    key = IStr(ch.ci)
    mods = m.world.mods[key]
    If mods = invalid Then
        mods = {}
        m.world.mods[key] = mods
    End If
    li = IStr(((y + 64) * 16 + lz) * 16 + lx)
    If Not mods.DoesExist(li) Then m.world.modCount = m.world.modCount + 1
    mods[li] = state
    m.world.dirty = true
    BroadcastBlockChange(x, y, z, state)
    OnBlockChanged(x, y, z, state, old)
    return true
End Function

' Re-applies saved modifications after (re)generating a chunk.
Sub ApplyMods(ch as Object)
    mods = m.world.mods[IStr(ch.ci)]
    If mods = invalid Then return
    For Each k In mods
        li = k.ToInt()
        lx = li And 15
        lz = (li >> 4) And 15
        y = (li >> 8) - 64
        ChunkSet(ch, lx, y, lz, mods[k])
    End For
End Sub

' Drops chunks nobody is near (they can be regenerated + mods reapplied).
Sub UnloadFarChunks()
    w = m.world
    If w.loaded <= m.cfg.maxLoadedChunks Then return
    keep = m.cfg.viewDistance + 2
    For ci = 0 To w.W * w.W - 1
        ch = w.chunks[ci]
        If ch <> invalid Then
            near = false
            For Each pk In m.players
                p = m.players[pk]
                If Abs(ch.x - p.ccx) <= keep And Abs(ch.z - p.ccz) <= keep Then
                    near = true
                    Exit For
                End If
            End For
            If Not near Then
                w.chunks[ci] = invalid
                w.loaded = w.loaded - 1
            End If
        End If
    End For
End Sub

' ---------------------------------------------------------------- chunk packet
Function EncodeChunk(ch as Object) as Object
    If ch.net <> invalid Then return ch.net
    t0 = CreateObject("roTimespan")
    p = NewBA()
    W_VarInt(p, &h27)
    W_Int(p, ch.x)
    W_Int(p, ch.z)

    ' Heightmaps: { MOTION_BLOCKING: long[37] } (9 bits/entry, 7 entries/long)
    p.Push(10)
    p.Push(12)
    W_Short(p, 15)
    t = NewBA()
    t.FromAsciiString("MOTION_BLOCKING")
    p.Append(t)
    W_Int(p, 37)
    h = ch.h
    minH = 400 : maxH = -100
    For k = 0 To 255
        v = h[k]
        If v < minH Then minH = v
        If v > maxH Then maxH = v
    End For
    For li = 0 To 36
        lb = [0, 0, 0, 0, 0, 0, 0, 0]
        For j = 0 To 6
            k = li * 7 + j
            If k < 256 Then
                v = h[k] + 65
                If v < 0 Then v = 0
                sh = j * 9
                For bit = 0 To 8
                    If (v And (1 << bit)) <> 0 Then
                        bp = sh + bit
                        bi = 7 - (bp >> 3)
                        lb[bi] = lb[bi] Or (1 << (bp And 7))
                    End If
                End For
            End If
        End For
        For j = 0 To 7 : p.Push(lb[j]) : End For
    End For
    p.Push(0)

    ' Sections
    d = NewBA()
    biome = ch.biome
    For si = 0 To 23
        sec = ch.sec[si]
        If sec = invalid Then
            d.Push(0) : d.Push(0)
            d.Push(0) : d.Push(0) : d.Push(0)
        Else If sec.d = invalid Then
            st = sec.pal[0]
            If IsAirState(st) Then W_Short(d, 0) Else W_Short(d, 4096)
            d.Push(0)
            W_VarInt(d, st)
            d.Push(0)
        Else
            W_Short(d, 4096)
            d.Push(8)
            pal = sec.pal
            W_VarInt(d, pal.Count())
            For Each st In pal
                W_VarInt(d, st)
            End For
            W_VarInt(d, 512)
            d.Append(sec.d)
        End If
        d.Push(0)
        W_VarInt(d, biome)
        d.Push(0)
    End For
    W_VarInt(p, d.Count())
    p.Append(d)

    ' Block entities (chests need one client-side to render)
    bes = []
    For Each k In m.world.be
        be = m.world.be[k]
        If be.cx = ch.x And be.cz = ch.z And be.kind = "chest" Then bes.Push(be)
    End For
    W_VarInt(p, bes.Count())
    For Each be In bes
        p.Push(((be.x - ch.x * 16) << 4) Or (be.z - ch.z * 16))
        W_Short(p, be.y)
        W_VarInt(p, 1)      ' block_entity_type minecraft:chest
        p.Push(10) : p.Push(0)
    End For

    ' Sky light (column model: 15 above the top opaque block, 0 below)
    skyBits = 0 : emptyBits = 0
    arrays = []
    For li = 0 To 25
        si = li - 1
        y0 = si * 16 - 64
        If si < 0 Then
            emptyBits = emptyBits Or (1 << li)
        Else If y0 > maxH Then
            skyBits = skyBits Or (1 << li)
            arrays.Push(m.FULLLIGHT)
        Else If y0 + 15 <= minH Then
            emptyBits = emptyBits Or (1 << li)
        Else
            skyBits = skyBits Or (1 << li)
            arr = NewBA()
            For ly = 0 To 15
                y = y0 + ly
                For k = 0 To 255 Step 2
                    a = 0
                    If y > h[k] Then a = 15
                    If y > h[k + 1] Then a = a Or 240
                    arr.Push(a)
                End For
            End For
            arrays.Push(arr)
        End If
    End For
    p.Push(1) : W_Long(p, skyBits)
    p.Push(0)
    p.Push(1) : W_Long(p, emptyBits)
    p.Push(0)
    W_VarInt(p, arrays.Count())
    For Each arr In arrays
        W_VarInt(p, 2048)
        p.Append(arr)
    End For
    p.Push(0)

    ch.net = p
    m.stats.encodeMs = m.stats.encodeMs + t0.TotalMilliseconds()
    m.stats.chunksEncoded = m.stats.chunksEncoded + 1
    return p
End Function
