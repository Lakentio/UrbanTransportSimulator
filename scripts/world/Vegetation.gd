extends Node2D

# Árvores desenhadas em lote (um MultiMesh por bloco e por tipo).
# De longe elas somem; a cor do terreno já indica onde há mata.

const SPACING: float = 34.0
const CHUNK_SIZE: float = 1024.0
const FADE_START: float = 0.22 # zoom em que as árvores começam a aparecer
const FADE_END: float = 0.34

@onready var terrain_data: TerrainDataModel = $"../TerrainData"

var tree_count := 0
var _meshes: Array[ArrayMesh] = []


func _ready() -> void:
	_meshes = [
		_tree_mesh(9, 1.0, 1.0, Color(0.20, 0.37, 0.21)), # copa redonda
		_tree_mesh(14, 1.15, 0.55, Color(0.14, 0.29, 0.22)), # pinheiro
	]
	terrain_data.region_generated.connect(_rebuild)
	if not terrain_data.elevations.is_empty():
		_rebuild()


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_2d()
	if camera == null:
		return
	var alpha := smoothstep(FADE_START, FADE_END, camera.zoom.x)
	modulate.a = alpha
	visible = alpha > 0.01


# Sombra, copa e um brilho vindo do noroeste, como o relevo.
func _tree_mesh(points: int, radius: float, inner: float, color: Color) -> ArrayMesh:
	var vertices := PackedVector2Array()
	var colors := PackedColorArray()
	var layers := [
		[Vector2(5, 6), radius, Color(0.0, 0.05, 0.0, 0.28)],
		[Vector2.ZERO, radius, color],
		[Vector2(-3, -3), radius * 0.55, color.lightened(0.18)],
	]
	for layer in layers:
		for k in points:
			vertices.append(layer[0])
			for corner in [k, k + 1]:
				# Raio alternado cria pontas (pinheiro) quando inner < 1.
				var r: float = 15.0 * layer[1] * (1.0 if corner % 2 == 0 else inner)
				vertices.append(layer[0] + Vector2.from_angle(TAU * corner / points) * r)
			for _i in 3:
				colors.append(layer[2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Chance de haver árvore em um ponto, conforme o terreno.
func _density(position_local: Vector2) -> float:
	var surface := terrain_data.get_surface(position_local)
	if surface in [TerrainDataModel.SurfaceType.WATER, TerrainDataModel.SurfaceType.RIVER,
			TerrainDataModel.SurfaceType.LAKE, TerrainDataModel.SurfaceType.BEACH]:
		return 0.0
	# Margem livre ao redor de rios e lagos.
	if terrain_data._sample_grid(terrain_data.river, position_local) > -0.3:
		return 0.0
	var humidity := terrain_data._sample_grid(terrain_data.moisture, position_local)
	var density := lerpf(0.012, 0.92, smoothstep(0.54, 0.62, humidity))
	# Rarefaz no alto das montanhas.
	return density * (1.0 - smoothstep(0.50, 0.68, terrain_data.get_elevation(position_local)))


func _rebuild() -> void:
	for child in get_children():
		child.queue_free()
	tree_count = 0

	var chunks := {} # Vector3i(x, y, tipo) -> Array de Transform2D
	var center := TerrainDataModel.region_center(terrain_data.region)
	var half := TerrainDataModel.MAP_SIZE / 2.0
	# Grade em coordenadas do mundo: a mesma árvore sempre no mesmo lugar.
	var first := Vector2i(((center - Vector2.ONE * half) / SPACING).ceil())
	var last := Vector2i(((center + Vector2.ONE * half) / SPACING).ceil())
	var seed := terrain_data.world_seed

	for gy in range(first.y, last.y):
		for gx in range(first.x, last.x):
			var cell := Vector2(gx, gy)
			var jitter := Vector2(
				TerrainDataModel.hash_value(cell, seed + 11),
				TerrainDataModel.hash_value(cell, seed + 12)) - Vector2(0.5, 0.5)
			var local := (cell + jitter * 0.9) * SPACING - center
			if absf(local.x) > half or absf(local.y) > half:
				continue
			if TerrainDataModel.hash_value(cell, seed + 13) >= _density(local):
				continue
			var kind := 1 if terrain_data.get_elevation(local) + TerrainDataModel.hash_value(cell, seed + 14) * 0.3 > 0.34 else 0
			var size := lerpf(0.7, 1.25, TerrainDataModel.hash_value(cell, seed + 15))
			var chunk := Vector2i((local / CHUNK_SIZE).floor())
			var key := Vector3i(chunk.x, chunk.y, kind)
			if not chunks.has(key):
				chunks[key] = []
			chunks[key].append(Transform2D(0.0, Vector2.ONE * size, 0.0, local))
			tree_count += 1

	for key in chunks:
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_2D
		multimesh.mesh = _meshes[key.z]
		multimesh.instance_count = chunks[key].size()
		for i in multimesh.instance_count:
			multimesh.set_instance_transform_2d(i, chunks[key][i])
		var instance := MultiMeshInstance2D.new()
		instance.multimesh = multimesh
		add_child(instance)
