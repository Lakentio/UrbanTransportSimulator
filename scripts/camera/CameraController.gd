extends Camera2D

@export var movement_speed: float = 900.0
@export var zoom_factor: float = 1.15
@export var min_zoom: float = 0.15
@export var max_zoom: float = 4.00

var dragging := false

func _ready() -> void:
	position = TerrainDataModel.region_center(Vector2i(8, 8))
	zoom = Vector2.ONE * 2.0 # rua local com 26 px
	make_current()
	
func _process(delta: float) -> void:
	var direction := Input.get_vector("camera_left", "camera_right", "camera_up", "camera_down")
	
	position += direction * movement_speed * delta / zoom.x
	var limit := TerrainDataModel.WORLD_RECT
	position = position.clamp(limit.position, limit.end)
	
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			dragging = event.pressed
		
		elif event.pressed:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				change_zoom(zoom_factor)
				
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				change_zoom(1.0 / zoom_factor)
	elif event is InputEventMouseMotion and dragging:
		position -= event.relative / zoom.x
		
func change_zoom(factor: float) -> void:
	var mouse_before := get_global_mouse_position()
	
	var new_zoom := clampf(zoom.x * factor, min_zoom, max_zoom)
	
	zoom = Vector2.ONE * new_zoom
	
	var mouse_after := get_global_mouse_position()
	
	position += mouse_before - mouse_after
