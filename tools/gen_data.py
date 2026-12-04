#!/usr/bin/env python3
"""
RokuCraft data generator.

Converts authoritative Minecraft Java 1.21.1 (protocol 767) data into compact
files that the Roku channel loads at startup:

  roku/data/config_registries.bin  pre-framed Registry Data + Update Tags packets
  roku/data/blocks.json            block table (indexed by block id)
  roku/data/state2block.bin        2 bytes/state -> block id (big endian)
  roku/data/items.json             item table (indexed by item id)
  roku/data/recipes.json           crafting recipes (shaped + shapeless)
  roku/data/ids.json               misc registry ids (entity types, biomes, damage types, menus)
  roku/source/gen_consts.brs       named block-state constants used by world generation

Sources (downloaded by fetch_data.sh into tools/data):
  PrismarineJS/minecraft-data  pc/1.21.1 (blocks, items, recipes, foods) and pc/1.20.5 entities
  misode/mcmeta                1.21.1-registries (registry entry lists) and 1.21.1-summary (tags)

Run:  python tools/gen_data.py
"""
import json, os, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "roku", "data")
SRC = os.path.join(ROOT, "roku", "source")

def load(name):
    with open(os.path.join(DATA, name), encoding="utf-8") as f:
        return json.load(f)

# ---------------------------------------------------------------- encoders
def varint(v):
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

def mcstr(s):
    b = s.encode("utf-8")
    return varint(len(b)) + b

def frame(pid, payload):
    body = varint(pid) + payload
    return varint(len(body)) + body

# ---------------------------------------------------------------- inputs
blocks = load("blocks.json")
items = load("items.json")
recipes = load("recipes.json")
foods = load("foods.json")
entities = load("entities.json")

blocks.sort(key=lambda b: b["id"])
items.sort(key=lambda i: i["id"])
assert [b["id"] for b in blocks] == list(range(len(blocks)))
assert [i["id"] for i in items] == list(range(len(items)))
block_by_name = {b["name"]: b for b in blocks}
item_by_name = {i["name"]: i for i in items}
item_name_by_id = {i["id"]: i["name"] for i in items}

# Synced (datapack) registries for the configuration phase, 1.21.1.
# Order of entries == network id used later (e.g. biome ids in chunk data).
SYNCED = [
    "dimension_type", "worldgen/biome", "chat_type", "damage_type",
    "painting_variant", "wolf_variant", "trim_pattern", "trim_material",
    "banner_pattern", "enchantment", "jukebox_song",
]
reg_lists = {}
for r in SYNCED:
    reg_lists[r] = load("reg_" + r.replace("/", "_") + ".json")

# ---------------------------------------------------------------- registry ids for tags
def ids_from_list(lst):
    return {"minecraft:" + n: i for i, n in enumerate(lst)}

entities.sort(key=lambda e: e["id"])
tag_registries = {
    "block": {"minecraft:" + b["name"]: b["id"] for b in blocks},
    "item": {"minecraft:" + i["name"]: i["id"] for i in items},
    # Vanilla Fluids registration order.
    "fluid": ids_from_list(["empty", "flowing_water", "water", "flowing_lava", "lava"]),
    "entity_type": {"minecraft:" + e["name"]: e["id"] for e in entities},
    "damage_type": ids_from_list(reg_lists["damage_type"]),
    "enchantment": ids_from_list(reg_lists["enchantment"]),
    "banner_pattern": ids_from_list(reg_lists["banner_pattern"]),
    "painting_variant": ids_from_list(reg_lists["painting_variant"]),
    "worldgen/biome": ids_from_list(reg_lists["worldgen/biome"]),
}

def resolve_tags(raw, idmap):
    """raw: {tagname: {"values":[...]}} -> {tagname: [ids]} with nested tags flattened."""
    cache = {}
    def res(name, stack=()):
        if name in cache:
            return cache[name]
        if name in stack or name not in raw:
            return []
        out = []
        for v in raw[name]["values"]:
            if isinstance(v, dict):
                v = v["id"]
            if v.startswith("#"):
                t = v[1:]
                if t.startswith("minecraft:"):
                    t = t[len("minecraft:"):]
                out.extend(res(t, stack + (name,)))
            elif v in idmap:
                out.append(idmap[v])
        seen, ded = set(), []
        for x in out:
            if x not in seen:
                seen.add(x); ded.append(x)
        cache[name] = ded
        return ded
    return {k: res(k) for k in raw}

def build_tags_payload():
    groups = []
    for reg, idmap in tag_registries.items():
        fname = "tag_" + reg.replace("/", "_") + ".json"
        if not os.path.exists(os.path.join(DATA, fname)):
            continue
        tags = resolve_tags(load(fname), idmap)
        body = varint(len(tags))
        for name, ids in sorted(tags.items()):
            body += mcstr("minecraft:" + name) + varint(len(ids))
            for i in ids:
                body += varint(i)
        groups.append(mcstr("minecraft:" + reg) + body)
    return varint(len(groups)) + b"".join(groups)

# ---------------------------------------------------------------- config packets
# Configuration-state clientbound ids (1.21.1)
CFG_REGISTRY_DATA = 0x07
CFG_UPDATE_TAGS = 0x0D

def build_config_blob():
    out = bytearray()
    for r in SYNCED:
        entries = reg_lists[r]
        p = mcstr("minecraft:" + r) + varint(len(entries))
        for e in entries:
            # has_data = false -> client loads the entry from its built-in
            # "minecraft:core" known pack (negotiated via Select Known Packs).
            p += mcstr("minecraft:" + e) + b"\x00"
        out += frame(CFG_REGISTRY_DATA, p)
    out += frame(CFG_UPDATE_TAGS, build_tags_payload())
    return bytes(out)

# ---------------------------------------------------------------- state helpers
def state_id(bname, **props):
    b = block_by_name[bname]
    states = b.get("states") or []
    if not states:
        return b["defaultState"]
    # Start from the default state's property indices, then override.
    default_off = b["defaultState"] - b["minStateId"]
    idx = []
    rem = default_off
    mults = []
    m = 1
    for s in reversed(states):
        mults.insert(0, m)
        m *= s["num_values"]
    for s, mu in zip(states, mults):
        idx.append(rem // mu)
        rem %= mu
    for k, v in props.items():
        for n, s in enumerate(states):
            if s["name"] == k:
                if s["type"] == "bool":
                    vals = ["true", "false"]
                elif s["type"] == "int":
                    vals = s["values"] if "values" in s else [str(x) for x in range(s["num_values"])]
                else:
                    vals = s["values"]
                idx[n] = vals.index(str(v).lower() if isinstance(v, bool) else str(v))
                break
        else:
            raise KeyError(f"{bname} has no property {k}")
    return b["minStateId"] + sum(i * mu for i, mu in zip(idx, mults))

def prop_values(s):
    if s["type"] == "bool":
        return ["true", "false"]
    if s["type"] == "int":
        return [str(x) for x in s["values"]] if "values" in s else [str(x) for x in range(s["num_values"])]
    return s["values"]

# ---------------------------------------------------------------- tools
TIERS = {"wooden": 1, "golden": 1, "stone": 2, "iron": 3, "diamond": 4, "netherite": 5}
TIER_SPEED = {"wooden": 2, "stone": 4, "iron": 6, "diamond": 8, "netherite": 9, "golden": 12}
SWORD_DMG = {"wooden": 4, "golden": 4, "stone": 5, "iron": 6, "diamond": 7, "netherite": 8}
AXE_DMG = {"wooden": 7, "golden": 7, "stone": 9, "iron": 9, "diamond": 9, "netherite": 10}
TOOL_KINDS = ["pickaxe", "axe", "shovel", "hoe", "sword", "shears"]

def tool_info(name):
    for k in TOOL_KINDS:
        if name.endswith("_" + k) or name == k:
            tier = name[: -len(k) - 1] if name != k else ""
            if k == "shears":
                return {"k": "shears", "t": 2, "s": 2, "d": 1}
            if tier not in TIERS:
                return None
            dmg = {"sword": SWORD_DMG[tier], "axe": AXE_DMG[tier]}.get(k, max(2, TIERS[tier]))
            return {"k": k, "t": TIERS[tier], "s": TIER_SPEED[tier], "d": dmg}
    return None

ARMOR_SLOTS = {"helmet": 5, "chestplate": 6, "leggings": 7, "boots": 8}
ARMOR_PTS = {
    "leather": [1, 3, 2, 1], "chainmail": [2, 5, 4, 1], "iron": [2, 6, 5, 2],
    "golden": [2, 5, 3, 1], "diamond": [3, 8, 6, 3], "netherite": [3, 8, 6, 3],
    "turtle": [2, 0, 0, 0],
}

def armor_info(name):
    for i, (suffix, slot) in enumerate(ARMOR_SLOTS.items()):
        if name.endswith("_" + suffix):
            mat = name[: -len(suffix) - 1]
            if mat in ARMOR_PTS:
                return {"slot": slot, "pts": ARMOR_PTS[mat][i]}
    return None

# Items whose placed block has a different name.
ITEM_TO_BLOCK_SPECIAL = {
    "redstone": "redstone_wire", "string": "tripwire", "wheat_seeds": "wheat",
    "carrot": "carrots", "potato": "potatoes", "beetroot_seeds": "beetroots",
    "melon_seeds": "melon_stem", "pumpkin_seeds": "pumpkin_stem",
    "sweet_berries": "sweet_berry_bush", "glow_berries": "cave_vines",
    "cocoa_beans": "cocoa", "water_bucket": "water", "lava_bucket": "lava",
}

def placeable_block(item):
    n = item["name"]
    if n in ITEM_TO_BLOCK_SPECIAL:
        return block_by_name[ITEM_TO_BLOCK_SPECIAL[n]]["id"]
    b = block_by_name.get(n)
    if b is None or n == "air":
        return -1
    return b["id"]

# Simple loot overrides where minecraft-data's "drops" is empty or misleading.
DROP_OVERRIDES = {
    "oak_leaves": "", "short_grass": "", "tall_grass": "", "glass": "", "ice": "",
    "grass_block": "dirt", "stone": "cobblestone", "deepslate": "cobbled_deepslate",
    "coal_ore": "coal", "deepslate_coal_ore": "coal", "diamond_ore": "diamond",
    "deepslate_diamond_ore": "diamond", "redstone_ore": "redstone",
    "deepslate_redstone_ore": "redstone", "lapis_ore": "lapis_lazuli",
    "deepslate_lapis_ore": "lapis_lazuli", "iron_ore": "raw_iron",
    "deepslate_iron_ore": "raw_iron", "gold_ore": "raw_gold",
    "deepslate_gold_ore": "raw_gold", "copper_ore": "raw_copper",
    "deepslate_copper_ore": "raw_copper", "gravel": "gravel", "snow": "snowball",
    "redstone_wire": "redstone", "wall_torch": "torch", "redstone_wall_torch": "redstone_torch",
    "clay": "clay_ball", "glowstone": "glowstone_dust", "bookshelf": "book",
}

def needed_tier(b):
    ht = b.get("harvestTools")
    if not ht:
        return 0
    tiers = []
    for iid in ht:
        ti = tool_info(item_name_by_id[int(iid)])
        if ti:
            tiers.append(ti["t"])
    return min(tiers) if tiers else 0

def tool_kind(material):
    for part in (material or "").split(";"):
        if part.startswith("mineable/"):
            return part.split("/")[1]
    return ""

# ---------------------------------------------------------------- build
def main():
    os.makedirs(OUT, exist_ok=True)

    with open(os.path.join(OUT, "config_registries.bin"), "wb") as f:
        f.write(build_config_blob())

    max_state = max(b["maxStateId"] for b in blocks)
    s2b = bytearray(2 * (max_state + 1))
    btab = []
    for b in blocks:
        for s in range(b["minStateId"], b["maxStateId"] + 1):
            struct.pack_into(">H", s2b, 2 * s, b["id"])
        drop = DROP_OVERRIDES.get(b["name"])
        if drop is None:
            drop_id = b["drops"][0] if b.get("drops") else -1
        else:
            drop_id = item_by_name[drop]["id"] if drop else -1
        props = [[s["name"], prop_values(s)] for s in (b.get("states") or [])]
        coll = 0 if b.get("boundingBox") == "empty" else 1
        btab.append({
            "n": b["name"], "a": b["minStateId"], "z": b["maxStateId"], "d": b["defaultState"],
            "h": b["hardness"] if b["hardness"] is not None else -1,
            "dr": drop_id, "tk": tool_kind(b.get("material")), "nt": needed_tier(b),
            "op": 1 if b.get("filterLight", 0) >= 15 else 0, "co": coll,
            "li": b.get("emitLight", 0), "p": props,
        })
    with open(os.path.join(OUT, "state2block.bin"), "wb") as f:
        f.write(s2b)
    with open(os.path.join(OUT, "blocks.json"), "w") as f:
        json.dump(btab, f, separators=(",", ":"))

    food_by_id = {x["id"]: x for x in foods}
    itab = []
    for it in items:
        e = {"n": it["name"], "s": it["stackSize"], "b": placeable_block(it)}
        if it.get("maxDurability"):
            e["md"] = it["maxDurability"]
        ti = tool_info(it["name"])
        if ti:
            e["t"] = ti
        ai = armor_info(it["name"])
        if ai:
            e["ar"] = ai
        if it["id"] in food_by_id:
            fd = food_by_id[it["id"]]
            e["f"] = [fd["foodPoints"], fd["saturation"]]
        itab.append(e)
    with open(os.path.join(OUT, "items.json"), "w") as f:
        json.dump(itab, f, separators=(",", ":"))

    rtab = []
    for rid, lst in recipes.items():
        for r in lst:
            res = [r["result"]["id"], r["result"].get("count", 1)]
            if "inShape" in r:
                shape = r["inShape"]
                h = len(shape); w = max(len(row) for row in shape)
                cells = []
                for row in shape:
                    for c in range(w):
                        v = row[c] if c < len(row) else None
                        cells.append(-1 if v is None else v)
                rtab.append({"r": res, "w": w, "h": h, "c": cells})
            elif "ingredients" in r:
                rtab.append({"r": res, "i": sorted(x for x in r["ingredients"] if x is not None)})
    with open(os.path.join(OUT, "recipes.json"), "w") as f:
        json.dump(rtab, f, separators=(",", ":"))

    ids = {
        "entity": {e["name"]: e["id"] for e in entities},
        "biome": {n: i for i, n in enumerate(reg_lists["worldgen/biome"])},
        "damage": {n: i for i, n in enumerate(reg_lists["damage_type"])},
        "dimension": {n: i for i, n in enumerate(reg_lists["dimension_type"])},
        # Vanilla MenuType registration order (1.20.3+).
        "menu": {n: i for i, n in enumerate([
            "generic_9x1", "generic_9x2", "generic_9x3", "generic_9x4", "generic_9x5",
            "generic_9x6", "generic_3x3", "crafter_3x3", "anvil", "beacon", "blast_furnace",
            "brewing_stand", "crafting", "enchantment", "furnace", "grindstone", "hopper",
            "lectern", "loom", "merchant", "shulker_box", "smithing", "smoker",
            "cartography_table", "stonecutter"])},
        "maxState": max_state,
    }
    with open(os.path.join(OUT, "ids.json"), "w") as f:
        json.dump(ids, f, separators=(",", ":"))

    # Named states used by world generation / gameplay code.
    S = {
        "AIR": state_id("air"), "CAVE_AIR": state_id("cave_air"),
        "STONE": state_id("stone"), "GRANITE": state_id("granite"),
        "DIORITE": state_id("diorite"), "ANDESITE": state_id("andesite"),
        "DEEPSLATE": state_id("deepslate", axis="y"), "TUFF": state_id("tuff"),
        "GRASS": state_id("grass_block", snowy=False), "GRASS_SNOWY": state_id("grass_block", snowy=True),
        "DIRT": state_id("dirt"), "SAND": state_id("sand"), "SANDSTONE": state_id("sandstone"),
        "GRAVEL": state_id("gravel"), "CLAY": state_id("clay"), "BEDROCK": state_id("bedrock"),
        "WATER": state_id("water", level=0), "LAVA": state_id("lava", level=0),
        "ICE": state_id("ice"), "SNOW_LAYER": state_id("snow", layers=1),
        "COAL_ORE": state_id("coal_ore"), "IRON_ORE": state_id("iron_ore"),
        "COPPER_ORE": state_id("copper_ore"), "GOLD_ORE": state_id("gold_ore"),
        "REDSTONE_ORE": state_id("redstone_ore", lit=False), "LAPIS_ORE": state_id("lapis_ore"),
        "DIAMOND_ORE": state_id("diamond_ore"), "EMERALD_ORE": state_id("emerald_ore"),
        "DS_IRON_ORE": state_id("deepslate_iron_ore"), "DS_GOLD_ORE": state_id("deepslate_gold_ore"),
        "DS_REDSTONE_ORE": state_id("deepslate_redstone_ore", lit=False),
        "DS_LAPIS_ORE": state_id("deepslate_lapis_ore"), "DS_DIAMOND_ORE": state_id("deepslate_diamond_ore"),
        "OAK_LOG": state_id("oak_log", axis="y"), "BIRCH_LOG": state_id("birch_log", axis="y"),
        "SPRUCE_LOG": state_id("spruce_log", axis="y"),
        "OAK_LEAVES": state_id("oak_leaves", distance=7, persistent=True, waterlogged=False),
        "BIRCH_LEAVES": state_id("birch_leaves", distance=7, persistent=True, waterlogged=False),
        "SPRUCE_LEAVES": state_id("spruce_leaves", distance=7, persistent=True, waterlogged=False),
        "SHORT_GRASS": state_id("short_grass"), "DANDELION": state_id("dandelion"),
        "POPPY": state_id("poppy"), "DEAD_BUSH": state_id("dead_bush"),
        "CACTUS": state_id("cactus", age=0), "SUGAR_CANE": state_id("sugar_cane", age=0),
        "FURNACE_N": state_id("furnace", facing="north", lit=False),
        "CHEST_N": state_id("chest", facing="north", type="single", waterlogged=False),
        "CRAFTING_TABLE": state_id("crafting_table"),
        "OBSIDIAN": state_id("obsidian"),
    }
    lines = [
        "' AUTO-GENERATED by tools/gen_data.py from Minecraft 1.21.1 data. Do not edit.",
        "Sub InitGenConsts()",
        "    s = {}",
    ]
    for k, v in S.items():
        lines.append(f"    s.{k} = {v}")
    lines += ["    m.S = s", "End Sub", ""]
    with open(os.path.join(SRC, "gen_consts.brs"), "w", newline="\n") as f:
        f.write("\n".join(lines))

    print("blocks", len(btab), "items", len(itab), "recipes", len(rtab), "maxState", max_state)
    for fn in sorted(os.listdir(OUT)):
        print(f"  {fn:28s} {os.path.getsize(os.path.join(OUT, fn)):>8d} bytes")

if __name__ == "__main__":
    main()
