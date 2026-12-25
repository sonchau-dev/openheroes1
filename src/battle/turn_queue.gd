class_name TurnQueue
extends RefCounted

const FASTEST := 4

## The next stack to act, null when nobody is left this round (heroes.exe
## 0x8aebf). The search starts at `from_speed`, the speed of the stack chosen
## last, and counts down, wrapping to the fastest; at each speed the preferred
## side comes first, each side in army-slot order. A blind or paralyzed stack
## is passed over but keeps its turn, so one cured later in the round acts.
static func next(stacks: Array, acted: Dictionary = {}, preferred_side := 0,
		from_speed := FASTEST) -> BattleStack:
	for step in FASTEST:
		var speed := posmod(from_speed - 1 - step, FASTEST) + 1
		for side: int in [preferred_side, 1 - preferred_side]:
			for stack: BattleStack in stacks:
				if stack.side == side and stack.is_alive() and not acted.has(stack) \
						and stack.can_act() and stack.effective_speed() == speed:
					return stack
	return null
