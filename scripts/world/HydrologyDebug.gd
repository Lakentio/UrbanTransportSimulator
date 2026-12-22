extends Node2D

# Desenha os rios como linhas suavizadas, mais largas conforme a vazão.

const RIVER_COLOR := Color(0.22, 0.38, 0.43)

@onready var hydrology: HydrologyData = $"../HydrologyData"
@onready var terrain_data: TerrainDataModel = $"../TerrainData"


func _ready() -> void:
	hydrology.generated.connect(queue_redraw)
	queue_redraw()


func _draw() -> void:
	if hydrology.accumulation.is_empty():
		return

	var rivers := terrain_data.river_cells

	# Afluente principal de cada célula, usado para suavizar o traçado.
	var main_upstream := {}
	for i in rivers.size():
		var next := hydrology.downstream[i]
		if rivers[i] == 1 and next >= 0:
			if not main_upstream.has(next) or hydrology.accumulation[i] > hydrology.accumulation[main_upstream[next]]:
				main_upstream[next] = i

	for i in rivers.size():
		var next := hydrology.downstream[i]
		if rivers[i] == 0 or next < 0:
			continue
		var width := clampf(sqrt(hydrology.accumulation[i]) * 0.35, 3.0, 24.0)
		var start := _smoothed(i, main_upstream)
		var end := _smoothed(next, main_upstream)
		draw_line(start, end, RIVER_COLOR, width, true)
		draw_circle(start, width * 0.5, RIVER_COLOR)


func _position_of(index: int) -> Vector2:
	return TerrainDataModel.cell_position(index % HydrologyData.GRID_SIZE, index / HydrologyData.GRID_SIZE)


func _smoothed(index: int, main_upstream: Dictionary) -> Vector2:
	var next := hydrology.downstream[index]
	if next < 0 or not main_upstream.has(index):
		return _position_of(index)
	return _position_of(index) * 0.5 + (_position_of(next) + _position_of(main_upstream[index])) * 0.25
