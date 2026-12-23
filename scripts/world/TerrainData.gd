class_name TerrainDataModel
extends Node

# Terreno em coordenadas globais, dividido em blocos. Os blocos perto da câmera
# são gerados em segundo plano e ficam em cache: voltar a um lugar é imediato.

enum SurfaceType {
	WATER,
	BEACH,
	LOWLAND,
	GRASSLAND,
	FOREST,
	HIGHLAND,
	RIVER,
	LAKE
}

const TERRAIN_SCALE: float = 0.0015
const SLOPE_SAMPLE_DISTANCE: float = 32.0
# Converte a elevação relativa em unidades de mundo (usado na declividade).
const HEIGHT_SCALE: float = 200.0

# Mundo finito de REGIONS x REGIONS regiões, centrado em (0, 0).
# A região serve só para nomear lugares e navegar pelo mapa.
const REGIONS: int = 16
const MAP_SIZE: float = 8192.0 # lado de uma região
const WORLD_SIZE: float = REGIONS * MAP_SIZE
const WORLD_RECT := Rect2(-WORLD_SIZE / 2.0, -WORLD_SIZE / 2.0, WORLD_SIZE, WORLD_SIZE)

const SEA_LEVEL: float = -0.24
const FOREST_LEVEL: float = 0.60
const HIGHLAND_LEVEL: float = 0.55

# Blocos mantidos na memória. Passando disso, saem os vistos há mais tempo.
const MAX_CACHED_CHUNKS: int = 400

signal chunk_loaded(chunk: TerrainChunk)
signal chunk_unloaded(coords: Vector2i)

@export var world_seed: int = 12345

var chunks := {} # Vector2i -> TerrainChunk pronto
var _pending := {} # Vector2i -> [id da tarefa, TerrainChunk]
var _last_seen := {} # Vector2i -> passada em que esteve na tela
var _tick := 0
var _rivers := {} # Vector2i -> trechos que alcançam o bloco
var _lakes := {}
var _ready_to_stream := false
var _max_tasks: int = maxi(1, OS.get_processor_count() - 1)


# Hash inteiro: determinístico, sem os artefatos de sin() com valores grandes.
static func hash_value(p: Vector2, seed: int) -> float:
	var h: int = (int(p.x) * 374761393 + int(p.y) * 668265263 + seed * 1442695041) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h = h ^ (h >> 16)
	return float(h) / 4294967296.0


# Ruído nativo (FastNoiseLite). Os objetos são criados uma vez por semente,
# antes das threads, e depois são apenas lidos.
static var _single := {} # semente -> ruído de uma oitava
static var _fractal := {} # semente -> ruído de 5 oitavas


static func prepare_noise(seed: int) -> void:
	if _single.has(seed):
		return
	var single := _new_noise(seed)
	single.fractal_type = FastNoiseLite.FRACTAL_NONE
	var fractal := _new_noise(seed)
	fractal.fractal_type = FastNoiseLite.FRACTAL_FBM
	fractal.fractal_octaves = 5
	fractal.fractal_lacunarity = 2.0
	fractal.fractal_gain = 0.5
	_fractal[seed] = fractal
	_single[seed] = single


static func _new_noise(seed: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_VALUE
	noise.frequency = 1.0
	noise.seed = seed
	return noise


# As três funções devolvem valores na mesma faixa das antigas (0 a ~1),
# para que mar, mata e montanhas continuem com os mesmos limites.
static func value_noise(p: Vector2, seed: int) -> float:
	var noise: FastNoiseLite = _single[seed]
	return noise.get_noise_2dv(p) * 0.5 + 0.5


static func fbm(p: Vector2, seed: int) -> float:
	var noise: FastNoiseLite = _fractal[seed]
	# 0.96875 é a soma das amplitudes: 1/2 + 1/4 + ... + 1/32.
	return (noise.get_noise_2dv(p) * 0.5 + 0.5) * 0.96875


static func ridged_fbm(p: Vector2, seed: int) -> float:
	var noise: FastNoiseLite = _single[seed]
	var result := 0.0
	var amplitude := 0.5
	var point := p

	for i in range(5):
		var ridge := 1.0 - absf(noise.get_noise_2dv(point))
		result += ridge * ridge * amplitude
		point *= 2.0
		amplitude *= 0.5

	return result



# Paisagens temperadas: dois eixos contínuos (relevo e mata) que variam
# na escala de umas 3 regiões, sem fronteiras bruscas.
static func sample_roughness(world_position: Vector2, seed: int) -> float:
	var p := world_position * TERRAIN_SCALE
	return smoothstep(0.45, 0.63, fbm(p * 0.030 + Vector2(3.9, 66.2), seed))


static func sample_woodland(world_position: Vector2, seed: int) -> float:
	var p := world_position * TERRAIN_SCALE
	return smoothstep(0.38, 0.60, fbm(p * 0.034 + Vector2(31.7, 12.4), seed))


# Cobertura vegetal: acima de FOREST_LEVEL há mata.
static func sample_moisture(world_position: Vector2, seed: int) -> float:
	var p := world_position * TERRAIN_SCALE
	var patches := fbm(p * 0.8 + Vector2(57.1, 3.3), seed) - 0.48
	return 0.34 + sample_woodland(world_position, seed) * 0.30 + patches * 0.9


static func landscape_name(world_position: Vector2, seed: int) -> String:
	var rough := sample_roughness(world_position, seed)
	var wood := sample_woodland(world_position, seed)
	if rough > 0.55:
		return "Serra arborizada" if wood > 0.5 else "Colinas"
	if wood > 0.65:
		return "Floresta"
	if wood > 0.35:
		return "Bosques"
	return "Planície" if rough < 0.2 else "Campos ondulados"


# Elevação relativa do terreno.

static func sample_elevation(
	world_position: Vector2,
	seed: int
) -> float:

	var p := world_position * TERRAIN_SCALE

	# Estrutura continental.
	var continental := fbm(
		p * 0.12 + Vector2(120.4, 35.7),
		seed
	)

	# Continentes e oceanos, na escala de várias regiões.
	var world_shape := fbm(
		p * 0.028 + Vector2(7.3, 55.1),
		seed
	)

	# No mar a profundidade cresce livremente; em terra a altura satura,
	# para o continente não virar um planalto de várias regiões.
	var continent_height := (world_shape - 0.47) * 3.2
	if continent_height > 0.0:
		continent_height = 0.12 * tanh(continent_height / 0.12)

	# Colinas: o bioma decide se a área é plana ou ondulada.
	var roughness := sample_roughness(world_position, seed)
	var inland := smoothstep(0.0, 0.08, continent_height + (continental - 0.47) * 1.1)
	var hills := (fbm(p * 0.75 + Vector2(91.3, 14.6), seed) - 0.40) * 0.65 * roughness * inland

	# Relevo regional.
	var regional := fbm(
		p * 0.48 + Vector2(17.2, 9.1),
		seed
	)

	# Irregularidades locais.
	var local := fbm(
		p * 2.2 + Vector2(42.1, 25.8),
		seed
	)
	

	# Deformação do domínio.
	var warp := Vector2(
		fbm(p * 0.16 + Vector2(83.6, 51.4), seed),
		fbm(p * 0.16 + Vector2(29.3, 74.8), seed)
	)

	var mountain_p: Vector2 = p + (
		warp - Vector2(0.5, 0.5)
	) * 2.2

	# Regiões montanhosas.
	var mountain_region: float = fbm(
		mountain_p * 0.20 + Vector2(61.2, 38.5),
		seed
	)

	var mountain_mask: float = smoothstep(
		0.52,
		0.70,
		mountain_region
	)

	# Estrutura principal.
	var ridge_large: float = ridged_fbm(
		mountain_p * 0.75 + Vector2(12.8, 91.4),
		seed
	)

	# Detalhes menores.
	var ridge_detail: float = ridged_fbm(
		mountain_p * 1.55 + Vector2(47.2, 16.9),
		seed
	)

	var mountain_texture: float = (
		ridge_large * 0.70
		+ ridge_detail * 0.30
	)

	var land_mask: float = smoothstep(
		0.43,
		0.55,
		continental
	)

	var mountain_relief: float = (
		mountain_mask
		* land_mask
		* (
			0.12
			+ pow(mountain_texture, 1.5) * 0.48
		)
	)

	
	return (
		(continental - 0.47) * 1.1
		+ continent_height
		+ (regional - 0.5) * (0.30 + 0.25 * roughness)
		+ (local - 0.5) * 0.10
		+ mountain_relief * (0.25 + 0.75 * roughness)
		+ hills
	)



# Chamado depois que a hidrografia do mundo está pronta.
func set_hydrology(river_segments: Array, lakes: Array) -> void:
	_rivers.clear()
	_lakes.clear()
	for segment in river_segments:
		var area := Rect2(segment[0], Vector2.ZERO).expand(segment[1]).grow(segment[2] + TerrainChunk.VALLEY_WIDTH)
		_add_to_buckets(_rivers, area, segment)
	for item in lakes:
		var radius: float = item[1] * 1.6 + 64.0
		_add_to_buckets(_lakes, Rect2(item[0], Vector2.ZERO).grow(radius), item)
	_ready_to_stream = true


func _add_to_buckets(buckets: Dictionary, area: Rect2, item: Array) -> void:
	area = area.grow(TerrainChunk.PADDING * TerrainChunk.CELL_SIZE + TerrainChunk.CELL_SIZE)
	var low := chunk_coords(area.position)
	var high := chunk_coords(area.end)
	for y in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			var key := Vector2i(x, y)
			if not buckets.has(key):
				buckets[key] = []
			buckets[key].append(item)


static func chunk_coords(world_position: Vector2) -> Vector2i:
	return Vector2i((world_position / TerrainChunk.SIZE).floor())


static func region_coords(world_position: Vector2) -> Vector2i:
	return Vector2i(((world_position - WORLD_RECT.position) / MAP_SIZE).floor()).clamp(
		Vector2i.ZERO, Vector2i.ONE * (REGIONS - 1))


static func region_center(coords: Vector2i) -> Vector2:
	return WORLD_RECT.position + (Vector2(coords) + Vector2.ONE * 0.5) * MAP_SIZE


func _process(_delta: float) -> void:
	if not _ready_to_stream:
		return
	var camera := get_viewport().get_camera_2d()
	if camera == null:
		return
	var view_size := get_viewport().get_visible_rect().size / camera.zoom
	stream(Rect2(camera.get_screen_center_position() - view_size / 2.0, view_size))


# Pede os blocos visíveis (mais uma borda), do centro para fora, e limita o cache.
func stream(view: Rect2) -> void:
	var limit := WORLD_RECT.grow(-1.0)
	var low := chunk_coords(view.position.clamp(limit.position, limit.end)) - Vector2i.ONE
	var high := chunk_coords(view.end.clamp(limit.position, limit.end)) + Vector2i.ONE
	_tick += 1

	for key in _pending.keys():
		var task: Array = _pending[key]
		if WorkerThreadPool.is_task_completed(task[0]):
			WorkerThreadPool.wait_for_task_completion(task[0])
			_pending.erase(key)
			chunks[key] = task[1]
			chunk_loaded.emit(task[1])

	var wanted: Array[Vector2i] = []
	for y in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			var key := Vector2i(x, y)
			_last_seen[key] = _tick
			if not chunks.has(key) and not _pending.has(key) \
					and WORLD_RECT.has_point((Vector2(key) + Vector2.ONE * 0.5) * TerrainChunk.SIZE):
				wanted.append(key)
	var center := view.get_center() / TerrainChunk.SIZE - Vector2.ONE * 0.5
	wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return Vector2(a).distance_squared_to(center) < Vector2(b).distance_squared_to(center))

	for key in wanted:
		if _pending.size() >= _max_tasks:
			break
		var chunk := TerrainChunk.new(key)
		var task_id := WorkerThreadPool.add_task(
			chunk.build.bind(world_seed, _rivers.get(key, []), _lakes.get(key, [])))
		_pending[key] = [task_id, chunk]

	_trim_cache()


func _trim_cache() -> void:
	var excess := chunks.size() - MAX_CACHED_CHUNKS
	if excess <= 0:
		return
	# Nunca descarta o que está na tela agora.
	var old: Array = chunks.keys().filter(func(key: Vector2i) -> bool:
		return _last_seen.get(key, 0) < _tick)
	old.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _last_seen.get(a, 0) < _last_seen.get(b, 0))
	for key in old.slice(0, excess):
		chunks.erase(key)
		_last_seen.erase(key)
		chunk_unloaded.emit(key)


func _exit_tree() -> void:
	for task in _pending.values():
		WorkerThreadPool.wait_for_task_completion(task[0])
	_pending.clear()


# Devolve o bloco de um ponto, gerando-o na hora se ainda não existir.
# Assim estradas e rotas podem consultar o terreno em qualquer lugar.
func get_chunk(world_position: Vector2) -> TerrainChunk:
	var key := chunk_coords(world_position)
	if chunks.has(key):
		return chunks[key]
	if _pending.has(key):
		var task: Array = _pending[key]
		WorkerThreadPool.wait_for_task_completion(task[0])
		_pending.erase(key)
		chunks[key] = task[1]
	else:
		var chunk := TerrainChunk.new(key)
		chunk.build(world_seed, _rivers.get(key, []), _lakes.get(key, []))
		chunks[key] = chunk
	chunk_loaded.emit(chunks[key])
	return chunks[key]


func get_elevation(world_position: Vector2) -> float:
	return get_chunk(world_position).get_elevation(world_position)


func get_surface(world_position: Vector2) -> SurfaceType:
	return get_chunk(world_position).get_surface(world_position)


# Declividade em graus, medida sobre o relevo gerado.
func get_slope(world_position: Vector2) -> float:
	var d := SLOPE_SAMPLE_DISTANCE
	var gradient := Vector2(
		get_elevation(world_position + Vector2(d, 0.0)) - get_elevation(world_position - Vector2(d, 0.0)),
		get_elevation(world_position + Vector2(0.0, d)) - get_elevation(world_position - Vector2(0.0, d))
	) * HEIGHT_SCALE / (2.0 * d)
	return rad_to_deg(atan(gradient.length()))
