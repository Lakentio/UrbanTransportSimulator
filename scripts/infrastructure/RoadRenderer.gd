extends Node2D

# Desenha a rede. Um nó por segmento, para a engine descartar o que está fora
# da tela. Cada elemento fica numa camada própria, para os encontros não se
# cortarem. O nível de detalhe depende do zoom (pixels por metro):
# perto, tudo; médio, só calçada e asfalto; longe, um traço por via.

enum Layer { SIDEWALK, CURB, ASPHALT, MARKS }

const FAR_ZOOM: float = 0.6
const DETAIL_ZOOM: float = 1.4
const CURB_WIDTH: float = 0.4
const LINE_WIDTH: float = 0.3
const DASH: float = 3.0
const MEDIAN_COLOR := Color(0.36, 0.50, 0.28)
const WHITE := Color(0.88, 0.88, 0.86)

@onready var network: RoadNetwork = $"../RoadNetwork"

var _layers: Array[Node2D] = []
var _nodes := {} # id do segmento -> um nó por camada
var _zoom := 0.0


func _ready() -> void:
	for layer in Layer.size():
		_layers.append(Node2D.new())
		add_child(_layers[layer])
	network.segment_added.connect(_add)
	network.segment_removed.connect(_remove)


func _process(_delta: float) -> void:
	var zoom := get_viewport().get_canvas_transform().get_scale().x
	if is_equal_approx(zoom, _zoom):
		return
	var was_far := _zoom < FAR_ZOOM
	_zoom = zoom
	var far := zoom < FAR_ZOOM
	_layers[Layer.CURB].visible = zoom >= DETAIL_ZOOM
	_layers[Layer.ASPHALT].visible = not far
	_layers[Layer.MARKS].visible = not far
	# De longe a largura acompanha o zoom; de perto, só muda ao trocar de nível.
	if far or was_far:
		for parts in _nodes.values():
			parts[Layer.SIDEWALK].queue_redraw()
	for parts in _nodes.values():
		for line in parts[Layer.MARKS].get_children():
			line.visible = zoom >= DETAIL_ZOOM


func _add(id: int) -> void:
	var parts: Array[Node2D] = []
	for layer in Layer.size():
		var node := Node2D.new()
		node.draw.connect(_draw_part.bind(node, id, layer))
		_layers[layer].add_child(node)
		parts.append(node)
	# As linhas pintadas são filhas das marcas, para sumirem antes do canteiro.
	var lines := Node2D.new()
	lines.draw.connect(_draw_lines.bind(lines, id))
	lines.visible = _zoom >= DETAIL_ZOOM
	parts[Layer.MARKS].add_child(lines)
	_nodes[id] = parts
	_redraw_marks()


func _remove(id: int) -> void:
	for node in _nodes.get(id, []):
		node.queue_free()
	_nodes.erase(id)
	_redraw_marks()


# Marcas param antes dos cruzamentos, que mudam quando a rede muda.
func _redraw_marks() -> void:
	for parts in _nodes.values():
		parts[Layer.MARKS].queue_redraw()
		for line in parts[Layer.MARKS].get_children():
			line.queue_redraw()


func _draw_part(node: Node2D, id: int, layer: int) -> void:
	if not network.segments.has(id):
		return
	var segment: Dictionary = network.segments[id]
	var type: RoadType = segment.type
	var points: PackedVector2Array = segment.points
	match layer:
		Layer.SIDEWALK:
			if _zoom > 0.0 and _zoom < FAR_ZOOM:
				_band(node, points, maxf(type.asphalt_width, type.far_pixels / _zoom), type.far_color)
			else:
				_band(node, points, type.total_width(), type.sidewalk_color)
		Layer.CURB:
			_band(node, points, type.asphalt_width + CURB_WIDTH * 2.0, type.curb_color)
		Layer.ASPHALT:
			_band(node, points, type.asphalt_width, type.asphalt_color)
		Layer.MARKS:
			var middle := _trimmed(segment)
			if type.median_width > 0.0 and middle.size() > 1:
				node.draw_polyline(middle, MEDIAN_COLOR, type.median_width, true)


func _draw_lines(node: Node2D, id: int) -> void:
	if not network.segments.has(id):
		return
	var segment: Dictionary = network.segments[id]
	var type: RoadType = segment.type
	var points := _trimmed(segment)
	if points.size() < 2:
		return
	if type.median_width > 0.0:
		# Divisória tracejada entre as duas faixas de cada sentido.
		var lane := (type.lane_offsets[0] + type.lane_offsets[1]) / 2.0
		for side in [-1.0, 1.0]:
			_line(node, _offset(points, lane * side), WHITE, true)
		return
	_line(node, points, type.line_color, type.parking_width == 0.0)
	if type.parking_width > 0.0:
		for side in [-1.0, 1.0]:
			_line(node, _offset(points, (type.asphalt_width / 2.0 - type.parking_width) * side), WHITE, false)


func _band(node: Node2D, points: PackedVector2Array, width: float, color: Color) -> void:
	node.draw_polyline(points, color, width, true)
	node.draw_circle(points[0], width / 2.0, color)
	node.draw_circle(points[points.size() - 1], width / 2.0, color)


# Quanto recuar num nó: metade da via mais larga, se for um cruzamento.
func _setback(node: int) -> float:
	var ids: Array = network.nodes[node].segments
	if ids.size() < 3:
		return 0.0
	var widest := 0.0
	for id in ids:
		widest = maxf(widest, network.segments[id].type.total_width())
	return widest / 2.0


# Os pontos do segmento sem os trechos dentro dos cruzamentos.
func _trimmed(segment: Dictionary) -> PackedVector2Array:
	var points: PackedVector2Array = segment.points
	var length := 0.0
	for i in points.size() - 1:
		length += points[i].distance_to(points[i + 1])
	var from := _setback(segment.a)
	var to := length - _setback(segment.b)
	var result := PackedVector2Array()
	var walked := 0.0
	for i in points.size() - 1:
		var step := points[i].distance_to(points[i + 1])
		var low := maxf(from, walked)
		var high := minf(to, walked + step)
		if high > low:
			if result.is_empty():
				result.append(points[i].lerp(points[i + 1], (low - walked) / step))
			result.append(points[i].lerp(points[i + 1], (high - walked) / step))
		walked += step
	return result


func _offset(points: PackedVector2Array, distance: float) -> PackedVector2Array:
	var result := PackedVector2Array()
	for i in points.size():
		var along := points[maxi(i - 1, 0)].direction_to(points[mini(i + 1, points.size() - 1)])
		result.append(points[i] + along.orthogonal() * distance)
	return result


func _line(node: Node2D, points: PackedVector2Array, color: Color, dashed: bool) -> void:
	if not dashed:
		node.draw_polyline(points, color, LINE_WIDTH, true)
		return
	var walked := 0.0
	for i in points.size() - 1:
		var step := points[i].distance_to(points[i + 1])
		var dash := floorf(walked / (DASH * 2.0)) * DASH * 2.0
		while dash < walked + step:
			var low := maxf(dash, walked)
			var high := minf(dash + DASH, walked + step)
			if high > low:
				node.draw_line(points[i].lerp(points[i + 1], (low - walked) / step),
					points[i].lerp(points[i + 1], (high - walked) / step), color, LINE_WIDTH, true)
			dash += DASH * 2.0
		walked += step
