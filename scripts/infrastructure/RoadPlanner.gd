class_name RoadPlanner

# Decide se uma via pode ser construída e como. Só lê a rede.

const MIN_ANGLE: float = PI / 6.0 # 30 graus
const CHECK_SPACING: float = 4.0
# Vias de acesso saem e entram quase paralelas.
const RAMP_ANGLE: float = PI / 15.0 # 12 graus
const RAMP_MIN_ANGLE: float = PI / 22.5 # 8 graus
# Abaixo disto de um nó, a via não é dividida: o cruzamento vai para o nó.
const NODE_REACH: float = RoadNetwork.MIN_LENGTH + 0.5


# Via com um único ponto de controle (reta quando ele está no meio).
static func plan(net: RoadNetwork, start: Vector2, control: Vector2, end: Vector2,
		type: RoadType, radius: float = 0.0) -> RoadPlan:
	return plan_cubic(net, start, start.lerp(control, 2.0 / 3.0), end.lerp(control, 2.0 / 3.0),
		end, type, radius)


static func plan_cubic(net: RoadNetwork, start: Vector2, c1: Vector2, c2: Vector2, end: Vector2,
		type: RoadType, radius: float = 0.0, ramp: bool = false) -> RoadPlan:
	var result := RoadPlan.new()
	result.type = type
	result.ramp = ramp
	var straight := RoadGeometry.is_straight(start, c1, c2, end)
	# Pontas que parecem encostar (uma via de distância) são ligadas.
	var reach := maxf(radius, type.total_width())
	var first := _anchor(net, start, reach)
	var last := _anchor(net, end, reach)
	if straight:
		var controls := RoadGeometry.straight_controls(first.position, last.position)
		c1 = controls[0]
		c2 = controls[1]
	result.points = [first, last]
	result.curves = [{"a": 0, "c1": c1, "c2": c2, "b": 1, "type": type}]

	if first.position.distance_to(last.position) < RoadNetwork.MIN_LENGTH:
		result.errors.append("via curta demais")
		return result
	if _check_same(net, result):
		return result
	if not straight:
		if RoadGeometry.min_radius(first.position, c1, c2, last.position) < type.min_radius:
			result.errors.append("curva fechada demais")
			return result
		var path := result.polyline(result.curves[0])
		if _crosses_itself(path):
			result.errors.append("a curva cruza a si mesma")
			return result

	_split_at_crossings(net, result, straight)
	if result.ok():
		_check_splits(net, result)
	if result.ok():
		_check_crossings(net, result)
	if result.ok():
		_check_angles(net, result)
	if result.ok():
		_check_overlap(net, result)
	return result


static func _crosses_itself(path: PackedVector2Array) -> bool:
	for i in path.size() - 1:
		for j in range(i + 2, path.size() - 1):
			if RoadGeometry.segment_hit(path[i], path[i + 1], path[j], path[j + 1]) != null:
				return true
	return false


# Ponta presa a um nó, ao meio de uma via ou solta.
static func _anchor(net: RoadNetwork, position: Vector2, radius: float) -> Dictionary:
	var anchor := net.snap(position, radius)
	if anchor.segment >= 0:
		var segment: Dictionary = net.segments[anchor.segment]
		for node in [segment.a, segment.b]:
			if anchor.position.distance_to(net.nodes[node].position) < NODE_REACH:
				return {"position": net.nodes[node].position, "node": node, "segment": -1, "t": 0.0}
	return anchor


# Pedido igual a uma via existente: troca o tipo ou recusa.
static func _check_same(net: RoadNetwork, result: RoadPlan) -> bool:
	var a: Dictionary = result.points[0]
	var b: Dictionary = result.points[1]
	if a.node < 0 or b.node < 0:
		return false
	var points := result.polyline(result.curves[0])
	var curve: Dictionary = result.curves[0]
	var middle := RoadGeometry.point_at(a.position, curve.c1, curve.c2, b.position, 0.5)
	for id in net.nodes[a.node].segments:
		var segment: Dictionary = net.segments[id]
		if segment.a != b.node and segment.b != b.node:
			continue
		if RoadGeometry.closest(segment.points, middle).distance > 2.0 \
				or absf(RoadGeometry.length(points) - RoadGeometry.length(segment.points)) > 4.0:
			continue
		result.curves.clear()
		if segment.type == result.type:
			result.errors.append("já existe uma via aqui")
		else:
			result.retype = id
			_check_overlap_of(net, result, segment.points, [a, b], id)
		return true
	return false


# Acrescenta um nó em cada cruzamento ou passagem rente a um nó.
static func _split_at_crossings(net: RoadNetwork, result: RoadPlan, straight: bool) -> void:
	var a: Vector2 = result.points[0].position
	var b: Vector2 = result.points[1].position
	var c1: Vector2 = result.curves[0].c1
	var c2: Vector2 = result.curves[0].c2
	var path := RoadGeometry.curve_points(a, c1, c2, b, CHECK_SPACING)
	var hits: Array[Dictionary] = [] # {t na via nova, point}

	for id in net.nodes:
		var position: Vector2 = net.nodes[id].position
		var near := RoadGeometry.closest(path, position)
		if near.distance < result.type.total_width() / 2.0 \
				and position.distance_to(a) >= RoadNetwork.MIN_LENGTH \
				and position.distance_to(b) >= RoadNetwork.MIN_LENGTH:
			if not straight and near.distance > 0.5:
				result.errors.append("a curva passa rente a um cruzamento")
				return
			hits.append({"t": near.t, "point": {"position": position, "node": id, "segment": -1, "t": 0.0}})

	for id in net.segments:
		var segment: Dictionary = net.segments[id]
		for hit in RoadGeometry.intersections(path, segment.points):
			# Toques nas próprias pontas já são junções.
			if hit.point.distance_to(a) < 0.5 or hit.point.distance_to(b) < 0.5:
				continue
			var half := maxf(maxf(result.type.total_width(), segment.type.total_width()) / 2.0, NODE_REACH)
			# Só dispensa o cruzamento se a via cruzada também chega àquele nó.
			var through := func(h): return (h.point.node == segment.a or h.point.node == segment.b) \
				and h.point.position.distance_to(hit.point) <= half
			if hits.any(through):
				continue
			var node := -1
			for candidate in [segment.a, segment.b]:
				if net.nodes[candidate].position.distance_to(hit.point) <= half:
					node = candidate
			if node >= 0:
				# Se o nó é uma das pontas da via nova, o trecho ficaria minúsculo.
				if node == result.points[0].node or node == result.points[1].node:
					continue
				if not straight:
					result.errors.append("a curva passa rente a um cruzamento")
					return
				hits.append({"t": hit.tp, "point": {"position": net.nodes[node].position,
					"node": node, "segment": -1, "t": 0.0}})
			else:
				hits.append({"t": hit.tp, "point": {"position": hit.point,
					"node": -1, "segment": id, "t": hit.tq}})

	hits.sort_custom(func(x, y): return x.t < y.t)
	result.curves.clear()
	var previous := 0
	var previous_t := 0.0
	for i in hits.size() + 1:
		var t := 1.0
		var index := 1
		if i < hits.size():
			t = hits[i].t
			index = result.points.size()
			result.points.append(hits[i].point)
		var from: Vector2 = result.points[previous].position
		var to: Vector2 = result.points[index].position
		if from.distance_to(to) < RoadNetwork.MIN_LENGTH:
			result.errors.append("cruzamento perto demais de outro ou da ponta")
		var controls := RoadGeometry.straight_controls(from, to) if straight \
			else RoadGeometry.sub_controls(a, c1, c2, b, previous_t, t)
		result.curves.append({"a": previous, "c1": controls[0], "c2": controls[1], "b": index,
			"type": result.type})
		previous = index
		previous_t = t
	# A ponta final fica por último, como start() e end() esperam.
	var last: Dictionary = result.points[1]
	result.points.remove_at(1)
	result.points.append(last)
	for curve in result.curves:
		for key in ["a", "b"]:
			if curve[key] == 1:
				curve[key] = result.points.size() - 1
			elif curve[key] > 1:
				curve[key] -= 1


# Divisões no mesmo segmento também precisam de distância entre si.
static func _check_splits(net: RoadNetwork, result: RoadPlan) -> void:
	for i in result.points.size():
		var p: Dictionary = result.points[i]
		if p.segment < 0:
			continue
		for j in range(i + 1, result.points.size()):
			var q: Dictionary = result.points[j]
			if q.segment == p.segment and p.position.distance_to(q.position) < NODE_REACH:
				result.errors.append("cruzamentos perto demais")
				return


# Garantia final: os trechos, já encaixados, só tocam outras vias nas junções.
static func _check_crossings(net: RoadNetwork, result: RoadPlan) -> void:
	for curve in result.curves:
		var points := result.polyline(curve)
		for id in net.segments:
			for hit in RoadGeometry.intersections(points, net.segments[id].points):
				if not result.points.any(func(p): return p.position.distance_to(hit.point) < 1.0):
					result.errors.append("cruzamento sem como ligar")
					return


# Direções das vias que já saem de um ponto.
static func _existing_directions(net: RoadNetwork, point: Dictionary) -> Array[Vector2]:
	var directions: Array[Vector2] = []
	if point.node >= 0:
		for id in net.nodes[point.node].segments:
			var segment: Dictionary = net.segments[id]
			var points: PackedVector2Array = segment.points
			var from_a: bool = segment.a == point.node
			directions.append((points[1] - points[0] if from_a else points[-2] - points[-1]).normalized())
	elif point.segment >= 0:
		var segment: Dictionary = net.segments[point.segment]
		var start: Vector2 = net.nodes[segment.a].position
		var end: Vector2 = net.nodes[segment.b].position
		var along := RoadGeometry.direction_at(start, segment.c1, segment.c2, end, point.t)
		directions.append_array([along, -along])
	return directions


static func _check_angles(net: RoadNetwork, result: RoadPlan) -> void:
	for i in result.points.size():
		var directions := _existing_directions(net, result.points[i])
		for curve in result.curves:
			var points := result.polyline(curve)
			var added: Array[Vector2] = []
			if curve.a == i:
				added.append((points[1] - points[0]).normalized())
			if curve.b == i:
				added.append((points[-2] - points[-1]).normalized())
			for direction in added:
				if directions.any(func(d): return absf(d.angle_to(direction)) < (RAMP_MIN_ANGLE if result.ramp else MIN_ANGLE) - 0.001):
					result.errors.append("ângulo menor que %d°" % (8 if result.ramp else 30))
					return
				directions.append(direction)


static func _check_overlap(net: RoadNetwork, result: RoadPlan) -> void:
	for curve in result.curves:
		var points := RoadGeometry.curve_points(result.points[curve.a].position, curve.c1, curve.c2,
			result.points[curve.b].position, CHECK_SPACING)
		_check_overlap_of(net, result, points, result.points, -1)
		if not result.ok():
			return


# A via não pode correr colada em outra, a não ser perto de uma junção das duas.
static func _check_overlap_of(net: RoadNetwork, result: RoadPlan, path: PackedVector2Array,
		junctions: Array, skip: int) -> void:
	var samples := path.duplicate()
	for i in path.size() - 1:
		samples.append(path[i].lerp(path[i + 1], 0.5))
	var bounds := Rect2(path[0], Vector2.ZERO)
	for p in path:
		bounds = bounds.expand(p)
	for id in net.segments:
		if id == skip:
			continue
		var segment: Dictionary = net.segments[id]
		var limit: float = (result.type.total_width() + segment.type.total_width()) / 2.0 - 0.5
		var box := Rect2(segment.points[0], Vector2.ZERO)
		for p in segment.points:
			box = box.expand(p)
		if not box.grow(limit).intersects(bounds.grow(0.1)):
			continue
		if result.ramp:
			_check_divergence(result, path, segment.points, limit, junctions)
			if not result.ok():
				return
			continue
		var shared := limit * 2.0 + 4.0
		for sample in samples:
			if RoadGeometry.closest(segment.points, sample).distance >= limit:
				continue
			if not junctions.any(func(j): return (j.node >= 0 or j.segment >= 0) \
					and sample.distance_to(j.position) <= shared):
				result.errors.append("muito perto de outra via")
				return


# Um acesso só pode correr colado na via a partir das próprias junções, e tem
# de se separar dela por completo, qualquer que seja o tamanho.
static func _check_divergence(result: RoadPlan, path: PackedVector2Array,
		other: PackedVector2Array, limit: float, junctions: Array) -> void:
	var close: Array[bool] = []
	for point in path:
		close.append(RoadGeometry.closest(other, point).distance < limit)
	var joined := func(point: Vector2) -> bool:
		return junctions.any(func(j): return (j.node >= 0 or j.segment >= 0) \
			and point.distance_to(j.position) < limit)
	var first := 0
	var last := path.size() - 1
	if joined.call(path[0]):
		while first <= last and close[first]:
			first += 1
	if joined.call(path[-1]):
		while last >= first and close[last]:
			last -= 1
	if first > last:
		result.errors.append("acesso curto demais: não se separa da via")
		return
	for i in range(first, last + 1):
		if close[i]:
			result.errors.append("muito perto de outra via")
			return
