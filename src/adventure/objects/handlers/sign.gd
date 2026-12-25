extends RefCounted
## Sign (HOMM1 Signpost, KB adventure-objects.md section 5): names the town
## that is nearest by walking. `params.text`, when authored non-empty, is a
## scenario-tool override (our own extension beyond the real HOMM1 object,
## kept for mapmaker flavor text). Never consumed, no state.

func visit(obj: MapObject, ctx: VisitContext) -> VisitResult:
	var r := VisitResult.new()
	var text := String(obj.params.get("text", ""))
	if text == "":
		var town := _nearest_town(obj, ctx)
		if town != "":
			text = "Signpost\n\nA signpost reads:\n\n%s is near." % town
	r.message = text
	r.show_dialog = text != ""   # no window when no town can be walked to (0xb3ec5)
	return r

## The original's search for a town gate (heroes.exe 0x868d4): out from the
## hero over the cells his player has explored, each step at the price of the
## ground it lands on, through objects and monsters. A gate with a hero in it
## is not a town's cell while he stands there.
func _nearest_town(obj: MapObject, ctx: VisitContext) -> String:
	if ctx == null or ctx.map == null:
		return ""
	var names: Dictionary = {}
	for o: MapObject in ctx.map.objects:
		if o.type == "town" and not o.action_tile in ctx.occupied_tiles:
			names[o.action_tile] = String(o.params.get("name", ""))
	var grid := Pathfinder.build(ctx.map)
	var w := ctx.map.width
	var seen := ctx.player_state.explored if ctx.player_state != null else PackedByteArray()
	var start := obj.action_tile
	if ctx.hero_model != null:
		var off := (ctx.hero_model.tile - start).abs()
		if maxi(off.x, off.y) == 1:
			start = ctx.hero_model.tile
	var costs: Dictionary = {start: 0}
	var frontier := Pathfinder.Heap.new()
	var sequence := 0
	frontier.push(0, sequence, start.y * w + start.x)
	while not frontier.is_empty():
		frontier.pop()
		var flat := frontier.pop_node
		var cost := frontier.pop_cost
		@warning_ignore("integer_division")
		var cur := Vector2i(flat % w, flat / w)
		if cur != start and String(names.get(cur, "")) != "":
			return names[cur]
		for d in 8:
			var next: Vector2i = cur + Pathfinder.DIR_DELTAS[d]
			if not grid.can_enter(cur, next):
				continue
			var nflat := next.y * w + next.x
			if seen.size() > nflat and seen[nflat] == 0:
				continue
			var step := int(grid.terrain_costs[nflat])
			var total := cost + step + ((step >> 1) if d & 1 else 0)
			if total >= int(costs.get(next, Pathfinder.INF_COST)):
				continue
			costs[next] = total
			sequence += 1
			frontier.push(total, sequence, nflat)
	return ""
