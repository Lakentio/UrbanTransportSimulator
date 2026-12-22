extends Node2D

func _ready() -> void:
	visible = false
	z_index = 10
	
func _draw() -> void:
	var marker_color := Color(1.0, 0.85, 0.2)
	
	draw_circle(
		Vector2.ZERO,
		12.0,
		marker_color,
		false,
		2.0,
		true
	)
