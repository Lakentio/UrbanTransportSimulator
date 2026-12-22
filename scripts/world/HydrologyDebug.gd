extends Node2D

@onready var hydrology_data: HydrologyData = $"../HydrologyData"


func _ready() -> void:
	queue_redraw()


func _draw() -> void:
	if hydrology_data.accumulation.is_empty():
		return

	var max_accumulation: float = hydrology_data.get_max_accumulation()

	if max_accumulation <= 0.0:
		return

	for index in range(hydrology_data.accumulation.size()):
			var x: int = index % hydrology_data.GRID_SIZE
			var y: int = int(index / hydrology_data.GRID_SIZE)

			if not hydrology_data.is_river_cell(x, y):
				continue

			var downstream_index: int = hydrology_data.downstream[index]

			if downstream_index < 0:
				continue

			var start_position: Vector2 = get_cell_position(index)
			var end_position: Vector2 = get_cell_position(downstream_index)

			var accumulation_value: float = hydrology_data.accumulation[index]
			var intensity: float = clampf(
			accumulation_value / max_accumulation,
			0.15,
			1.0
		)

			var river_color := Color(
			0.10,
			0.48,
			0.95,
			0.35 + intensity * 0.65
		)

			var river_width: float = lerpf(
			1.5,
			5.0,
			intensity
		)

			draw_line(
			start_position,
			end_position,
			river_color,
			river_width,
			true
		)

			draw_circle(
			start_position,
			2.0 + intensity * 2.0,
			river_color
		)


func get_cell_position(index: int) -> Vector2:
	var x: int = index % hydrology_data.GRID_SIZE
	var y: int = int(index / hydrology_data.GRID_SIZE)

	return hydrology_data.get_world_position(x, y)
