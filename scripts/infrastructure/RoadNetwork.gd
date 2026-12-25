class_name RoadNetwork
extends Node

# Dados das vias: nós e segmentos curvos (Bézier quadrática), em coordenadas
# do mundo. Não sabe nada sobre desenho.

const SAMPLE_LENGTH: float = 8.0
const MIN_LENGTH: float = 12.0
const LOCAL: RoadType = preload("res://resources/roads/local.tres")
const COLLECTOR: RoadType = preload("res://resources/roads/collector.tres")
const AVENUE: RoadType = preload("res://resources/roads/avenue.tres")

signal segment_added(id: int)
signal segment_removed(id: int)

var nodes := {} # id -> {position: Vector2, segments: Array[int]}
var segments := {} # id -> {a: int, b: int, control: Vector2, points: PackedVector2Array, type: RoadType}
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


static func point_at(start: Vector2, control: Vector2, end: Vector2, t: float) -> Vector2:
	return start.lerp(control, t).lerp(control.lerp(end, t), t)


# Onde uma ponta nova se prenderia: num nó, no meio de uma via ou em lugar livre.
func snap(position: Vector2, radius: float) -> Dictionary:
	var node := find_node(position, radius)
	if node >= 0:
		return {"position": nodes[node].position, "node": node, "segment": -1, "t": 0.0}
	var id := find_segment(position, radius)
	if id >= 0:
		var points: PackedVector2Array = segments[id].points
		var best := {}
		var best_distance := INF
		for i in points.size() - 1:
			var closest := Geometry2D.get_closest_point_to_segment(position, points[i], points[i + 1])
			var distance := position.distance_to(closest)
			if distance < best_distance:
				best_distance = distance
				var fraction := points[i].distance_to(closest) / points[i].distance_to(points[i + 1])
				best = {"position": closest, "node": -1, "segment": id, "t": (i + fraction) / (points.size() - 1)}
		return best
	return {"position": position, "node": -1, "segment": -1, "t": 0.0}


# Direções em que uma via pode sair de um ponto sem fazer "quina": o
# prolongamento das vias de um nó, ou a perpendicular no meio de uma via.
func exit_directions(anchor: Dictionary) -> Array[Vector2]:
	var directions: Array[Vector2] = []
	if anchor.node >= 0 and nodes.has(anchor.node):
		for id in nodes[anchor.node].segments:
			var points: PackedVector2Array = segments[id].points
			if segments[id].a == anchor.node:
				directions.append((points[0] - points[1]).normalized())
			else:
				directions.append((points[points.size() - 1] - points[points.size() - 2]).normalized())
	elif anchor.segment >= 0 and segments.has(anchor.segment):
		var segment: Dictionary = segments[anchor.segment]
		var start: Vector2 = nodes[segment.a].position
		var end: Vector2 = nodes[segment.b].position
		var along: Vector2 = (segment.control - start).lerp(end - segment.control, anchor.t).normalized()
		directions.assign([along.orthogonal(), -along.orthogonal()])
	return directions


# Cria uma via, dividindo as que ela tocar ou cruzar.
# Devolve os segmentos criados (vazio se for curta demais ou repetida).
func add_road(start: Vector2, control: Vector2, end: Vector2, radius: float = 0.0,
		type: RoadType = LOCAL) -> Array[int]:
	var created: Array[int] = []
	var first := snap(start, radius)
	var last := snap(end, radius)
	if first.position.distance_to(last.position) < MIN_LENGTH:
		return created
	# Uma reta continua reta mesmo que uma ponta seja puxada para um nó.
	var straight := control.distance_to((start + end) / 2.0) < 0.5
	var a := _anchor_node(first)
	# A divisão acima pode ter trocado o segmento sob a outra ponta.
	var b := _anchor_node(snap(last.position, maxf(radius, 1.0)))
	_connect(a, control, b, created, 0, straight, type)
	for id in [a, b]:
		if nodes.has(id) and nodes[id].segments.is_empty():
			nodes.erase(id)
	return created


func _anchor_node(anchor: Dictionary) -> int:
	if anchor.node >= 0:
		return anchor.node
	if anchor.segment >= 0:
		return split_segment(anchor.segment, anchor.t)
	return _add_node(anchor.position)


# Liga dois nós, parando no primeiro cruzamento e continuando dali.
func _connect(a: int, control: Vector2, b: int, created: Array[int], depth: int,
		straight: bool, type: RoadType) -> void:
	if a == b:
		return
	var start: Vector2 = nodes[a].position
	var end: Vector2 = nodes[b].position
	if straight:
		control = (start + end) / 2.0
	var hit := _first_crossing(curve_points(start, control, end)) if depth < 32 else {}
	if not hit.is_empty():
		var middle_node := split_segment(hit.segment, hit.segment_t)
		if middle_node != a and middle_node != b:
			# Controles das duas metades (divisão de De Casteljau).
			_connect(a, start.lerp(control, hit.t), middle_node, created, depth + 1, straight, type)
			_connect(middle_node, control.lerp(end, hit.t), b, created, depth + 1, straight, type)
			return
	var middle := point_at(start, control, end, 0.5)
	for id in nodes[a].segments:
		var other: Dictionary = segments[id]
		if (other.a == b or other.b == b) and middle.distance_to(point_at(
				nodes[other.a].position, other.control, nodes[other.b].position, 0.5)) < MIN_LENGTH:
			return
	created.append(_add_segment(a, control, b, type))


# Primeiro cruzamento ao longo de `points`, longe das duas pontas.
func _first_crossing(points: PackedVector2Array) -> Dictionary:
	var best := {}
	var start := points[0]
	var end := points[points.size() - 1]
	for i in points.size() - 1:
		var box := Rect2(points[i], Vector2.ZERO).expand(points[i + 1]).grow(1.0)
		for id in segments:
			var other: PackedVector2Array = segments[id].points
			for j in other.size() - 1:
				if not box.intersects(Rect2(other[j], Vector2.ZERO).expand(other[j + 1]).grow(1.0)):
					continue
				var point = Geometry2D.segment_intersects_segment(points[i], points[i + 1], other[j], other[j + 1])
				if point == null or point.distance_to(start) < MIN_LENGTH or point.distance_to(end) < MIN_LENGTH:
					continue
				var t := (i + points[i].distance_to(point) / points[i].distance_to(points[i + 1])) / (points.size() - 1)
				if best.is_empty() or t < best.t:
					best = {"t": t, "segment": id,
						"segment_t": (j + other[j].distance_to(point) / other[j].distance_to(other[j + 1])) / (other.size() - 1)}
		if not best.is_empty():
			return best
	return best


# Divide um segmento em dois sem mudar o desenho. Perto de uma ponta, devolve o nó dela.
func split_segment(id: int, t: float) -> int:
	var segment: Dictionary = segments[id]
	var start: Vector2 = nodes[segment.a].position
	var end: Vector2 = nodes[segment.b].position
	var point := point_at(start, segment.control, end, t)
	if point.distance_to(start) < MIN_LENGTH:
		return segment.a
	if point.distance_to(end) < MIN_LENGTH:
		return segment.b
	var middle := _add_node(point)
	segments.erase(id)
	nodes[segment.a].segments.erase(id)
	nodes[segment.b].segments.erase(id)
	segment_removed.emit(id)
	_add_segment(segment.a, start.lerp(segment.control, t), middle, segment.type)
	_add_segment(middle, segment.control.lerp(end, t), segment.b, segment.type)
	return middle


func _add_segment(a: int, control: Vector2, b: int, type: RoadType) -> int:
	var id := _take_id()
	segments[id] = {"a": a, "b": b, "control": control, "type": type,
		"points": curve_points(nodes[a].position, control, nodes[b].position)}
	nodes[a].segments.append(id)
	nodes[b].segments.append(id)
	segment_added.emit(id)
	return id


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
