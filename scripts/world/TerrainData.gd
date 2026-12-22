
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


static func hash_value(p: Vector2, seed: int) -> float:
	var value := sin(
		p.dot(Vector2(127.1, 311.7))
		+ float(seed) * 0.01
	) * 43758.5453

	return fract(value)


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

	# Estrutura continental.
	var continental := fbm(
		p * 0.12 + Vector2(120.4, 35.7),
		seed
	)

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
		(continental - 0.47) * 3.0
		+ (regional - 0.5) * 0.72
		+ (local - 0.5) * 0.10
		+ mountain_relief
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
