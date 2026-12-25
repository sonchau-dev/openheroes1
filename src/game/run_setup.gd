class_name RunSetup
extends RefCounted

## Manages game and scenario run configuration, map setup, and player/hero spawning.

var _game: Node = null

func _init(game_node: Node = null) -> void:
	_game = game_node

var game: Node:
	get:
		return _game if _game != null else Engine.get_main_loop().root.get_node_or_null("Game")

## The player's hero, created once and kept in sync with the live army.
func ensure_player_hero(army: ArmyData) -> HeroModel:
	var g := game
	if g == null:
		return null
	if g.state != null and not g.state.players.is_empty():
		var human: PlayerState = g.state.human()
		if human.heroes.is_empty():
			var h := HeroModel.sample()
			h.army = army
			h.crest_idx = human.crest_idx
			human.add_hero(h)
		else:
			human.active().army = army
		g.player_hero = human.active()
		return g.player_hero
	else:
		if g.player_hero == null:
			g.player_hero = HeroModel.sample()
		g.player_hero.army = army
		return g.player_hero

## Create one PlayerState + hero per configured map seat not built by
## _begin_new_game(). This includes additional local humans as well as AI.
## Idempotent — scene reloads (town/battle round-trips) call this every boot.
func ensure_ai_players(map: MapData) -> void:
	var g := game
	if g == null or g.state == null:
		return
	if map != null:
		apply_object_states(map.objects)
	for pspec: Dictionary in map.players:
		var side := int(pspec.get("side", g.state.players.size()))
		if g.state.player_of(side) != null:
			continue   # already created
		var color := int(pspec.get("color", 1))
		var is_ai := not bool(pspec.get("human", false))
		var starting: Dictionary = AIController.starting_resources() if is_ai else g.setup.starting_resources(side)
		var player: PlayerState = g.state.add_player(is_ai, color * 4,
				int(starting.get("gold", Game.START_GOLD)), {})
		player.side = side
		var default_team := (1 if (g.setup.king_of_the_hill and is_ai) else side)
		player.team = int(pspec.get("team", default_team))
		player.ai_level = int(pspec.get("ai_level", 2 if is_ai else 0))
		player.day_income = AIBuyer.FIRST_INCOME.duplicate()
		starting.erase("gold")
		player.resources = starting
		_initialize_owned_towns(player, map, is_ai)
		var owned_town := first_town(map, side)
		if owned_town != null:
			player.crest_idx = color * 4 + owned_town.town_type
		var starts: Array = pspec.get("heroes", [pspec.get("hero_start", Vector2i.ZERO)])
		var presets: Array = pspec.get("hero_presets", [])
		for i in starts.size():
			var start = starts[i]
			var hero_faction: int = owned_town.town_type if owned_town != null else g.campaign.ruler if g.campaign != null else 0
			var h: HeroModel = null
			if i < presets.size() and (presets[i] as Dictionary).has("hero_id"):
				h = _placed_hero(presets[i])
			else:
				h = g.state.hero_pool.take_hero_for_faction(hero_faction, g.rng) if g.state.hero_pool != null else HeroFactory.create_for_faction(hero_faction, g.rng, player.heroes)
				if i < presets.size():
					h = apply_hero_preset(h, presets[i])
			h.crest_idx = player.crest_idx
			h.tile = Vector2i(start)
			player.add_hero(h)
	_roll_guilds()
	if g.state.hero_pool != null:
		var sides: Array = []
		# A campaign's left tavern hero has the class of the lord whose colour
		# the kingdom wears (heroes.exe 0x7bb7d, data 0x20814).
		var left_classes := {}
		for p: PlayerState in g.state.players:
			if p.alive:
				sides.append(p.side)
				if g.game_mode == &"campaign":
					left_classes[p.side] = CampaignCatalog.LEADER_COLORS.find(p.crest_idx / 4)
		g.state.hero_pool.fill_taverns(sides, g.rng, left_classes)

## Roll every not-yet-rolled town's mage guild spell pool.
func _roll_guilds() -> void:
	var g := game
	if g == null or g.state == null:
		return
	if g.game_mode != &"campaign" and (g.setup == null or g.setup.fixed_seed == 0):
		g.rng.randomize()
	for p: PlayerState in g.state.players:
		for t: TownModel in p.towns:
			if t.guild_spells.is_empty():
				t.roll_guild(g.rng)

func new_game(settings: NewGameSettings = null) -> String:
	var g := game
	var requested: NewGameSettings = settings if settings != null else g.setup
	if requested.network:
		g.game_mode = &"network"
	else:
		g.game_mode = &"hotseat" if requested.human_player_count > 1 else &"standard"
	g.campaign = null
	return _begin_new_game(settings, false)

func new_campaign(ruler: int) -> String:
	var g := game
	g.game_mode = &"campaign"
	g.campaign = CampaignState.create(ruler)
	g.campaign_objective_event = &""
	return _begin_campaign_mission()

## Build the mission the campaign points at from its stored seed: the next
## mission after a win, and the load of a win save, which must give the same map.
func restart_campaign_mission() -> String:
	var g := game
	if g.campaign == null or g.campaign.completed:
		return "No campaign mission is active"
	return _begin_campaign_mission()

## The Restart button and the replay after a loss. The original rebuilds the
## map with fresh rolls (heroes.exe 0x79e42 and 0xce04f, homm1-native-data.md 6.4).
func replay_campaign_mission() -> String:
	var g := game
	if g.campaign != null:
		g.campaign.mission_seed = randi()
	return restart_campaign_mission()

func _begin_campaign_mission() -> String:
	var g := game
	var requested := NewGameSettings.new()
	requested.map_path = g.campaign.mission().map_path
	requested.player_color = CampaignCatalog.color_for(g.campaign.ruler)
	requested.opponent_levels = [3, 3, 3]
	var err := _begin_new_game(requested, true)
	g.campaign_show_intro = err == ""
	return err

func _begin_new_game(settings: NewGameSettings = null, campaign_run: bool = false) -> String:
	var g := game
	var requested: NewGameSettings = settings.duplicate_settings() if settings != null else g.setup.duplicate_settings()
	g.game_name = SaveGame.NEW_GAME_NAME
	var info := ScenarioCatalog.find_by_path(requested.map_path)
	if info == null and not campaign_run:
		return "Map file missing or invalid: %s" % requested.map_path
	requested.normalize(info)
	var map := MapLoaderJson.load_map(requested.map_path)
	if map == null:
		return "Unable to load scenario: %s" % requested.map_path
	g.setup = requested
	g.selected_map_path = g.setup.map_path
	if campaign_run:
		g.rng.seed = g.campaign.mission_seed
	elif requested.fixed_seed != 0:
		g.rng.seed = requested.fixed_seed
	else:
		g.rng.randomize()
	_roll_seats(map)
	var configure_error := configure_map_for_run(map)
	if configure_error != "":
		return configure_error
	g.map_object_state = {}
	_resolve_random_objects(map)
	g.state = GameState.new()
	g.state.king_of_the_hill = g.setup.king_of_the_hill
	# Every kingdom of a campaign mission starts with the Easy treasury
	# (heroes.exe data 0x20542).
	var starting: Dictionary = NewGameSettings.starting_resources_for_difficulty(0) \
			if campaign_run else g.setup.starting_resources()
	g.state.setup(int(starting.gold), {}, -1, g.rng)
	if campaign_run:
		g.state.day = g.campaign.mission_start_day
	for boat: Dictionary in map.starting_boats:
		g.state.create_boat(
				Vector2i(boat.get("tile", Vector2i(-1, -1))),
				int(boat.get("owner", -1)),
				int(boat.get("direction", Direction.E)))
	starting.erase("gold")
	g.state.human().resources = starting
	var human_spec: Dictionary = map.players[0]
	var human_color := int(human_spec.get("color", g.setup.player_color))
	var human_town := first_town(map, 0)
	var faction := human_town.town_type if human_town != null else 0
	g.state.human().crest_idx = human_color * 4 + faction
	g.state.human().town.town_type = faction
	g.state.human().team = 0
	_initialize_owned_towns(g.state.human(), map, false)
	var human_presets: Array = human_spec.get("hero_presets", [])
	var human_starts: Array = human_spec.get("heroes", [])
	var starting_hero: HeroModel = null
	if not human_presets.is_empty() and (human_presets[0] as Dictionary).has("hero_id"):
		for i in human_presets.size():
			var placed := _placed_hero(human_presets[i])
			placed.crest_idx = g.state.human().crest_idx
			placed.tile = Vector2i(human_starts[i])
			g.state.human().add_hero(placed)
		starting_hero = g.state.human().active()
	else:
		starting_hero = g.state.hero_pool.take_hero_for_faction(faction, g.rng) if g.state != null and g.state.hero_pool != null else HeroFactory.create_for_faction(faction, g.rng)
		if not human_presets.is_empty():
			starting_hero = apply_hero_preset(starting_hero, human_presets[0])
		starting_hero.crest_idx = g.state.human().crest_idx
		starting_hero.tile = map.hero_start
		g.state.human().add_hero(starting_hero)
	_bury_ultimate(map)
	g.player_army = starting_hero.army
	g.enemy_army = null
	g.enemy_hero = null
	if g.battle != null:
		g.battle.reset()
	g.player_hero = starting_hero
	g.visiting_hero = null
	g.hero_tile = Vector2i(-1, -1)
	g.hero_move_points = -1
	g.town_tile = Vector2i(-1, -1)
	g.town_gate_ids.clear()
	g.hotseat_handoff_pending = g.game_mode == &"hotseat"
	_roll_guilds()
	return ""

## Overlay a map-authored hero preset (keys of HeroModel.to_dict) on a newly
## rolled hero. An empty preset returns the hero unchanged.
static func apply_hero_preset(hero: HeroModel, preset: Dictionary) -> HeroModel:
	if preset.is_empty():
		return hero
	var d := hero.to_dict()
	d.merge(preset, true)
	return HeroModel.from_dict(d)

## The named hero the map's author placed (heroes.exe 0x7bfed): his own army and
## experience, with the levels that experience is worth.
func _placed_hero(preset: Dictionary) -> HeroModel:
	var g := game
	var hero: HeroModel = g.state.hero_pool.take_hero(int(preset["hero_id"]), g.rng)
	hero.army = ArmyData.from_dict(preset.get("army", {}))
	hero.experience = int(preset.get("experience", 0))
	hero.process_level_ups(g.rng)
	hero.take_pending_level_up_events()
	return hero

## A kingdom's first town: the lowest slot of a native map's town table, where its
## starting hero stands (heroes.exe 0x7ba07), else the first the map lists.
static func first_town(map: MapData, side: int) -> TownObject:
	var first: TownObject = null
	for object: MapObject in map.objects:
		if object is TownObject and object.owner == side \
				and (first == null or (object as TownObject).slot < first.slot):
			first = object
	return first

func _initialize_owned_towns(player: PlayerState, map: MapData, is_ai: bool) -> void:
	var g := game
	if player == null or g == null:
		return
	var owned: Array[TownObject] = []
	for object: MapObject in map.objects:
		if object is TownObject and object.owner == player.side:
			owned.append(object as TownObject)
	var first := first_town(map, player.side)
	if first != null:
		owned.erase(first)
		owned.push_front(first)
	player.towns.clear()
	for town_object: TownObject in owned:
		var model := town_object.start_model(g.rng,
				TownModel.SECOND_DWELLING["computer" if is_ai else "human"], is_ai)
		if town_object.garrison != null:
			# The author's garrison (heroes.exe 0x7aa71).
			model.army = town_object.garrison
			town_object.garrison = null
			town_object.params.erase("army")
			record_object_state(town_object)
		model.ship_launch_tile = town_object.action_tile + Vector2i(-1, 1)
		model.sea_access = map.is_water(model.ship_launch_tile) if map != null else false
		player.add_town(model)
	player.active_town = 0
	player.owns_town = not player.towns.is_empty()

## The scenario's own Ultimate Artifact, or one buried by the original's rule
## (UltimatePlacement) when it names none; kept in the game state.
func _bury_ultimate(map: MapData) -> void:
	var g := game
	if g == null or g.state == null:
		return
	if not map.ultimate_artifact.has("tile"):
		var start := map.hero_start
		g.state.ultimate_artifact = UltimatePlacement.roll(map, g.rng, start, g.setup.human_player_count == 1)
		# Campaign 3 names its buried artifact (the Eye of Goros) but not where it lies.
		if map.ultimate_artifact.has("artifact") and not g.state.ultimate_artifact.is_empty():
			g.state.ultimate_artifact["artifact"] = map.ultimate_artifact["artifact"]
	else:
		g.state.ultimate_artifact = map.ultimate_artifact.duplicate(true)
	g.state.ultimate_set = true
	apply_run_state(map)

## What the game state holds about the map itself: the buried Ultimate
## Artifact. Called after every map load, beside apply_object_states().
func apply_run_state(map: MapData) -> void:
	var g := game
	if g != null and g.state != null and g.state.ultimate_set and map != null:
		map.ultimate_artifact = g.state.ultimate_artifact.duplicate(true)

func _resolve_random_objects(map: MapData) -> void:
	var g := game
	if g == null:
		return
	for artifact_object: MapObject in ArtifactAllocator.resolve(map, g.rng):
		record_object_state(artifact_object)
	# A random plain town is set up twice (TownModel.SECOND_DWELLING).
	var random_towns: Array = map.objects.filter(func(o: MapObject) -> bool:
		return o is TownObject and o.town_type == 4 and not bool(o.params.get("has_castle", true)))
	_resolve_random_towns(map)
	if map.native_seats == "random" and g.game_mode != &"campaign":
		# A start castle nobody drew loses its walls (heroes.exe 0x7c0ec..0x7c1dc).
		for obj: MapObject in map.objects:
			if obj is TownObject and obj.owner < 0 and _is_start_castle(obj):
				obj.params["has_castle"] = false
	_roll_neutral_towns(map, random_towns)
	for obj: MapObject in map.objects:
		if obj is NeutralStack:
			var stack := obj as NeutralStack
			stack.resolve_random(g.rng)
			if stack.is_armed():
				record_object_state(stack)
		elif obj is ResourcePile:
			# Pin the loader's roll so a later loader change cannot alter it.
			record_object_state(obj)

## Neutral towns and castles defend themselves with 4 stacks of level 1-4
## creatures of their own faction (KB calendar-economy.md §6.1, the exe
## routine at 0x7968c). The roll happens when the map starts, because a
## "random" town only learns its faction then — rolling earlier garrisoned
## it with the wrong faction's creatures.
##
## An authored town keeps the author's buildings and garrison, and the four
## stacks come on top (heroes.exe rolls them last).
func _roll_neutral_towns(map: MapData, random_towns: Array) -> void:
	var g := game
	if g == null or map == null:
		return
	for object: MapObject in map.objects:
		if object is TownObject:
			var town := object as TownObject
			if town.owner >= 0:
				continue
			if town.town_type < 0 or town.town_type > 3:
				continue
			town.neutral_town = town.start_model(g.rng, TownModel.SECOND_DWELLING[
					"random" if random_towns.has(town) else "fixed"])
			if town.garrison == null or town.garrison.is_empty():
				town.garrison = TownObject.roll_initial_neutral_garrison(town.town_type, g.rng)
				town.params["army"] = town.garrison
			elif not town.custom.is_empty():
				for i in 4:
					TownObject.replenish_neutral_garrison(town, g.rng)
			record_object_state(town)

## One of the four castles players start in: a native map's first four town slots,
## or a town a hand-made map gives an owner.
static func _is_start_castle(town: TownObject) -> bool:
	return town.slot < 4 if town.slot >= 0 else town.authored_owner >= 0

## Random start castles never share a class with each other, though they may match
## a fixed castle: heroes.exe 0x82520 rerolls rand(0,3) until no other random
## start castle holds the class (0x826b2, KB towns.md). Any other random town is
## a plain roll, whoever owns it.
func _resolve_random_towns(map: MapData) -> void:
	var g := game
	if map == null or g == null:
		return
	var taken: Array[int] = []
	for obj: MapObject in map.objects:
		if obj is TownObject and obj.town_type == 4:
			var town := obj as TownObject
			town.town_type = _roll_untaken_faction(taken) if _is_start_castle(town) \
					else g.rng.randi_range(0, 3)
	TownNames.assign(map.objects, g.rng)
	for o: MapObject in map.objects:
		if o is TownObject:
			record_object_state(o)

## rand(0,3), rerolled while `taken` holds it, then marked taken. The original
## keeps four slots, so a fifth random castle takes a plain roll.
func _roll_untaken_faction(taken: Array[int]) -> int:
	var g := game
	var faction: int = g.rng.randi_range(0, 3)
	while taken.has(faction) and taken.size() < 4:
		faction = g.rng.randi_range(0, 3)
	taken.append(faction)
	return faction

## Select the authored color seat as the first local player, append the other
## requested hot-seat humans, then enabled computers.
func configure_map_for_run(map: MapData) -> String:
	var g := game
	if map == null:
		return "Scenario map is unavailable"
	if g != null and g.game_mode == &"campaign" and g.campaign != null:
		return _configure_campaign_map(map)
	if map.native_seats != "" and not g.setup.seat_colors.is_empty():
		return _configure_native_seats(map)
	var seats: Array = map.players.duplicate(true)
	seats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("color", 0)) < int(b.get("color", 0)))
	var human_seat: Dictionary = {}
	for seat: Dictionary in seats:
		if int(seat.get("color", -1)) == g.setup.player_color:
			human_seat = seat
			break
	if human_seat.is_empty():
		return "The selected color is not available in this scenario"
	var human_seats: Array = [human_seat]
	for seat: Dictionary in seats:
		if seat != human_seat and human_seats.size() < g.setup.human_player_count:
			human_seats.append(seat)
	if human_seats.size() < g.setup.human_player_count:
		return "This scenario does not have enough player seats"
	var active: Array = []
	var side_map := {}
	for seat: Dictionary in human_seats:
		var human_side := active.size()
		side_map[int(seat.get("authored_side", seat.side))] = human_side
		seat.side = human_side
		seat.human = true
		seat.ai_level = 0
		seat.team = human_side
		active.append(seat)
	var level_index := 0
	var ai_team := human_seats.size()
	for seat: Dictionary in seats:
		if human_seats.has(seat):
			continue
		var level := int(g.setup.opponent_levels[level_index]) if level_index < 3 else 0
		level_index += 1
		if level <= 0:
			continue
		var runtime_side := active.size()
		side_map[int(seat.get("authored_side", seat.side))] = runtime_side
		seat.side = runtime_side
		seat.human = false
		seat.ai_level = level
		seat.team = ai_team if g.setup.king_of_the_hill else runtime_side
		active.append(seat)
	map.players = active
	map.hero_start = Vector2i(human_seat.get("hero_start", Vector2i.ZERO))
	for obj: MapObject in map.objects:
		if obj is TownObject:
			var town := obj as TownObject
			var source_owner := town.authored_owner if town.authored_owner != -2 else town.owner
			town.owner = int(side_map.get(source_owner, -1))
	for boat: Dictionary in map.starting_boats:
		boat.owner = int(side_map.get(int(boat.get("owner", -1)), -1))
	return ""

## Colours and start castles of a native map, drawn once per run: the chosen
## colour is the first player's and the others get a random free one
## (RandomizePlayerCrests, heroes.exe 0x7a868); without authored owners each side
## draws one of the four start castles (0x7b888).
func _roll_seats(map: MapData) -> void:
	var g := game
	g.setup.seat_colors.clear()
	g.setup.start_slots.clear()
	if map.native_seats == "" or g.game_mode == &"campaign":
		return
	var count: int = mini(4, g.setup.human_player_count + g.setup.active_opponents())
	var colors: Array = range(4)
	colors.erase(g.setup.player_color)
	var slots: Array = range(4)
	g.setup.seat_colors.append(g.setup.player_color)
	for i in count:
		if i > 0:
			g.setup.seat_colors.append(int(colors.pop_at(g.rng.randi_range(0, colors.size() - 1))))
		if map.native_seats == "random":
			g.setup.start_slots.append(int(slots.pop_at(g.rng.randi_range(0, slots.size() - 1))))

## Seat a native map's players as the original does: side 0 is the first human,
## then the other humans, then the computers. An authored owner beyond the last
## player goes to the last player (heroes.exe 0x7a9f4).
func _configure_native_seats(map: MapData) -> String:
	var g := game
	var count: int = g.setup.seat_colors.size()
	for obj: MapObject in map.objects:
		if obj is TownObject:
			var town := obj as TownObject
			town.owner = g.setup.start_slots.find(town.slot) if map.native_seats == "random" \
					else mini(town.authored_owner, count - 1)
	var levels: Array = g.setup.opponent_levels.filter(func(level: int) -> bool: return level > 0)
	var humans: int = g.setup.human_player_count
	var players: Array = []
	for side in count:
		var heroes: Array = []
		var presets: Array = []
		for seat: Dictionary in map.players:
			if mini(int(seat.authored_side), count - 1) != side:
				continue
			for i in seat.hero_presets.size():
				if (seat.hero_presets[i] as Dictionary).has("hero_id"):
					heroes.append(seat.heroes[i])
					presets.append(seat.hero_presets[i])
		var home := first_town(map, side)
		if heroes.is_empty() and home != null:
			heroes = [home.tile]
			presets = [{}]
		if heroes.is_empty():
			return "This scenario has no start for player %d" % (side + 1)
		var human := side < humans
		players.append({"side": side, "authored_side": side, "human": human,
			"heroes": heroes, "hero_presets": presets, "hero_start": heroes[0],
			"color": g.setup.seat_colors[side],
			"ai_level": 0 if human else int(levels[side - humans]),
			"team": humans if g.setup.king_of_the_hill and not human else side})
	map.players = players
	map.hero_start = Vector2i(players[0].hero_start)
	return ""

func _configure_campaign_map(map: MapData) -> String:
	var g := game
	var mission_id: int = g.campaign.mission_id()
	var leader: int = g.campaign.ruler
	var start_town_by_owner := {}
	for object: MapObject in map.objects:
		if object is TownObject and object.owner >= 0:
			start_town_by_owner[object.owner] = object
	# The homeland missions name every owner: 0 is the ruler, 1 the enemy lord.
	var human_owner := 0 if mission_id >= 5 and mission_id <= 8 else -1
	if human_owner < 0:
		for owner in start_town_by_owner:
			if (start_town_by_owner[owner] as TownObject).town_type == leader:
				human_owner = int(owner)
				break
	if human_owner < 0:
		return "Campaign map has no starting castle for %s" % CampaignCatalog.LEADER_NAMES[leader]
	var source_players := {}
	for spec: Dictionary in map.players:
		source_players[int(spec.get("authored_side", spec.side))] = spec
	var human_spec: Dictionary = source_players[human_owner].duplicate(true)
	human_spec.side = 0; human_spec.human = true; human_spec.color = CampaignCatalog.color_for(leader); human_spec.team = 0
	var configured: Array = [human_spec]
	var owner_to_side := {human_owner: 0}
	for owner in source_players:
		if int(owner) == human_owner:
			continue
		var spec: Dictionary = source_players[owner].duplicate(true)
		var side := configured.size()
		owner_to_side[int(owner)] = side
		spec.side = side; spec.human = false; spec.ai_level = CampaignCatalog.ai_level(mission_id)
		var start_town: TownObject = start_town_by_owner.get(owner)
		spec.color = CampaignCatalog.color_for(start_town.town_type) if start_town != null and start_town.town_type < 4 else side
		spec.team = 1 if mission_id == 9 else side
		configured.append(spec)
	map.players = configured
	map.hero_start = Vector2i(human_spec.hero_start)
	for object: MapObject in map.objects:
		if object is DragonCity and mission_id == 9:
			(object as DragonCity).attack_dragons = 20
	for object: MapObject in map.objects:
		if object is TownObject:
			var town_object := object as TownObject
			town_object.owner = int(owner_to_side.get(town_object.authored_owner, -1))
			if town_object.town_type == 4 and town_object.owner == 0:
				# The ruler's own start castle (the homeland missions place the
				# player at a random town). heroes.exe 0x82520 gives player 0's
				# random town in missions 5 to 8 the ruler's faction (table
				# 0x20810); every other random town is rolled when the map
				# starts (KB towns.md).
				town_object.town_type = leader
	for boat: Dictionary in map.starting_boats:
		boat.owner = int(owner_to_side.get(int(boat.get("owner", -1)), -1))
	return ""

func register_town_gate(object_id: int, tile: Vector2i) -> void:
	var g := game
	if g != null:
		g.town_gate_ids[tile] = object_id

## Resolve the portrait/army shown by the town screen and select the town whose
## gate the hero occupies.
func resolve_town_visitor(hero: HeroModel = null, keep_active_town: bool = false) -> HeroModel:
	var g := game
	if g == null:
		return null
	var explicit_visit := hero != null
	var candidate: HeroModel = hero if explicit_visit else g.player_hero
	if candidate == null:
		return null

	if (keep_active_town or g.prefer_active_town) and g.state != null and not g.state.players.is_empty():
		g.prefer_active_town = false
		var human: PlayerState = g.state.human()
		if human != null and human.town != null:
			if explicit_visit:
				return candidate
			var target_id: int = human.town.object_id
			for gate in g.town_gate_ids:
				if int(g.town_gate_ids[gate]) == target_id:
					for h: HeroModel in human.heroes:
						if h.tile == gate:
							return h
			return null

	var gate_tile: Vector2i = candidate.tile
	if gate_tile == Vector2i(-1, -1):
		gate_tile = g.hero_tile
	if g.town_gate_ids.has(gate_tile) and g.state != null and not g.state.players.is_empty():
		var human: PlayerState = g.state.human()
		if human.select_town(int(g.town_gate_ids[gate_tile])) != null:
			g.town_tile = gate_tile
			return candidate

	if explicit_visit:
		return candidate
	if g.town_tile != Vector2i(-1, -1) and gate_tile == g.town_tile:
		return candidate
	return null

## Teach the visiting hero every guild spell up to the town's built guild level.
func teach_hero_at_town(p: PlayerState, hero: HeroModel) -> void:
	if p != null and p.town != null and hero != null:
		p.town.teach_visiting_hero(hero)

## Seat a local player without changing any kingdom identity.
func activate_local_player(side: int) -> bool:
	var g := game
	if g == null or g.state == null:
		return false
	var player: PlayerState = g.state.player_of(side)
	if player == null or player.is_ai or not player.alive:
		return false
	g.state.active_player_side = side
	g.player_hero = player.active()
	g.player_army = g.player_hero.army if g.player_hero != null else ArmyData.new()
	g.hero_tile = g.player_hero.tile if g.player_hero != null else Vector2i(-1, -1)
	g.hero_move_points = g.player_hero.move_points if g.player_hero != null else -1
	g.visiting_hero = null
	g.town_tile = Vector2i(-1, -1)
	if player.town != null:
		for gate: Variant in g.town_gate_ids:
			if int(g.town_gate_ids[gate]) == player.town.object_id:
				g.town_tile = Vector2i(gate)
				break
	if g.battle != null:
		g.battle.pending_defeat = false
		g.battle.pending_defeat_message = ""
	return true

func notify_campaign_event(event: StringName) -> void:
	var g := game
	if g != null and g.game_mode == &"campaign":
		g.campaign_objective_event = event

func campaign_objective_complete(map: MapData) -> bool:
	var g := game
	if g == null or g.game_mode != &"campaign" or g.campaign == null or map == null:
		return false
	match g.campaign.mission().objective:
		&"capture_gateway":
			for object: MapObject in map.objects:
				if object is TownObject and (object as TownObject).authored_owner == -1 and object.owner == 0:
					return true
		&"dig_eye":
			return g.campaign_objective_event == &"dig_eye"
		&"capture_home":
			for object: MapObject in map.objects:
				if object is TownObject and object.tile == CampaignCatalog.goal_tile(g.campaign.mission_id()):
					return object.owner == 0
		&"capture_dragon_city":
			for object: MapObject in map.objects:
				if object is DragonCity and object.owner == 0:
					return true
		&"eliminate":
			for player: PlayerState in g.state.players:
				if player.is_ai and not player.is_eliminated():
					return false
			return true
	return false

func campaign_objective_failed(map: MapData) -> bool:
	var g := game
	if g == null or g.game_mode != &"campaign" or g.campaign == null or map == null:
		return false
	match g.campaign.mission().objective:
		&"capture_gateway":
			for object: MapObject in map.objects:
				if object is TownObject and (object as TownObject).authored_owner == -1 and object.owner > 0:
					return true
		&"dig_eye":
			return g.campaign_objective_event == &"ai_dug_eye"
		&"capture_dragon_city":
			for object: MapObject in map.objects:
				if object is DragonCity and object.owner > 0:
					return true
	return false

func complete_campaign_mission() -> Dictionary:
	var g := game
	if g == null or g.campaign == null:
		return {}
	var finished: CampaignMission = g.campaign.mission()
	if finished == null:
		return {}
	var finished_index: int = g.campaign.route_index
	var has_next: bool = g.campaign.advance(g.state.day if g.state != null else g.campaign.total_days)
	if g.save_glue != null:
		g.save_glue.autosave()
	# scenario_index is the mission just won, so the dialog names its save
	# SCENWN01, SCENWN02, ... (heroes.exe 0x43ddb counts missions won).
	return {"title": finished.title, "message": finished.completion_text,
		"has_next": has_next, "complete": g.campaign.completed, "days": g.campaign.total_days,
		"ruler": g.campaign.ruler, "scenario_index": finished_index}

## Persist one object's mutable state under its id.
func record_object_state(obj: MapObject) -> void:
	var g := game
	if g != null and obj != null:
		g.map_object_state[obj.id] = obj.save_state()

## Re-apply persisted state onto a freshly-loaded object list (after a scene reload).
func apply_object_states(objects: Array) -> void:
	var g := game
	if g == null:
		return
	for o: MapObject in objects:
		if g.map_object_state.has(o.id):
			o.apply_state(g.map_object_state[o.id])
	TownNames.assign(objects, g.rng)
	for o: MapObject in objects:
		if o is TownObject:
			record_object_state(o)
		elif o is ResourcePile and not g.map_object_state.has(o.id):
			# A save from before piles were pinned at the start of a run.
			record_object_state(o)
