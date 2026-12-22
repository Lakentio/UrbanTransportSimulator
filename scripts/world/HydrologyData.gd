
class_name HydrologyData
extends Node

const GRID_SIZE: int = 65
const CELL_SIZE: float = 32.0
const RIVER_THRESHOLD: float = 30.0

const DIRECTIONS = [
	Vector2i(-1, -1),
	Vector2i(0, -1),
	Vector2i(1, -1),
	Vector2i(-1, 0),
	Vector2i(1, 0),
	Vector2i(-1, 1),
	Vector2i(0, 1),
	Vector2i(1, 1)
]

@onready var terrain_data: TerrainDataModel = $"../TerrainData"

var region_origin := Vector2(-1024.0, -1024.0)

var elevations := PackedFloat32Array()
var downstream := PackedInt32Array()
var accumulation := PackedFloat32Array()


func _ready() -> void:
	generate_region()


func generate_region() -> void:
	var total_cells := GRID_SIZE * GRID_SIZE

	elevations.resize(total_cells)
	downstream.resize(total_cells)
	accumulation.resize(total_cells)

	downstream.fill(-1)
	accumulation.fill(1.0)

	sample_region()
	calculate_flow_direction()
	calculate_accumulation()

	print("=== Hidrografia ===")
	print("Células: ", total_cells)
	print("Maior acumulação: ", get_max_accumulation())
	print("Células de rio: ", get_river_cell_count())
	print("Depressões locais: ", get_sink_count())


func get_cell_index(x: int, y: int) -> int:
	return y * GRID_SIZE + x


func get_world_position(x: int, y: int) -> Vector2:
	return region_origin + Vector2(
		x * CELL_SIZE,
		y * CELL_SIZE
	)


func sample_region() -> void:
	for y in range(GRID_SIZE):
		for x in range(GRID_SIZE):
			var index := get_cell_index(x, y)
			var world_position := get_world_position(x, y)

			elevations[index] = TerrainDataModel.sample_elevation(
				world_position,
				terrain_data.world_seed
			)



func calculate_flow_direction() -> void:
	for y in range(GRID_SIZE):
		for x in range(GRID_SIZE):
			var current_index: int = get_cell_index(x, y)
			var current_elevation: float = elevations[current_index]

			# O oceano é o destino final da drenagem.
			if current_elevation < -0.24:
				downstream[current_index] = -1
				continue

			var best_slope: float = 0.0
			var best_index: int = -1

			for direction in DIRECTIONS:
				var nx: int = x + direction.x
				var ny: int = y + direction.y

				if nx < 0 or nx >= GRID_SIZE:
					continue

				if ny < 0 or ny >= GRID_SIZE:
					continue

				var neighbor_index: int = get_cell_index(nx, ny)
				var neighbor_elevation: float = elevations[neighbor_index]

				var distance: float = CELL_SIZE

				if direction.x != 0 and direction.y != 0:
					distance *= sqrt(2.0)

				var slope: float = (
					current_elevation - neighbor_elevation
				) / distance

				if slope > best_slope:
					best_slope = slope
					best_index = neighbor_index

			downstream[current_index] = best_index


func calculate_accumulation() -> void:
	var order: Array[int] = []

	for i in range(elevations.size()):
		order.append(i)

	order.sort_custom(
		func(a: int, b: int) -> bool:
			return elevations[a] > elevations[b]
	)

	for index in order:
		var next_index := downstream[index]

		if next_index >= 0:
			accumulation[next_index] += accumulation[index]


func get_max_accumulation() -> float:
	var maximum := 0.0

	for value in accumulation:
		maximum = maxf(maximum, value)

	return maximum


func get_river_cell_count() -> int:
	var count := 0

	for value in accumulation:
		if value >= RIVER_THRESHOLD:
			count += 1

	return count


func get_sink_count() -> int:
	var count := 0

	for index in range(downstream.size()):
		if downstream[index] == -1:
			count += 1

	return count


func is_river_cell(x: int, y: int) -> bool:
	if x < 0 or x >= GRID_SIZE:
		return false

	if y < 0 or y >= GRID_SIZE:
		return false

	return accumulation[get_cell_index(x, y)] >= RIVER_THRESHOLD
