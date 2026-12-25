extends RefCounted

## One .map or .cmp into one v2 map dictionary.
##
## The shape of the job, in order:
##
##   1. terrain characters and per-tile overrides, straight off B0 and B6
##   2. interactive objects, found by flood-filling equal B8 values over 128
##   3. players, from the start castles, the authored owners and placed heroes
##   4. scenery, from every sprite on a cell no object claimed
##
## Everything here works in the binary's own cell coordinates. The axes are
## swapped relative to the screen, and transform.gd puts that right afterwards,
## because doing it at the end means only positions move and every sprite id,
## flip flag and offset stays as the file wrote it.

const Tables := preload("res://tools/mapconv/tables.gd")
const HMap := preload("res://tools/mapconv/hmap.gd")
const NativePassability := preload("res://tools/mapconv/native_passability.gd")

const CATALOG_PATH := "res://data/objects/catalog.json"

var sprite_types := {}


func _init() -> void:
	sprite_types = _catalog_sprite_types()
	for key in Tables.EXTRA_SPRITE_TYPE:
		sprite_types[key] = Tables.EXTRA_SPRITE_TYPE[key]


## Returns {ok, error, map, skipped}. `map` is a v2 dictionary in cell
## coordinates; `skipped` counts the interactive cells no rule could type.
func run(data: PackedByteArray) -> Dictionary:
	var m := HMap.new(data)
	if not m.ok:
		return {"ok": false, "error": m.error, "map": {}, "skipped": {}}
	# Paint each sprite on the layer the game holds it on once the map has
	# started, not the one the file stores it on.
	NativePassability.apply_start(m)

	var placed := _take_heroes(m)

	var built := _terrain(m)
	var found := _objects(m, placed)
	var seats := _seats(found["towns"], placed)
	var players: Array = seats["players"]
	var decor := _decor(m, found["consumed"])
	var ambient := _ambient_sounds(m)

	var map_dict: Dictionary = {
		"version": 2,
		"name": m.name,
		"description": m.description,
		"map_difficulty": m.difficulty,
		"size": m.size,
		"supported_human_counts": [],
		"tile_size": 32,
		"seed": 1337,
		"terrain": built["terrain"],
		"tile_overrides": built["overrides"],
		"players": players,
		"objects": found["objects"],
		"decor": decor,
	}
	if seats["native"] != "":
		map_dict["native_seats"] = seats["native"]
	if not ambient.is_empty():
		map_dict["ambient_sounds"] = ambient

	return {"ok": true, "error": "", "skipped": found["skipped"], "hmap": m, "map": map_dict}


static func _ambient_sounds(m: HMap) -> Dictionary:
	var grid := m.ambient_sound_grid()
	if grid.is_empty():
		return {}
	var sounds := {}
	for by in Tables.H:
		for bx in Tables.W:
			var val := grid[by * Tables.W + bx]
			if val != 0xFF:
				sounds["%d,%d" % [bx, by]] = val
	return sounds


## Seats come from the filename. Retail names encode them in positions 4 to 7,
## so hnm11234 seats one through four. A map written by our own tools can be
## called anything, and one that seats nobody fails new-game validation, so fall
## back to one seat per authored player.
static func supported_humans(stem: String, player_count: int) -> Array:
	var out: Array = []
	for n in range(1, 5):
		if stem.length() >= 4 + n and stem[3 + n] == str(n):
			out.append(n)
	if out.is_empty():
		for n in range(1, maxi(1, mini(4, player_count)) + 1):
			out.append(n)
	return out


func _terrain(m: HMap) -> Dictionary:
	var rows: Array = []
	var overrides := {}
	for y in Tables.H:
		var row := ""
		for x in Tables.W:
			var cell := m.cell(x, y)
			var ground: int = cell[0]
			var band: int = ground / 20
			row += String(Tables.TERRAIN_BAND.get(band, "I" if ground >= 20 else "W"))
			var override := {"tile": ground}
			if cell[6] & 0x02:
				override["flipH"] = true
			if cell[6] & 0x01:
				override["flipV"] = true
			overrides["%d,%d" % [x, y]] = override
		rows.append(row)
	return {"terrain": rows, "overrides": overrides}


## Interactive cells are B8 over 128, and neighbouring cells sharing a B8 make
## one cluster. Only the handful of types in MULTI_TILE_TYPES keep the cluster;
## everything else splits back into one object per cell, because the flood fill
## will otherwise weld nineteen adjacent resource piles into a single object.
func _objects(m: HMap, placed: Dictionary) -> Dictionary:
	var seen := {}
	var objects: Array = []
	var towns: Array = []
	var consumed := {}
	var skipped := {}

	for y in Tables.H:
		for x in Tables.W:
			var key := y * Tables.W + x
			var value: int = m.cell(x, y)[8]
			if placed.has(Vector2i(x, y)):
				# Object ids are list positions and older saves use them, so the
				# marker keeps its place in the list as a stack already gone.
				objects.append({"type": "stack", "tile": [x, y], "consumed": true})
				continue
			if value < 128 or seen.has(key):
				continue
			var cluster := _flood(m, x, y, value, seen)
			var base := _base_tile(cluster)
			var sprite := _cluster_sprite(m, cluster, base)

			var type := ""
			if (value == 168 or value == 192 or value == 193) \
					and not sprite.is_empty() and String(sprite[0]) == "town32":
				type = "town"
			elif Tables.B8_TYPE.has(value):
				type = String(Tables.B8_TYPE[value])
			elif not sprite.is_empty():
				type = String(sprite_types.get("%s/%d" % [sprite[0], sprite[1]], ""))
			if type == "":
				if Tables.B8_DECOR_ONLY.has(value):
					continue
				var label := "B8=%d %s" % [value,
					("%s:%d" % [sprite[0], sprite[1]]) if not sprite.is_empty() else "?"]
				skipped[label] = int(skipped.get(label, 0)) + 1
				continue

			if Tables.BODY_ABOVE_TYPES.has(type):
				_take_body_above(m, cluster, value)
			for tile: Vector2i in cluster:
				consumed[tile] = true
			var parts: Array = [cluster] if Tables.MULTI_TILE_TYPES.has(type) \
				else cluster.map(func(t: Vector2i) -> Array: return [t])
			for part: Array in parts:
				_emit(m, objects, towns, type, value, part, sprite)

	return {"objects": objects, "towns": towns, "consumed": consumed, "skipped": skipped}


## A skeleton is two stacked cells: the flagged class (132) holds the lower
## half and the same class without the 0x80 flag (4) holds the bones above it.
## The unflagged cell is below the object threshold, so without this it stays
## decor and survives the visit that removes the lower half.
func _take_body_above(m: HMap, cluster: Array, value: int) -> void:
	for tile: Vector2i in cluster.duplicate():
		var above := Vector2i(tile.x, tile.y - 1)
		if above.y < 0 or cluster.has(above):
			continue
		var cell := m.cell(above.x, above.y)
		if cell[8] == value - 128 and not HMap.sprite(cell, 1).is_empty():
			cluster.append(above)


func _flood(m: HMap, x: int, y: int, value: int, seen: Dictionary) -> Array:
	var cluster: Array = []
	var stack: Array = [Vector2i(x, y)]
	while not stack.is_empty():
		var at: Vector2i = stack.pop_back()
		if at.x < 0 or at.x >= Tables.W or at.y < 0 or at.y >= Tables.H:
			continue
		var key := at.y * Tables.W + at.x
		if seen.has(key) or m.cell(at.x, at.y)[8] != value:
			continue
		seen[key] = true
		cluster.append(at)
		stack.append(Vector2i(at.x + 1, at.y))
		stack.append(Vector2i(at.x - 1, at.y))
		stack.append(Vector2i(at.x, at.y + 1))
		stack.append(Vector2i(at.x, at.y - 1))
	return cluster


## The base tile is the cluster's lowest row, leftmost column: where a HOMM1
## object's action cell and anchor sit.
static func _base_tile(cluster: Array) -> Vector2i:
	var best: Vector2i = cluster[0]
	for tile: Vector2i in cluster:
		if tile.y > best.y or (tile.y == best.y and tile.x < best.x):
			best = tile
	return best


func _cluster_sprite(m: HMap, cluster: Array, base: Vector2i) -> Array:
	var at_base := HMap.sprite(m.cell(base.x, base.y), 1)
	if not at_base.is_empty():
		return at_base
	for tile: Vector2i in cluster:
		var sprite := HMap.sprite(m.cell(tile.x, tile.y), 1)
		if not sprite.is_empty():
			return sprite
	return []


## One object from the cells it occupies, carrying the sprites the .map itself
## puts on them. Layer 1 paints first and layer 2 is the visual overlay for the
## same cell.
func _emit(m: HMap, objects: Array, towns: Array, type: String, value: int,
		cluster: Array, cluster_sprite: Array) -> void:
	var base := _base_tile(cluster)
	var sprite := _cluster_sprite(m, cluster, base)
	if sprite.is_empty():
		sprite = cluster_sprite

	var obj := {"type": type, "tile": [base.x, base.y]}

	var art: Array = []
	var phases: Array = []
	var classes: Array = []
	var animations: Array = []
	var ordered := cluster.duplicate()
	ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.x < b.x or (a.x == b.x and a.y < b.y))
	for tile: Vector2i in ordered:
		var cell := m.cell(tile.x, tile.y)
		var dx := tile.x - base.x
		var dy := tile.y - base.y
		for layer in [1, 2]:
			var s := HMap.sprite(cell, layer)
			if s.is_empty() or String(s[0]) == "flag32" \
					or Tables.is_placeholder(String(s[0]), int(s[1])):
				continue
			# B6 bit 0x80 paints layer 1 flat with the ground (see _decor).
			var ground: bool = layer == 1 and (cell[6] & 0x80) != 0
			art.append([dx, dy, "%s/%04d.png" % [s[0], s[1]]])
			phases.append("ground" if ground else ("base" if layer == 1 else "top"))
			classes.append(int(cell[8]))
			var anim_bit := 0x04 if layer == 1 else 0x08
			if cell[6] & anim_bit and not ground:
				var frames: Array = []
				for i in range(1, 7):
					frames.append("%s/%04d.png" % [s[0], int(s[1]) + i])
				animations.append({"offset": [dx, dy],
					"phase": "base" if layer == 1 else "top",
					"frames": frames, "clock": "native"})
		if cell[6] & 0x10:
			art.append([dx, dy, "rsrc32/%04d.png" % cell[5]])
			phases.append("base")
			classes.append(int(cell[8]))

	# Stacks and artifacts are rolled at run time, from a random class or a
	# random frame, and drawn from that roll rather than from the cell sprite.
	if type == "stack" or type == "artifact":
		art = []
		phases = []
		classes = []
		animations = []
	if not art.is_empty():
		obj["art"] = art
		obj["_art_phases"] = phases
		obj["_art_classes"] = classes
	if not animations.is_empty():
		obj["_animations"] = animations

	if type == "windmill" and value == 173:
		# The interactive marker sits on the right-hand tower tile while our
		# catalog composite anchors at the left-hand hut tile.
		obj["tile"] = [base.x, base.y - 1]
		_strip_art(obj)

	_apply_params(m, obj, towns, type, value, base, sprite)
	objects.append(obj)


func _apply_params(m: HMap, obj: Dictionary, towns: Array, type: String,
		value: int, base: Vector2i, sprite: Array) -> void:
	match type:
		"town":
			# Trailer coordinates are already in screen orientation while cell
			# coordinates are still transposed, hence (y, x) here.
			var trailer := m.trailer_value_at(base.y, base.x, 0, 36)
			var trailer_type := Tables.town_type_from_trailer(trailer & 0x7F) if trailer >= 0 else -1
			var resolved := trailer_type if trailer_type >= 0 and trailer_type < 5 \
				else Tables.town_type_from_sprite(sprite)
			# Keep the native random sentinel; Game resolves it once per run.
			obj["town_type"] = resolved if resolved >= 0 else 4
			obj["owner"] = -1
			var has_castle := bool(trailer & 0x80) if trailer >= 0 else value != 192
			obj["params"] = {"name": "", "has_castle": has_castle}
			obj["native_start"] = bool(trailer & 0x80) if trailer >= 0 else false
			var slot := m.town_slot(base.y, base.x)
			if slot >= 0:
				obj["slot"] = slot
			_apply_town_record(m.extra(m.cell(base.x, base.y)[9]), obj)
			# object_layer.gd composites a castle from the resolved faction's
			# town32 block, because the map stores only eight of its twelve
			# tiles and a random castle stores the purple placeholder plates.
			_strip_art(obj)
			towns.append(obj)
		"resource":
			if value == 190:
				obj["res"] = "random"
			elif not sprite.is_empty() and String(sprite[0]) == "rsrc32":
				obj["res"] = String(Tables.RESOURCE_PILE.get(int(sprite[1]), "gold"))
		"mine":
			if value == 129:
				obj["res"] = "mercury"
			elif value == 160:
				obj["res"] = "wood"
			else:
				var kind := m.trailer_value_at(base.y, base.x, 38, 180,
					Tables.MINE_RESOURCE.keys())
				obj["res"] = String(Tables.MINE_RESOURCE.get(kind, "ore"))
		"dwelling":
			var unit := String(Tables.DWELLING_UNIT.get(value, "peasant"))
			obj["unit"] = unit
			var stats: Dictionary = Tables.DWELLING_STATS.get(unit, {})
			for stat in stats:
				obj[stat] = stats[stat]
			if Tables.DWELLING_TITLE.has(value):
				obj["title"] = String(Tables.DWELLING_TITLE[value])
			obj["available"] = maxi(m.cell(base.x, base.y)[9],
				int(stats.get("initial_min", 1)))
		"dragon_city":
			obj["owner"] = -1
			obj["guard"] = [["dragon", 1], ["dragon", 1], ["dragon", 1],
				["dragon", 1], ["dragon", 1]]
		"stack":
			if sprite.is_empty() or String(sprite[0]) != "mons32":
				return
			if Tables.RANDOM_STACK_IDS.has(value):
				obj["random_stack_id"] = value
				return
			var creature := String(Tables.MONS32_CREATURE.get(int(sprite[1]), ""))
			var count: int = m.cell(base.x, base.y)[9]
			if creature != "" and count <= 0:
				# B9 = 0 leaves the count to the game: it rolls one from the
				# creature's wandering range and a joinable flag at start, like
				# a random class. The DOS campaign autosave of camp1 holds
				# 50-71 peasants and 20-29 archers where the file has 0.
				obj["unit"] = creature
				return
			obj["army"] = [[creature, count]] if creature != "" and count > 0 else []
		"artifact":
			if sprite.is_empty() or String(sprite[0]) != "art32":
				return
			if Tables.NATIVE_ARTIFACTS.has(int(sprite[1])):
				obj["artifact_id"] = String(Tables.NATIVE_ARTIFACTS[int(sprite[1])])


## What the map's author set for a town (heroes.exe 0x7aa2d..0x7aade): i8
## customised, i8 owner (-1 nobody, -2 not said), u16 buildings, i8 guild level
## counted from 0, five i8 creatures, five i16 counts. An uncustomised record
## says nothing.
static func _apply_town_record(record: PackedByteArray, obj: Dictionary) -> void:
	if record.size() != Tables.TOWN_RECORD or record[0] == 0:
		return
	var bits := record.decode_u16(2)
	var buildings: Array = []
	for bit: int in Tables.TOWN_BUILDING_BIT:
		if bits & (1 << bit):
			buildings.append(Tables.TOWN_BUILDING_BIT[bit])
	var dwellings: Array = []
	for tier in range(1, 7):
		if bits & (1 << (6 + tier)):
			dwellings.append(tier)
	obj["custom"] = {"buildings": buildings, "dwellings": dwellings,
		"guild": record[4] + 1 if bits & 1 else 0}
	var army := _army_rows(record, 5)
	if not army.is_empty():
		obj["army"] = army
	if record.decode_s8(1) != -2:
		obj["_record_owner"] = record.decode_s8(1)


## Five i8 creatures and five i16 counts, as [unit, count] rows.
static func _army_rows(record: PackedByteArray, at: int) -> Array:
	var rows: Array = []
	for i in 5:
		var count := record.decode_s16(at + 5 + i * 2)
		if count > 0:
			rows.append([String(Tables.MONS32_CREATURE[record.decode_s8(at + i)]), count])
	return rows


## The heroes the author placed, by cell. The game takes the marker off its cell
## when it creates the hero, so the cell is open ground afterwards; a hero placed
## below a town's gate stands in the town (heroes.exe 0x7bfa8..0x7c0a5). The
## record's four artifact bytes (17 to 20) are -1 in every retail map.
func _take_heroes(m: HMap) -> Dictionary:
	var placed := {}
	for x in Tables.W:
		for y in Tables.H:
			var cell := m.cell(x, y)
			if cell[8] != Tables.HERO_CLASS:
				continue
			var record := m.extra(cell[9])
			if record.size() != Tables.HERO_RECORD:
				continue
			var at := [x, y]
			# Cell coordinates are still transposed: the cell above is x - 1.
			if x > 0 and m.cell(x - 1, y)[8] in [168, 192, 193]:
				at = [x - 1, y]
			var slots: Array = _army_rows(record, 1).map(func(row: Array) -> Dictionary:
				return {"unit": row[0], "count": row[1]})
			placed[Vector2i(x, y)] = {"owner": record.decode_s8(0), "tile": at,
				"preset": {"hero_id": record[16], "experience": record.decode_s32(21),
					"army": {"slots": slots}}}
			for i in [1, 3, 8, 9]:
				cell[i] = 0
			cell[2] = 0xFF
			cell[4] = 0xFF
			m.set_cell(x, y, cell)
	return placed


## Who starts where. Town slots 0 to 3 of the trailer are the start castles.
##
## "random": no town has an authored owner, and each player draws one of the four
## when the run begins (heroes.exe 0x7b888). The owner a castle has here only
## numbers the seats; the campaign seats players by castle type instead.
## "authored": at least one does, so the records give every owner and a town they
## leave out is neutral (0x7aa2d). A seat starts with the heroes placed for it,
## or at its first castle.
static func _seats(towns: Array, placed: Dictionary) -> Dictionary:
	var authored := towns.any(func(t: Dictionary) -> bool: return t.has("_record_owner"))
	var starts := {}
	var first := {}
	var next := 0
	for town: Dictionary in towns:
		var castle: bool = town["native_start"]
		town.erase("native_start")
		if authored:
			town["owner"] = int(town.get("_record_owner", -1))
			town.erase("_record_owner")
		elif castle:
			town["owner"] = next
			next += 1
		var side := int(town["owner"])
		var slot := int(town.get("slot", 99))
		if side >= 0 and slot < int(first.get(side, 100)):
			first[side] = slot
			starts[side] = [(town["tile"] as Array).duplicate()]
	var with_heroes := {}
	for hero: Dictionary in placed.values():
		var side := int(hero["owner"])
		if not with_heroes.has(side):
			with_heroes[side] = true
			starts[side] = []
		starts[side].append({"tile": hero["tile"], "preset": hero["preset"]})
	var players: Array = []
	var sides: Array = starts.keys()
	sides.sort()
	for side: int in sides:
		players.append({"side": side, "human": side == 0, "heroes": starts[side], "color": side})
	if players.is_empty():
		players = [{"side": 0, "human": true, "heroes": [[36, 36]], "color": 0}]
	return {"players": players,
		"native": "" if starts.is_empty() else ("authored" if authored else "random")}


## Scenery: every layer-1 and layer-2 sprite on a cell no object claimed.
##
## HOMM1 draws map objects per tile with no anchor compositing, so one entry per
## cell sprite reproduces the original picture. Layer 2 never blocks but is the
## visual overlay, so layer 1 has to be painted first. Verified in the DOS
## original: Claw's layer-2 sawmill and alchemist-lab plates occlude the layer-1
## trees they share a cell with, and Claw's hero walks onto (42,47), whose only
## sprite is a sawmill layer-2 plate.
##
## A layer-1 sprite on a cell with B6 bit 0x80 (the class-50 decals: flowers,
## dunes, cracks, small hills) is phase "ground": heroes.exe paints it with the
## ground tile and never animates it (cell routine 0x9a398, pass 1).
func _decor(m: HMap, consumed: Dictionary) -> Array:
	var decor: Array = []
	for y in Tables.H:
		for x in Tables.W:
			if consumed.has(Vector2i(x, y)):
				continue
			var cell := m.cell(x, y)
			for layer in [1, 2]:
				var s := HMap.sprite(cell, layer)
				if s.is_empty() or not Tables.DECOR_DIRS.has(String(s[0])):
					continue
				if Tables.is_placeholder(String(s[0]), int(s[1])):
					continue
				var ground: bool = layer == 1 and (cell[6] & 0x80) != 0
				var entry := {"art": "%s/%04d.png" % [s[0], s[1]], "tile": [x, y],
					"_phase": "ground" if ground else ("base" if layer == 1 else "top")}
				var anim_bit := 0x04 if layer == 1 else 0x08
				if cell[6] & anim_bit and not ground:
					var frames: Array = []
					for i in range(1, 7):
						frames.append("%s/%04d.png" % [s[0], int(s[1]) + i])
					entry["_frames"] = frames
					entry["_clock"] = "native"
				if layer == 1:
					entry["_class"] = int(cell[8])
				decor.append(entry)
			# B5 is a resource-cart overlay painted after the layer-1 underlay.
			if cell[6] & 0x10:
				decor.append({"art": "rsrc32/%04d.png" % cell[5], "tile": [x, y],
					"_phase": "base"})
	return decor


static func _strip_art(obj: Dictionary) -> void:
	obj.erase("art")
	obj.erase("_art_phases")
	obj.erase("_art_classes")
	obj.erase("_animations")


## data/objects/catalog.json nests {dir, sprite} art entries at varying depths.
## The type is whichever key the walk was under when it found one.
func _catalog_sprite_types() -> Dictionary:
	var out := {}
	_walk_catalog(_read_json(CATALOG_PATH), "", out)
	return out


static func _walk_catalog(node: Variant, type: String, out: Dictionary) -> void:
	if node is Dictionary:
		var dict: Dictionary = node
		if dict.has("dir") and dict.has("sprite"):
			out["%s/%d" % [dict["dir"], int(dict["sprite"])]] = type
		for key in dict:
			_walk_catalog(dict[key], String(key) if type == "" else type, out)
	elif node is Array:
		for item: Variant in (node as Array):
			_walk_catalog(item, type, out)


static func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("cannot read %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}
