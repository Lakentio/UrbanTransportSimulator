
class_name TerrainDataModel
extends Node

enum SurfaceType {
	WATER,
	BEACH,
	LOWLAND,
	GRASSLAND,
	FOREST,
	HIGHLAND
}

const TERRAIN_SCALE: float = 0.0015
const SLOPE_SAMPLE_DISTANCE: float = 8.0

@export var world_seed: int = 12345


# Reproduz o fract do GLSL.
static func fract(value: float) -> float:
	return value - floorf(value)


# Hash determinístico.
static func hash_value(p: Vector2, seed: int) -> float:
	p += Vector2(
		float(seed) * 0.001,
		float(seed) * 0.002
	)
	
	var point := Vector2(
		fract(p.x * 123.34),
		fract(p.y * 456.21)
	)

	var product := (
		point.x * (point.x + 45.32)
		+ point.y * (point.y + 45.32)
	)

	point += Vector2.ONE * product

	return fract(point.x * point.y)


# Ruído contínuo interpolado.
static func value_noise(p: Vector2, seed: int) -> float:
	var cell := Vector2(floorf(p.x), floorf(p.y))
	var local := Vector2(
		fract(p.x),
		fract(p.y)
	)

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


# Umidade regional.
static func sample_moisture(
	world_position: Vector2,
	seed: int
) -> float:

	var p := world_position * TERRAIN_SCALE

	return fbm(
		p * 0.75 + Vector2(31.7, 12.4),
		seed
	)


# Elevação relativa do terreno.
static func sample_elevation(
	world_position: Vector2,
	seed: int
) -> float:

	var p := world_position * TERRAIN_SCALE

	# Distorção das coordenadas para evitar padrões uniformes.
	var warp := Vector2(
		fbm(p + Vector2(12.3, 45.6), seed),
		fbm(p + Vector2(78.2, 13.7), seed)
	)

	warp = (warp - Vector2.ONE * 0.5) * 1.15

	var warped := p + warp

	var continental := fbm(
		warped * 0.55,
		seed
	)

	var regional := fbm(
		warped * 1.7 + Vector2(17.2, 9.1),
		seed
	)

	var detail := fbm(
		warped * 6.0 + Vector2(42.1, 25.8),
		seed
	)

	return (
		(continental - 0.5) * 1.55
		+ (regional - 0.5) * 0.72
		+ (detail - 0.5) * 0.12
	)


# Calcula a inclinação aproximada em graus.
static func sample_slope(
	world_position: Vector2,
	seed: int
) -> float:

	var distance := SLOPE_SAMPLE_DISTANCE

	var left := sample_elevation(
		world_position + Vector2(-distance, 0.0),
		seed
	)

	var right := sample_elevation(
		world_position + Vector2(distance, 0.0),
		seed
	)

	var up := sample_elevation(
		world_position + Vector2(0.0, -distance),
		seed
	)

	var down := sample_elevation(
		world_position + Vector2(0.0, distance),
		seed
	)

	var gradient_x := (right - left) / (distance * 2.0)
	var gradient_y := (down - up) / (distance * 2.0)

	var gradient := Vector2(
		gradient_x,
		gradient_y
	).length()

	return rad_to_deg(atan(gradient))


# Classificação simplificada da superfície.
static func sample_surface(
	world_position: Vector2,
	seed: int
) -> SurfaceType:

	var elevation := sample_elevation(world_position, seed)

	if elevation < -0.24:
		return SurfaceType.WATER

	if elevation < -0.12:
		return SurfaceType.BEACH

	if elevation > 0.55:
		return SurfaceType.HIGHLAND

	var moisture := sample_moisture(world_position, seed)

	if moisture > 0.68:
		return SurfaceType.FOREST

	if moisture < 0.30:
		return SurfaceType.LOWLAND

	return SurfaceType.GRASSLAND


# Métodos de consulta usando a semente configurada no Inspector.
func get_elevation(world_position: Vector2) -> float:
	return sample_elevation(world_position, world_seed)


func get_slope(world_position: Vector2) -> float:
	return sample_slope(world_position, world_seed)


func get_surface(world_position: Vector2) -> SurfaceType:
	return sample_surface(world_position, world_seed)
