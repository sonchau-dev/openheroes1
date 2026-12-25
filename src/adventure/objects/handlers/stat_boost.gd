extends RefCounted
## Once-per-hero / per-battle stat boosters: Gazebo (+1000
## exp), Fountain / Faerie Ring (+1 luck), Oasis (+1 morale), Statue (+2 morale)
## — values cited from data/knowledge_base/adventure-object-catalog.md.
##
## `params.once` "per_hero" (Gazebo) is a permanent grant, once per hero and
## gazebo. "per_battle" (Fountain, Faerie Ring, Oasis, Statue, Buoy) lasts to
## the end of the hero's next battle; until then the hero carries one flag per
## KIND of site (heroes.exe hero +0xae, 0xb2bee), so a second fountain does
## nothing. Our flag is the bonus's own line in his modifier list.

## Authentic flavor text (human-supplied reference screenshot of this
## project's own Statue visit dialog — same corroboration precedent as
## weekly_pickup.gd's windmill/watermill strings). Keyed by obj.type; types
## with no entry yet fall back to the generic "+N stat" line.
const MSG_STATUE := "A large statue of an angel towers above you. Abruptly, the angel's eyes open and your troops celebrate a great increase in their morale."

## Native Fountain copy, confirmed by the supplied HOMM1 screenshot.
const MSG_FOUNTAIN := "As you drink the sweet water, you gain luck for your next battle."
const MSG_FOUNTAIN_REVISITED := "You drink from the enchanted fountain, but nothing happens."

## Native Faerie Ring copy, confirmed by the supplied HOMM1 video. Both the
## grant and no-op forms use the same titled, text-only event window.
const MSG_FAERIE_RING := "Upon entering the mystical faerie ring, your army gains luck for its next battle."
const MSG_FAERIE_RING_REVISITED := "You enter the faerie ring, but nothing happens."

## Native Gazebo copy, confirmed by the supplied HOMM1 screenshot and executable.
const MSG_GAZEBO := "An old knight appears on the steps of the gazebo. \"My liege, I will teach you all that I know to aid you in your travels.\""
const MSG_GAZEBO_REVISITED := "An old knight appears on the steps of the gazebo. \"I am sorry, my liege, I have taught you all I can.\""

## Authentic revisit flavor text (human-supplied reference screenshot): same
## "Statue" dialog title/art, but the no-op body once already visited.
const MSG_STATUE_REVISITED := "A large statue of an angel towers above you. Your army encircles the statue, but there appears to be nothing special about it."

## Native Oasis copy from heroes.exe.
const MSG_OASIS := "A nomad merchant, traveling on foot, hails you and says his horse had spooked and left him stranded. For safe passage he takes your army to an oasis, raising your morale for one battle."
const MSG_OASIS_REVISITED := "You spot an oasis, but the well is dry and you depart empty-handed."

## Native Buoy copy from heroes.exe.
const MSG_BUOY := "Your men spot a navigational buoy, confirming that you are on course and increasing their morale."
const MSG_BUOY_REVISITED := "Your men spot a navigational buoy, confirming that you are on course."

func visit(obj: MapObject, ctx: VisitContext) -> VisitResult:
	var r := VisitResult.new()
	if obj.spent_for(ctx.hero_model, ctx.hero_id):
		match obj.type:
			"statue": r.message = MSG_STATUE_REVISITED
			"fountain": r.message = MSG_FOUNTAIN_REVISITED
			"faerie_ring": r.message = MSG_FAERIE_RING_REVISITED
			"gazebo": r.message = MSG_GAZEBO_REVISITED
			"oasis": r.message = MSG_OASIS_REVISITED
			"buoy": r.message = MSG_BUOY_REVISITED
			_: r.message = "You have already visited this site."
		r.show_dialog = true
		r.already_visited = true
		return r
	var stat := String(obj.params.get("stat", ""))
	var amount := int(obj.params.get("amount", 0))
	if ctx.hero_model != null:
		match stat:
			"exp":
				ctx.hero_model.grant_experience(amount, Game.rng)
			"luck":
				if obj.is_battle_bonus():
					ctx.hero_model.add_temporary_luck_modifier(obj.battle_bonus_tag(), amount)
				else:
					ctx.hero_model.luck += amount
			"morale":
				if obj.is_battle_bonus():
					ctx.hero_model.add_temporary_morale_modifier(obj.battle_bonus_tag(), amount)
				else:
					ctx.hero_model.morale += amount
	if not obj.is_battle_bonus():
		obj.mark_visited(ctx.hero_id)
	match obj.type:
		"statue": r.message = MSG_STATUE
		"fountain": r.message = MSG_FOUNTAIN
		"faerie_ring": r.message = MSG_FAERIE_RING
		"gazebo": r.message = MSG_GAZEBO
		"oasis": r.message = MSG_OASIS
		"buoy": r.message = MSG_BUOY
		_: r.message = _grant_message(stat, amount)
	r.show_dialog = true
	# Never consumed: boosters stay on the map.
	return r

static func _grant_message(stat: String, amount: int) -> String:
	match stat:
		"exp":
			return "+%d experience" % amount
		"luck":
			return "+%d luck" % amount
		"morale":
			return "+%d morale" % amount
		_:
			return ""
