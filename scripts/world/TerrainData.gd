
class_name TerrainDataModel
extends Node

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

# O mundo é uma grade de REGIONS x REGIONS regiões. Só a atual é detalhada.
const REGIONS: int = 16
const MAP_SIZE: float = 8192.0 # lado de uma região
const CELL_SIZE: float = 32.0
const REGION_CELLS: int = int(MAP_SIZE / CELL_SIZE)
# Margem calculada além das bordas, para praias e rios se encaixarem.
const PADDING: int = 8
const GRID_SIZE: int = REGION_CELLS + 1 + PADDING * 2
const MAP_ORIGIN := Vector2(-MAP_SIZE / 2.0, -MAP_SIZE / 2.0)
const GRID_ORIGIN := MAP_ORIGIN - Vector2.ONE * PADDING * CELL_SIZE

const SEA_LEVEL: float = -0.24
const FOREST_LEVEL: float = 0.60
const HIGHLAND_LEVEL: float = 0.55
const BEACH_CELLS: float = 3.5 # largura máxima da praia, em células
const BEACH_HEIGHT: float = 0.14 # acima do mar; encostas altas não têm praia
const VALLEY_DEPTH: float = 0.22
const VALLEY_WIDTH: float = 520.0 # para cada lado da margem

signal region_generated

@export var world_seed: int = 12345
@export var region := Vector2i(8, 8)

# Dados da região atual. A posição local (0, 0) é o centro da região.
var elevations := PackedFloat32Array()
var moisture := PackedFloat32Array()
var river := PackedFloat32Array() # > 0 dentro do rio (distância até a margem / 64)
var beach := PackedFloat32Array() # > 0 na areia
var lake := PackedByteArray()
var _cache := {}


# Hash inteiro: determinístico, sem os artefatos de sin() com valores grandes.
static func hash_value(p: Vector2, seed: int) -> float:
	var h: int = (int(p.x) * 374761393 + int(p.y) * 668265263 + seed * 1442695041) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h = h ^ (h >> 16)
	return float(h) / 4294967296.0


# Ruído contínuo interpolado.
static func value_noise(p: Vector2, seed: int) -> float:
	var cell := Vector2(floorf(p.x), floorf(p.y))
	var local := p - cell

	local = local * local * (Vector2(3.0, 3.0) - 2.0 * local)

	var a := hash_value(cell, seed)
	var b := hash_value(cell + Vector2(1.0, 0.0), seed)
	var c := hash_value(cell + Vector2(0.0, 1.0), seed)
	var d := hash_value(cell + Vector2(1.0, 1.0), seed)

	return lerpf(
		lerpf(a, b, local.x),
		lerpf(c, d, local.x),
		local.y
	)


# Ruído em múltiplas escalas.
static func fbm(p: Vector2, seed: int) -> float:
	var result := 0.0
	var amplitude := 0.5
	var point := p

	for i in range(5):
		result += value_noise(point, seed) * amplitude

		point *= 2.0
		amplitude *= 0.5

	return result
	

static func ridged_fbm(p: Vector2, seed: int) -> float:
	var result: float = 0.0
	var amplitude: float = 0.5
	var point: Vector2 = p

	for i in range(5):
		var noise_value: float = value_noise(point, seed)

		var ridge: float = 1.0 - abs(
			2.0 * noise_value - 1.0
		)

		ridge = pow(ridge, 2.0)

		result += ridge * amplitude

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



# Declividade em graus, medida sobre o relevo gerado.
func get_slope(world_position: Vector2) -> float:
	var d := SLOPE_SAMPLE_DISTANCE
	var gradient := Vector2(
		get_elevation(world_position + Vector2(d, 0.0)) - get_elevation(world_position - Vector2(d, 0.0)),
		get_elevation(world_position + Vector2(0.0, d)) - get_elevation(world_position - Vector2(0.0, d))
	) * HEIGHT_SCALE / (2.0 * d)
	return rad_to_deg(atan(gradient.length()))


static func region_center(coords: Vector2i) -> Vector2:
	return (Vector2(coords) - Vector2.ONE * (REGIONS / 2.0 - 0.5)) * MAP_SIZE


func generate_region(coords: Vector2i, rivers: Array, lakes: Array) -> void:
	region = coords.clamp(Vector2i.ZERO, Vector2i.ONE * (REGIONS - 1))
	if not _cache.has(region):
		_cache[region] = _build_region(rivers, lakes)
	var data: Array = _cache[region]
	elevations = data[0]
	moisture = data[1]
	river = data[2]
	beach = data[3]
	lake = data[4]
	region_generated.emit()


func clear_cache() -> void:
	_cache.clear()


func _build_region(rivers: Array, lakes: Array) -> Array:
	var origin := region_center(region) + GRID_ORIGIN
	# O ruído é amostrado a cada 2 células e interpolado (4x mais rápido).
	var coarse := (GRID_SIZE - 1) / 2 + 1
	var rows: Array = []
	rows.resize(coarse)
	var seed := world_seed
	var task := WorkerThreadPool.add_group_task(func(y: int) -> void:
		var row := PackedVector2Array()
		row.resize(coarse)
		for x in coarse:
			var p := origin + Vector2(x, y) * CELL_SIZE * 2.0
			row[x] = Vector2(sample_elevation(p, seed), sample_moisture(p, seed))
		rows[y] = row
	, coarse)
	WorkerThreadPool.wait_for_group_task_completion(task)

	var total := GRID_SIZE * GRID_SIZE
	var heights := PackedFloat32Array()
	var humidity := PackedFloat32Array()
	heights.resize(total)
	humidity.resize(total)
	for y in GRID_SIZE:
		for x in GRID_SIZE:
			var x0 := mini(x / 2, coarse - 2)
			var y0 := mini(y / 2, coarse - 2)
			var t := Vector2(x / 2.0 - x0, y / 2.0 - y0)
			var value: Vector2 = rows[y0][x0].lerp(rows[y0][x0 + 1], t.x).lerp(
				rows[y0 + 1][x0].lerp(rows[y0 + 1][x0 + 1], t.x), t.y)
			heights[y * GRID_SIZE + x] = value.x
			humidity[y * GRID_SIZE + x] = value.y

	var water := _rasterize_rivers(rivers, origin)
	var lake_mask := _rasterize_lakes(lakes, origin, water)
	_carve_valleys(heights, rivers, origin)

	return [heights, humidity, water, _build_beach(heights), lake_mask]


# Rebaixa o terreno ao redor dos rios, sem afundá-lo abaixo do mar.
func _carve_valleys(heights: PackedFloat32Array, rivers: Array, origin: Vector2) -> void:
	var strength := PackedFloat32Array()
	strength.resize(heights.size())
	for segment in rivers:
		var a: Vector2 = segment[0] - origin
		var b: Vector2 = segment[1] - origin
		var reach: float = segment[2] + VALLEY_WIDTH
		var low := Vector2i(((a.min(b) - Vector2.ONE * reach) / CELL_SIZE).floor()).max(Vector2i.ZERO)
		var high := Vector2i(((a.max(b) + Vector2.ONE * reach) / CELL_SIZE).ceil()).min(Vector2i.ONE * (GRID_SIZE - 1))
		for y in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				var p := Vector2(x, y) * CELL_SIZE
				var distance := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
				var i := y * GRID_SIZE + x
				strength[i] = maxf(strength[i], 1.0 - smoothstep(segment[2], reach, distance))
	for i in heights.size():
		var floor_level := SEA_LEVEL + 0.03
		if heights[i] > floor_level:
			heights[i] = maxf(floor_level, heights[i] - strength[i] * VALLEY_DEPTH)


# lakes: lista de [centro, raio]. O ruído deixa a margem irregular.
func _rasterize_lakes(lakes: Array, origin: Vector2, water: PackedFloat32Array) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(water.size())
	for item in lakes:
		var center: Vector2 = item[0] - origin
		var radius: float = item[1]
		var reach := Vector2.ONE * (radius * 1.6 + 64.0)
		var low := Vector2i(((center - reach) / CELL_SIZE).floor()).max(Vector2i.ZERO)
		var high := Vector2i(((center + reach) / CELL_SIZE).ceil()).min(Vector2i.ONE * (GRID_SIZE - 1))
		for y in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				var p := Vector2(x, y) * CELL_SIZE
				var wobble := fbm((origin + p) / 220.0, world_seed) - 0.48
				var inside := radius * (1.0 + wobble * 1.3) - p.distance_to(center)
				var i := y * GRID_SIZE + x
				water[i] = maxf(water[i], clampf(inside / 64.0, -1.0, 4.0))
				if inside > 0.0:
					mask[i] = 1
	return mask


# rivers: lista de [ponto_a, ponto_b, meia_largura] em coordenadas do mundo.
func _rasterize_rivers(rivers: Array, origin: Vector2) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	result.resize(GRID_SIZE * GRID_SIZE)
	result.fill(-1.0)
	for segment in rivers:
		var a: Vector2 = segment[0] - origin
		var b: Vector2 = segment[1] - origin
		var half_width: float = segment[2]
		var reach := half_width + 64.0
		var low := Vector2i(((a.min(b) - Vector2.ONE * reach) / CELL_SIZE).floor()).max(Vector2i.ZERO)
		var high := Vector2i(((a.max(b) + Vector2.ONE * reach) / CELL_SIZE).ceil()).min(Vector2i.ONE * (GRID_SIZE - 1))
		for y in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				var p := Vector2(x, y) * CELL_SIZE
				var distance := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
				var i := y * GRID_SIZE + x
				result[i] = maxf(result[i], (half_width - distance) / 64.0)
	return result


# Areia só perto do mar ou de lagos, e apenas em terreno baixo.
func _build_beach(heights: PackedFloat32Array) -> PackedFloat32Array:
	var distance := PackedFloat32Array()
	distance.resize(heights.size())
	for i in heights.size():
		distance[i] = 0.0 if heights[i] < SEA_LEVEL else 1000.0
	# Transformada de distância em duas passadas.
	for direction in [1, -1]:
		for k in GRID_SIZE:
			var y: int = k if direction == 1 else GRID_SIZE - 1 - k
			for j in GRID_SIZE:
				var x: int = j if direction == 1 else GRID_SIZE - 1 - j
				var i := y * GRID_SIZE + x
				var best := distance[i]
				var px: int = x - direction
				var py: int = y - direction
				if px >= 0 and px < GRID_SIZE:
					best = minf(best, distance[i - direction] + 1.0)
				if py >= 0 and py < GRID_SIZE:
					best = minf(best, distance[py * GRID_SIZE + x] + 1.0)
					for dx in [-1, 1]:
						if x + dx >= 0 and x + dx < GRID_SIZE:
							best = minf(best, distance[py * GRID_SIZE + x + dx] + 1.414)
				distance[i] = best
	var result := PackedFloat32Array()
	result.resize(heights.size())
	for i in heights.size():
		result[i] = clampf(minf(
			BEACH_CELLS - distance[i],
			(SEA_LEVEL + BEACH_HEIGHT - heights[i]) * 40.0), -1.0, 1.0)
	return result


# Interpolação bilinear, igual à filtragem da textura no shader.
func _sample_grid(values: PackedFloat32Array, local_position: Vector2) -> float:
	var p := ((local_position - GRID_ORIGIN) / CELL_SIZE).clamp(Vector2.ZERO, Vector2.ONE * (GRID_SIZE - 1))
	var x := mini(int(p.x), GRID_SIZE - 2)
	var y := mini(int(p.y), GRID_SIZE - 2)
	var i := y * GRID_SIZE + x
	return lerpf(
		lerpf(values[i], values[i + 1], p.x - x),
		lerpf(values[i + GRID_SIZE], values[i + GRID_SIZE + 1], p.x - x),
		p.y - y
	)


func get_elevation(local_position: Vector2) -> float:
	return _sample_grid(elevations, local_position)


func get_surface(local_position: Vector2) -> SurfaceType:
	var elevation := get_elevation(local_position)

	if elevation < SEA_LEVEL:
		return SurfaceType.WATER

	if _sample_grid(river, local_position) > 0.0:
		var cell := Vector2i(((local_position - GRID_ORIGIN) / CELL_SIZE).round()).clamp(Vector2i.ZERO, Vector2i.ONE * (GRID_SIZE - 1))
		return SurfaceType.LAKE if lake[cell.y * GRID_SIZE + cell.x] == 1 else SurfaceType.RIVER

	if _sample_grid(beach, local_position) > 0.0:
		return SurfaceType.BEACH

	if elevation > HIGHLAND_LEVEL:
		return SurfaceType.HIGHLAND

	var humidity := _sample_grid(moisture, local_position)

	if humidity > FOREST_LEVEL:
		return SurfaceType.FOREST

	if humidity < 0.30:
		return SurfaceType.LOWLAND

	return SurfaceType.GRASSLAND
