' ============================================================================
' protocol.brs - Minecraft Java Edition 1.21.1 (protocol 767)
' Connection states: 0 handshake, 1 status, 2 login, 3 configuration, 4 play
' ============================================================================

Function PROTOCOL_VERSION() as Integer
    return 767
End Function

Sub HandlePacket(c as Object, pid as Integer, r as Object)
    st = c.state
    If st = 4 Then
        HandlePlay(c, pid, r)
    Else If st = 0 Then
        HandleHandshake(c, pid, r)
    Else If st = 1 Then
        HandleStatus(c, pid, r)
    Else If st = 2 Then
        HandleLogin(c, pid, r)
    Else If st = 3 Then
        HandleConfig(c, pid, r)
    End If
End Sub

' ------------------------------------------------------------------ handshake
Sub HandleHandshake(c as Object, pid as Integer, r as Object)
    If pid <> 0 Then
        CloseConn(c, "unexpected handshake packet")
        return
    End If
    c.proto = R_VarInt(r)
    R_String(r, 255)
    R_UShort(r)
    nxt = R_VarInt(r)
    If r.err Then
        CloseConn(c, "bad handshake")
    Else If nxt = 1 Then
        c.state = 1
    Else If nxt = 2 Or nxt = 3 Then
        c.state = 2
    Else
        CloseConn(c, "bad next state")
    End If
End Sub

' --------------------------------------------------------------------- status
Sub HandleStatus(c as Object, pid as Integer, r as Object)
    If pid = 0 Then
        sample = []
        For Each k In m.players
            p = m.players[k]
            sample.Push({ name: p.name, id: DashedUUID(p.uuid) })
        End For
        st = {
            version: { name: "1.21.1", protocol: PROTOCOL_VERSION() },
            players: { max: m.cfg.maxPlayers, online: m.players.Count(), sample: sample },
            description: { text: m.cfg.motd },
            "enforcesSecureChat": false
        }
        pk = NewBA()
        W_VarInt(pk, 0)
        W_String(pk, FormatJson(st))
        Send(c, pk)
        m.stats.pings = m.stats.pings + 1
    Else If pid = 1 Then
        pk = NewBA()
        W_VarInt(pk, 1)
        For i = 0 To 7 : pk.Push(R_Byte(r)) : End For
        Send(c, pk)
        FlushConn(c)
    End If
End Sub

' ---------------------------------------------------------------------- login
Sub HandleLogin(c as Object, pid as Integer, r as Object)
    If pid = 0 Then
        name = R_String(r, 16)
        If r.err Or Len(name) < 1 Or Len(name) > 16 Then
            Kick(c, "Invalid username")
            return
        End If
        If c.proto <> PROTOCOL_VERSION() Then
            Kick(c, "This server runs Minecraft 1.21.1 (protocol 767). Please use 1.21.1.")
            return
        End If
        If m.players.Count() >= m.cfg.maxPlayers Then
            Kick(c, "Server is full (" + IStr(m.cfg.maxPlayers) + " players)")
            return
        End If
        For Each k In m.players
            If LCase(m.players[k].name) = LCase(name) Then
                Kick(c, "That name is already playing")
                return
            End If
        End For
        c.name = name
        c.uuid = OfflineUUID(name)
        ' Login Success (no Set Compression: everything stays uncompressed)
        pk = NewBA()
        W_VarInt(pk, &h02)
        W_UUID(pk, c.uuid)
        W_String(pk, name)
        W_VarInt(pk, 0)        ' properties (offline: no skin textures)
        W_Bool(pk, false)      ' strict error handling
        Send(c, pk)
    Else If pid = 3 Then
        ' Login Acknowledged -> configuration
        c.state = 3
        StartConfiguration(c)
    Else If pid = 2 Then
        ' login plugin response - ignore
    End If
End Sub

' -------------------------------------------------------------- configuration
Sub StartConfiguration(c as Object)
    ' minecraft:brand
    pk = NewBA()
    W_VarInt(pk, &h01)
    W_String(pk, "minecraft:brand")
    W_String(pk, "RokuCraft")
    Send(c, pk)
    ' Feature flags
    pk = NewBA()
    W_VarInt(pk, &h0C)
    W_VarInt(pk, 1)
    W_String(pk, "minecraft:vanilla")
    Send(c, pk)
    ' Select Known Packs: we only reference vanilla data the client already has
    pk = NewBA()
    W_VarInt(pk, &h0E)
    W_VarInt(pk, 1)
    W_String(pk, "minecraft")
    W_String(pk, "core")
    W_String(pk, "1.21.1")
    Send(c, pk)
End Sub

Sub HandleConfig(c as Object, pid as Integer, r as Object)
    If pid = &h00 Then
        ReadClientInfo(c, r)
    Else If pid = &h07 Then
        ' Serverbound Known Packs -> send registries (entries without data,
        ' resolved from the client's own core pack) + tags, then finish.
        n = R_VarInt(r)
        hasCore = false
        For i = 1 To n
            ns = R_String(r, 64) : id = R_String(r, 64) : ver = R_String(r, 64)
            If ns = "minecraft" And id = "core" Then hasCore = true
        End For
        If Not hasCore Then
            Kick(c, "Client lacks the minecraft:core 1.21.1 data pack")
            return
        End If
        ' The blob is already framed (length-prefixed) packets.
        c.cur.Append(m.cfgBlob)
        pk = NewBA()
        W_VarInt(pk, &h03)    ' Finish Configuration
        Send(c, pk)
    Else If pid = &h03 Then
        ' Acknowledge Finish Configuration -> play
        c.state = 4
        JoinGame(c)
    Else If pid = &h04 Then
        ' keep alive
    Else If pid = &h02 Then
        ' plugin message (brand) - ignore
    End If
End Sub

Sub ReadClientInfo(c as Object, r as Object)
    c.locale = R_String(r, 16)
    c.viewDist = R_Byte(r)
    R_VarInt(r)              ' chat mode
    R_Bool(r)                ' chat colors
    c.skinParts = R_Byte(r)
    c.mainHand = R_VarInt(r)
    If r.err Then c.skinParts = 127
End Sub
