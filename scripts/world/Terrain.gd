extends Node2D

const TERRAIN_SHADER: Shader = preload(
    "res://shaders/Terrain.gdshader"
)

@onready var terrain_data: TerrainDataModel = $"../TerrainData"

var terrain_material: ShaderMaterial

var half_view_size := Vector2.ZERO
var previous_zoom := Vector2.ZERO
var previous_viewport_size := Vector2.ZERO
var previous_camera_position := Vector2.ZERO


func _ready() -> void:
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = TERRAIN_SHADER

	material = terrain_material
	
	terrain_material.set_shader_parameter("world_seed", float(terrain_data.world_seed))

	queue_redraw()


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_2d()

	if camera == null:
		return

	var viewport_size := get_viewport_rect().size
	var camera_zoom := camera.zoom

	if camera_zoom.x <= 0.0 or camera_zoom.y <= 0.0:
		return

	var new_half_size := Vector2(
		viewport_size.x / (2.0 * camera_zoom.x),
		viewport_size.y / (2.0 * camera_zoom.y)
	)

	var camera_moved := (
		camera.global_position != previous_camera_position
	)

	var size_changed := (
		new_half_size != half_view_size
		or viewport_size != previous_viewport_size
		or camera_zoom != previous_zoom
	)

	if camera_moved:
		global_position = camera.global_position

	if camera_moved or size_changed:
		half_view_size = new_half_size

		previous_camera_position = camera.global_position
		previous_viewport_size = viewport_size
		previous_zoom = camera_zoom

		queue_redraw()


func _draw() -> void:
	if half_view_size == Vector2.ZERO:
		return

	var terrain_rect := Rect2(
		-half_view_size,
		half_view_size * 2.0
	)

	draw_rect(terrain_rect, Color.WHITE)
