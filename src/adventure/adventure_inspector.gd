# src/adventure/adventure_inspector.gd
class_name AdventureInspector
extends RefCounted

## Helper for authentic right-click inspection on the adventure map and HUD.

## Long quantity words, heroes.exe's table at data 0x2118c (index 1), used
## for neutral stacks as "%s %s" (data 0x1fd0).
static func quantity_phrase(count: int) -> String:
	if count <= 4:
		return "A few"
	elif count <= 9:
		return "Several"
	elif count <= 19:
		return "A pack of"
	elif count <= 49:
		return "Lots of"
	elif count <= 99:
		return "A Horde of"
	else:
		return "Zounds..."

## Short quantity words, the same table at index 0, used by the hero and
## town quick info.
static func short_quantity(count: int) -> String:
	if count <= 4:
		return "Few"
	elif count <= 9:
		return "Several"
	elif count <= 19:
		return "Pack"
	elif count <= 49:
		return "Lots"
	elif count <= 99:
		return "Horde"
	else:
		return "Zounds!"

## What heroes.exe calls each cell by its object class (the pointer table at
## data 0x20cb8, read by the right-click at 0x9b6e0). "" is a class that shows
## the ground's name instead (0 none, 31 coast, 50 shadow; 0x9b590), the
## resource (29, 51) or "Artifact".
const CELL_NAMES: Array[String] = ["", "Alchemist Lab", "Signpost", "Buoy", "Skeleton",
	"Daemon Cave", "Treasure Chest", "Faerie Ring", "Campfire", "Fountain", "Gazebo",
	"Ancient Lamp", "Graveyard", "Straw Hut", "House", "Cabin", "Log Cabin", "Log Cabin",
	"Inn 1", "Inn 2", "Inn 3", "Inn 4", "Dragon City", "Lighthouse", "Waterwheel", "Mine",
	"Army Camp", "Obelisk", "Oasis", "Resource", "Rosebush", "", "Sawmill", "Shrine", "Shrine",
	"Shipwreck", "Statue", "Tree Stump", "Swan Pond", "Desert Tent", "Town", "Stone Liths",
	"Wagon Camp", "Well", "Whirlpool", "Windmill", "Oak Tree", "Megalith", "Artifact",
	"Nothing here", "", "", "Mountains", "Mountains", "Mountains", "Mountains", "Trees", "Trees",
	"Trees", "Trees", "Trees"]
const MINE_CLASS := 25

## The class of each of our object types that is not named by what it holds.
const TYPE_CLASS := {"sign": 2, "buoy": 3, "skeleton": 4, "demon_cave": 5, "chest": 6,
	"faerie_ring": 7, "campfire": 8, "fountain": 9, "gazebo": 10, "ancient_lamp": 11,
	"genie_lamp": 11, "graveyard": 12, "dragon_city": 22, "lighthouse": 23, "watermill": 24,
	"obelisk": 27, "oasis": 28, "oracle": 33, "shrine": 34, "shipwreck": 35, "statue": 36,
	"desert_tent": 39, "nomad_tent": 39, "town": 40, "stone_liths": 41, "wagon_camp": 42,
	"whirlpool": 44, "windmill": 45, "artifact": 48}
const DWELLING_CLASS := {"genie": 11, "goblin": 13, "peasant": 14, "archer": 15, "dwarf": 16,
	"nomad": 39, "rogue": 42}

## The name the original's right-click box shows for a map cell
## (heroes.exe 0x9b304). `boats` are the free boats (BoatState).
static func inspect_tile(map: MapData, fog: FogLayer, tile: Vector2i, boats: Array = []) -> String:
	if map == null:
		return ""
	if tile.x < 0 or tile.y < 0 or tile.x >= map.width or tile.y >= map.height:
		return "Border"
	if fog != null and not fog.is_explored(tile):
		return "Uncharted territory"
	for boat: BoatState in boats:
		if boat.tile == tile:
			return "Ship"

	var taken := false
	for o: MapObject in map.objects:
		if o.action_tile == tile or o.tile == tile or tile in o.interaction_tiles():
			if not o.consumed:
				return inspect_object(o)
			taken = true

	if map.object_cells.is_empty():
		var found := _hand_authored_name(map, tile)
		if found != "":
			return found
	else:
		var classes: Vector2i = map.object_cells.get(tile, Vector2i.ZERO)
		var kind := classes.y if taken else classes.x
		if kind == MINE_CLASS:
			return inspect_object(_nearest_mine(map, tile))
		if kind < CELL_NAMES.size() and CELL_NAMES[kind] != "":
			return CELL_NAMES[kind]
	var ground := map.terrain_at(tile)   # names at data 0x20c80
	return "Ocean" if ground == "water" else ground.capitalize()

## The mine a body cell belongs to. The original reads the cell's own mine
## number, which most maps leave at 0, so every mine's body there names the
## first mine's resource; we name the mine itself.
static func _nearest_mine(map: MapData, tile: Vector2i) -> Mine:
	var best: Mine = null
	for o: MapObject in map.objects:
		if o is Mine and (best == null
				or tile.distance_squared_to(o.tile) < tile.distance_squared_to(best.tile)):
			best = o
	return best

## A hand-authored map has no object classes: go by footprint and picture.
static func _hand_authored_name(map: MapData, tile: Vector2i) -> String:
	for o: MapObject in map.objects:
		var off := tile - o.tile
		if not o.consumed and off.y <= 0 and ((o.type == "windmill" and off.x in [0, 1] and off.y >= -1)
				or (o is TownObject and off.x >= -2 and off.x <= 1 and off.y >= -2)):
			return inspect_object(o)
	for part: Dictionary in map.parts_at(tile):
		var art := String(part.get("art", ""))
		if art == "" and not (part.get("frames", []) as Array).is_empty():
			art = String(part["frames"][0])
		if art.begins_with("tree32/"):
			return "Trees"
		if art.begins_with("mtn32/"):
			return "Mountains"
	return ""

static func inspect_object(obj: MapObject) -> String:
	if obj == null or obj.consumed:
		return ""
	if obj is NeutralStack:
		var army := (obj as NeutralStack).army
		if army == null or army.slots.is_empty():
			return CELL_NAMES[26]
		return "%s %s" % [quantity_phrase(army.total()), CreatureCatalog.plural(String(army.slots[0].unit))]
	if obj is Mine:
		match (obj as Mine).res:
			"wood": return "Sawmill"
			"mercury": return "Alchemist Lab"
			var res: return "%s Mine" % res.capitalize()
	if obj is ResourcePile:
		return (obj as ResourcePile).res.capitalize()
	if obj is Dwelling:
		var dwelling := obj as Dwelling
		if dwelling.title in CELL_NAMES:
			return dwelling.title
		return CELL_NAMES[int(DWELLING_CLASS.get(dwelling.unit, 0))]
	return CELL_NAMES[int(TYPE_CLASS.get(obj.type, 0))]

## The held right-click windows of the six command buttons, the minimap and
## the status panel (data 0x20fa0, 0x1af6 and 0x1b23).
const BUTTON_HELP: Array[String] = [
	"Next Hero\n\nSelect the next Hero.",
	"Continue Movement\n\nContinue the Hero's movement along his current path.",
	"Kingdom Summary\n\nView a summary of your kingdom.",
	"End Turn\n\nEnd your turn and let the computer take its turn.",
	"Adventure Options\n\nBring up the adventure options menu.",
	"Game Options\n\nBring up the game options menu.",
]
const MINIMAP_HELP := "World Map (Left click to move viewing area)."
const STATUS_HELP := "Status Window\n\nThis window provides information on the status of your hero or kingdom, and shows the date.  Left click here to cycle through these windows."
