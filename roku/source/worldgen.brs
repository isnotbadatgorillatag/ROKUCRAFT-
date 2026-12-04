' ============================================================================
' worldgen.brs - deterministic terrain generation
' Value-noise terrain with continents/oceans, mountains, biomes (plains,
' forest, birch forest, desert, snowy plains, ocean, frozen ocean, stony peaks,
' windswept hills, beach), deepslate layer, bedrock, worm caves (crossing chunk
' borders), lava pools, ore veins, trees, plants, cacti, snow and ice.
' Same seed + same code => identical chunks, which is what makes diff-based
' persistence possible.
' ============================================================================

Function VNoise(x as Double, z as Double, scale as Double, salt as Integer) as Double
    gx = x / scale : gz = z / scale
    x0 = Int(gx) : z0 = Int(gz)
    fx = gx - x0 : fz = gz - z0
    fx = fx * fx * (3# - 2# * fx)
    fz = fz * fz * (3# - 2# * fz)
    a = Hash3(x0, z0, salt)
    b = Hash3(x0 + 1, z0, salt)
    c = Hash3(x0, z0 + 1, salt)
    d = Hash3(x0 + 1, z0 + 1, salt)
    ab = a + (b - a) * fx
    cd = c + (d - c) * fx
    return ab + (cd - ab) * fz
End Function

' Terrain height for a world column.
Function TerrainHeight(x as Integer, z as Integer) as Integer
    cont = VNoise(x, z, 180#, 4)
    hills = VNoise(x, z, 36#, 2)
    detail = VNoise(x, z, 11#, 3)
    hgt = 44# + cont * 42# + (hills - 0.5#) * 18# + (detail - 0.5#) * 5#
    mtn = VNoise(x, z, 110#, 5)
    If mtn > 0.6# Then hgt = hgt + (mtn - 0.6#) * 230#
    h = Int(hgt)
    If h > 250 Then h = 250
    If h < -20 Then h = -20
    return h
End Function

Function Temperature(x as Integer, z as Integer) as Double
    return VNoise(x, z, 150#, 6)
End Function

Function GenerateChunk(cx as Integer, cz as Integer) as Object
    t0 = CreateObject("roTimespan")
    S = m.S
    ch = NewChunk(cx, cz)
    bx = cx * 16 : bz = cz * 16

    ' --- column data
    hs = CreateObject("roArray", 256, false)
    tops = CreateObject("roArray", 256, false)
    subs = CreateObject("roArray", 256, false)
    minH = 999 : maxH = -999
    For lz = 0 To 15
        For lx = 0 To 15
            x = bx + lx : z = bz + lz
            h = TerrainHeight(x, z)
            t = Temperature(x, z)
            k = lz * 16 + lx
            hs[k] = h
            If h < minH Then minH = h
            If h > maxH Then maxH = h
            If h <= 62 Then
                If t > 0.45# Then top = S.SAND Else top = S.GRAVEL
                If h < 50 And t > 0.3# And t < 0.45# Then top = S.CLAY
                sb = top
                If top = S.CLAY Then sb = S.DIRT
            Else If h > 108 Then
                top = S.STONE : sb = S.STONE
            Else If t > 0.66# Then
                top = S.SAND : sb = S.SANDSTONE
            Else If h <= 64 And VNoise(x, z, 180#, 4) < 0.5# Then
                top = S.SAND : sb = S.SAND
            Else If t < 0.24# Then
                top = S.GRASS_SNOWY : sb = S.DIRT
            Else
                top = S.GRASS : sb = S.DIRT
            End If
            tops[k] = top
            subs[k] = sb
        End For
    End For

    ' --- biome (one per chunk, sampled at centre)
    ch_h = TerrainHeight(bx + 8, bz + 8)
    ct = Temperature(bx + 8, bz + 8)
    fo = VNoise(bx + 8, bz + 8, 90#, 7)
    B = m.ids.biome
    If ch_h <= 60 Then
        If ct < 0.24# Then biome = B.frozen_ocean Else biome = B.ocean
    Else If ch_h > 118 Then
        biome = B.stony_peaks
    Else If ch_h > 100 Then
        biome = B.windswept_hills
    Else If ct > 0.66# Then
        biome = B.desert
    Else If ct < 0.24# Then
        biome = B.snowy_plains
    Else If fo > 0.62# Then
        biome = B.birch_forest
    Else If fo > 0.5# Then
        biome = B.forest
    Else
        biome = B.plains
    End If
    ch.biome = biome

    ' --- sections
    topY = maxH
    If topY < 62 Then topY = 62
    topSec = (topY + 64) >> 4
    For si = 0 To topSec
        y0 = si * 16 - 64
        y1 = y0 + 15
        If y1 < 0 Then
            sec = NewSection(S.DEEPSLATE, true)
            ch.sec[si] = sec
            If si = 0 Then
                d = sec.d
                pb = SecPal(sec, S.BEDROCK)
                For ly = 0 To 4
                    For k = 0 To 255
                        If ly = 0 Or Hash3(bx + (k And 15), bz + (k >> 4), 40 + ly) < (0.8# - ly * 0.2#) Then
                            i = ly * 256 + k
                            d[i + 7 - 2 * (i And 7)] = pb
                        End If
                    End For
                Next
            End If
        Else If y1 <= minH - 4 Then
            ch.sec[si] = NewSection(S.STONE, true)
        Else
            ' mixed section: choose base, then write differences per column
            If y0 + 8 <= minH Then base = S.STONE Else base = S.AIR
            sec = NewSection(base, true)
            ch.sec[si] = sec
            d = sec.d
            pAir = SecPal(sec, S.AIR)
            pStone = SecPal(sec, S.STONE)
            pWater = SecPal(sec, S.WATER)
            pIce = SecPal(sec, S.ICE)
            For lz = 0 To 15
                For lx = 0 To 15
                    k = lz * 16 + lx
                    h = hs[k]
                    pTop = SecPal(sec, tops[k])
                    pSub = SecPal(sec, subs[k])
                    cold = (tops[k] = S.GRASS_SNOWY) Or (tops[k] = S.GRAVEL And Temperature(bx + lx, bz + lz) < 0.24#)
                    For ly = 0 To 15
                        y = y0 + ly
                        If y > h Then
                            If y <= 62 Then
                                If y = 62 And cold Then pi = pIce Else pi = pWater
                            Else
                                pi = pAir
                            End If
                        Else If y = h Then
                            pi = pTop
                        Else If y >= h - 3 Then
                            pi = pSub
                        Else
                            pi = pStone
                        End If
                        If sec.pal[pi] <> base Then
                            i = (ly * 16 + lz) * 16 + lx
                            d[i + 7 - 2 * (i And 7)] = pi
                        End If
                    End For
                End For
            End For
        End If
    End For

    rng = NewRng(Hash3(cx, cz, 77) * 1000000# + 13#)
    GenOres(ch, rng)
    GenCaves(ch, hs)
    RecomputeHeights(ch)
    GenDecor(ch, hs, tops, rng)
    RecomputeHeights(ch)
    m.stats.genMs = m.stats.genMs + t0.TotalMilliseconds()
    return ch
End Function

Function LocalGet(ch as Object, lx as Integer, y as Integer, lz as Integer) as Integer
    If y < -64 Or y > 319 Then return 0
    sec = ch.sec[(y + 64) >> 4]
    If sec = invalid Then return 0
    If sec.d = invalid Then return sec.pal[0]
    i = (((y + 64) And 15) * 16 + lz) * 16 + lx
    return sec.pal[sec.d[i + 7 - 2 * (i And 7)]]
End Function

' --------------------------------------------------------------------- ores
Sub GenOres(ch as Object, rng as Object)
    S = m.S
    ' [stoneOre, deepslateOre, veins, minY, maxY, size]
    defs = [
        [S.COAL_ORE, S.COAL_ORE, 14, 0, 120, 10],
        [S.IRON_ORE, S.DS_IRON_ORE, 10, -40, 72, 7],
        [S.COPPER_ORE, S.COPPER_ORE, 5, 0, 90, 7],
        [S.GOLD_ORE, S.DS_GOLD_ORE, 3, -60, 30, 6],
        [S.REDSTONE_ORE, S.DS_REDSTONE_ORE, 5, -60, 14, 6],
        [S.LAPIS_ORE, S.DS_LAPIS_ORE, 2, -50, 30, 5],
        [S.DIAMOND_ORE, S.DS_DIAMOND_ORE, 2, -60, 12, 4],
        [S.GRANITE, S.TUFF, 2, -40, 90, 24],
        [S.DIORITE, S.TUFF, 2, -40, 90, 24],
        [S.ANDESITE, S.TUFF, 2, -40, 90, 24],
        [S.GRAVEL, S.GRAVEL, 2, 0, 90, 16],
    ]
    For Each od In defs
        For v = 1 To od[2]
            x = RngInt(rng, 16) : z = RngInt(rng, 16)
            y = od[3] + RngInt(rng, od[4] - od[3] + 1)
            For n = 1 To od[5]
                If x >= 0 And x < 16 And z >= 0 And z < 16 And y > -60 Then
                    cur = LocalGet(ch, x, y, z)
                    If cur = S.STONE Then
                        ChunkSet(ch, x, y, z, od[0])
                    Else If cur = S.DEEPSLATE Then
                        ChunkSet(ch, x, y, z, od[1])
                    End If
                End If
                r = RngInt(rng, 6)
                If r = 0 Then
                    x = x + 1
                Else If r = 1 Then
                    x = x - 1
                Else If r = 2 Then
                    z = z + 1
                Else If r = 3 Then
                    z = z - 1
                Else If r = 4 Then
                    y = y + 1
                Else
                    y = y - 1
                End If
            End For
        End For
    End For
End Sub

' -------------------------------------------------------------------- caves
' Worms start in chunks up to 3 away so tunnels continue across borders.
Sub GenCaves(ch as Object, hs as Object)
    S = m.S
    minX = ch.x * 16 : minZ = ch.z * 16
    For scx = ch.x - 3 To ch.x + 3
        For scz = ch.z - 3 To ch.z + 3
            rng = NewRng(Hash3(scx, scz, 91) * 1000000# + 5#)
            If RngNext(rng) < 0.38# Then
                x = scx * 16 + RngNext(rng) * 16#
                z = scz * 16 + RngNext(rng) * 16#
                y = -52# + RngNext(rng) * 110#
                yaw = RngNext(rng) * 6.2831853#
                pitch = (RngNext(rng) - 0.5#) * 0.6#
                steps = 50 + RngInt(rng, 70)
                baseR = 1.3# + RngNext(rng) * 1.5#
                For st = 1 To steps
                    cp = Cos(pitch)
                    x = x + Cos(yaw) * cp
                    z = z + Sin(yaw) * cp
                    y = y + Sin(pitch)
                    yaw = yaw + (RngNext(rng) - 0.5#) * 0.5#
                    pitch = pitch * 0.85# + (RngNext(rng) - 0.5#) * 0.35#
                    r = baseR + Sin(st * 0.3#) * 0.6#
                    If x + r >= minX And x - r < minX + 16 And z + r >= minZ And z - r < minZ + 16 Then
                        CarveSphere(ch, hs, x, y, z, r)
                    End If
                End For
            End If
        End For
    End For
End Sub

Sub CarveSphere(ch as Object, hs as Object, x as Double, y as Double, z as Double, r as Double)
    S = m.S
    bx = ch.x * 16 : bz = ch.z * 16
    x0 = MaxI(Int(x - r), bx) : x1 = MinI(Int(x + r), bx + 15)
    z0 = MaxI(Int(z - r), bz) : z1 = MinI(Int(z + r), bz + 15)
    y0 = MaxI(Int(y - r), -62) : y1 = MinI(Int(y + r), 250)
    r2 = r * r
    For wx = x0 To x1
        dx = wx + 0.5# - x
        For wz = z0 To z1
            dz = wz + 0.5# - z
            lx = wx - bx : lz = wz - bz
            h = hs[lz * 16 + lx]
            For wy = y0 To y1
                dy = wy + 0.5# - y
                If dx * dx + dy * dy + dz * dz < r2 Then
                    ' don't breach the sea floor
                    If Not (h <= 63 And wy >= h - 2) Then
                        cur = LocalGet(ch, lx, wy, lz)
                        If cur <> 0 And cur <> S.BEDROCK And cur <> S.WATER And cur <> S.ICE Then
                            If wy <= -55 Then
                                ChunkSet(ch, lx, wy, lz, S.LAVA)
                            Else
                                ChunkSet(ch, lx, wy, lz, S.CAVE_AIR)
                            End If
                        End If
                    End If
                End If
            End For
        End For
    End For
End Sub

' ------------------------------------------------------------- trees/plants
Sub GenDecor(ch as Object, hs as Object, tops as Object, rng as Object)
    S = m.S
    B = m.ids.biome
    bio = ch.biome
    trees = 0
    kind = "oak"
    If bio = B.forest Then
        trees = 5
    Else If bio = B.birch_forest Then
        trees = 5 : kind = "birch"
    Else If bio = B.plains Then
        If RngNext(rng) < 0.35# Then trees = 1
    Else If bio = B.snowy_plains Then
        If RngNext(rng) < 0.5# Then trees = 1
        kind = "spruce"
    Else If bio = B.windswept_hills Then
        trees = 1 : kind = "spruce"
    Else If bio = B.desert Then
        trees = 2 : kind = "cactus"
    End If

    For t = 1 To trees
        lx = 2 + RngInt(rng, 12) : lz = 2 + RngInt(rng, 12)
        k = lz * 16 + lx
        h = ch.h[k]
        top = LocalGet(ch, lx, h, lz)
        If kind = "cactus" Then
            If top = S.SAND And h >= 63 Then
                ht = 1 + RngInt(rng, 3)
                For dy = 1 To ht : ChunkSet(ch, lx, h + dy, lz, S.CACTUS) : End For
            End If
        Else If (top = S.GRASS Or top = S.GRASS_SNOWY Or top = S.DIRT) And h >= 63 And h < 300 Then
            k2 = kind
            If kind = "oak" And RngNext(rng) < 0.2# Then k2 = "birch"
            GenTree(ch, lx, h + 1, lz, k2, rng)
        End If
    Next

    ' ground cover
    For lz = 0 To 15
        For lx = 0 To 15
            k = lz * 16 + lx
            h = hs[k]
            If h >= 63 Then
                top = LocalGet(ch, lx, h, lz)
                above = LocalGet(ch, lx, h + 1, lz)
                If above = 0 Then
                    If top = S.GRASS Then
                        r = RngNext(rng)
                        If r < 0.10# Then
                            ChunkSet(ch, lx, h + 1, lz, S.SHORT_GRASS)
                        Else If r < 0.115# Then
                            ChunkSet(ch, lx, h + 1, lz, S.DANDELION)
                        Else If r < 0.125# Then
                            ChunkSet(ch, lx, h + 1, lz, S.POPPY)
                        End If
                    Else If top = S.GRASS_SNOWY Then
                        ChunkSet(ch, lx, h + 1, lz, S.SNOW_LAYER)
                    Else If top = S.SAND And bio = B.desert And RngNext(rng) < 0.01# Then
                        ChunkSet(ch, lx, h + 1, lz, S.DEAD_BUSH)
                    Else If top = S.STONE And h > 135 Then
                        ChunkSet(ch, lx, h + 1, lz, S.SNOW_LAYER)
                    End If
                End If
            End If
        End For
    End For
End Sub

Sub GenTree(ch as Object, lx as Integer, y as Integer, lz as Integer, kind as String, rng as Object)
    S = m.S
    If kind = "spruce" Then
        lg = S.SPRUCE_LOG : leaf = S.SPRUCE_LEAVES
        ht = 6 + RngInt(rng, 3)
        For dy = 0 To ht - 1 : ChunkSet(ch, lx, y + dy, lz, lg) : End For
        For dy = 2 To ht
            rad = (ht - dy) \ 2
            If rad > 2 Then rad = 2
            If dy = ht Then rad = 0
            PlaceLeaves(ch, lx, y + dy, lz, rad, leaf, false)
        End For
        PlaceLeaves(ch, lx, y + ht, lz, 0, leaf, false)
        return
    End If
    If kind = "birch" Then
        lg = S.BIRCH_LOG : leaf = S.BIRCH_LEAVES
        ht = 5 + RngInt(rng, 2)
    Else
        lg = S.OAK_LOG : leaf = S.OAK_LEAVES
        ht = 4 + RngInt(rng, 3)
    End If
    For dy = 0 To ht - 1 : ChunkSet(ch, lx, y + dy, lz, lg) : End For
    PlaceLeaves(ch, lx, y + ht - 3, lz, 2, leaf, true)
    PlaceLeaves(ch, lx, y + ht - 2, lz, 2, leaf, true)
    PlaceLeaves(ch, lx, y + ht - 1, lz, 1, leaf, false)
    PlaceLeaves(ch, lx, y + ht, lz, 1, leaf, true)
End Sub

Sub PlaceLeaves(ch as Object, cx as Integer, y as Integer, cz as Integer, rad as Integer, leaf as Integer, trimCorners as Boolean)
    For dx = -rad To rad
        For dz = -rad To rad
            corner = (Abs(dx) = rad And Abs(dz) = rad And rad > 0)
            If Not (corner And trimCorners) Then
                x = cx + dx : z = cz + dz
                If x >= 0 And x < 16 And z >= 0 And z < 16 Then
                    If LocalGet(ch, x, y, z) = 0 Then ChunkSet(ch, x, y, z, leaf)
                End If
            End If
        End For
    End For
End Sub

' Picks a dry-land spawn point near the world centre.
Sub FindSpawn()
    w = m.world
    For r = 0 To 40 Step 4
        For dx = -r To r Step 4
            For dz = -r To r Step 4
                h = TerrainHeight(dx, dz)
                If h >= 64 Then
                    ch = GetChunk(FloorDiv(dx, 16), FloorDiv(dz, 16))
                    lx = dx - FloorDiv(dx, 16) * 16 : lz = dz - FloorDiv(dz, 16) * 16
                    w.spawnX = dx : w.spawnZ = dz
                    w.spawnY = ch.h[lz * 16 + lx] + 1
                    return
                End If
            End For
        End For
    End For
    w.spawnY = 80
End Sub
