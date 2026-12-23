class_name TerrainChunk
extends RefCounted

# Um bloco do mundo. build() só usa dados próprios e funções puras,
# por isso pode rodar em outra thread.

const CELL_SIZE: float = 32.0
const CELLS: int = 64
const SIZE: float = CELLS * CELL_SIZE # 2048
# Margem para praias, vales e sombreado se encaixarem entre blocos.
const PADDING: int = 8
const GRID_SIZE: int = CELLS + 1 + PADDING * 2
const SEA_LEVEL: float = TerrainDataModel.SEA_LEVEL
const VALLEY_DEPTH: float = 0.22
const VALLEY_WIDTH: float = 520.0 # para cada lado da margem
const BEACH_CELLS: float = 3.5 # largura máxima da praia, em células
const BEACH_HEIGHT: float = 0.14 # acima do mar; encostas altas não têm praia
const TREE_SPACING: float = 34.0

var coords: Vector2i
var origin: Vector2 # canto do bloco, em coordenadas do mundo
var grid_origin: Vector2 # canto da grade, incluindo a margem
var elevations := PackedFloat32Array()
var moisture := PackedFloat32Array()
var river := PackedFloat32Array() # > 0 dentro do rio (distância até a margem / 64)
var beach := PackedFloat32Array() # > 0 na areia
var lake := PackedByteArray()
var image: Image
var trees: Array = [[], []] # Transform2D por tipo, relativos a origin


func _init(chunk_coords: Vector2i) -> void:
	coords = chunk_coords
	origin = Vector2(coords) * SIZE
	grid_origin = origin - Vector2.ONE * PADDING * CELL_SIZE


func build(seed: int, rivers: Array, lakes: Array) -> void:
	# O ruído é amostrado a cada 2 células e interpolado. PADDING e CELLS são
	# pares, então blocos vizinhos amostram exatamente os mesmos pontos.
	var coarse := (GRID_SIZE - 1) / 2 + 1
	var samples := PackedVector2Array()
	samples.resize(coarse * coarse)
	for y in coarse:
		for x in coarse:
			var p := grid_origin + Vector2(x, y) * CELL_SIZE * 2.0
			samples[y * coarse + x] = Vector2(
				TerrainDataModel.sample_elevation(p, seed), TerrainDataModel.sample_moisture(p, seed))
	elevations.resize(GRID_SIZE * GRID_SIZE)
	moisture.resize(GRID_SIZE * GRID_SIZE)
	for y in GRID_SIZE:
		for x in GRID_SIZE:
			var x0 := mini(x / 2, coarse - 2)
			var y0 := mini(y / 2, coarse - 2)
			var t := Vector2(x / 2.0 - x0, y / 2.0 - y0)
			var i := y0 * coarse + x0
			var value := samples[i].lerp(samples[i + 1], t.x).lerp(
				samples[i + coarse].lerp(samples[i + coarse + 1], t.x), t.y)
			elevations[y * GRID_SIZE + x] = value.x
			moisture[y * GRID_SIZE + x] = value.y

	river = _rasterize_rivers(rivers, grid_origin)
	lake = _rasterize_lakes(lakes, grid_origin, river, seed)
	_carve_valleys(elevations, rivers, grid_origin)
	beach = _build_beach(elevations)
	_build_image()
	_build_trees(seed)


# R = elevação, G = rio, B = umidade, A = praia.
func _build_image() -> void:
	image = Image.create_empty(GRID_SIZE, GRID_SIZE, false, Image.FORMAT_RGBAF)
	for y in GRID_SIZE:
		for x in GRID_SIZE:
			var i := y * GRID_SIZE + x
			image.set_pixel(x, y, Color(elevations[i], river[i], moisture[i], beach[i]))
	# Meia precisão permite filtragem linear no renderizador Compatibility.
	image.convert(Image.FORMAT_RGBAH)


# Grade em coordenadas do mundo: a mesma árvore sempre no mesmo lugar,
# e cada árvore pertence a um único bloco.
func _build_trees(seed: int) -> void:
	var area := Rect2(origin, Vector2.ONE * SIZE)
	var first := Vector2i((origin / TREE_SPACING).floor()) - Vector2i.ONE
	var last := Vector2i((area.end / TREE_SPACING).ceil()) + Vector2i.ONE
	for gy in range(first.y, last.y):
		for gx in range(first.x, last.x):
			var cell := Vector2(gx, gy)
			var jitter := Vector2(
				TerrainDataModel.hash_value(cell, seed + 11),
				TerrainDataModel.hash_value(cell, seed + 12)) - Vector2(0.5, 0.5)
			var p := (cell + jitter * 0.9) * TREE_SPACING
			if not area.has_point(p):
				continue
			if TerrainDataModel.hash_value(cell, seed + 13) >= _tree_density(p):
				continue
			var kind := 1 if get_elevation(p) + TerrainDataModel.hash_value(cell, seed + 14) * 0.3 > 0.34 else 0
			var size := lerpf(0.7, 1.25, TerrainDataModel.hash_value(cell, seed + 15))
			trees[kind].append(Transform2D(0.0, Vector2.ONE * size, 0.0, p - origin))


func _tree_density(p: Vector2) -> float:
	var surface := get_surface(p)
	if surface in [TerrainDataModel.SurfaceType.WATER, TerrainDataModel.SurfaceType.RIVER,
			TerrainDataModel.SurfaceType.LAKE, TerrainDataModel.SurfaceType.BEACH]:
		return 0.0
	# Margem livre ao redor de rios e lagos.
	if _sample_grid(river, p) > -0.3:
		return 0.0
	var density := lerpf(0.012, 0.92, smoothstep(0.54, 0.62, _sample_grid(moisture, p)))
	# Rarefaz no alto das montanhas.
	return density * (1.0 - smoothstep(0.50, 0.68, get_elevation(p)))


# Interpolação bilinear, igual à filtragem da textura no shader.
func _sample_grid(values: PackedFloat32Array, world_position: Vector2) -> float:
	var p := ((world_position - grid_origin) / CELL_SIZE).clamp(Vector2.ZERO, Vector2.ONE * (GRID_SIZE - 1))
	var x := mini(int(p.x), GRID_SIZE - 2)
	var y := mini(int(p.y), GRID_SIZE - 2)
	var i := y * GRID_SIZE + x
	return lerpf(
		lerpf(values[i], values[i + 1], p.x - x),
		lerpf(values[i + GRID_SIZE], values[i + GRID_SIZE + 1], p.x - x),
		p.y - y
	)


func get_elevation(world_position: Vector2) -> float:
	return _sample_grid(elevations, world_position)


func get_surface(world_position: Vector2) -> TerrainDataModel.SurfaceType:
	var elevation := get_elevation(world_position)

	if elevation < SEA_LEVEL:
		return TerrainDataModel.SurfaceType.WATER

	if _sample_grid(river, world_position) > 0.0:
		var cell := Vector2i(((world_position - grid_origin) / CELL_SIZE).round()).clamp(Vector2i.ZERO, Vector2i.ONE * (GRID_SIZE - 1))
		return TerrainDataModel.SurfaceType.LAKE if lake[cell.y * GRID_SIZE + cell.x] == 1 else TerrainDataModel.SurfaceType.RIVER

	if _sample_grid(beach, world_position) > 0.0:
		return TerrainDataModel.SurfaceType.BEACH

	if elevation > TerrainDataModel.HIGHLAND_LEVEL:
		return TerrainDataModel.SurfaceType.HIGHLAND

	var humidity := _sample_grid(moisture, world_position)

	if humidity > TerrainDataModel.FOREST_LEVEL:
		return TerrainDataModel.SurfaceType.FOREST

	if humidity < 0.30:
		return TerrainDataModel.SurfaceType.LOWLAND

	return TerrainDataModel.SurfaceType.GRASSLAND


# Rebaixa o terreno ao redor dos rios, sem afundá-lo abaixo do mar.
static func _carve_valleys(heights: PackedFloat32Array, rivers: Array, origin: Vector2) -> void:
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
static func _rasterize_lakes(lakes: Array, origin: Vector2, water: PackedFloat32Array, seed: int) -> PackedByteArray:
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
				var wobble := TerrainDataModel.fbm((origin + p) / 220.0, seed) - 0.48
				var inside := radius * (1.0 + wobble * 1.3) - p.distance_to(center)
				var i := y * GRID_SIZE + x
				water[i] = maxf(water[i], clampf(inside / 64.0, -1.0, 4.0))
				if inside > 0.0:
					mask[i] = 1
	return mask


# rivers: lista de [ponto_a, ponto_b, meia_largura] em coordenadas do mundo.
static func _rasterize_rivers(rivers: Array, origin: Vector2) -> PackedFloat32Array:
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
static func _build_beach(heights: PackedFloat32Array) -> PackedFloat32Array:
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
