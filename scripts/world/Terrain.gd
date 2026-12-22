extends Node2D

const TERRAIN_SHADER: Shader = preload("res://shaders/Terrain.gdshader")

@onready var terrain_data: TerrainDataModel = $"../TerrainData"


func _ready() -> void:
	var terrain_material := ShaderMaterial.new()
	terrain_material.shader = TERRAIN_SHADER
	material = terrain_material
	terrain_data.region_generated.connect(_upload_map)
	if not terrain_data.elevations.is_empty():
		_upload_map()


# R = elevação, G = rio, B = umidade, A = praia.
func _upload_map() -> void:
	var size := TerrainDataModel.GRID_SIZE
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGBAF)
	for y in size:
		for x in size:
			var i := y * size + x
			image.set_pixel(x, y, Color(
				terrain_data.elevations[i],
				terrain_data.river[i],
				terrain_data.moisture[i],
				terrain_data.beach[i]
			))
	# Meia precisão permite filtragem linear no renderizador Compatibility.
	image.convert(Image.FORMAT_RGBAH)

	var shader := material as ShaderMaterial
	shader.set_shader_parameter("map_data", ImageTexture.create_from_image(image))
	shader.set_shader_parameter("map_origin", TerrainDataModel.GRID_ORIGIN)
	shader.set_shader_parameter("cell_size", TerrainDataModel.CELL_SIZE)
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(TerrainDataModel.MAP_ORIGIN, Vector2.ONE * TerrainDataModel.MAP_SIZE), Color.WHITE)
