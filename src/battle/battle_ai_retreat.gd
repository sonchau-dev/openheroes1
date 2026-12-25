class_name BattleAIRetreat
extends RefCounted

## Whether the computer flees the battle, asked before it casts or moves a
## stack (heroes.exe 0xaec08, called at 0xc219f; KB auto-combat-ai.md section 8,
## numbers in data/ai/retreat.json). A stack on auto combat asks it too, since
## 0xbe7dc sends both through the same routine.

const TABLE_PATH := "res://data/ai/retreat.json"

static var _table: Dictionary = {}

static func wants(state: BattleState, side: int) -> bool:
	var hero := state.heroes[side] as HeroModel
	var owner := state.owners[side] as PlayerState
	if side == state.town_side or hero == null or owner == null or owner.towns.is_empty():
		return false
	var treasure := AITileValue._artifacts(hero)
	var t := _data()
	if treasure < int(t.min_artifact_value):
		return false
	var own := _force(state, side, t)
	var foe := int(_force(state, 1 - side, t) * float(t.opponent))
	if own + foe <= 0:
		return false
	return float(own) / (own + foe) < threshold(state, side, treasure, own)

## The share of the battle's strength below which the side flees.
static func threshold(state: BattleState, side: int, treasure: int, own: int) -> float:
	var t := _data()
	var p := float(t.base)
	for row: Dictionary in t.artifact_bonus:
		if treasure > int(row.above):
			p += float(row.add)
			break
	if own > int(t.scaled_above):
		p -= own / int(t.scaled_divisor)
	else:
		for row: Dictionary in t.force_penalty:
			if own > int(row.above):
				p -= float(row.sub)
				break
	p += minf((state.heroes[side] as HeroModel).experience / int(t.xp_divisor), float(t.xp_max))
	if side == state.attacker_side:
		p -= float(t.attacker)
	return p - (int(t.max_level) - (state.owners[side] as PlayerState).ai_level) \
			* float(t.per_level_below_max)

## The side's living stacks rated like any army under its hero. A stack still
## to act this round counts a fifth more.
static func _force(state: BattleState, side: int, t: Dictionary) -> int:
	var army := ArmyData.new()
	for s: BattleStack in state.stacks:
		if s.side == side and s.is_alive():
			army.slots.append({"unit": s.unit, "count":
					s.count if s.turn_spent else int(s.count * float(t.unspent_stack))})
	var hero := state.heroes[side] as HeroModel
	# The rating reads the troops' morale off the hero's own army.
	var kept: ArmyData = hero.army if hero != null else null
	if hero != null:
		hero.army = army
	var force := AITileValue.army_rating(army, hero)
	if hero != null:
		hero.army = kept
	return int(force * float(t.town_defender)) if side == state.town_side else force

static func _data() -> Dictionary:
	if _table.is_empty():
		_table = JsonFile.read_dict(TABLE_PATH)
	return _table
