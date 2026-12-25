extends Node2D

# Desenha a rede. Um nó por segmento, para a engine descartar o que está fora
# da tela. Cada elemento fica numa camada própria (calçada, meio-fio, asfalto,
# linha), para os encontros não se cortarem.

enum Layer { SIDEWALK, CURB, ASPHALT, LINE }

const CURB_WIDTH: float = 0.4
const LINE_WIDTH: float = 0.3
const DASH: float = 3.0

@onready var network: RoadNetwork = $"../RoadNetwork"

var _layers: Array[Node2D] = []
var _nodes := {} # id do segmento -> um nó por camada


func _ready() -> void:
	for layer in Layer.size():
		_layers.append(Node2D.new())
		add_child(_layers[layer])
	network.segment_added.connect(_add)
	network.segment_removed.connect(_remove)


func _add(id: int) -> void:
	var parts: Array[Node2D] = []
	for layer in Layer.size():
		var node := Node2D.new()
		node.draw.connect(_draw_part.bind(node, id, layer))
		_layers[layer].add_child(node)
		parts.append(node)
	_nodes[id] = parts
	_redraw_lines()


func _remove(id: int) -> void:
	for node in _nodes.get(id, []):
		node.queue_free()
	_nodes.erase(id)
	_redraw_lines()


# A linha central para antes dos cruzamentos, que mudam quando a rede muda.
func _redraw_lines() -> void:
	for parts in _nodes.values():
		parts[Layer.LINE].queue_redraw()


func _draw_part(node: Node2D, id: int, layer: int) -> void:
	if not network.segments.has(id):
		return
	var segment: Dictionary = network.segments[id]
	var type: RoadType = segment.type
	var points: PackedVector2Array = segment.points
	match layer:
		Layer.SIDEWALK:
			_band(node, points, type.total_width(), type.sidewalk_color)
		Layer.CURB:
			_band(node, points, type.asphalt_width + CURB_WIDTH * 2.0, type.curb_color)
		Layer.ASPHALT:
			_band(node, points, type.asphalt_width, type.asphalt_color)
		Layer.LINE:
			_center_line(node, segment)


func _band(node: Node2D, points: PackedVector2Array, width: float, color: Color) -> void:
	node.draw_polyline(points, color, width, true)
	node.draw_circle(points[0], width / 2.0, color)
	node.draw_circle(points[points.size() - 1], width / 2.0, color)


# Tracejado ao longo da curva, recuado onde três ou mais trechos se encontram.
func _center_line(node: Node2D, segment: Dictionary) -> void:
	var points: PackedVector2Array = segment.points
	var type: RoadType = segment.type
	var length := 0.0
	for i in points.size() - 1:
		length += points[i].distance_to(points[i + 1])
	var from := type.total_width() / 2.0 if network.nodes[segment.a].segments.size() > 2 else 0.0
	var to := length - (type.total_width() / 2.0 if network.nodes[segment.b].segments.size() > 2 else 0.0)
	var walked := 0.0
	for i in points.size() - 1:
		var step := points[i].distance_to(points[i + 1])
		var dash := floorf(walked / (DASH * 2.0)) * DASH * 2.0
		while dash < walked + step:
			var low := maxf(dash, maxf(from, walked))
			var high := minf(dash + DASH, minf(to, walked + step))
			if high > low:
				node.draw_line(points[i].lerp(points[i + 1], (low - walked) / step),
					points[i].lerp(points[i + 1], (high - walked) / step), type.line_color, LINE_WIDTH, true)
			dash += DASH * 2.0
		walked += step
