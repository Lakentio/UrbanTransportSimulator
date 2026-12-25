extends Node2D

# Árvores desenhadas em lote (um MultiMesh por bloco e por tipo).
# As posições são calculadas junto com o bloco, em segundo plano.
# De longe elas somem; a cor do terreno já indica onde há mata.

const FADE_START: float = 0.22 # zoom em que as árvores começam a aparecer
const FADE_END: float = 0.34

@onready var terrain_data: TerrainDataModel = $"../TerrainData"

var _nodes := {} # Vector2i -> Node2D
var _meshes: Array[ArrayMesh] = []


func _ready() -> void:
	_meshes = [
		_tree_mesh(9, 1.0, 1.0, Color(0.20, 0.37, 0.21)), # copa redonda
		_tree_mesh(14, 1.15, 0.55, Color(0.14, 0.29, 0.22)), # pinheiro
	]
	terrain_data.chunk_loaded.connect(_add_chunk)
	terrain_data.chunk_unloaded.connect(_remove_chunk)


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_2d()
	if camera == null:
		return
	var alpha := smoothstep(FADE_START, FADE_END, camera.zoom.x)
	modulate.a = alpha
	visible = alpha > 0.01


# Raio de uma copa em metros, e onde ficam as árvores de cada grupo. Cada ponto
# de TREE_SPACING desenha um grupo, para a mata não rarear sem gerar mais pontos.
const CROWN_RADIUS: float = 6.0
const CLUSTER: Array[Vector2] = [Vector2(-12, -5), Vector2(4, -12), Vector2(-2, 6), Vector2(13, 8)]


# Sombra, copa e um brilho vindo do noroeste, como o relevo.
func _tree_mesh(points: int, radius: float, inner: float, color: Color) -> ArrayMesh:
	var vertices := PackedVector2Array()
	var colors := PackedColorArray()
	var size := CROWN_RADIUS * radius
	var layers := [
		[Vector2(2, 2.4), size, Color(0.0, 0.05, 0.0, 0.28)],
		[Vector2.ZERO, size, color],
		[Vector2(-1.2, -1.2), size * 0.55, color.lightened(0.18)],
	]
	for offset in CLUSTER:
		for layer in layers:
			var center: Vector2 = offset + layer[0]
			for k in points:
				vertices.append(center)
				for corner in [k, k + 1]:
					# Raio alternado cria pontas (pinheiro) quando inner < 1.
					var r: float = layer[1] * (1.0 if corner % 2 == 0 else inner)
					vertices.append(center + Vector2.from_angle(TAU * corner / points) * r)
				for _i in 3:
					colors.append(layer[2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _add_chunk(chunk: TerrainChunk) -> void:
	var node := Node2D.new()
	node.position = chunk.origin
	for kind in chunk.trees.size():
		var transforms: Array = chunk.trees[kind]
		if transforms.is_empty():
			continue
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_2D
		multimesh.mesh = _meshes[kind]
		multimesh.instance_count = transforms.size()
		for i in transforms.size():
			multimesh.set_instance_transform_2d(i, transforms[i])
		var instance := MultiMeshInstance2D.new()
		instance.multimesh = multimesh
		node.add_child(instance)
	add_child(node)
	_nodes[chunk.coords] = node


func _remove_chunk(coords: Vector2i) -> void:
	if _nodes.has(coords):
		_nodes[coords].queue_free()
		_nodes.erase(coords)
