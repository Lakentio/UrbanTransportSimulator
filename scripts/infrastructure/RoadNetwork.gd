class_name RoadNetwork
extends Node

# Dados das vias: nós e segmentos curvos (Bézier cúbica), em coordenadas
# do mundo. Não sabe nada sobre desenho.

const SAMPLE_LENGTH: float = 8.0
const MIN_LENGTH: float = 12.0
const LOCAL: RoadType = preload("res://resources/roads/local.tres")
const COLLECTOR: RoadType = preload("res://resources/roads/collector.tres")
const AVENUE: RoadType = preload("res://resources/roads/avenue.tres")
const RAMP: RoadType = preload("res://resources/roads/ramp.tres")

signal segment_added(id: int)
signal segment_removed(id: int)

var nodes := {} # id -> {position: Vector2, segments: Array[int]}
var segments := {} # id -> {a: int, b: int, c1: Vector2, c2: Vector2, points: PackedVector2Array, type: RoadType}
var _next_id := 1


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
		var along := RoadGeometry.direction_at(start, segment.c1, segment.c2, end, anchor.t)
		directions.assign([along.orthogonal(), -along.orthogonal()])
	return directions


# Muda a cada alteração: serve para saber se um plano guardado ainda vale.
var revision := 0


const HISTORY_LIMIT: int = 100

var _undo: Array = [] # estados anteriores a cada ação do jogador
var _redo: Array = []


# Chamado antes de uma ação: tudo o que vier depois é desfeito de uma vez.
func checkpoint() -> void:
	_undo.append(_snapshot())
	if _undo.size() > HISTORY_LIMIT:
		_undo.pop_front()
	_redo.clear()


func undo() -> bool:
	return _step(_undo, _redo)


func redo() -> bool:
	return _step(_redo, _undo)


func _step(from: Array, to: Array) -> bool:
	if from.is_empty():
		return false
	to.append(_snapshot())
	_restore(from.pop_back())
	return true


func _snapshot() -> Dictionary:
	return {"nodes": nodes.duplicate(true), "segments": segments.duplicate(true)}


# Avisa só o que mudou. Os números nunca são reaproveitados, então um segmento
# com o mesmo número só pode ter mudado de tipo.
func _restore(state: Dictionary) -> void:
	var removed := []
	var added := []
	for id in segments:
		if not state.segments.has(id) or state.segments[id].type != segments[id].type:
			removed.append(id)
	for id in state.segments:
		if not segments.has(id) or state.segments[id].type != segments[id].type:
			added.append(id)
	nodes = state.nodes
	segments = state.segments
	revision += 1
	for id in removed:
		segment_removed.emit(id)
	for id in added:
		segment_added.emit(id)


# Cópia solta, para testar construções sem tocar na rede de verdade.
func copy() -> RoadNetwork:
	var other := RoadNetwork.new()
	other.nodes = nodes.duplicate(true)
	other.segments = segments.duplicate(true)
	other._next_id = _next_id
	return other


# Cria uma via, dividindo as que ela tocar ou cruzar.
# Devolve os segmentos criados (vazio se o plano for recusado).
func add_road(start: Vector2, control: Vector2, end: Vector2, radius: float = 0.0,
		type: RoadType = LOCAL) -> Array[int]:
	return apply(RoadPlanner.plan(self, start, control, end, type, radius))


# Aplica um plano montado sobre o estado atual da rede: tudo ou nada.
func apply(plan: RoadPlan) -> Array[int]:
	var created: Array[int] = []
	if not plan.ok():
		return created
	revision += 1
	if plan.retype >= 0:
		segments[plan.retype].type = plan.type
		segment_removed.emit(plan.retype)
		segment_added.emit(plan.retype)
		created.append(plan.retype)
		return created

	var ids: Array[int] = []
	ids.resize(plan.points.size())
	var splits := {} # segmento -> índices dos pontos que o dividem
	for i in plan.points.size():
		var point: Dictionary = plan.points[i]
		if point.node >= 0:
			ids[i] = point.node
		elif point.segment >= 0:
			if not splits.has(point.segment):
				splits[point.segment] = []
			splits[point.segment].append(i)
		else:
			ids[i] = _add_node(point.position)

	for segment in splits:
		var order: Array = splits[segment]
		order.sort_custom(func(x, y): return plan.points[x].t > plan.points[y].t)
		# Do fim para o começo: a primeira metade é reescalada a cada divisão.
		var current: int = segment
		var limit := 1.0
		for i in order:
			var first_half := _next_id + 1
			ids[i] = split_segment(current, plan.points[i].t / limit)
			current = first_half
			limit = plan.points[i].t

	for curve in plan.curves:
		var a := ids[curve.a]
		var b := ids[curve.b]
		var c1: Vector2 = curve.c1
		var c2: Vector2 = curve.c2
		# A divisão pode mover o nó alguns centímetros: retas continuam retas.
		var from: Vector2 = plan.points[curve.a].position
		var to: Vector2 = plan.points[curve.b].position
		if RoadGeometry.is_straight(from, c1, c2, to):
			var controls := RoadGeometry.straight_controls(nodes[a].position, nodes[b].position)
			c1 = controls[0]
			c2 = controls[1]
		created.append(_add_segment(a, c1, c2, b, curve.type))
	return created


# Divide um segmento em dois sem mudar o desenho. Perto de uma ponta, devolve o nó dela.
func split_segment(id: int, t: float) -> int:
	var segment: Dictionary = segments[id]
	var start: Vector2 = nodes[segment.a].position
	var end: Vector2 = nodes[segment.b].position
	var point := RoadGeometry.point_at(start, segment.c1, segment.c2, end, t)
	if point.distance_to(start) < MIN_LENGTH:
		return segment.a
	if point.distance_to(end) < MIN_LENGTH:
		return segment.b
	var middle := _add_node(point)
	segments.erase(id)
	nodes[segment.a].segments.erase(id)
	nodes[segment.b].segments.erase(id)
	segment_removed.emit(id)
	var head := RoadGeometry.sub_controls(start, segment.c1, segment.c2, end, 0.0, t)
	var tail := RoadGeometry.sub_controls(start, segment.c1, segment.c2, end, t, 1.0)
	_add_segment(segment.a, head[0], head[1], middle, segment.type)
	_add_segment(middle, tail[0], tail[1], segment.b, segment.type)
	return middle


func _add_segment(a: int, c1: Vector2, c2: Vector2, b: int, type: RoadType) -> int:
	var id := _take_id()
	segments[id] = {"a": a, "b": b, "c1": c1, "c2": c2, "type": type,
		"points": RoadGeometry.curve_points(nodes[a].position, c1, c2, nodes[b].position)}
	nodes[a].segments.append(id)
	nodes[b].segments.append(id)
	segment_added.emit(id)
	return id


# Remove o segmento e os nós que ficarem soltos.
func remove_segment(id: int) -> void:
	revision += 1
	if not segments.has(id):
		return
	var segment: Dictionary = segments[id]
	segments.erase(id)
	for node_id in [segment.a, segment.b]:
		nodes[node_id].segments.erase(id)
		if nodes[node_id].segments.is_empty():
			nodes.erase(node_id)
	segment_removed.emit(id)
	for node_id in [segment.a, segment.b]:
		_merge_at(node_id)


# Une as duas metades de uma mesma via quando o nó entre elas fica sobrando.
func _merge_at(node: int) -> void:
	if not nodes.has(node) or nodes[node].segments.size() != 2:
		return
	var first: int = nodes[node].segments[0]
	var second: int = nodes[node].segments[1]
	var p: Dictionary = segments[first]
	var q: Dictionary = segments[second]
	var a: int = p.a if p.b == node else p.b
	var b: int = q.a if q.b == node else q.b
	if p.type != q.type or a == b:
		return
	# Cada metade é lida no sentido a -> nó -> b.
	var first_controls: Array = [p.c1, p.c2] if p.b == node else [p.c2, p.c1]
	var second_controls: Array = [q.c1, q.c2] if q.a == node else [q.c2, q.c1]
	var merged = merged_controls(nodes[a].position, first_controls[0], first_controls[1],
		nodes[node].position, second_controls[0], second_controls[1], nodes[b].position)
	if merged == null:
		return
	var type: RoadType = p.type
	for id in [first, second]:
		segments.erase(id)
		for end in [a, b]:
			nodes[end].segments.erase(id)
		segment_removed.emit(id)
	nodes.erase(node)
	_add_segment(a, merged[0], merged[1], b, type)


# Desfaz uma divisão: (a, p1, p2, m) + (m, q1, q2, b) -> [c1, c2], ou null se as
# duas não forem metades da mesma curva.
static func merged_controls(a: Vector2, p1: Vector2, p2: Vector2, m: Vector2,
		q1: Vector2, q2: Vector2, b: Vector2) -> Variant:
	var t := p2.distance_to(m) / p2.distance_to(q1)
	if t <= 0.001 or t >= 0.999 or m.distance_to(p2.lerp(q1, t)) > 0.1:
		return null
	var c1 := a + (p1 - a) / t
	var c2 := b + (q2 - b) / (1.0 - t)
	var middle := c1.lerp(c2, t)
	if p2.distance_to(p1.lerp(middle, t)) > 0.5 or q1.distance_to(middle.lerp(q2, t)) > 0.5:
		return null
	return [c1, c2]


func _add_node(position: Vector2) -> int:
	var id := _take_id()
	nodes[id] = {"position": position, "segments": []}
	return id


func _take_id() -> int:
	_next_id += 1
	return _next_id - 1
