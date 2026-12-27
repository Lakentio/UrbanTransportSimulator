class_name JunctionBuilder

# Geometria dos encontros de vias: quanto cada via recua do nó e o polígono
# (com esquinas arredondadas) que preenche o miolo. Só lê a rede.

const FILLET: float = 4.0 # folga da esquina, em metros
const CURVE_STEPS: int = 10
# Vias quase alinhadas não formam esquina: as bordas só se cruzam ao acaso.
const STRAIGHT: float = PI - 0.15


# {segments, setbacks: {id: metros}}, ou {} se o nó não precisa de miolo
# (ponta solta ou continuação reta de mesma largura).
static func build(net: RoadNetwork, node: int) -> Dictionary:
	var ids: Array = net.nodes[node].segments.duplicate()
	if ids.size() < 2:
		return {}
	ids.sort_custom(func(x, y):
		return _sample(net, x, node, 0.0)[1].angle() < _sample(net, y, node, 0.0)[1].angle())

	var setbacks := {}
	var narrow := INF
	var wide := 0.0
	for id in ids:
		setbacks[id] = 0.0
		var half: float = net.segments[id].type.total_width() / 2.0
		narrow = minf(narrow, half)
		wide = maxf(wide, half)

	var center: Vector2 = net.nodes[node].position
	for i in ids.size():
		var a: int = ids[i]
		var b: int = ids[(i + 1) % ids.size()]
		var da: Vector2 = _sample(net, a, node, 0.0)[1]
		var db: Vector2 = _sample(net, b, node, 0.0)[1]
		if absf(da.angle_to(db)) > STRAIGHT:
			continue
		var corner = Geometry2D.line_intersects_line(
			center + da.orthogonal() * -net.segments[a].type.total_width() / 2.0, da,
			center + db.orthogonal() * net.segments[b].type.total_width() / 2.0, db)
		if corner == null or corner.distance_to(center) > wide * 12.0:
			continue
		setbacks[a] = maxf(setbacks[a], (corner - center).dot(da) + FILLET)
		setbacks[b] = maxf(setbacks[b], (corner - center).dot(db) + FILLET)

	var needed := false
	for id in ids:
		# Mudança de largura: transição gradual.
		if ids.size() == 2 and wide - narrow > 0.1:
			setbacks[id] = maxf(setbacks[id], (wide - narrow) * 2.0)
		setbacks[id] = minf(setbacks[id], RoadGeometry.length(net.segments[id].points) * 0.45)
		needed = needed or setbacks[id] > 0.0
	if not needed:
		return {}
	return {"segments": ids, "setbacks": setbacks, "ramp": _find_ramp(net, node, ids)}


# Encontro de via de acesso: uma via passa reto e as outras saem quase paralelas.
# {main: [id, id], ramps: [id]}, ou {}.
static func _find_ramp(net: RoadNetwork, node: int, ids: Array) -> Dictionary:
	var directions := {}
	for id in ids:
		directions[id] = _sample(net, id, node, 0.0)[1]
	for a in ids:
		for b in ids:
			if a >= b or absf(directions[a].angle_to(directions[b])) <= STRAIGHT:
				continue
			var ramps: Array = ids.filter(func(c): return c != a and c != b and minf(
				absf(directions[c].angle_to(directions[a])),
				absf(directions[c].angle_to(directions[b]))) < PI / 6.0 - 0.01)
			if not ramps.is_empty():
				return {"main": [a, b], "ramps": ramps}
	return {}


# Amostras do acesso a cada metro, medidas a partir da via principal:
# {along, axis (ponto da principal), normal (para o lado do acesso), distance}.
static func ramp_samples(net: RoadNetwork, node: int, junction: Dictionary, id: int) -> Array:
	var result := []
	var length := RoadGeometry.length(net.segments[id].points)
	var along := 1.0
	while along < length * 0.9:
		var point: Vector2 = _sample(net, id, node, along)[0]
		var best := {}
		for main in junction.ramp.main:
			var near := RoadGeometry.closest(net.segments[main].points, point)
			if best.is_empty() or near.distance < best.distance:
				best = near
		if best.distance > 0.05:
			result.append({"along": along, "axis": best.point,
				"normal": best.point.direction_to(point), "distance": best.distance})
			# Já está bem longe: o resto não interessa.
			if best.distance > 40.0:
				break
		along += 1.0
	return result


# Contorno do miolo para uma camada; `half` devolve a meia largura do tipo.
# Os pontos são relativos ao nó: longe da origem do mundo, a precisão não
# bastaria para triangular o polígono.
static func polygon(net: RoadNetwork, node: int, junction: Dictionary, half: Callable) -> PackedVector2Array:
	var ids: Array = junction.segments
	var center: Vector2 = net.nodes[node].position
	var ends := []
	for id in ids:
		var sample := _sample(net, id, node, junction.setbacks[id])
		var side: Vector2 = sample[1].orthogonal() * -float(half.call(net.segments[id].type))
		var point: Vector2 = sample[0] - center
		ends.append([point - side, point + side, sample[1]])

	var outline := PackedVector2Array()
	for i in ids.size():
		var from: Array = ends[i]
		var to: Array = ends[(i + 1) % ids.size()]
		_append(outline, from[0])
		var start: Vector2 = from[1]
		var end: Vector2 = to[0]
		var corner = Geometry2D.line_intersects_line(start, from[2], end, to[2])
		if corner == null or absf(from[2].angle_to(to[2])) > STRAIGHT \
				or corner.length() > start.length() + end.length():
			corner = (start + end) / 2.0
		for k in CURVE_STEPS + 1:
			_append(outline, RoadGeometry.quadratic_point(start, corner, end, float(k) / CURVE_STEPS))
	if outline.size() > 1 and outline[0].distance_to(outline[-1]) < 0.05:
		outline.remove_at(outline.size() - 1)
	return outline


static func _append(outline: PackedVector2Array, point: Vector2) -> void:
	if outline.is_empty() or outline[-1].distance_to(point) >= 0.05:
		outline.append(point)


# Ponto e direção (para fora do nó) a `distance` metros do nó.
static func _sample(net: RoadNetwork, id: int, node: int, distance: float) -> Array:
	var points: PackedVector2Array = net.segments[id].points.duplicate()
	if net.segments[id].a != node:
		points.reverse()
	var walked := 0.0
	for i in points.size() - 1:
		var step := points[i].distance_to(points[i + 1])
		var direction := points[i].direction_to(points[i + 1])
		if walked + step >= distance:
			return [points[i] + direction * (distance - walked), direction]
		walked += step
	return [points[-1], points[-2].direction_to(points[-1])]
