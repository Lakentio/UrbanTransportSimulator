extends Node2D

@onready var selection_marker: Node2D = $SelectionMarker

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			var world_position: Vector2 = get_global_mouse_position()
			
			selection_marker.global_position = world_position
			selection_marker.visible = true
			
			print("Position selected in world: ", world_position)
