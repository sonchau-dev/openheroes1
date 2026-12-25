class_name AdventureSpells

## Map-spell resolver (KB spells.md 5.2). Pure decision logic — the adventure
## map applies results (teleport, overlay, dialogs) and spends the charge on
## anything except {"kind": "fail"}.

static func resolve(spell_id: String, ctx: Dictionary) -> Dictionary:
	var spell := SpellData.get_spell(spell_id)
	match String(spell.get("kind", "")):
		"view":
			return {"kind": "view", "category": spell_id.trim_prefix("view_")}
		"travel":
			return _travel(spell_id, ctx)
		"info":
			# heroes.exe 0x9645e: no test, a second cast costs a charge too.
			return {"kind": "identify_hero", "text": "Enemy Heroes are now fully identifiable."}
		"summon":
			return _summon_boat(ctx)
	return {"kind": "fail", "text": "Cannot cast that here."}

## Summon Boat (heroes.exe 0x9648d..0x96882): the first open water next to the
## hero, clockwise from north. The boat this hero last left comes, else the first
## one any hero of the kingdom left; one nobody has sailed yet stays put (0x965bc).
## Every failure still costs the charge.
static func _summon_boat(ctx: Dictionary) -> Dictionary:
	var failed := {"kind": "message", "lines": ["Summon Boat failed!!!"]}
	var hero: HeroModel = ctx.get("hero") as HeroModel
	var state: GameState = ctx.get("state") as GameState
	var map: MapData = ctx.get("map") as MapData
	if hero == null or state == null or map == null or hero.travel_mode == &"sea":
		return failed
	var here: Vector2i = ctx.get("hero_tile", Vector2i(-1, -1))
	var dest := Vector2i(-1, -1)
	for step: Vector2i in Direction.CLOCKWISE:
		var tile := here + step
		if map.is_water(tile) and map.is_passable(tile.x, tile.y) \
				and map.active_object_at_action(tile) == null \
				and state.boat_at(tile) == null and not tile in ctx.get("occupied_tiles", []):
			dest = tile
			break
	if dest == Vector2i(-1, -1):
		return failed
	var left := state.boats.filter(func(b: BoatState): return b.last_hero != "")
	left.sort_custom(func(a: BoatState, b: BoatState): return a.id < b.id)
	var own := left.filter(func(b: BoatState): return b.last_hero == hero.hero_name)
	if own.is_empty():
		own = left.filter(func(b: BoatState): return b.owner == int(ctx.get("side", 0)))
	if own.is_empty():
		return failed
	return {"kind": "summon_boat", "boat_id": own[0].id, "dest": dest}

static func _travel(spell_id: String, ctx: Dictionary) -> Dictionary:
	if spell_id in ["dimension_door", "town_portal"]:
		if ctx.has("target_tile"):
			var dest: Vector2i = ctx.target_tile
			if not is_valid_dimension_door_dest(dest, ctx):
				return {"kind": "fail", "text": "Dimension Door failed!!!"}
			return {"kind": "teleport", "dest": dest}
		return {"kind": "target_dimdoor"}

	var hero: HeroModel = ctx.get("hero") as HeroModel
	if hero != null and hero.travel_mode == &"sea":
		return {"kind": "fail", "text": "No available town.  Town Gate Failed!!!"}
	# heroes.exe 0x96a79: the nearest of all the kingdom's towns, the first in its
	# list on a tie. A hero in its gate fails the cast, the caster too.
	var here: Vector2i = ctx.get("hero_tile", Vector2i.ZERO)
	var nearest := Vector2i(-1, -1)
	var best := 1000
	for town: Vector2i in ctx.get("owned_towns", []):
		var away := absi(town.x - here.x) + absi(town.y - here.y)
		if away < best:
			best = away
			nearest = town
	if best == 1000:
		return {"kind": "fail", "text": "No available town.  Town Gate Failed!!!"}
	if best == 0 or nearest in ctx.get("occupied_tiles", []):
		return {"kind": "fail", "text": "Nearest town occupied.  Town Gate Failed!!!"}
	return {"kind": "teleport", "dest": nearest}

## The cast (heroes.exe 0x969a3): a clickable cell whose land/water matches the hero.
static func is_valid_dimension_door_dest(dest: Vector2i, ctx: Dictionary) -> bool:
	if not is_dimension_door_click_target(dest, ctx):
		return false
	var map: MapData = ctx.get("map") as MapData
	if map != null:
		var hero = ctx.get("hero")
		return map.is_water(dest) == (hero != null and hero.travel_mode == &"sea")
	return true

## The target click handler (heroes.exe 0xa39cc): it ignores a click on a blocked
## cell or one whose B8 has bit 0x80 (an interactive object or hero). No fog test:
## neither it nor the cast reads the explored bits.
static func is_dimension_door_click_target(dest: Vector2i, ctx: Dictionary) -> bool:
	var map: MapData = ctx.get("map") as MapData
	if map != null:
		if dest.x < 0 or dest.x >= map.width or dest.y < 0 or dest.y >= map.height:
			return false
		if not map.is_passable(dest.x, dest.y):
			return false
		if map.active_object_at_action(dest) != null:
			return false
	var occupied: Array = ctx.get("occupied_tiles", [])
	return not dest in occupied
