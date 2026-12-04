' ============================================================================
' inventory.brs - item stacks, player inventory, windows (crafting table,
' chest, furnace), click handling, crafting & smelting.
'
' Stack: { id, c (count), dmg (tool damage) } or invalid.
' Player inventory (window 0): 0 craft result, 1-4 craft grid, 5-8 armor
' (head, chest, legs, feet), 9-35 main, 36-44 hotbar, 45 offhand.
' The server is authoritative: after every click it resends the window.
' ============================================================================

Function NewSlots(n as Integer) as Object
    a = CreateObject("roArray", n, false)
    For i = 0 To n - 1 : a[i] = invalid : End For
    return a
End Function

Function CopyStack(s as Object) as Object
    If s = invalid Then return invalid
    return { id: s.id, c: s.c, dmg: s.dmg }
End Function

Function SameItem(a as Object, b as Object) as Boolean
    If a = invalid Or b = invalid Then return false
    return a.id = b.id And a.dmg = b.dmg
End Function

Sub W_Slot(b as Object, s as Object)
    If s = invalid Then
        b.Push(0)
        return
    End If
    If s.c <= 0 Then
        b.Push(0)
        return
    End If
    W_VarInt(b, s.c)
    W_VarInt(b, s.id)
    If s.dmg > 0 Then
        W_VarInt(b, 1)
        W_VarInt(b, 0)
        W_VarInt(b, 3)            ' minecraft:damage component
        W_VarInt(b, s.dmg)
    Else
        b.Push(0) : b.Push(0)
    End If
End Sub

' ------------------------------------------------------------- window model
Function WinId(p as Object) as Integer
    If p.win = invalid Then return 0
    return p.win.id
End Function

Function WinSize(p as Object) as Integer
    w = p.win
    If w = invalid Then return 46
    If w.kind = "crafting" Then return 46
    If w.kind = "chest" Then return 63
    If w.kind = "furnace" Then return 39
    return 46
End Function

' Number of container slots before the player's main inventory.
Function WinTop(p as Object) as Integer
    w = p.win
    If w = invalid Then return 9
    If w.kind = "crafting" Then return 10
    If w.kind = "chest" Then return 27
    If w.kind = "furnace" Then return 3
    return 9
End Function

' Returns { a: array, i: index } for a window slot, or invalid.
Function SlotRef(p as Object, slot as Integer) as Object
    w = p.win
    If slot < 0 Or slot >= WinSize(p) Then return invalid
    If w = invalid Then return { a: p.inv, i: slot }
    top = WinTop(p)
    If slot >= top Then
        rel = slot - top
        If rel < 27 Then return { a: p.inv, i: 9 + rel }
        return { a: p.inv, i: 36 + (rel - 27) }
    End If
    If w.kind = "crafting" Then
        If slot = 0 Then return { a: p.inv, i: -1 }
        return { a: p.cgrid, i: slot - 1 }
    End If
    return { a: w.be.items, i: slot }
End Function

Function GetSlot(p as Object, slot as Integer) as Object
    If IsResultSlot(p, slot) Then return CraftResult(p)
    ref = SlotRef(p, slot)
    If ref = invalid Then return invalid
    If ref.i < 0 Then return invalid
    return ref.a[ref.i]
End Function

Sub PutSlot(p as Object, slot as Integer, s as Object)
    ref = SlotRef(p, slot)
    If ref = invalid Then return
    If ref.i < 0 Then return
    If s <> invalid Then
        If s.c <= 0 Then s = invalid
    End If
    ref.a[ref.i] = s
    w = p.win
    If w <> invalid Then
        If w.be <> invalid Then ContainerChanged(w.be, p)
    End If
End Sub

Function IsResultSlot(p as Object, slot as Integer) as Boolean
    If slot <> 0 Then return false
    If p.win = invalid Then return true
    return p.win.kind = "crafting"
End Function

Function IsTakeOnlySlot(p as Object, slot as Integer) as Boolean
    If IsResultSlot(p, slot) Then return true
    If p.win <> invalid Then
        If p.win.kind = "furnace" And slot = 2 Then return true
    End If
    return false
End Function

' Can stack s go into this slot? (armor slots / furnace fuel rules)
Function SlotAccepts(p as Object, slot as Integer, s as Object) as Boolean
    If IsTakeOnlySlot(p, slot) Then return false
    If p.win = invalid And slot >= 5 And slot <= 8 Then
        ar = m.items[s.id].ar
        If ar = invalid Then return false
        return ar.slot = slot
    End If
    return true
End Function

Sub SendWindowContents(p as Object)
    p.stateId = p.stateId + 1
    pk = NewBA()
    W_VarInt(pk, &h13)
    pk.Push(WinId(p))
    W_VarInt(pk, p.stateId)
    n = WinSize(p)
    W_VarInt(pk, n)
    For i = 0 To n - 1
        W_Slot(pk, GetSlot(p, i))
    End For
    W_Slot(pk, p.cursor)
    Send(p.conn, pk)
End Sub

Sub SendFullInventory(p as Object)
    SendWindowContents(p)
End Sub

' ------------------------------------------------------------------ clicks
Sub OnWindowClick(p as Object, r as Object)
    wid = R_Byte(r)
    R_VarInt(r)
    slot = R_Short(r)
    button = R_SByte(r)
    mode = R_VarInt(r)
    If r.err Or p.dead Then return
    If wid <> WinId(p) Then
        SendWindowContents(p)
        return
    End If
    If mode = 0 Then
        ClickPickup(p, slot, button)
    Else If mode = 1 Then
        If slot >= 0 Then ShiftClick(p, slot)
    Else If mode = 2 Then
        HotbarSwap(p, slot, button)
    Else If mode = 3 Then
        If p.gm = 1 And p.cursor = invalid Then
            s = GetSlot(p, slot)
            If s <> invalid Then
                p.cursor = CopyStack(s)
                p.cursor.c = MaxStack(s.id)
            End If
        End If
    Else If mode = 4 Then
        If slot >= 0 And Not IsResultSlot(p, slot) Then
            s = GetSlot(p, slot)
            If s <> invalid Then
                n = 1
                If button = 1 Then n = s.c
                d = CopyStack(s) : d.c = n
                s.c = s.c - n
                PutSlot(p, slot, s)
                ThrowStack(p, d)
            End If
        End If
    Else If mode = 5 Then
        DragClick(p, slot, button)
    Else If mode = 6 Then
        CollectToCursor(p)
    End If
    SendWindowContents(p)
    If p.win = invalid Then BroadcastEquipment(p)
End Sub

Sub ClickPickup(p as Object, slot as Integer, button as Integer)
    If slot = -999 Then
        If p.cursor <> invalid Then
            If button = 1 Then
                d = CopyStack(p.cursor) : d.c = 1
                p.cursor.c = p.cursor.c - 1
                If p.cursor.c <= 0 Then p.cursor = invalid
                ThrowStack(p, d)
            Else
                ThrowStack(p, p.cursor)
                p.cursor = invalid
            End If
        End If
        return
    End If
    If slot < 0 Then return
    If IsResultSlot(p, slot) Then
        TakeCraftResult(p, false)
        return
    End If
    s = GetSlot(p, slot)
    cur = p.cursor
    If IsTakeOnlySlot(p, slot) Then
        If s = invalid Then return
        If cur = invalid Then
            p.cursor = s
            PutSlot(p, slot, invalid)
        Else If SameItem(cur, s) And cur.c + s.c <= MaxStack(s.id) Then
            cur.c = cur.c + s.c
            PutSlot(p, slot, invalid)
        End If
        return
    End If
    If cur = invalid And s = invalid Then return
    If cur = invalid Then
        If button = 0 Then
            p.cursor = s
            PutSlot(p, slot, invalid)
        Else
            half = (s.c + 1) \ 2
            p.cursor = CopyStack(s) : p.cursor.c = half
            s.c = s.c - half
            PutSlot(p, slot, s)
        End If
        return
    End If
    If Not SlotAccepts(p, slot, cur) Then return
    If s = invalid Then
        If button = 0 Then
            PutSlot(p, slot, cur)
            p.cursor = invalid
        Else
            one = CopyStack(cur) : one.c = 1
            PutSlot(p, slot, one)
            cur.c = cur.c - 1
            If cur.c <= 0 Then p.cursor = invalid
        End If
        return
    End If
    If SameItem(cur, s) Then
        mx = MaxStack(s.id)
        If button = 0 Then
            mv = MinI(cur.c, mx - s.c)
        Else
            mv = MinI(1, mx - s.c)
        End If
        If mv > 0 Then
            s.c = s.c + mv
            cur.c = cur.c - mv
            PutSlot(p, slot, s)
            If cur.c <= 0 Then p.cursor = invalid
        End If
    Else
        PutSlot(p, slot, cur)
        p.cursor = s
    End If
End Sub

' Moves a stack into window slots [a..b] (inclusive). Returns what is rest.
Function MoveInto(p as Object, s as Object, a as Integer, b as Integer, reverse as Boolean) as Object
    If s = invalid Then return invalid
    mx = MaxStack(s.id)
    ' merge pass, then empty-slot pass
    For pass = 0 To 1
        i = a : stp = 1
        If reverse Then
            i = b : stp = -1
        End If
        While s.c > 0 And i >= a And i <= b
            t = GetSlot(p, i)
            If pass = 0 Then
                If SameItem(t, s) And t.c < mx Then
                    mv = MinI(s.c, mx - t.c)
                    t.c = t.c + mv
                    s.c = s.c - mv
                    PutSlot(p, i, t)
                End If
            Else If t = invalid And SlotAccepts(p, i, s) Then
                PutSlot(p, i, CopyStack(s))
                s.c = 0
            End If
            i = i + stp
        End While
        If s.c <= 0 Then return invalid
    End For
    return s
End Function

Sub ShiftClick(p as Object, slot as Integer)
    If IsResultSlot(p, slot) Then
        TakeCraftResult(p, true)
        return
    End If
    s = GetSlot(p, slot)
    If s = invalid Then return
    w = p.win
    rest = invalid
    If w = invalid Then
        ar = m.items[s.id].ar
        If slot >= 9 And ar <> invalid Then
            If p.inv[ar.slot] = invalid Then
                p.inv[ar.slot] = s
                PutSlot(p, slot, invalid)
                return
            End If
        End If
        If slot >= 9 And slot <= 35 Then
            rest = MoveInto(p, s, 36, 44, false)
        Else If slot >= 36 And slot <= 44 Then
            rest = MoveInto(p, s, 9, 35, false)
        Else
            rest = MoveInto(p, s, 9, 44, false)
        End If
    Else
        top = WinTop(p)
        n = WinSize(p)
        If slot < top Then
            rest = MoveInto(p, s, top, n - 1, true)
        Else If w.kind = "furnace" Then
            If SmeltResult(s.id) >= 0 Then
                rest = MoveInto(p, s, 0, 0, false)
            Else If FuelTicks(s.id) > 0 Then
                rest = MoveInto(p, s, 1, 1, false)
            Else If slot < top + 27 Then
                rest = MoveInto(p, s, top + 27, n - 1, false)
            Else
                rest = MoveInto(p, s, top, top + 26, false)
            End If
        Else If w.kind = "chest" Then
            rest = MoveInto(p, s, 0, top - 1, false)
        Else
            If slot < top + 27 Then
                rest = MoveInto(p, s, top + 27, n - 1, false)
            Else
                rest = MoveInto(p, s, top, top + 26, false)
            End If
        End If
    End If
    PutSlot(p, slot, rest)
End Sub

Sub HotbarSwap(p as Object, slot as Integer, button as Integer)
    If slot < 0 Then return
    If button = 40 Then
        hi = 45
    Else If button >= 0 And button <= 8 Then
        hi = 36 + button
    Else
        return
    End If
    If IsResultSlot(p, slot) Then
        If p.inv[hi] = invalid Then
            res = CraftResult(p)
            If res <> invalid Then
                p.inv[hi] = res
                ConsumeGrid(p)
            End If
        End If
        return
    End If
    s = GetSlot(p, slot)
    h = p.inv[hi]
    If h <> invalid And Not SlotAccepts(p, slot, h) Then return
    If IsTakeOnlySlot(p, slot) And h <> invalid Then return
    PutSlot(p, slot, h)
    p.inv[hi] = s
    If p.win <> invalid Then
        If p.win.be <> invalid Then ContainerChanged(p.win.be, p)
    End If
End Sub

Sub DragClick(p as Object, slot as Integer, button as Integer)
    kind = button >> 2
    stage = button And 3
    If stage = 0 Then
        p.drag = { kind: kind, slots: [] }
    Else If stage = 1 Then
        If p.drag <> invalid And slot >= 0 Then p.drag.slots.Push(slot)
    Else If stage = 2 Then
        dr = p.drag
        p.drag = invalid
        If dr = invalid Or p.cursor = invalid Then return
        cur = p.cursor
        n = dr.slots.Count()
        If n = 0 Then return
        mx = MaxStack(cur.id)
        If dr.kind = 0 Then
            per = cur.c \ n
            If per < 1 Then per = 1
        Else If dr.kind = 1 Then
            per = 1
        Else
            If p.gm <> 1 Then return
            per = mx
        End If
        For Each sl In dr.slots
            If cur.c <= 0 And dr.kind <> 2 Then Exit For
            If Not IsTakeOnlySlot(p, sl) And SlotAccepts(p, sl, cur) Then
                t = GetSlot(p, sl)
                If t = invalid Then
                    put = MinI(per, mx)
                    If dr.kind <> 2 Then put = MinI(put, cur.c)
                    ns = CopyStack(cur) : ns.c = put
                    PutSlot(p, sl, ns)
                    If dr.kind <> 2 Then cur.c = cur.c - put
                Else If SameItem(t, cur) Then
                    put = MinI(per, mx - t.c)
                    If dr.kind <> 2 Then put = MinI(put, cur.c)
                    If put > 0 Then
                        t.c = t.c + put
                        PutSlot(p, sl, t)
                        If dr.kind <> 2 Then cur.c = cur.c - put
                    End If
                End If
            End If
        End For
        If cur.c <= 0 Then p.cursor = invalid
    End If
End Sub

Sub CollectToCursor(p as Object)
    cur = p.cursor
    If cur = invalid Then return
    mx = MaxStack(cur.id)
    n = WinSize(p)
    For i = 0 To n - 1
        If cur.c >= mx Then Exit For
        If Not IsResultSlot(p, i) Then
            t = GetSlot(p, i)
            If SameItem(t, cur) Then
                mv = MinI(t.c, mx - cur.c)
                cur.c = cur.c + mv
                t.c = t.c - mv
                PutSlot(p, i, t)
            End If
        End If
    End For
End Sub

Sub OnCreativeSlot(p as Object, r as Object)
    slot = R_Short(r)
    cnt = R_VarInt(r)
    If p.gm <> 1 Then
        SendWindowContents(p)
        return
    End If
    s = invalid
    If cnt > 0 Then
        id = R_VarInt(r)
        If id > 0 And id < m.items.Count() Then s = { id: id, c: MinI(cnt, MaxStack(id)), dmg: 0 }
    End If
    If slot = -1 Then
        If s <> invalid Then ThrowStack(p, s)
        return
    End If
    If slot >= 1 And slot <= 45 Then
        p.inv[slot] = s
        If slot >= 36 Then BroadcastEquipment(p)
    End If
End Sub

Sub OnPickItem(p as Object, slot as Integer)
    If slot < 9 Or slot > 35 Then return
    a = p.inv[slot]
    p.inv[slot] = p.inv[36 + p.held]
    p.inv[36 + p.held] = a
    SendWindowContents(p)
    BroadcastEquipment(p)
End Sub

' --------------------------------------------------------------- held items
Function HeldStack(p as Object, hand as Integer) as Object
    If hand = 1 Then return p.inv[45]
    return p.inv[36 + p.held]
End Function

Sub SetHeld(p as Object, hand as Integer, s as Object)
    If hand = 1 Then p.inv[45] = s Else p.inv[36 + p.held] = s
    SendWindowContents(p)
    BroadcastEquipment(p)
End Sub

Sub ConsumeHeld(p as Object, hand as Integer, n as Integer)
    s = HeldStack(p, hand)
    If s = invalid Then return
    s.c = s.c - n
    If s.c <= 0 Then s = invalid
    SetHeld(p, hand, s)
End Sub

Sub DamageHeldTool(p as Object, n as Integer)
    If p.gm = 1 Then return
    s = p.inv[36 + p.held]
    If s = invalid Then return
    it = m.items[s.id]
    If Not it.DoesExist("md") Then return
    s.dmg = s.dmg + n
    If s.dmg >= it.md Then
        p.inv[36 + p.held] = invalid
        pk = NewBA() : W_VarInt(pk, &h1F) : W_Int(pk, p.eid) : pk.Push(47)
        Broadcast(pk, invalid)
        BroadcastEquipment(p)
    End If
    SendWindowContents(p)
End Sub

Sub DropHeld(p as Object, all as Boolean)
    s = p.inv[36 + p.held]
    If s = invalid Then return
    d = CopyStack(s)
    If all Then
        d.c = s.c : s.c = 0
    Else
        d.c = 1 : s.c = s.c - 1
    End If
    If s.c <= 0 Then p.inv[36 + p.held] = invalid
    ThrowStack(p, d)
    SendWindowContents(p)
    BroadcastEquipment(p)
End Sub

Sub ThrowStack(p as Object, s as Object)
    If s = invalid Then return
    yr = p.yaw * 0.0174532925# : pr = p.pitch * 0.0174532925#
    e = SpawnItem(p.x, p.y + 1.3#, p.z, s, 40)
    If e <> invalid Then
        e.vx = -Sin(yr) * Cos(pr) * 0.3#
        e.vz = Cos(yr) * Cos(pr) * 0.3#
        e.vy = -Sin(pr) * 0.3# + 0.1#
    End If
End Sub

' Adds items to the inventory (hotbar first). Drops the overflow.
Sub GiveItem(p as Object, id as Integer, count as Integer)
    mx = MaxStack(id)
    While count > 0
        n = MinI(count, mx)
        rest = AddToInventory(p, { id: id, c: n, dmg: 0 })
        count = count - n
        If rest > 0 Then SpawnItem(p.x, p.y + 0.5#, p.z, { id: id, c: rest, dmg: 0 }, 40)
    End While
    SendWindowContents(p)
    BroadcastEquipment(p)
End Sub

' Returns the number of items that did not fit (does not send packets).
Function AddToInventory(p as Object, s as Object) as Integer
    mx = MaxStack(s.id)
    order = []
    For i = 36 To 44 : order.Push(i) : End For
    For i = 9 To 35 : order.Push(i) : End For
    order.Push(45)
    For Each i In order
        t = p.inv[i]
        If SameItem(t, s) And t.c < mx Then
            mv = MinI(s.c, mx - t.c)
            t.c = t.c + mv
            s.c = s.c - mv
            If s.c <= 0 Then return 0
        End If
    End For
    For Each i In order
        If i <> 45 And p.inv[i] = invalid Then
            p.inv[i] = CopyStack(s)
            return 0
        End If
    End For
    return s.c
End Function

Sub BroadcastEquipment(p as Object)
    For Each k In m.players
        o = m.players[k]
        If o.eid <> p.eid Then SendEquipmentTo(o.conn, p)
    End For
End Sub

Sub SendEquipmentTo(c as Object, p as Object)
    pk = NewBA()
    W_VarInt(pk, &h5B)
    W_VarInt(pk, p.eid)
    ' equipment slot -> inventory index: main, off, feet, legs, chest, head
    map = [36 + p.held, 45, 8, 7, 6, 5]
    For i = 0 To 5
        If i < 5 Then pk.Push(i Or 128) Else pk.Push(i)
        W_Slot(pk, p.inv[map[i]])
    End For
    Send(c, pk)
End Sub

' -------------------------------------------------------------- crafting
Function CraftGrid(p as Object) as Object
    If p.win = invalid Then
        return { w: 2, cells: [p.inv[1], p.inv[2], p.inv[3], p.inv[4]] }
    End If
    return { w: 3, cells: p.cgrid }
End Function

Function CraftResult(p as Object) as Object
    If p.win <> invalid Then
        If p.win.kind <> "crafting" Then return invalid
    End If
    g = CraftGrid(p)
    w = g.w
    cells = g.cells
    minR = 9 : maxR = -1 : minC = 9 : maxC = -1
    ids = []
    n = 0
    For i = 0 To w * w - 1
        s = cells[i]
        If s <> invalid Then
            rr = i \ w : cc = i Mod w
            If rr < minR Then minR = rr
            If rr > maxR Then maxR = rr
            If cc < minC Then minC = cc
            If cc > maxC Then maxC = cc
            ids.Push(s.id)
            n = n + 1
        End If
    End For
    If n = 0 Then return invalid
    sw = maxC - minC + 1 : sh = maxR - minR + 1
    cand = m.recipeIdx["s" + IStr(sw) + "x" + IStr(sh)]
    If cand <> invalid Then
        For Each rc In cand
            okN = true : okM = true
            For rr = 0 To sh - 1
                For cc = 0 To sw - 1
                    s = cells[(minR + rr) * w + minC + cc]
                    gid = -1
                    If s <> invalid Then gid = s.id
                    If rc.c[rr * sw + cc] <> gid Then okN = false
                    If rc.c[rr * sw + (sw - 1 - cc)] <> gid Then okM = false
                End For
                If Not okN And Not okM Then Exit For
            End For
            If okN Or okM Then return { id: rc.r[0], c: rc.r[1], dmg: 0 }
        End For
    End If
    cand = m.recipeIdx["l" + IStr(n)]
    If cand <> invalid Then
        ids.Sort()
        For Each rc In cand
            same = true
            For i = 0 To n - 1
                If rc.i[i] <> ids[i] Then
                    same = false
                    Exit For
                End If
            End For
            If same Then return { id: rc.r[0], c: rc.r[1], dmg: 0 }
        End For
    End If
    return invalid
End Function

Sub ConsumeGrid(p as Object)
    g = CraftGrid(p)
    For i = 0 To g.w * g.w - 1
        s = g.cells[i]
        If s <> invalid Then
            n = m.items[s.id].n
            s.c = s.c - 1
            If s.c <= 0 Then
                remain = invalid
                If Right(n, 7) = "_bucket" Then remain = { id: m.IID.bucket, c: 1, dmg: 0 }
                If p.win = invalid Then p.inv[1 + i] = remain Else p.cgrid[i] = remain
            End If
        End If
    End For
End Sub

Sub TakeCraftResult(p as Object, all as Boolean)
    guard = 0
    While guard < 64
        guard = guard + 1
        res = CraftResult(p)
        If res = invalid Then return
        If all Then
            top = WinTop(p) : n = WinSize(p)
            If p.win = invalid Then
                top = 9 : n = 45
            End If
            ' only craft if the whole result fits
            If CountSpace(p, res, top, n - 1) < res.c Then return
            MoveInto(p, res, top, n - 1, true)
        Else
            cur = p.cursor
            If cur = invalid Then
                p.cursor = res
            Else If SameItem(cur, res) And cur.c + res.c <= MaxStack(res.id) Then
                cur.c = cur.c + res.c
            Else
                return
            End If
        End If
        ConsumeGrid(p)
        If Not all Then return
    End While
End Sub

Function CountSpace(p as Object, s as Object, a as Integer, b as Integer) as Integer
    mx = MaxStack(s.id)
    n = 0
    For i = a To b
        t = GetSlot(p, i)
        If t = invalid Then
            n = n + mx
        Else If SameItem(t, s) Then
            n = n + mx - t.c
        End If
    End For
    return n
End Function

' ------------------------------------------------------------------- windows
Sub OpenWindow(p as Object, kind as String, menu as Integer, title as String, be as Object)
    CloseWindow(p, false)
    p.winSeq = (p.winSeq Mod 100) + 1
    p.win = { id: p.winSeq, kind: kind, be: be }
    pk = NewBA()
    W_VarInt(pk, &h33)
    W_VarInt(pk, p.win.id)
    W_VarInt(pk, menu)
    W_NbtText(pk, title)
    Send(p.conn, pk)
    If be <> invalid Then
        If be.viewers = invalid Then be.viewers = {}
        be.viewers[IStr(p.eid)] = p
        If be.kind = "chest" Then ChestLid(be)
    End If
    SendWindowContents(p)
    If kind = "furnace" Then SendFurnaceProps(be, p)
End Sub

Sub OpenCrafting(p as Object)
    OpenWindow(p, "crafting", m.ids.menu.crafting, "Crafting", invalid)
End Sub

Sub OpenChest(p as Object, x as Integer, y as Integer, z as Integer)
    be = GetBlockEntity(x, y, z, "chest")
    OpenWindow(p, "chest", m.ids.menu.generic_9x3, "Chest", be)
End Sub

Sub OpenFurnace(p as Object, x as Integer, y as Integer, z as Integer)
    be = GetBlockEntity(x, y, z, "furnace")
    OpenWindow(p, "furnace", m.ids.menu.furnace, "Furnace", be)
End Sub

Sub CloseWindow(p as Object, fromClient as Boolean)
    w = p.win
    If w = invalid Then
        If fromClient Then ReturnTransient(p)
        return
    End If
    If w.kind = "crafting" Then
        For i = 0 To 8
            If p.cgrid[i] <> invalid Then
                rest = AddToInventory(p, p.cgrid[i])
                If rest > 0 Then
                    d = CopyStack(p.cgrid[i]) : d.c = rest
                    ThrowStack(p, d)
                End If
                p.cgrid[i] = invalid
            End If
        End For
    End If
    If w.be <> invalid Then
        If w.be.viewers <> invalid Then w.be.viewers.Delete(IStr(p.eid))
        If w.be.kind = "chest" Then ChestLid(w.be)
    End If
    If Not fromClient Then
        pk = NewBA() : W_VarInt(pk, &h12) : pk.Push(w.id) : Send(p.conn, pk)
    End If
    p.win = invalid
    ReturnCursor(p)
    SendWindowContents(p)
End Sub

Sub ReturnCursor(p as Object)
    If p.cursor = invalid Then return
    rest = AddToInventory(p, p.cursor)
    If rest > 0 Then
        d = CopyStack(p.cursor) : d.c = rest
        ThrowStack(p, d)
    End If
    p.cursor = invalid
End Sub

' Player-inventory crafting grid + cursor go back to the inventory.
Sub ReturnTransient(p as Object)
    For i = 1 To 4
        s = p.inv[i]
        If s <> invalid Then
            p.inv[i] = invalid
            rest = AddToInventory(p, s)
            If rest > 0 Then
                s.c = rest
                ThrowStack(p, s)
            End If
        End If
    End For
    ReturnCursor(p)
End Sub

' ------------------------------------------------------------ block entities
Function BEKey(x as Integer, y as Integer, z as Integer) as String
    return IStr(x) + "," + IStr(y) + "," + IStr(z)
End Function

Function GetBlockEntity(x as Integer, y as Integer, z as Integer, kind as String) as Object
    k = BEKey(x, y, z)
    be = m.world.be[k]
    If be = invalid Then
        be = NewBlockEntity(x, y, z, kind)
        m.world.be[k] = be
    End If
    return be
End Function

Function NewBlockEntity(x as Integer, y as Integer, z as Integer, kind as String) as Object
    be = { kind: kind, x: x, y: y, z: z, cx: FloorDiv(x, 16), cz: FloorDiv(z, 16), viewers: {} }
    If kind = "chest" Then
        be.items = NewSlots(27)
    Else If kind = "furnace" Then
        be.items = NewSlots(3)
        be.burn = 0 : be.burnMax = 0 : be.cook = 0
    End If
    return be
End Function

Sub CreateBlockEntity(x as Integer, y as Integer, z as Integer, st as Integer)
    bid = BlockOf(st)
    If bid = m.BID.chest Then
        GetBlockEntity(x, y, z, "chest")
        ch = PeekChunk(FloorDiv(x, 16), FloorDiv(z, 16))
        If ch <> invalid Then ch.net = invalid
    Else If bid = m.BID.furnace Then
        GetBlockEntity(x, y, z, "furnace")
    End If
    m.world.dirty = true
End Sub

Sub DropBlockEntity(x as Integer, y as Integer, z as Integer)
    k = BEKey(x, y, z)
    be = m.world.be[k]
    If be = invalid Then return
    For Each vk In be.viewers
        CloseWindow(be.viewers[vk], false)
    End For
    For Each s In be.items
        If s <> invalid Then SpawnItem(x + 0.5#, y + 0.5#, z + 0.5#, s, 10)
    End For
    m.world.be.Delete(k)
    m.world.dirty = true
End Sub

' Resend a shared container to everyone else looking at it.
Sub ContainerChanged(be as Object, who as Object)
    m.world.dirty = true
    For Each vk In be.viewers
        v = be.viewers[vk]
        If v.eid <> who.eid Then SendWindowContents(v)
    End For
End Sub

Sub ChestLid(be as Object)
    pk = NewBA()
    W_VarInt(pk, &h08)
    W_Position(pk, be.x, be.y, be.z)
    pk.Push(1)
    pk.Push(be.viewers.Count())
    W_VarInt(pk, m.BID.chest)
    Broadcast(pk, invalid)
End Sub

' ------------------------------------------------------------------ smelting
Sub InitSmelting()
    pairs = [
        ["raw_iron", "iron_ingot"], ["raw_gold", "gold_ingot"], ["raw_copper", "copper_ingot"],
        ["iron_ore", "iron_ingot"], ["deepslate_iron_ore", "iron_ingot"], ["gold_ore", "gold_ingot"],
        ["deepslate_gold_ore", "gold_ingot"], ["copper_ore", "copper_ingot"], ["coal_ore", "coal"],
        ["diamond_ore", "diamond"], ["deepslate_diamond_ore", "diamond"], ["lapis_ore", "lapis_lazuli"],
        ["redstone_ore", "redstone"], ["emerald_ore", "emerald"], ["sand", "glass"], ["red_sand", "glass"],
        ["cobblestone", "stone"], ["stone", "smooth_stone"], ["cobbled_deepslate", "deepslate"],
        ["sandstone", "smooth_sandstone"], ["clay_ball", "brick"], ["clay", "terracotta"],
        ["netherrack", "nether_brick"], ["cactus", "green_dye"], ["kelp", "dried_kelp"],
        ["wet_sponge", "sponge"], ["beef", "cooked_beef"], ["porkchop", "cooked_porkchop"],
        ["chicken", "cooked_chicken"], ["mutton", "cooked_mutton"], ["rabbit", "cooked_rabbit"],
        ["cod", "cooked_cod"], ["salmon", "cooked_salmon"], ["potato", "baked_potato"],
        ["oak_log", "charcoal"], ["spruce_log", "charcoal"], ["birch_log", "charcoal"],
        ["jungle_log", "charcoal"], ["acacia_log", "charcoal"], ["dark_oak_log", "charcoal"],
        ["mangrove_log", "charcoal"], ["cherry_log", "charcoal"], ["ancient_debris", "netherite_scrap"],
        ["iron_sword", "iron_nugget"], ["iron_pickaxe", "iron_nugget"], ["gold_ingot", "gold_ingot"]
    ]
    sm = {}
    For Each pr In pairs
        a = ItemIdByName(pr[0]) : b = ItemIdByName(pr[1])
        If a >= 0 And b >= 0 And pr[0] <> pr[1] Then sm[IStr(a)] = b
    End For
    m.smelt = sm
End Sub

Function SmeltResult(id as Integer) as Integer
    k = IStr(id)
    If m.smelt.DoesExist(k) Then return m.smelt[k]
    return -1
End Function

Function FuelTicks(id as Integer) as Integer
    n = m.items[id].n
    If n = "coal" Or n = "charcoal" Then return 1600
    If n = "coal_block" Then return 16000
    If n = "lava_bucket" Then return 20000
    If n = "blaze_rod" Then return 2400
    If n = "dried_kelp_block" Then return 4001
    If Right(n, 7) = "_planks" Or Right(n, 4) = "_log" Or Right(n, 5) = "_wood" Then return 300
    If n = "crafting_table" Or n = "chest" Or n = "bookshelf" Or Right(n, 6) = "_fence" Then return 300
    If Right(n, 5) = "_slab" And Instr(1, n, "oak") > 0 Then return 150
    If n = "stick" Or Right(n, 8) = "_sapling" Or n = "bowl" Then return 100
    If Left(n, 7) = "wooden_" Then return 200
    return 0
End Function

Sub TickFurnaces()
    For Each k In m.world.be
        be = m.world.be[k]
        If be.kind = "furnace" Then TickFurnace(be)
    End For
End Sub

Sub TickFurnace(be as Object)
    it = be.items
    wasLit = be.burn > 0
    If be.burn > 0 Then be.burn = be.burn - 1
    inp = it[0]
    out = -1
    If inp <> invalid Then out = SmeltResult(inp.id)
    canSmelt = false
    If out >= 0 Then
        o = it[2]
        If o = invalid Then
            canSmelt = true
        Else If o.id = out And o.c < MaxStack(out) Then
            canSmelt = true
        End If
    End If
    If canSmelt And be.burn = 0 And it[1] <> invalid Then
        ft = FuelTicks(it[1].id)
        If ft > 0 Then
            be.burn = ft : be.burnMax = ft
            fuelName = m.items[it[1].id].n
            it[1].c = it[1].c - 1
            If it[1].c <= 0 Then
                it[1] = invalid
                If fuelName = "lava_bucket" Then it[1] = { id: m.IID.bucket, c: 1, dmg: 0 }
            End If
            FurnaceViewersRefresh(be)
        End If
    End If
    If canSmelt And be.burn > 0 Then
        be.cook = be.cook + 1
        If be.cook >= 200 Then
            be.cook = 0
            inp.c = inp.c - 1
            If inp.c <= 0 Then it[0] = invalid
            If it[2] = invalid Then it[2] = { id: out, c: 1, dmg: 0 } Else it[2].c = it[2].c + 1
            FurnaceViewersRefresh(be)
        End If
    Else If be.cook > 0 Then
        be.cook = MaxI(0, be.cook - 2)
    End If
    isLit = be.burn > 0
    If isLit <> wasLit Then
        st = GetBlock(be.x, be.y, be.z)
        If BlockOf(st) = m.BID.furnace Then
            If isLit Then SetBlock(be.x, be.y, be.z, WithProp(st, "lit", "true")) Else SetBlock(be.x, be.y, be.z, WithProp(st, "lit", "false"))
        End If
    End If
    If (m.tick Mod 5) = 0 And be.viewers.Count() > 0 Then
        For Each vk In be.viewers : SendFurnaceProps(be, be.viewers[vk]) : End For
    End If
End Sub

Sub FurnaceViewersRefresh(be as Object)
    m.world.dirty = true
    For Each vk In be.viewers : SendWindowContents(be.viewers[vk]) : End For
End Sub

Sub SendFurnaceProps(be as Object, p as Object)
    If p.win = invalid Then return
    vals = [be.burn, be.burnMax, be.cook, 200]
    For i = 0 To 3
        pk = NewBA()
        W_VarInt(pk, &h14)
        pk.Push(p.win.id)
        W_Short(pk, i)
        W_Short(pk, vals[i])
        Send(p.conn, pk)
    End For
End Sub
