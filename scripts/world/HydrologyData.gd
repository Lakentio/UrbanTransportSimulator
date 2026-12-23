class_name HydrologyData
extends Node

signal generated

# Hidrografia do mundo inteiro em baixa resolução, calculada uma única vez.
const CELLS_PER_REGION: int = 16
const GRID_SIZE: int = TerrainDataModel.REGIONS * CELLS_PER_REGION + 1
const CELL_SIZE: float = TerrainDataModel.MAP_SIZE / CELLS_PER_REGION
const WORLD_ORIGIN := Vector2.ONE * -TerrainDataModel.REGIONS * TerrainDataModel.MAP_SIZE / 2.0
# Quantas células precisam drenar para um ponto até ele virar rio.
const RIVER_THRESHOLD: float = 40.0
# Inclinação mínima imposta ao preencher depressões.
const FLAT_EPSILON: float = 0.00001

const DIRECTIONS: Array[Vector2i] = [
	Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0),
	Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1)
]

@onready var terrain_data: TerrainDataModel = $"../TerrainData"

var elevations := PackedFloat32Array()
var filled := PackedFloat64Array()
var downstream := PackedInt32Array()
var accumulation := PackedFloat32Array()
var is_sea := PackedByteArray()
# Trechos de rio: [ponto_a, ponto_b, meia_largura], em coordenadas do mundo.
var river_segments: Array = []
# Lagos de terreno alto: [centro, raio].
var lakes: Array = []

var _flood_order := PackedInt32Array()
var _heap: Array[Vector2] = [] # x = altura, y = índice
var _thread: Thread
# Mapa em baixa resolução, no formato do shader, usado como prévia do terreno.
var preview_image: Image


func _ready() -> void:
	set_process(true)
	_thread = Thread.new()
	_thread.start(generate_world)


func _process(_delta: float) -> void:
	if _thread == null or _thread.is_alive():
		return
	_thread.wait_to_finish()
	_thread = null
	set_process(false)
	terrain_data.set_hydrology(river_segments, lakes)
	generated.emit()


func _exit_tree() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null


func generate_world() -> void:
	TerrainDataModel.prepare_noise(terrain_data.world_seed)
	_sample_world()
	_find_sea()
	_fill_depressions()
	_calculate_flow_direction()
	_calculate_accumulation()
	_build_rivers()
	_build_lakes()
	_build_preview()


# R = elevação, G = rio, B = umidade, A = praia (os rios são desenhados à parte).
func _build_preview() -> void:
	preview_image = Image.create_empty(GRID_SIZE, GRID_SIZE, false, Image.FORMAT_RGBAF)
	var seed := terrain_data.world_seed
	for i in elevations.size():
		var humidity := TerrainDataModel.sample_moisture(cell_position(i), seed)
		preview_image.set_pixel(i % GRID_SIZE, i / GRID_SIZE, Color(elevations[i], -1.0, humidity, -1.0))
	preview_image.convert(Image.FORMAT_RGBAH)


func cell_position(index: int) -> Vector2:
	return WORLD_ORIGIN + Vector2(index % GRID_SIZE, index / GRID_SIZE) * CELL_SIZE


func _sample_world() -> void:
	var rows: Array = []
	rows.resize(GRID_SIZE)
	var seed := terrain_data.world_seed
	var task := WorkerThreadPool.add_group_task(func(y: int) -> void:
		var row := PackedFloat32Array()
		row.resize(GRID_SIZE)
		for x in GRID_SIZE:
			row[x] = TerrainDataModel.sample_elevation(WORLD_ORIGIN + Vector2(x, y) * CELL_SIZE, seed)
		rows[y] = row
	, GRID_SIZE)
	WorkerThreadPool.wait_for_group_task_completion(task)
	elevations.clear()
	for row in rows:
		elevations.append_array(row)


# Lagos ficam em depressões atravessadas por rios, acima do nível do mar,
# no máximo um por região para não se amontoarem.
func _build_lakes() -> void:
	lakes.clear()
	var best := {}
	for i in downstream.size():
		if _is_border(i) or accumulation[i] < RIVER_THRESHOLD * 0.5:
			continue
		if elevations[i] < TerrainDataModel.SEA_LEVEL + 0.15:
			continue
		var depth := filled[i] - elevations[i]
		if depth < 0.03:
			continue
		var block := Vector2i(i % GRID_SIZE, i / GRID_SIZE) / CELLS_PER_REGION
		if not best.has(block) or depth > filled[best[block]] - elevations[best[block]]:
			best[block] = i
	for i in best.values():
		var depth := filled[i] - elevations[i]
		lakes.append([_node_position(i), clampf(150.0 + depth * 1800.0, 170.0, 520.0)])


# Posição do nó do rio, deslocada da grade de forma determinística.
func _node_position(index: int) -> Vector2:
	# Fozes ficam no ponto exato amostrado, que com certeza está na água.
	if elevations[index] < TerrainDataModel.SEA_LEVEL:
		return cell_position(index)
	var cell := Vector2(index % GRID_SIZE, index / GRID_SIZE)
	var seed := terrain_data.world_seed
	var offset := Vector2(
		TerrainDataModel.hash_value(cell, seed + 1),
		TerrainDataModel.hash_value(cell, seed + 2)) - Vector2(0.5, 0.5)
	return cell_position(index) + offset * CELL_SIZE * 0.5


# Transforma o grafo de drenagem em curvas com meandros.
func _build_rivers() -> void:
	river_segments.clear()
	var main_upstream := {}
	for i in downstream.size():
		var next := downstream[i]
		if next >= 0 and accumulation[i] >= RIVER_THRESHOLD:
			if not main_upstream.has(next) or accumulation[i] > accumulation[main_upstream[next]]:
				main_upstream[next] = i

	for i in downstream.size():
		var next := downstream[i]
		if next < 0 or accumulation[i] < RIVER_THRESHOLD:
			continue
		# Trechos totalmente submersos não precisam ser desenhados.
		if maxf(elevations[i], elevations[next]) < TerrainDataModel.SEA_LEVEL:
			continue
		var start := _node_position(i)
		var end := _node_position(next)
		# Catmull-Rom: a curva segue a direção do trecho anterior e do seguinte.
		var before := _node_position(main_upstream[i]) if main_upstream.has(i) else start * 2.0 - end
		var after := _node_position(downstream[next]) if downstream[next] >= 0 else end * 2.0 - start
		var normal := (end - start).orthogonal().normalized()
		var half_width := clampf(sqrt(accumulation[i]) * 4.0, 24.0, 120.0)
		var previous := start
		for step in range(1, 13):
			var t := step / 12.0
			var point := start.cubic_interpolate(end, before, after, t)
			var wave := TerrainDataModel.value_noise(point / 260.0, terrain_data.world_seed) - 0.5
			point += normal * wave * 180.0 * sin(PI * t)
			river_segments.append([previous, point, half_width])
			previous = point


func _neighbors(index: int) -> PackedInt32Array:
	var result := PackedInt32Array()
	var x := index % GRID_SIZE
	var y := index / GRID_SIZE
	for direction in DIRECTIONS:
		var nx := x + direction.x
		var ny := y + direction.y
		if nx >= 0 and nx < GRID_SIZE and ny >= 0 and ny < GRID_SIZE:
			result.append(ny * GRID_SIZE + nx)
	return result


func _is_border(index: int) -> bool:
	var x := index % GRID_SIZE
	var y := index / GRID_SIZE
	return x == 0 or y == 0 or x == GRID_SIZE - 1 or y == GRID_SIZE - 1


# Mar é a água abaixo do nível do mar conectada à borda do mapa.
func _find_sea() -> void:
	is_sea.resize(elevations.size())
	is_sea.fill(0)
	var queue: Array[int] = []
	for i in elevations.size():
		if _is_border(i) and elevations[i] < TerrainDataModel.SEA_LEVEL:
			is_sea[i] = 1
			queue.append(i)
	while not queue.is_empty():
		for n in _neighbors(queue.pop_back()):
			if is_sea[n] == 0 and elevations[n] < TerrainDataModel.SEA_LEVEL:
				is_sea[n] = 1
				queue.append(n)


# Priority-flood: garante que toda célula tenha um caminho descendente até a saída.
func _fill_depressions() -> void:
	var total := elevations.size()
	var visited := PackedByteArray()
	visited.resize(total)
	filled.resize(total)
	_flood_order.clear()
	_heap.clear()

	for i in total:
		filled[i] = elevations[i]
		if _is_border(i) or is_sea[i] == 1:
			visited[i] = 1
			_push(filled[i], i)

	while not _heap.is_empty():
		var index := _pop()
		_flood_order.append(index)
		for n in _neighbors(index):
			if visited[n] == 0:
				visited[n] = 1
				filled[n] = maxf(elevations[n], filled[index] + FLAT_EPSILON)
				_push(filled[n], n)


func _calculate_flow_direction() -> void:
	downstream.resize(filled.size())
	downstream.fill(-1)
	for i in filled.size():
		if _is_border(i) or is_sea[i] == 1:
			continue
		var best_slope := 0.0
		for n in _neighbors(i):
			var diagonal := i % GRID_SIZE != n % GRID_SIZE and i / GRID_SIZE != n / GRID_SIZE
			var slope := (filled[i] - filled[n]) / (sqrt(2.0) if diagonal else 1.0)
			if slope > best_slope:
				best_slope = slope
				downstream[i] = n


func _calculate_accumulation() -> void:
	accumulation.resize(filled.size())
	accumulation.fill(1.0)
	# A ordem inversa da inundação vai do ponto mais alto ao mais baixo.
	for k in range(_flood_order.size() - 1, -1, -1):
		var index := _flood_order[k]
		if downstream[index] >= 0:
			accumulation[downstream[index]] += accumulation[index]


func _push(height: float, index: int) -> void:
	_heap.append(Vector2(height, index))
	var child := _heap.size() - 1
	while child > 0:
		var parent := (child - 1) / 2
		if _heap[parent].x <= _heap[child].x:
			break
		var swap := _heap[parent]
		_heap[parent] = _heap[child]
		_heap[child] = swap
		child = parent


func _pop() -> int:
	var top := int(_heap[0].y)
	var last: Vector2 = _heap.pop_back()
	if not _heap.is_empty():
		_heap[0] = last
		var parent := 0
		while true:
			var child := parent * 2 + 1
			if child >= _heap.size():
				break
			if child + 1 < _heap.size() and _heap[child + 1].x < _heap[child].x:
				child += 1
			if _heap[parent].x <= _heap[child].x:
				break
			var swap := _heap[parent]
			_heap[parent] = _heap[child]
			_heap[child] = swap
			parent = child
	return top
