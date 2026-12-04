' ============================================================================
' net.brs - TCP listener + connections (roStreamSocket, event driven)
'
' Every socket shares the main message port. Inbound bytes are appended to a
' per-connection buffer and split into packets using the VarInt length prefix
' (no compression, no encryption: offline mode on a LAN).
' Outbound packets are appended to conn.cur during a tick and flushed once;
' partially-sent buffers are queued and resumed on writable events.
' ============================================================================

Function StartServer(port as Object) as Boolean
    addr = CreateObject("roSocketAddress")
    addr.SetPort(m.cfg.port)
    s = CreateObject("roStreamSocket")
    s.SetMessagePort(port)
    s.SetReuseAddr(true)
    s.SetAddress(addr)
    s.NotifyReadable(true)
    s.Listen(8)
    If Not s.eOK() Then
        LogMsg("listen failed on port " + IStr(m.cfg.port))
        return false
    End If
    m.listener = s
    m.listenerId = s.GetID()
    m.conns = {}
    LogMsg("listening on TCP " + IStr(m.cfg.port))
    return true
End Function

Sub HandleSocketEvent(msg as Object)
    sid = msg.GetSocketID()
    If sid = m.listenerId Then
        If m.listener.IsReadable() Then AcceptConn()
        return
    End If
    key = IStr(sid)
    c = m.conns[key]
    If c = invalid Then return
    s = c.sock
    If s.IsReadable() Then
        n = s.GetCountRcvBuf()
        If n <= 0 Then n = 4096
        If n > 262144 Then n = 262144
        buf = CreateObject("roByteArray")
        buf[n - 1] = 0
        got = s.Receive(buf, 0, n)
        If got > 0 Then
            m.stats.bytesIn = m.stats.bytesIn + got
            If got = n Then
                c.ib.Append(buf)
            Else
                ib = c.ib
                For i = 0 To got - 1 : ib.Push(buf[i]) : End For
            End If
            ProcessInbound(c)
        Else If got = 0 Then
            CloseConn(c, "connection closed")
            return
        Else If Not s.eWouldBlock() Then
            CloseConn(c, "receive error")
            return
        End If
    End If
    If c.closed Then return
    If s.IsWritable() And c.q.Count() > 0 Then FlushConn(c)
    If Not s.eOK() And Not s.eWouldBlock() Then CloseConn(c, "socket error")
End Sub

Sub AcceptConn()
    s = m.listener.Accept()
    If s = invalid Then return
    If m.conns.Count() >= m.cfg.maxPlayers + 4 Then
        s.Close()
        return
    End If
    s.SetMessagePort(m.port)
    s.NotifyReadable(true)
    s.NotifyWritable(false)
    c = {
        sock: s, id: s.GetID(), ib: CreateObject("roByteArray"),
        state: 0, cur: CreateObject("roByteArray"), q: [], qoff: 0, qbytes: 0,
        closed: false, player: invalid, name: "", proto: 0, since: m.tick,
        skinParts: 127, viewDist: 8, locale: "en_us", mainHand: 1, uuid: ""
    }
    m.conns[IStr(c.id)] = c
    m.stats.connections = m.stats.connections + 1
    LogMsg("connection #" + IStr(c.id) + " accepted")
End Sub

' Splits the inbound buffer into packets and dispatches them.
Sub ProcessInbound(c as Object)
    ib = c.ib
    total = ib.Count()
    p = 0
    While Not c.closed
        ' read the VarInt length
        ln = 0 : shift = 0 : q = p : ok = false
        For i = 0 To 2
            If q >= total Then Exit For
            b = ib[q]
            q = q + 1
            ln = ln Or ((b And 127) << shift)
            If (b And 128) = 0 Then
                ok = true
                Exit For
            End If
            shift = shift + 7
        End For
        If Not ok Then
            If q - p >= 3 Then CloseConn(c, "bad packet length")
            Exit While
        End If
        If ln <= 0 Or ln > 2097151 Then
            CloseConn(c, "bad packet length")
            Exit While
        End If
        If q + ln > total Then Exit While
        r = NewReader(ib, q, q + ln)
        pid = R_VarInt(r)
        m.stats.packetsIn = m.stats.packetsIn + 1
        HandlePacket(c, pid, r)
        p = q + ln
    End While
    If c.closed Then return
    ' compact
    If p >= total Then
        ib.Clear()
    Else If p > 0 Then
        nb = CreateObject("roByteArray")
        For i = p To total - 1 : nb.Push(ib[i]) : End For
        c.ib = nb
    End If
End Sub

' Queues a packet (payload starts with the packet id VarInt).
Sub Send(c as Object, pkt as Object)
    If c.closed Then return
    W_VarInt(c.cur, pkt.Count())
    c.cur.Append(pkt)
    If c.cur.Count() > 65536 Then FlushConn(c)
End Sub

Sub FlushConn(c as Object)
    If c.closed Then return
    If c.cur.Count() > 0 Then
        c.q.Push(c.cur)
        c.qbytes = c.qbytes + c.cur.Count()
        c.cur = CreateObject("roByteArray")
    End If
    s = c.sock
    While c.q.Count() > 0
        head = c.q[0]
        remain = head.Count() - c.qoff
        sent = s.Send(head, c.qoff, remain)
        If sent > 0 Then
            m.stats.bytesOut = m.stats.bytesOut + sent
            c.qbytes = c.qbytes - sent
            If sent >= remain Then
                c.q.Shift()
                c.qoff = 0
            Else
                c.qoff = c.qoff + sent
                Exit While
            End If
        Else
            If Not s.eWouldBlock() And Not s.eOK() Then
                CloseConn(c, "send error")
                return
            End If
            Exit While
        End If
    End While
    If c.q.Count() > 0 Then
        s.NotifyWritable(true)
        If c.qbytes > 16777216 Then CloseConn(c, "client too slow")
    Else
        s.NotifyWritable(false)
    End If
End Sub

Sub FlushAll()
    For Each k In m.conns
        c = m.conns[k]
        If c.cur.Count() > 0 Or c.q.Count() > 0 Then FlushConn(c)
    End For
End Sub

' Marks a connection closed; removal happens in ReapConns() so that loops
' over m.conns / m.players are never mutated mid-iteration.
Sub CloseConn(c as Object, why as String)
    If c.closed Then return
    c.closed = true
    LogMsg("closing " + IStr(c.id) + " (" + c.name + "): " + why)
    c.sock.Close()
    m.dead.Push(c)
End Sub

Sub ReapConns()
    While m.dead.Count() > 0
        c = m.dead.Pop()
        If c.player <> invalid Then PlayerLeft(c.player)
        m.conns.Delete(IStr(c.id))
    End While
End Sub

' Sends a disconnect appropriate for the connection state, then closes.
Sub Kick(c as Object, reason as String)
    p = NewBA()
    If c.state = 2 Then
        W_VarInt(p, &h00)
        W_String(p, FormatJson({ text: reason }))
    Else If c.state = 3 Then
        W_VarInt(p, &h02)
        W_NbtText(p, reason)
    Else If c.state = 4 Then
        W_VarInt(p, &h1D)
        W_NbtText(p, reason)
    End If
    If p.Count() > 0 Then
        Send(c, p)
        FlushConn(c)
    End If
    CloseConn(c, "kicked: " + reason)
End Sub
