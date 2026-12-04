# RokuCraft

A Minecraft **Java Edition 1.21.1** server (protocol **767**) written in BrightScript that runs
**entirely on a Roku TV** (target: TCL 43S421, hardware C122X, Roku OS, Developer Mode).
You connect with the normal Minecraft client on your PC. No PC, Pi, proxy or relay does
any simulation: the TV runs the protocol, world generation, physics, redstone and saving.

> **Status: v0.1, runs on real hardware.** On 2026-12-04 it ran on a TCL 43S421 with a real
> Minecraft 1.21.1 client: the player joined and played, with slight lag and latency, and chunks
> loaded slowly. See "Field test results and real-world notes" below before sharing the server with
> others. The code passes a static checker (`tools/brs_lint.py`), and all game data
> (block states, items, recipes, registries, tags) is generated from Mojang's 1.21.1 data.

> 📘 **New to this? Read [GUIDE.md](GUIDE.md):** a step-by-step beginner guide from
> "I have a Roku TV" to playing on it, with no programming needed.

## Field test results and real-world notes

**First on-device run (TCL 43S421, 2026-12-04):** it starts, and the Minecraft client joins and plays.
Movement has slight lag and latency, and chunk loading is slow. Only this basic session has been
tested so far. Still untested on hardware:

* several players at once
* redstone and pistons
* furnaces and chests
* mobs, combat, death and respawn
* a save surviving a full TV reboot (not just closing the app)

If one of these breaks, `telnet <TV-IP> 8085` shows the BrightScript error.

**Other TVs and devices**

* It should work on any Roku device installed through Developer Mode. That includes Roku TVs from
  other brands (TCL, Hisense, Sharp, Philips and so on) and Roku sticks and boxes, because it only
  uses standard Roku OS features (network sockets, the registry, files bundled with the app).
* Lower-end or older Rokus have slower processors and less memory. On those, lower `viewDistance`,
  `simulationDistance`, `maxLoadedChunks`, the mob caps and `maxPlayers` in `config.json`.
* Samsung (Tizen), LG (webOS), Android/Google TV and Fire TV can't run it: BrightScript runs only
  on Roku.
* Each Roku can hold only one sideloaded developer app at a time. Anyone who wants the server on
  their own TV has to sideload it the same way. Roku Channel Store certification is unlikely for a
  game server.

**Security (read before letting others join)**

* **Every player can use admin commands.** There is no operator list yet, so anyone who joins can
  use `/gamemode`, `/give`, `/kill`, `/tp` and `/setspawn`.
* **Anyone can join under any name.** That's how offline mode works, so someone can log in under
  another player's name and get that player's inventory. There is no whitelist yet.
* **Keep it on your home network.** Do not port-forward 25565 to the internet: there is no login
  check and no protection against abusive traffic.

**Reducing lag and speeding up chunk loading**

* Set `viewDistance` to 3. The server then builds about 40% fewer chunks (49 instead of 81).
* Lower `chunksPerTickPerPlayer` to 1–2 if movement stutters while chunks load.
* Lower the mob caps if TPS drops (watch the TV screen or `/stats`).

**Planned improvements**

* An operator list and a whitelist in `config.json`.
* Keeping built chunk data in `cachefs:`, so revisited chunks load almost instantly until the TV reboots.
* Spreading terrain generation across ticks, so a burst of chunk loading doesn't freeze gameplay.

---

## 1. What Roku OS can and cannot do (investigation summary)

| Question | Finding | Consequence |
|---|---|---|
| Persistent TCP server socket | `roStreamSocket` supports `SetAddress` + `Listen(backlog)` + `Accept()`, driven by `roSocketEvent` on a message port. | Port 25565 listener is possible with supported APIs only. |
| Multiple simultaneous connections | Each `Accept()` returns its own socket with its own notifications. | 1–4 players (configurable). |
| Non-blocking I/O | Sockets report `eWouldBlock`; `NotifyReadable/Writable` events. | Single-threaded event loop, partial sends queued. |
| Background execution | **None.** A channel runs only while it is the foreground app; pressing **Home** exits it. The screensaver overlays the app (it should keep running, but verify on your TV). | The TV must stay on the RokuCraft screen. *Back* is disabled on purpose. |
| Persistent storage | `tmp:` is wiped on exit. `cachefs:` survives app restarts but is RAM-backed, lost on reboot, and evictable. USB (`ext1:`) is **read-only**. The **registry** survives reboots but holds only ~16–32 KB per channel. | Whole chunks cannot be saved durably, so RokuCraft saves only **differences** from the seed-generated terrain (see §6). |
| Packet throughput / ticks | BrightScript is interpreted. The design keeps per-block work out of hot paths (chunk sections are stored in network byte order, so encoding is a native `Append`; packets are batched per tick). | Small view distance (default 4) and world border (default 256×256 blocks). |
| Native code / Java / threads for simulation | Not available. | Everything is BrightScript on the main thread. |

Known risk from Roku developer forums: one report says a listening socket refused LAN
connections on some firmware. **Step 1 of testing therefore checks exactly this**
(`mcprobe.py status`).

---

## 2. Install (Developer Mode)

1. **Enable Developer Mode on the TV.** With the TV remote press
   `Home ×3, Up ×2, Right, Left, Right, Left, Right`. Accept the license, set a dev
   password, and let the TV reboot. Note the IP address it shows (also in
   *Settings → Network → About*).
2. **Build the package** on your PC (Python 3.9+):
   ```
   python tools/package.py
   ```
   This writes `out/rokucraft.zip`. A prebuilt copy is committed at `dist/rokucraft.zip`.
3. **Sideload.** Open `http://<TV-IP>` in a browser, log in as `rokudev` with your dev password,
   choose *Upload* → `out/rokucraft.zip` → *Install*. Or from the command line:
   ```
   pip install requests
   python tools/package.py --install <TV-IP> --password <dev-password>
   ```
4. The app starts. The screen shows **Server address: 192.168.x.y:25565**, live stats and the log.
   Later you can launch it from Home → *RokuCraft (dev)*, or with
   `curl -d "" http://<TV-IP>:8060/launch/dev`.

Recommended TV settings: turn off *auto power off* / *sleep timer*. If you find the
screensaver interferes, set it to *Never* (*Settings → Theme → Screensaver*).

## 3. Connect from the PC

1. Minecraft Launcher → *Installations* → *New* → version **release 1.21.1** → Play.
2. Multiplayer → *Add Server* → address `192.168.x.y` (the TV's IP; port 25565 is the default).
3. **Offline-mode note:** the server does not authenticate (as requested). Any username is accepted,
   and player UUIDs are the standard offline UUIDs (`OfflinePlayer:<name>`). Skins show as defaults.
   Only run it on a trusted LAN.

Up to `maxPlayers` (default 4) friends on the same network can join the same way.

## 4. Configuration (`roku/config.json`)

Edit, then rebuild and reinstall the package.

| Key | Default | Meaning |
|---|---|---|
| `port` | 25565 | TCP port |
| `maxPlayers` | 4 | simultaneous players |
| `motd` | … | server list text |
| `viewDistance` | 4 | chunks sent around each player (radius) |
| `simulationDistance` | 4 | mobs farther than this × 16 blocks freeze |
| `worldRadiusChunks` | 8 | world border: (2·R·16)² blocks, centred on 0,0 (8 → 256×256) |
| `seed` | 20261203 | world seed (changing it orphans the old save) |
| `defaultGamemode` | survival | survival / creative / adventure / spectator |
| `difficulty` | 2 | 0–3 (starvation floor follows vanilla) |
| `keepInventory` | false | |
| `pvp` | true | |
| `daylightCycle`, `weatherCycle` | true | |
| `spawnMobs` | true | |
| `maxHostileMobs` / `maxPassiveMobs` | 10 / 12 | entity caps |
| `maxItemEntities` | 150 | oldest dropped item is removed when exceeded |
| `chunksPerTickPerPlayer` | 3 | chunk streaming budget (raise if TPS allows) |
| `maxLoadedChunks` | 360 | chunks kept in memory before far ones are dropped (they regenerate) |
| `autosaveSeconds` | 300 | autosave interval when something changed |
| `registryBudgetBytes` | 15000 | registry space used for the durable save (Roku limit ~16–32 KB) |
| `fluidFlow` / `redstone` | true | turn simulation subsystems off for performance |

In-game commands: `/help /gamemode /time set /weather /tp /give /spawn /setspawn /save /kill /clear /list /seed /stats`.
Everyone can use every command, since this is meant for a LAN with friends.
TV remote: **✱ (options)** saves immediately.

## 5. Feature matrix (v0.1)

Legend: ✅ implemented · 🟡 partial/simplified · ❌ not yet

**Protocol**: ✅ handshake, status (+ping), offline login, configuration (known packs `minecraft:core 1.21.1`, all 11
synced registries, block/item/fluid/entity/damage/enchantment/biome tags), play state, chunk batches, keep-alive,
teleport confirmation, disconnects/kicks, player list, command tree. ❌ compression and encryption (not needed on a LAN in offline mode).

**World**: ✅ deterministic noise terrain, continents/oceans, mountains, biomes (plains, forest, birch forest, desert, snowy plains,
ocean, frozen ocean, windswept hills, stony peaks, beaches), deepslate, bedrock, worm caves crossing chunk borders,
deep lava pools, coal/iron/copper/gold/redstone/lapis/diamond ores, granite/diorite/andesite/tuff/gravel blobs,
oak/birch/spruce trees, grass, flowers, cacti, dead bushes, snow, ice, world border, day/night, rain.
🟡 one biome per chunk; sky light by column (caves near the surface may look darker until a block changes).
❌ structures (villages, dungeons…), Nether/End.

**Blocks & items**: ✅ survival digging with vanilla hardness/tool tiers (wrong tool → no drop), instant-break rules,
creative instant break, placement with orientation (logs/axis, facing, stairs/slabs half, slab doubling,
torches on walls, levers/buttons on any face, doors as two halves), support rules (plants/torches pop off),
falling sand/gravel, buckets (pick up / place water and lava), flint & steel.
✅ full inventory clicks (pickup, right-click split, shift-click, number keys, offhand swap, Q/Ctrl-Q throw,
drag-distribute, double-click collect, creative slots), 2×2 and crafting table 3×3 using all 1.21.1 shaped/shapeless
recipes (shift-click crafts in bulk), chests (shared view, lid animation), furnaces (smelting table, fuel times, lit state, progress bars),
tool durability and breaking, armor (points reduce damage, armor wears), dropped items (physics, pickup, despawn, cap).
🟡 recipes that use *mixed* tag ingredients (e.g. a crafting table from two different plank types) don't match.
❌ double chests, enchanting, anvils, brewing, beds, signs, boats/minecarts, XP orbs.

**Redstone**: ✅ redstone dust (power 0–15, decay, step up/down, dot/line shapes), levers, stone/wood buttons (timed),
pressure plates (players and mobs), redstone block, redstone torches (2-tick delay, inversion through the attached block),
repeaters (1–4 tick delays, directional, right-click delay), redstone lamps (4-tick off delay), powered doors/trapdoors/
fence gates, pistons and sticky pistons (12-block push limit, immovable and breakable blocks).
🟡 pistons move blocks instantly (no extension animation); no quasi-connectivity; repeater locking missing; update order
is breadth-first rather than vanilla's exact order, so timing-sensitive contraptions may behave differently.
❌ comparators (only the mode toggle), hoppers, dispensers, droppers, observers, TNT, daylight sensors, target blocks.
Simple and medium contraptions work: clocks from torches and repeaters, logic gates, piston doors.
A full "redstone computer" is a big stress test for an interpreted engine and has not been tested.

**Gameplay**: ✅ health, hunger, saturation, exhaustion (sprinting, jumping, mining, combat), natural regeneration, starvation,
eating (32-tick use, stews return bowls), fall damage, lava, drowning (air bubbles), void, death screen, death messages,
inventory drop, respawn, melee combat with tool damage, critical hits, knockback, invulnerability frames, PvP toggle.
✅ mobs: zombies (burn in daylight) and spiders at night and in caves, plus cows, pigs, sheep and chickens on grass.
Wander/chase AI, step-up, gravity, drops, despawning. ❌ skeletons/creepers/arrows, breeding, mob persistence across restarts.

**Multiplayer**: ✅ player entities, movement and head rotation, sneaking/sprinting poses, arm swings, held items and armor
visible to others, block changes broadcast to everyone who has the chunk, join/leave messages, tab list with TPS.

**Persistence**: ✅ block changes, chests and furnaces (contents, burn state), player position/inventory/health/food/gamemode,
time and spawn. Redstone machinery is saved as blocks, so it survives restarts. Mobs and dropped items are not saved.

## 6. How saving works (important)

Terrain is regenerated from the seed, so only differences are stored. Each changed block costs about 2–4 bytes;
chests and players cost a few bytes per item. The save is written to:

* **Registry** (survives reboots and power loss): up to `registryBudgetBytes`. If the world outgrows it, the chunks
  **nearest spawn** are kept and chat warns
  `durable copy holds N of M chunks`. A 15 KB budget is very roughly **4,000–6,000 changed blocks**.
* **cachefs** (complete copy): survives closing and reopening the app, but not a TV reboot, and the OS may evict it.

On start the newest valid copy is loaded. Large builds near spawn are safest. Mining out huge caves far
away uses up the durable budget fastest. Saving happens automatically, on `/save`, on ✱, and when
the app closes normally.

## 7. Testing procedure

1. **TCP proof (milestone 1).** With the app showing its address:
   ```
   python tools/mcprobe.py status <TV-IP>
   ```
   Expected: a JSON status, ping round trip and `RESULT: the TV is hosting a working Minecraft status endpoint`.
   The Minecraft multiplayer list should also show the server with the MOTD.
2. **Protocol + world check.**
   ```
   python tools/mcprobe.py join <TV-IP> --seconds 40
   ```
   This logs in like a vanilla client, strictly validates every chunk (palettes, data array lengths, biome
   containers, heightmap NBT, light masks/arrays), answers keep-alives, chats, runs `/stats`, digs and places
   a block, then walks in circles. Ends with `RESULT: PASS` or precise `ERROR:` lines.
3. **Watch the TV's BrightScript console** while testing (shows `print` output and runtime errors with file:line):
   ```
   telnet <TV-IP> 8085
   ```
   A runtime error drops into the debugger there. `bt` prints the backtrace, `var` the locals.
   Report or fix the line, rebuild and reinstall.
4. **Real client.** Join with Minecraft 1.21.1. Checklist: spawn loads; break/place; craft planks → table → pickaxe;
   mine stone and ores; smelt iron in a furnace; store items in a chest; eat; take fall damage; die and respawn;
   wait for night and fight a zombie; flip a lever wired to a lamp; build a torch-repeater clock; push a block with a
   piston; `/save`, quit the app with ✱ then Home, relaunch, rejoin, and check the build and the chest.
5. **Load test.** `python tools/mcprobe.py join <TV-IP> --bots 3 --seconds 60` while you also play. Watch TPS on the TV.
6. **Static checks** before every package: `python tools/brs_lint.py` (run automatically by `package.py`).

## 8. Performance: what to measure and what to expect

The TV screen and `/stats` show TPS, average and max tick time, chunk generation and encoding averages,
network traffic, loaded chunks, entities and the saved size. `mcprobe` reports login, configuration and spawn times,
and chunks per second.

**No figures have been measured yet.** The first run on hardware showed slight lag and slow chunk loading,
but no TPS or timing numbers were recorded. Design estimates
for a quad-core ARM Roku TV running interpreted BrightScript, to compare against real numbers:

| Operation | Expectation |
|---|---|
| Generating one chunk | tens to a few hundred ms (noise + caves + ores + trees) |
| Encoding one chunk | ~10–60 ms (cached until the chunk changes) |
| First join (81 chunks at view distance 4) | ~5–30 s of streaming |
| Steady-state tick with 1–2 players | well under 50 ms → 20 TPS |
| Chunk packet size | ~20–50 KB (8 bits per block entry; no compression) |

If TPS drops, lower `viewDistance` (3), `chunksPerTickPerPlayer` (1–2), and the mob caps first.

## 9. Known limitations / honest gaps

* Basic play works on a TCL 43S421, but movement has slight lag and chunks load slowly. Many systems are still
  untested on hardware (see "Field test results and real-world notes").
* No operator list or whitelist yet: every player can use admin commands, and offline mode lets anyone use any
  name. LAN only.
* Pressing Home stops the server (Roku has no background apps). Back is disabled to prevent accidents.
* The durable save is limited by the Roku registry size (§6).
* Missing vanilla systems: see the ❌ items in §5, notably comparators, hoppers, dispensers, droppers, observers,
  structures, more hostile mobs, XP, enchanting and the Nether.
* Block light is not computed server-side. The client lights blocks it sees change (torches you place glow),
  but lava and torches in freshly loaded chunks render without light until a nearby block changes.
* Server-side movement checks are minimal (it trusts the client's physics and only rejects teleport-sized
  jumps), which is reasonable for a LAN with friends.

## 10. Layout

```
roku/                 the channel (zip root)
  manifest, config.json
  source/main.brs       entry point, 20 TPS loop, status screen
  source/net.brs        TCP listener, framing, send queues
  source/protocol.brs   handshake / status / login / configuration
  source/play.brs       join, chunk streaming, movement, digging, placing, chat, commands
  source/world.brs      chunk storage, block get/set, heightmaps, chunk + light encoding
  source/worldgen.brs   terrain, biomes, caves, ores, trees
  source/registry.brs   block/item/recipe registries, block state properties
  source/inventory.brs  inventory, windows, crafting, chests, furnaces
  source/entity.brs     items, mobs, combat, health, hunger, death/respawn
  source/tick.brs       scheduled ticks, neighbour updates, fluids, gravity, redstone
  source/persist.brs    diff-based save/load (registry + cachefs)
  source/util.brs       VarInt, IEEE-754, positions, NBT text, UUIDs
  source/gen_consts.brs generated block-state constants
  data/                 generated from Minecraft 1.21.1 data (see tools/gen_data.py)
  components/           SceneGraph status screen
tools/
  gen_data.py   regenerate roku/data from tools/data (PrismarineJS minecraft-data + misode/mcmeta)
  package.py    lint + build out/rokucraft.zip (+ optional sideload)
  mcprobe.py    headless 1.21.1 test client / validator / load generator
  brs_lint.py   static checks for the BrightScript
  make_images.py  icons and splash
```

Data sources: [PrismarineJS/minecraft-data](https://github.com/PrismarineJS/minecraft-data) (1.21.1 blocks, items,
recipes, protocol) and [misode/mcmeta](https://github.com/misode/mcmeta) (1.21.1 registries and tags).
Minecraft is a trademark of Mojang/Microsoft. This is an unofficial, independent server implementation, and
clients still need a legitimate copy of Minecraft.
