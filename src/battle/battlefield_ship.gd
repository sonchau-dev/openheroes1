class_name BattlefieldShip
extends RefCounted

const TILE_DIR := "res://assets/art/boat.xtl/"
const TILE_OFFSET := Vector2(-39, -79)
const FIELD_TOP := 102
const FIELD_BOTTOM := 460

static func paint(parent: Node, origin: Vector2, step: Vector2) -> void:
	var field := Control.new()
	field.name = "ShipDeck"
	field.position = Vector2(0, FIELD_TOP)
	field.size = Vector2(640, FIELD_BOTTOM - FIELD_TOP)
	field.clip_contents = true
	field.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(field)
	for row in range(0, 6):
		for col in range(-2, 8):
			var id := 4 + posmod(col * 37 + row * 61 + col * row * 17, 7)
			var sprite := Sprite2D.new()
			sprite.texture = load(TILE_DIR + "%04d.png" % id) as Texture2D
			sprite.centered = false
			sprite.position = Hex.to_pixel(col, row, origin, step) + TILE_OFFSET - field.position
			sprite.z_index = row
			field.add_child(sprite)
