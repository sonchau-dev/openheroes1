class_name TravelRules
extends RefCounted

const INVALID := &"invalid"
const MOVE := &"move"
const BOARD := &"board"
const DISEMBARK := &"disembark"
## A land hero's last step onto a sailing hero beside the shore: the hero stays
## ashore and meets or attacks the boat. Costs a normal step, unlike BOARD.
const ENGAGE := &"engage"

## True for steps charged and walked like ordinary movement.
static func is_walk(kind: StringName) -> bool:
	return kind == MOVE or kind == ENGAGE

static func step_kind(map: MapData, grid: PassabilityGrid, state: GameState,
		mode: StringName, from: Vector2i, to: Vector2i) -> StringName:
	if not grid.is_in_boundsv(from) or not grid.is_in_boundsv(to):
		return INVALID
	var delta := to - from
	if absi(delta.x) > 1 or absi(delta.y) > 1 or delta == Vector2i.ZERO:
		return INVALID
	if mode == &"sea":
		if not grid.can_sail(from, to):
			return INVALID
		if map.is_water(to):
			return INVALID if state != null and state.boat_at(to) != null else MOVE
		# heroes.exe 0x87a98, 0xa89f2: a hero at sea lands only on coast, and
		# an object or a hero ashore is not coast.
		if grid.action_object_at(to) == null and (state == null or state.hero_at(to) == null):
			return DISEMBARK
		return INVALID
	if map.is_water(to) and not grid.wrecks.has(to):
		if state == null:
			return INVALID
		var boat := state.boat_at(to)
		# A sailing hero's boat leaves state.boats, so look for the hero too.
		var sailor := state.hero_at(to) if boat == null else null
		if boat == null and (sailor == null or sailor.travel_mode != &"sea"):
			return INVALID
		if not grid.can_board(from, to):
			return INVALID
		return BOARD if boat != null else ENGAGE
	return MOVE if grid.can_enter(from, to) else INVALID

static func step_cost(kind: StringName, from: Vector2i, to: Vector2i,
		map: MapData, hero_class: String = "") -> int:
	if kind == BOARD or kind == DISEMBARK:
		return 0
	return Hero.step_cost(from, to, map,
			kind == MOVE and map.is_water(from), hero_class)
