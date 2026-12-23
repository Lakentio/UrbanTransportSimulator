extends Node2D

# Desenha a rede. Um nó por segmento, para a engine descartar o que está fora
# da tela; as bordas ficam numa camada abaixo para os encontros não se cortarem.

const WIDTH: float = 24.0
const BORDER: float = 5.0
const BORDER_COLOR := Color(0.16, 0.16, 0.17)
const ASPHALT_COLOR := Color(0.62, 0.62, 0.60)

@onready var network: RoadNetwork = $"../RoadNetwork"

var _borders := Node2D.new()
var _surfaces := Node2D.new()
var _nodes := {} # id do segmento -> [borda, pista]


func _ready() -> void:
	add_child(_borders)
	add_child(_surfaces)
	network.segment_added.connect(_add)
	network.segment_removed.connect(_remove)


func _add(id: int) -> void:
	var points: PackedVector2Array = network.segments[id].points
	_nodes[id] = [
		_line(_borders, points, WIDTH + BORDER * 2.0, BORDER_COLOR),
		_line(_surfaces, points, WIDTH, ASPHALT_COLOR),
	]


func _line(parent: Node2D, points: PackedVector2Array, width: float, color: Color) -> Node2D:
	var node := Node2D.new()
	node.draw.connect(func() -> void:
		node.draw_polyline(points, color, width, true)
		node.draw_circle(points[0], width / 2.0, color)
		node.draw_circle(points[points.size() - 1], width / 2.0, color))
	parent.add_child(node)
	return node


func _remove(id: int) -> void:
	for node in _nodes.get(id, []):
		node.queue_free()
	_nodes.erase(id)
