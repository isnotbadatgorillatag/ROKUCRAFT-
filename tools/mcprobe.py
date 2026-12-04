#!/usr/bin/env python3
"""
mcprobe - headless Minecraft Java 1.21.1 test client for RokuCraft.

  python tools/mcprobe.py status 192.168.1.50
      Server-list ping. Proves the TV accepts TCP connections on 25565.

  python tools/mcprobe.py join 192.168.1.50 --seconds 30
      Full offline login -> configuration -> play. Strictly decodes every
      chunk (palettes, data lengths, biomes, heightmaps, light) exactly as the
      vanilla client would, answers keep-alives / teleports / chunk batches,
      then runs gameplay checks (chat, /stats, dig + place) and prints timings.

  python tools/mcprobe.py join 192.168.1.50 --bots 3 --seconds 60
      Several simultaneous players walking around (load test).

Only the Python standard library is required.
"""
import argparse, json, math, os, socket, struct, sys, threading, time, uuid

PROTO = 767
MAX_STATE = 26683
BIOMES = 64

# ------------------------------------------------------------------ wire types
def vi(v):
    v &= 0xFFFFFFFF
    out = bytearray()
    while True:
        b = v & 0x7F
        v >>= 7
        if v:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)

def mstr(s):
    b = s.encode()
    return vi(len(b)) + b

class Buf:
    def __init__(self, data):
        self.d = data
        self.p = 0
    def left(self):
        return len(self.d) - self.p
    def take(self, n):
        if self.p + n > len(self.d):
            raise ValueError(f"read past end (+{n} at {self.p}/{len(self.d)})")
        r = self.d[self.p:self.p + n]
        self.p += n
        return r
    def u8(self): return self.take(1)[0]
    def i8(self): return struct.unpack(">b", self.take(1))[0]
    def bool(self): return self.u8() != 0
    def i16(self): return struct.unpack(">h", self.take(2))[0]
    def u16(self): return struct.unpack(">H", self.take(2))[0]
    def i32(self): return struct.unpack(">i", self.take(4))[0]
    def i64(self): return struct.unpack(">q", self.take(8))[0]
    def f32(self): return struct.unpack(">f", self.take(4))[0]
    def f64(self): return struct.unpack(">d", self.take(8))[0]
    def vi(self):
        v = 0
        for i in range(5):
            b = self.u8()
            v |= (b & 0x7F) << (7 * i)
            if not b & 0x80:
                return v - (1 << 32) if v & (1 << 31) else v
        raise ValueError("VarInt too long")
    def str(self):
        n = self.vi()
        return self.take(n).decode("utf-8")
    def pos(self):
        v = struct.unpack(">Q", self.take(8))[0]
        x = v >> 38; z = (v >> 12) & 0x3FFFFFF; y = v & 0xFFF
        if x >= 1 << 25: x -= 1 << 26
        if z >= 1 << 25: z -= 1 << 26
        if y >= 1 << 11: y -= 1 << 12
        return x, y, z
    def uuid(self): return self.take(16).hex()

def read_nbt_payload(b, t):
    if t == 0: return None
    if t == 1: return b.i8()
    if t == 2: return b.i16()
    if t == 3: return b.i32()
    if t == 4: return b.i64()
    if t == 5: return b.f32()
    if t == 6: return b.f64()
    if t == 7: return b.take(b.i32())
    if t == 8: return b.take(b.u16()).decode("utf-8", "replace")
    if t == 9:
        et = b.u8(); n = b.i32()
        return [read_nbt_payload(b, et) for _ in range(n)]
    if t == 10:
        out = {}
        while True:
            et = b.u8()
            if et == 0: return out
            name = b.take(b.u16()).decode()
            out[name] = read_nbt_payload(b, et)
    if t == 11:
        n = b.i32(); return [b.i32() for _ in range(n)]
    if t == 12:
        n = b.i32(); return [b.i64() for _ in range(n)]
    raise ValueError(f"bad NBT tag {t}")

def read_anon_nbt(b):
    t = b.u8()
    return read_nbt_payload(b, t)

def text_of(nbt):
    if isinstance(nbt, str): return nbt
    if isinstance(nbt, dict): return nbt.get("text", "") + "".join(text_of(x) for x in nbt.get("extra", []))
    return str(nbt)

def read_slot(b):
    n = b.vi()
    if n <= 0:
        return None
    iid = b.vi(); add = b.vi(); rem = b.vi()
    comps = {}
    for _ in range(add):
        ct = b.vi()
        if ct == 3:            # damage
            comps["damage"] = b.vi()
        elif ct == 1:          # max_stack_size
            comps["max_stack_size"] = b.vi()
        elif ct == 2:
            comps["max_damage"] = b.vi()
        else:
            raise ValueError(f"probe cannot decode component {ct}")
    for _ in range(rem):
        b.vi()
    return (iid, n, comps)

# ------------------------------------------------------------------ chunk check
def check_container(b, kind, cx, cz, si):
    bits = b.u8()
    where = f"chunk {cx},{cz} section {si} {kind}"
    limit = MAX_STATE if kind == "blocks" else BIOMES - 1
    entries = 4096 if kind == "blocks" else 64
    if bits == 0:
        v = b.vi()
        if not 0 <= v <= limit:
            raise ValueError(f"{where}: single value {v} out of range")
        n = b.vi()
        if n != 0:
            raise ValueError(f"{where}: single-valued container has data length {n}")
        return {v}
    if kind == "blocks" and bits < 4:
        raise ValueError(f"{where}: {bits} bits per entry (< 4 is invalid for blocks)")
    direct = (kind == "blocks" and bits > 8) or (kind == "biomes" and bits > 3)
    pal = []
    if not direct:
        pn = b.vi()
        pal = [b.vi() for _ in range(pn)]
        for v in pal:
            if not 0 <= v <= limit:
                raise ValueError(f"{where}: palette entry {v} out of range")
        if pn > (1 << bits):
            raise ValueError(f"{where}: palette of {pn} needs more than {bits} bits")
    per_long = 64 // bits
    need = (entries + per_long - 1) // per_long
    n = b.vi()
    if n != need:
        raise ValueError(f"{where}: data array has {n} longs, expected {need} for {bits} bits")
    longs = struct.unpack(f">{n}Q", b.take(8 * n))
    used = set()
    mask = (1 << bits) - 1
    for i in range(entries):
        v = (longs[i // per_long] >> ((i % per_long) * bits)) & mask
        if direct:
            used.add(v)
        else:
            if v >= len(pal):
                raise ValueError(f"{where}: index {v} outside palette of {len(pal)} at entry {i}")
            used.add(pal[v])
    return used

def check_chunk(b):
    cx = b.i32(); cz = b.i32()
    hm = read_anon_nbt(b)
    if not isinstance(hm, dict):
        raise ValueError(f"chunk {cx},{cz}: heightmaps is not a compound")
    if "MOTION_BLOCKING" in hm and len(hm["MOTION_BLOCKING"]) != 37:
        raise ValueError(f"chunk {cx},{cz}: MOTION_BLOCKING has {len(hm['MOTION_BLOCKING'])} longs, expected 37")
    size = b.vi()
    data = Buf(b.take(size))
    states = set()
    for si in range(24):
        data.i16()
        states |= check_container(data, "blocks", cx, cz, si)
        check_container(data, "biomes", cx, cz, si)
    if data.left() != 0:
        raise ValueError(f"chunk {cx},{cz}: {data.left()} unread bytes in section data")
    nbe = b.vi()
    for _ in range(nbe):
        b.u8(); b.i16(); b.vi(); read_anon_nbt(b)
    masks = []
    for _ in range(4):
        n = b.vi()
        masks.append([b.i64() for _ in range(n)])
    def bits_of(ms):
        v = 0
        for i, x in enumerate(ms):
            v |= (x & 0xFFFFFFFFFFFFFFFF) << (64 * i)
        return v
    sky, blk, esky, eblk = (bits_of(x) for x in masks)
    if sky & esky:
        raise ValueError(f"chunk {cx},{cz}: sections both lit and empty in sky masks")
    ns = b.vi()
    if ns != bin(sky).count("1"):
        raise ValueError(f"chunk {cx},{cz}: {ns} sky arrays but mask has {bin(sky).count('1')} bits")
    for _ in range(ns):
        if b.vi() != 2048:
            raise ValueError(f"chunk {cx},{cz}: sky light array is not 2048 bytes")
        b.take(2048)
    nb = b.vi()
    for _ in range(nb):
        if b.vi() != 2048:
            raise ValueError(f"chunk {cx},{cz}: block light array is not 2048 bytes")
        b.take(2048)
    if b.left():
        raise ValueError(f"chunk {cx},{cz}: {b.left()} trailing bytes")
    return cx, cz, states

# ------------------------------------------------------------------ connection
class Conn:
    def __init__(self, host, port, timeout=30):
        self.s = socket.create_connection((host, port), timeout=timeout)
        self.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.rb = b""
        self.bytes_in = 0
    def send(self, pid, payload=b""):
        body = vi(pid) + payload
        self.s.sendall(vi(len(body)) + body)
    def _fill(self, n):
        while len(self.rb) < n:
            d = self.s.recv(65536)
            if not d:
                raise ConnectionError("server closed the connection")
            self.bytes_in += len(d)
            self.rb += d
    def recv(self):
        # length VarInt
        n = 0; i = 0
        while True:
            self._fill(i + 1)
            b = self.rb[i]
            n |= (b & 0x7F) << (7 * i)
            i += 1
            if not b & 0x80:
                break
            if i > 3:
                raise ValueError("bad frame length")
        self._fill(i + n)
        pkt = self.rb[i:i + n]
        self.rb = self.rb[i + n:]
        b = Buf(pkt)
        return b.vi(), b

def handshake(c, host, port, nxt):
    c.send(0x00, vi(PROTO) + mstr(host) + struct.pack(">H", port) + vi(nxt))

# ------------------------------------------------------------------ status
def cmd_status(a):
    t0 = time.time()
    c = Conn(a.host, a.port, 10)
    t_conn = time.time() - t0
    handshake(c, a.host, a.port, 1)
    c.send(0x00)
    pid, b = c.recv()
    st = json.loads(b.str())
    t1 = time.time()
    c.send(0x01, struct.pack(">q", 12345))
    pid, b = c.recv()
    rtt = (time.time() - t1) * 1000
    ok = pid == 1 and b.i64() == 12345
    print(json.dumps(st, indent=2))
    print(f"TCP connect {t_conn*1000:.1f} ms, ping round trip {rtt:.1f} ms, pong {'OK' if ok else 'BAD'}")
    print("RESULT: the TV is hosting a working Minecraft status endpoint" if ok else "RESULT: FAILED")

# ------------------------------------------------------------------ bot
class Bot:
    def __init__(self, a, name, report=True):
        self.a = a; self.name = name; self.report = report
        self.chunks = {}
        self.states = set()
        self.errors = []
        self.chat = []
        self.pos = None
        self.eid = None
        self.inv = {}
        self.blocks = {}
        self.t = {}
        self.acks = set()
        self.health = None
        self.entities = {}
        self.stop = False

    def log(self, *x):
        if self.report:
            print(f"[{self.name}]", *x)

    def run(self):
        a = self.a
        t0 = time.time()
        c = self.c = Conn(a.host, a.port)
        handshake(c, a.host, a.port, 2)
        c.send(0x00, mstr(self.name) + uuid.uuid4().bytes)
        state = "login"
        deadline = time.time() + a.seconds
        while time.time() < deadline and not self.stop:
            pid, b = c.recv()
            if state == "login":
                if pid == 0x02:
                    u = b.uuid(); nm = b.str()
                    self.t["login"] = time.time() - t0
                    self.log(f"login success uuid={u} name={nm} ({self.t['login']*1000:.0f} ms)")
                    c.send(0x03)
                    state = "config"
                elif pid == 0x00:
                    raise RuntimeError("login disconnect: " + b.str())
                elif pid == 0x03:
                    raise RuntimeError("server enabled compression (unexpected)")
            elif state == "config":
                if pid == 0x0E:
                    n = b.vi()
                    packs = [(b.str(), b.str(), b.str()) for _ in range(n)]
                    self.log("server known packs:", packs)
                    c.send(0x07, vi(1) + mstr("minecraft") + mstr("core") + mstr("1.21.1"))
                elif pid == 0x07:
                    reg = b.str(); n = b.vi()
                    for _ in range(n):
                        b.str()
                        if b.bool():
                            read_anon_nbt(b)
                    self.t.setdefault("registries", []).append((reg, n))
                elif pid == 0x0D:
                    n = b.vi()
                    self.log(f"tags for {n} registries")
                elif pid == 0x03:
                    self.log("registries:", ", ".join(f"{r.split(':')[1]}={n}" for r, n in self.t["registries"]))
                    c.send(0x03)
                    state = "play"
                    self.t["config"] = time.time() - t0
                elif pid == 0x04:
                    c.send(0x04, b.take(8))
                elif pid == 0x02:
                    raise RuntimeError("config disconnect: " + text_of(read_anon_nbt(b)))
            else:
                self.play_packet(pid, b, t0)
                if self.pos and "spawned" not in self.t and len(self.chunks) >= 9:
                    self.t["spawned"] = time.time() - t0
                    self.log(f"spawned at {tuple(round(v, 2) for v in self.pos)} with {len(self.chunks)} chunks after {self.t['spawned']*1000:.0f} ms")
                    threading.Thread(target=self.gameplay, daemon=True).start()
        self.c.s.close()

    def play_packet(self, pid, b, t0):
        c = self.c
        if pid == 0x2B:
            self.eid = b.i32()
        elif pid == 0x27:
            try:
                ts = time.time()
                cx, cz, st = check_chunk(b)
                self.chunks[(cx, cz)] = time.time() - t0
                self.states |= st
                self.t.setdefault("decode", 0.0)
                self.t["decode"] += time.time() - ts
            except Exception as e:
                self.errors.append(str(e))
                self.log("CHUNK ERROR:", e)
        elif pid == 0x0C:
            b.vi()
            c.send(0x08, struct.pack(">f", 25.0))
        elif pid == 0x40:
            x, y, z = b.f64(), b.f64(), b.f64()
            yaw, pitch = b.f32(), b.f32()
            b.u8(); tid = b.vi()
            self.pos = [x, y, z]
            c.send(0x00, vi(tid))
            c.send(0x1B, struct.pack(">dddff?", x, y, z, yaw, pitch, True))
        elif pid == 0x26:
            c.send(0x18, b.take(8))
        elif pid == 0x6C:
            msg = text_of(read_anon_nbt(b))
            self.chat.append(msg)
            self.log("chat:", msg)
        elif pid == 0x1D:
            raise RuntimeError("kicked: " + text_of(read_anon_nbt(b)))
        elif pid == 0x13:
            wid = b.u8(); b.vi(); n = b.vi()
            items = [read_slot(b) for _ in range(n)]
            if wid == 0:
                self.inv = {i: s for i, s in enumerate(items) if s}
        elif pid == 0x09:
            p = b.pos(); st = b.vi()
            if not 0 <= st <= MAX_STATE:
                self.errors.append(f"block update with bad state {st}")
            self.blocks[p] = st
        elif pid == 0x05:
            self.acks.add(b.vi())
        elif pid == 0x5D:
            self.health = (b.f32(), b.vi(), b.f32())
        elif pid == 0x01:
            eid = b.vi(); b.uuid(); typ = b.vi()
            self.entities[eid] = typ
        elif pid == 0x42:
            for _ in range(b.vi()):
                self.entities.pop(b.vi(), None)
        elif pid == 0x3C:
            b.vi()
            self.log("died:", text_of(read_anon_nbt(b)))
            c.send(0x09, vi(0))

    def gameplay(self):
        c = self.c
        try:
            time.sleep(1.0)
            if self.a.bots == 1:
                c.send(0x06, mstr("hello from mcprobe") + struct.pack(">qq", int(time.time() * 1000), 0) + b"\x00" + vi(0) + b"\x00\x00\x00")
                c.send(0x04, mstr("stats"))
                time.sleep(1.0)
                # creative so digging is instant and placing needs no items
                c.send(0x04, mstr("gamemode creative"))
                time.sleep(0.5)
                x, y, z = (math.floor(v) for v in self.pos)
                target = (x + 2, y - 1, z)
                seq = 100
                c.send(0x24, vi(0) + struct.pack(">Q", enc_pos(*target)) + b"\x01" + vi(seq))
                time.sleep(1.0)
                got = self.blocks.get(target)
                self.log(f"dig {target}: server block update -> {got}, ack {'yes' if seq in self.acks else 'NO'}")
                if got != 0:
                    self.errors.append(f"dig did not produce air at {target} (got {got})")
                # give + place a stone block back
                c.send(0x04, mstr("give stone 5"))
                time.sleep(0.5)
                c.send(0x2F, struct.pack(">h", 0))
                below = (target[0], target[1] - 1, target[2])
                c.send(0x38, vi(0) + struct.pack(">Q", enc_pos(*below)) + vi(1) + struct.pack(">fff", 0.5, 1.0, 0.5) + b"\x00" + vi(seq + 1))
                time.sleep(1.0)
                got = self.blocks.get(target)
                self.log(f"place at {target}: block -> {got}, ack {'yes' if seq + 1 in self.acks else 'NO'}")
                if got != 1:
                    self.errors.append(f"placing stone did not produce state 1 at {target} (got {got})")
                c.send(0x04, mstr("gamemode survival"))
            # walk in a square
            x, y, z = self.pos
            step = 0
            while not self.stop:
                ang = step * 0.05
                nx = x + math.cos(ang) * 6; nz = z + math.sin(ang) * 6
                c.send(0x1A, struct.pack(">ddd?", nx, y, nz, True))
                step += 1
                time.sleep(0.05)
        except Exception as e:
            if not self.stop:
                self.errors.append("gameplay: " + str(e))

def enc_pos(x, y, z):
    return ((x & 0x3FFFFFF) << 38) | ((z & 0x3FFFFFF) << 12) | (y & 0xFFF)

def cmd_join(a):
    bots = [Bot(a, f"{a.name}{i if a.bots > 1 else ''}", report=(i == 0 or a.verbose)) for i in range(a.bots)]
    threads = []
    for bt in bots:
        th = threading.Thread(target=lambda bt=bt: run_safe(bt), daemon=True)
        th.start()
        threads.append(th)
        time.sleep(0.5)
    for th in threads:
        th.join(a.seconds + 15)
    ok = True
    for bt in bots:
        st = bt.t
        print(f"\n== {bt.name} ==")
        print(f"  login {st.get('login', 0)*1000:.0f} ms, config done {st.get('config', 0)*1000:.0f} ms, spawned {st.get('spawned', 0)*1000:.0f} ms")
        n = len(bt.chunks)
        if n:
            last = max(bt.chunks.values())
            print(f"  chunks received {n} (last at {last:.1f}s, {n/max(last,0.001):.1f} chunks/s), {bt.c.bytes_in/1024:.0f} KB in, distinct block states {len(bt.states)}")
        print(f"  entities seen {len(bt.entities)}, health {bt.health}, inventory slots used {len(bt.inv)}")
        if bt.errors:
            ok = False
            for e in bt.errors[:20]:
                print("  ERROR:", e)
        if "spawned" not in st:
            ok = False
            print("  ERROR: never finished spawning")
    print("\nRESULT:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)

def run_safe(bt):
    try:
        bt.run()
    except Exception as e:
        bt.errors.append(f"{type(e).__name__}: {e}")
    finally:
        bt.stop = True

if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = ap.add_subparsers(dest="cmd", required=True)
    s1 = sp.add_parser("status"); s1.add_argument("host"); s1.add_argument("--port", type=int, default=25565)
    s2 = sp.add_parser("join"); s2.add_argument("host"); s2.add_argument("--port", type=int, default=25565)
    s2.add_argument("--name", default="Probe"); s2.add_argument("--seconds", type=float, default=30)
    s2.add_argument("--bots", type=int, default=1); s2.add_argument("--verbose", action="store_true")
    a = ap.parse_args()
    {"status": cmd_status, "join": cmd_join}[a.cmd](a)
