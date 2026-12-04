' ============================================================================
' util.brs - byte buffers, Minecraft wire types, IEEE-754, UUIDs, misc helpers
' All writers append to an roByteArray. Readers use a cursor object:
'   r = { b: roByteArray, p: position, e: end (exclusive), err: false }
' ============================================================================

Function NewBA() as Object
    return CreateObject("roByteArray")
End Function

' ---------------------------------------------------------------- writers
Sub W_Byte(b as Object, v as Integer)
    b.Push(v And 255)
End Sub

Sub W_Bool(b as Object, v as Boolean)
    If v Then b.Push(1) Else b.Push(0)
End Sub

Sub W_Short(b as Object, v as Integer)
    b.Push((v >> 8) And 255)
    b.Push(v And 255)
End Sub

Sub W_Int(b as Object, v as Integer)
    b.Push((v >> 24) And 255)
    b.Push((v >> 16) And 255)
    b.Push((v >> 8) And 255)
    b.Push(v And 255)
End Sub

' 64-bit long whose value fits in a signed 32-bit integer.
Sub W_Long(b as Object, v as Integer)
    If v < 0 Then
        b.Push(255) : b.Push(255) : b.Push(255) : b.Push(255)
    Else
        b.Push(0) : b.Push(0) : b.Push(0) : b.Push(0)
    End If
    W_Int(b, v)
End Sub

Sub W_VarInt(b as Object, v as Integer)
    For i = 0 To 4
        If (v And &hFFFFFF80) = 0 Then
            b.Push(v)
            return
        End If
        b.Push((v And &h7F) Or &h80)
        v = (v >> 7) And &h01FFFFFF
    End For
End Sub

Function VarIntSize(v as Integer) as Integer
    n = 1
    While (v And &hFFFFFF80) <> 0 And n < 5
        v = (v >> 7) And &h01FFFFFF
        n = n + 1
    End While
    return n
End Function

Sub W_String(b as Object, s as String)
    t = CreateObject("roByteArray")
    t.FromAsciiString(s)
    W_VarInt(b, t.Count())
    b.Append(t)
End Sub

Sub W_Bytes(b as Object, src as Object)
    b.Append(src)
End Sub

' IEEE-754 double, big endian.
Sub W_Double(b as Object, v as Double)
    If v = 0 Then
        For i = 0 To 7 : b.Push(0) : End For
        return
    End If
    sign = 0
    If v < 0 Then
        sign = 128
        v = -v
    End If
    e = Int(Log(v) / 0.6931471805599453#)
    p = 2# ^ e
    While v / p >= 2#
        e = e + 1 : p = p * 2#
    End While
    While v / p < 1#
        e = e - 1 : p = p / 2#
    End While
    If e < -1022 Then
        For i = 0 To 7 : b.Push(0) : End For
        return
    End If
    frac = v / p - 1#
    be = e + 1023
    t = frac * 16#
    hi = Int(t)
    frac = t - hi
    b.Push(sign Or (be >> 4))
    b.Push(((be And 15) << 4) Or hi)
    For i = 0 To 5
        t = frac * 256#
        d = Int(t)
        frac = t - d
        b.Push(d)
    End For
End Sub

' IEEE-754 single, big endian.
Sub W_Float(b as Object, v as Double)
    If v = 0 Then
        b.Push(0) : b.Push(0) : b.Push(0) : b.Push(0)
        return
    End If
    sign = 0
    If v < 0 Then
        sign = 128
        v = -v
    End If
    e = Int(Log(v) / 0.6931471805599453#)
    p = 2# ^ e
    While v / p >= 2#
        e = e + 1 : p = p * 2#
    End While
    While v / p < 1#
        e = e - 1 : p = p / 2#
    End While
    If e < -126 Then
        b.Push(0) : b.Push(0) : b.Push(0) : b.Push(0)
        return
    End If
    frac = v / p - 1#
    be = e + 127
    t = frac * 128#
    hi = Int(t)
    frac = t - hi
    b.Push(sign Or (be >> 1))
    b.Push(((be And 1) << 7) Or hi)
    t = frac * 256#
    d = Int(t)
    frac = t - d
    b.Push(d)
    t = frac * 256#
    b.Push(Int(t))
End Sub

' Block position: x 26 bits | z 26 bits | y 12 bits.
Sub W_Position(b as Object, x as Integer, y as Integer, z as Integer)
    x26 = x And &h3FFFFFF
    z26 = z And &h3FFFFFF
    y12 = y And &hFFF
    b.Push(x26 >> 18)
    b.Push((x26 >> 10) And 255)
    b.Push((x26 >> 2) And 255)
    b.Push(((x26 And 3) << 6) Or (z26 >> 20))
    b.Push((z26 >> 12) And 255)
    b.Push((z26 >> 4) And 255)
    b.Push(((z26 And 15) << 4) Or (y12 >> 8))
    b.Push(y12 And 255)
End Sub

' Rotation angle in 1/256ths of a turn.
Sub W_Angle(b as Object, deg as Double)
    a = Int(deg * 256# / 360#)
    b.Push(a And 255)
End Sub

Sub W_UUID(b as Object, hex as String)
    t = CreateObject("roByteArray")
    t.FromHexString(hex)
    b.Append(t)
End Sub

' Anonymous network NBT string tag: a plain-text text component.
Sub W_NbtText(b as Object, s as String)
    t = CreateObject("roByteArray")
    t.FromAsciiString(s)
    b.Push(8)
    W_Short(b, t.Count())
    b.Append(t)
End Sub

' Text component compound {text:"..", color:".."}.
Sub W_NbtColorText(b as Object, s as String, color as String)
    b.Push(10)
    W_NbtNamedString(b, "text", s)
    W_NbtNamedString(b, "color", color)
    b.Push(0)
End Sub

Sub W_NbtNamedString(b as Object, name as String, s as String)
    b.Push(8)
    t = CreateObject("roByteArray")
    t.FromAsciiString(name)
    W_Short(b, t.Count())
    b.Append(t)
    t.FromAsciiString(s)
    W_Short(b, t.Count())
    b.Append(t)
End Sub

' ---------------------------------------------------------------- readers
Function NewReader(b as Object, p as Integer, e as Integer) as Object
    return { b: b, p: p, e: e, err: false }
End Function

Function R_Byte(r as Object) as Integer
    If r.p >= r.e Then
        r.err = true
        return 0
    End If
    v = r.b[r.p]
    r.p = r.p + 1
    return v
End Function

Function R_SByte(r as Object) as Integer
    v = R_Byte(r)
    If v > 127 Then v = v - 256
    return v
End Function

Function R_Bool(r as Object) as Boolean
    return R_Byte(r) <> 0
End Function

Function R_UShort(r as Object) as Integer
    a = R_Byte(r)
    return (a << 8) Or R_Byte(r)
End Function

Function R_Short(r as Object) as Integer
    v = R_UShort(r)
    If v > 32767 Then v = v - 65536
    return v
End Function

Function R_Int(r as Object) as Integer
    a = R_Byte(r) : b = R_Byte(r) : c = R_Byte(r) : d = R_Byte(r)
    return (a << 24) Or (b << 16) Or (c << 8) Or d
End Function

' Reads a long, returns the low 32 bits.
Function R_LongLow(r as Object) as Integer
    r.p = r.p + 4
    return R_Int(r)
End Function

Function R_VarInt(r as Object) as Integer
    v = 0
    shift = 0
    For i = 0 To 4
        b = R_Byte(r)
        v = v Or ((b And &h7F) << shift)
        If (b And &h80) = 0 Then return v
        shift = shift + 7
    End For
    r.err = true
    return v
End Function

Function R_String(r as Object, maxLen as Integer) as String
    n = R_VarInt(r)
    If n < 0 Or n > maxLen * 4 Or r.p + n > r.e Then
        r.err = true
        return ""
    End If
    t = CreateObject("roByteArray")
    b = r.b
    p = r.p
    For i = 0 To n - 1
        t.Push(b[p + i])
    End For
    r.p = p + n
    return t.ToAsciiString()
End Function

Function R_Double(r as Object) as Double
    If r.p + 8 > r.e Then
        r.err = true
        return 0#
    End If
    v = BytesToDouble(r.b, r.p)
    r.p = r.p + 8
    return v
End Function

Function BytesToDouble(b as Object, p as Integer) as Double
    b0 = b[p] : b1 = b[p + 1]
    sign = 1#
    If b0 >= 128 Then sign = -1#
    ex = ((b0 And 127) << 4) Or (b1 >> 4)
    mant = (b1 And 15) * 1#
    For i = 2 To 7
        mant = mant * 256# + b[p + i]
    End For
    If ex = 0 And mant = 0 Then return 0#
    If ex = 2047 Then return 0#
    If ex = 0 Then return sign * mant / 4503599627370496# * (2# ^ -1022)
    return sign * (1# + mant / 4503599627370496#) * (2# ^ (ex - 1023))
End Function

Function R_Float(r as Object) as Double
    If r.p + 4 > r.e Then
        r.err = true
        return 0#
    End If
    b = r.b : p = r.p
    b0 = b[p] : b1 = b[p + 1]
    r.p = p + 4
    sign = 1#
    If b0 >= 128 Then sign = -1#
    ex = ((b0 And 127) << 1) Or (b1 >> 7)
    mant = ((b1 And 127) * 65536#) + b[p + 2] * 256# + b[p + 3]
    If ex = 0 Then return 0#
    If ex = 255 Then return 0#
    return sign * (1# + mant / 8388608#) * (2# ^ (ex - 127))
End Function

' Returns [x, y, z].
Function R_Position(r as Object) as Object
    If r.p + 8 > r.e Then
        r.err = true
        return [0, 0, 0]
    End If
    b = r.b : p = r.p
    r.p = p + 8
    x = (b[p] << 18) Or (b[p + 1] << 10) Or (b[p + 2] << 2) Or (b[p + 3] >> 6)
    z = ((b[p + 3] And 63) << 20) Or (b[p + 4] << 12) Or (b[p + 5] << 4) Or (b[p + 6] >> 4)
    y = ((b[p + 6] And 15) << 8) Or b[p + 7]
    If x >= 33554432 Then x = x - 67108864
    If z >= 33554432 Then z = z - 67108864
    If y >= 2048 Then y = y - 4096
    return [x, y, z]
End Function

' ---------------------------------------------------------------- math helpers
Function FloorDiv(a as Integer, d as Integer) as Integer
    q = a \ d
    If a < 0 And q * d <> a Then q = q - 1
    return q
End Function

Function FloorD(v as Double) as Integer
    return Int(v)
End Function

Function ClampI(v as Integer, lo as Integer, hi as Integer) as Integer
    If v < lo Then return lo
    If v > hi Then return hi
    return v
End Function

Function MinI(a as Integer, b as Integer) as Integer
    If a < b Then return a
    return b
End Function

Function MaxI(a as Integer, b as Integer) as Integer
    If a > b Then return a
    return b
End Function

Function AbsD(v as Double) as Double
    If v < 0 Then return -v
    return v
End Function

' Deterministic hash -> [0,1) from integer coords and a salt.
Function Hash3(x as Integer, z as Integer, salt as Integer) as Double
    v = Sin(x * 12.9898# + z * 78.233# + salt * 37.719# + m.world.seedOff) * 43758.5453#
    return v - Int(v)
End Function

' Park-Miller RNG on doubles (no 32-bit overflow).
Function NewRng(seed as Double) as Object
    s = Int(AbsD(seed) * 1000003#)
    s = s Mod 2147483646
    If s <= 0 Then s = 1
    return { s: s * 1# }
End Function

Function RngNext(r as Object) as Double
    s = r.s * 16807#
    s = s - Int(s / 2147483647#) * 2147483647#
    r.s = s
    return s / 2147483647#
End Function

Function RngInt(r as Object, n as Integer) as Integer
    return Int(RngNext(r) * n)
End Function

' ---------------------------------------------------------------- strings / uuid
Function OfflineUUID(name as String) as String
    d = CreateObject("roEVPDigest")
    d.Setup("md5")
    t = CreateObject("roByteArray")
    t.FromAsciiString("OfflinePlayer:" + name)
    hex = d.Process(t)
    t.FromHexString(hex)
    t[6] = (t[6] And &h0F) Or &h30
    t[8] = (t[8] And &h3F) Or &h80
    return LCase(t.ToHexString())
End Function

Function RandomUUID() as String
    t = CreateObject("roByteArray")
    For i = 0 To 15
        t.Push(Rnd(256) - 1)
    End For
    t[6] = (t[6] And &h0F) Or &h40
    t[8] = (t[8] And &h3F) Or &h80
    return LCase(t.ToHexString())
End Function

Function DashedUUID(h as String) as String
    return Mid(h, 1, 8) + "-" + Mid(h, 9, 4) + "-" + Mid(h, 13, 4) + "-" + Mid(h, 17, 4) + "-" + Mid(h, 21, 12)
End Function

Function IStr(v as Integer) as String
    return v.ToStr()
End Function

Function DStr(v as Double) as String
    return Str(Int(v * 10#) / 10#).Trim()
End Function

Function JsonEscape(s as String) as String
    return FormatJson(s)
End Function
