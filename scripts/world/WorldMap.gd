extends CanvasLayer

# Tecla M abre o mapa do mundo; clique em uma região para ir até ela.

const VIEW_SIZE: float = 640.0

@onready var terrain_data: TerrainDataModel = $"../TerrainData"
@onready var hydrology: HydrologyData = $"../HydrologyData"

var label := Label.new()
var panel := TextureRect.new()
var highlight := ReferenceRect.new()


func _ready() -> void:
	label.position = Vector2(12, 8)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	add_child(label)

	panel.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	panel.size = Vector2.ONE * VIEW_SIZE
	panel.visible = false
	panel.gui_input.connect(_on_map_input)
	add_child(panel)

	highlight.editor_only = false
	highlight.border_width = 3.0
	highlight.mouse_filter = Control.MOUSE_FILTER_IGNORE
	highlight.size = Vector2.ONE * VIEW_SIZE / TerrainDataModel.REGIONS
	panel.add_child(highlight)

	label.text = "Gerando mundo..."
	hydrology.generated.connect(_on_world_generated)


func _on_world_generated() -> void:
	panel.texture = _build_texture()


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_2d()
	if camera == null or panel.texture == null:
		return
	var region := TerrainDataModel.region_coords(camera.position)
	var landscape := TerrainDataModel.landscape_name(
		TerrainDataModel.region_center(region), terrain_data.world_seed)
	label.text = "Região %d, %d: %s  |  M: mapa do mundo" % [region.x + 1, region.y + 1, landscape]
	highlight.position = Vector2(region) * highlight.size


func _build_texture() -> ImageTexture:
	var size := HydrologyData.GRID_SIZE - 1
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var i := y * HydrologyData.GRID_SIZE + x
			var elevation := hydrology.elevations[i]
			var position := hydrology.cell_position(i)
			var wood := TerrainDataModel.sample_woodland(position, terrain_data.world_seed)
			var rough := TerrainDataModel.sample_roughness(position, terrain_data.world_seed)
			var color := Color(0.56, 0.62, 0.36).lerp(Color(0.19, 0.35, 0.23), wood)
			color = color.lerp(Color(0.50, 0.45, 0.30), rough * 0.55).lerp(Color(0.62, 0.58, 0.53), smoothstep(0.45, 0.65, elevation))
			if elevation < TerrainDataModel.SEA_LEVEL:
				color = Color(0.15, 0.28, 0.37)
			elif hydrology.accumulation[i] >= HydrologyData.RIVER_THRESHOLD:
				color = Color(0.25, 0.45, 0.55)
			image.set_pixel(x, y, color)
	for lake in hydrology.lakes:
		var cell := Vector2i(((lake[0] - HydrologyData.WORLD_ORIGIN) / HydrologyData.CELL_SIZE).floor())
		image.fill_rect(Rect2i(cell, Vector2i(2, 2)).intersection(Rect2i(0, 0, size, size)), Color(0.25, 0.45, 0.55))
	return ImageTexture.create_from_image(image)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M and panel.texture != null:
		panel.visible = not panel.visible
		panel.position = (get_viewport().get_visible_rect().size - panel.size) / 2.0


func _on_map_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		panel.accept_event()
		var coords := Vector2i(event.position / highlight.size)
		panel.visible = false
		# Vai direto ao ponto clicado; os blocos aparecem conforme ficam prontos.
		var world_position: Vector2 = TerrainDataModel.WORLD_RECT.position \
			+ event.position / panel.size * TerrainDataModel.WORLD_SIZE
		get_viewport().get_camera_2d().position = world_position
