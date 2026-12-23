extends Node2D

# Um nó por bloco carregado, cada um com a sua textura. Por baixo fica uma
# prévia do mundo inteiro, visível onde o bloco ainda não ficou pronto.

const TERRAIN_SHADER: Shader = preload("res://shaders/Terrain.gdshader")

@onready var terrain_data: TerrainDataModel = $"../TerrainData"
@onready var hydrology: HydrologyData = $"../HydrologyData"

const WATER_COLOR := Color(0.22, 0.38, 0.43)

var _nodes := {} # Vector2i -> Node2D


func _ready() -> void:
	hydrology.generated.connect(_add_preview)
	terrain_data.chunk_loaded.connect(_add_chunk)
	terrain_data.chunk_unloaded.connect(_remove_chunk)


# Criada antes de qualquer bloco, por isso é desenhada por baixo de todos.
func _add_preview() -> void:
	var shader := ShaderMaterial.new()
	shader.shader = TERRAIN_SHADER
	shader.set_shader_parameter("map_data", ImageTexture.create_from_image(hydrology.preview_image))
	shader.set_shader_parameter("map_origin", HydrologyData.WORLD_ORIGIN)
	shader.set_shader_parameter("cell_size", HydrologyData.CELL_SIZE)
	shader.set_shader_parameter("shade_strength", 0.5)
	var land := Node2D.new()
	land.position = TerrainDataModel.WORLD_RECT.position
	land.material = shader
	land.draw.connect(func() -> void:
		land.draw_rect(Rect2(Vector2.ZERO, TerrainDataModel.WORLD_RECT.size), Color.WHITE))
	add_child(land)
	_add_preview_water()


# Rios e lagos em um nó por região e largura, para a engine descartar o que está fora da tela.
func _add_preview_water() -> void:
	var lines := {} # Vector3i(região, largura) -> pontos
	for segment in hydrology.river_segments:
		var region := TerrainDataModel.region_coords(segment[0])
		var key := Vector3i(region.x, region.y, roundi(segment[2] * 2.0 / 48.0) * 48)
		if not lines.has(key):
			lines[key] = []
		lines[key].append(segment[0])
		lines[key].append(segment[1])
	for key in lines:
		var points := PackedVector2Array(lines[key])
		var node := Node2D.new()
		node.draw.connect(func() -> void:
			node.draw_multiline(points, WATER_COLOR, maxf(key.z, 48.0)))
		add_child(node)
	for item in hydrology.lakes:
		var node := Node2D.new()
		node.draw.connect(func() -> void:
			node.draw_circle(item[0], item[1], WATER_COLOR))
		add_child(node)


func _add_chunk(chunk: TerrainChunk) -> void:
	var shader := ShaderMaterial.new()
	shader.shader = TERRAIN_SHADER
	shader.set_shader_parameter("map_data", ImageTexture.create_from_image(chunk.image))
	shader.set_shader_parameter("map_origin", chunk.grid_origin)
	shader.set_shader_parameter("cell_size", TerrainChunk.CELL_SIZE)
	var node := Node2D.new()
	node.position = chunk.origin
	node.material = shader
	node.draw.connect(func() -> void:
		node.draw_rect(Rect2(Vector2.ZERO, Vector2.ONE * TerrainChunk.SIZE), Color.WHITE))
	add_child(node)
	_nodes[chunk.coords] = node
	chunk.image = null # já está na textura


func _remove_chunk(coords: Vector2i) -> void:
	if _nodes.has(coords):
		_nodes[coords].queue_free()
		_nodes.erase(coords)
