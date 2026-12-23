class_name RoadNetwork
extends Node

# Dados das vias: nós e segmentos curvos (Bézier quadrática), em coordenadas
# do mundo. Não sabe nada sobre desenho.

const SAMPLE_LENGTH: float = 16.0
const MIN_LENGTH: float = 32.0

signal segment_added(id: int)
signal segment_removed(id: int)

var nodes := {} # id -> {position: Vector2, segments: Array[int]}
var segments := {} # id -> {a: int, b: int, control: Vector2, points: PackedVector2Array}
var _next_id := 1


static func curve_points(start: Vector2, control: Vector2, end: Vector2) -> PackedVector2Array:
	var steps := maxi(1, ceili((start.distance_to(control) + control.distance_to(end)) / SAMPLE_LENGTH))
	var points := PackedVector2Array()
	for i in steps + 1:
		var t := float(i) / steps
		points.append(start.lerp(control, t).lerp(control.lerp(end, t), t))
	return points


# Nó mais próximo dentro do raio, ou -1.
func find_node(position: Vector2, radius: float) -> int:
	var best := -1
	var best_distance := radius
	for id in nodes:
		var distance: float = position.distance_to(nodes[id].position)
		if distance <= best_distance:
			best = id
			best_distance = distance
	return best


func find_segment(position: Vector2, radius: float) -> int:
	var best := -1
	var best_distance := radius
	for id in segments:
		var points: PackedVector2Array = segments[id].points
		for i in points.size() - 1:
			var closest := Geometry2D.get_closest_point_to_segment(position, points[i], points[i + 1])
			var distance := position.distance_to(closest)
			if distance <= best_distance:
				best = id
				best_distance = distance
	return best


# Cria uma via. Pontas a menos de `snap` de um nó usam esse nó.
# Devolve o id do segmento, ou -1 se a via for curta demais ou repetida.
func add_road(start: Vector2, control: Vector2, end: Vector2, snap: float = 0.0) -> int:
	var a := find_node(start, snap)
	var b := find_node(end, snap)
	if a >= 0:
		start = nodes[a].position
	if b >= 0:
		end = nodes[b].position
	if start.distance_to(end) < MIN_LENGTH or (a >= 0 and a == b):
		return -1
	var points := curve_points(start, control, end)
	if a >= 0 and b >= 0:
		var middle := start * 0.25 + control * 0.5 + end * 0.25
		for id in nodes[a].segments:
			var other: Dictionary = segments[id]
			if other.a == b or other.b == b:
				var other_middle: Vector2 = nodes[other.a].position * 0.25 + other.control * 0.5 + nodes[other.b].position * 0.25
				if middle.distance_to(other_middle) < MIN_LENGTH:
					return -1
	if a < 0:
		a = _add_node(start)
	if b < 0:
		b = _add_node(end)
	var segment_id := _take_id()
	segments[segment_id] = {"a": a, "b": b, "control": control, "points": points}
	nodes[a].segments.append(segment_id)
	nodes[b].segments.append(segment_id)
	segment_added.emit(segment_id)
	return segment_id


# Remove o segmento e os nós que ficarem soltos.
func remove_segment(id: int) -> void:
	if not segments.has(id):
		return
	var segment: Dictionary = segments[id]
	segments.erase(id)
	for node_id in [segment.a, segment.b]:
		nodes[node_id].segments.erase(id)
		if nodes[node_id].segments.is_empty():
			nodes.erase(node_id)
	segment_removed.emit(id)


func _add_node(position: Vector2) -> int:
	var id := _take_id()
	nodes[id] = {"position": position, "segments": []}
	return id


func _take_id() -> int:
	_next_id += 1
	return _next_id - 1
