class_name RoadGeometry

# Funções geométricas puras das vias (Bézier quadrática e polilinhas).


# As vias são Béziers cúbicas: início, c1, c2, fim.
static func point_at(start: Vector2, c1: Vector2, c2: Vector2, end: Vector2, t: float) -> Vector2:
	return start.bezier_interpolate(c1, c2, end, t)


static func direction_at(start: Vector2, c1: Vector2, c2: Vector2, end: Vector2, t: float) -> Vector2:
	var direction := start.bezier_derivative(c1, c2, end, t)
	if direction.length_squared() < 0.000001:
		direction = end - start
	return direction.normalized()


static func curve_points(start: Vector2, c1: Vector2, c2: Vector2, end: Vector2,
		spacing: float = 8.0) -> PackedVector2Array:
	var hull := start.distance_to(c1) + c1.distance_to(c2) + c2.distance_to(end)
	var steps := maxi(1, ceili(hull / spacing))
	var points := PackedVector2Array()
	for i in steps + 1:
		points.append(start.bezier_interpolate(c1, c2, end, float(i) / steps))
	return points


# Controles [c1, c2] do trecho da curva entre t0 e t1.
static func sub_controls(start: Vector2, c1: Vector2, c2: Vector2, end: Vector2,
		t0: float, t1: float) -> Array[Vector2]:
	var step := (t1 - t0) / 3.0
	return [start.bezier_interpolate(c1, c2, end, t0) + start.bezier_derivative(c1, c2, end, t0) * step,
		start.bezier_interpolate(c1, c2, end, t1) - start.bezier_derivative(c1, c2, end, t1) * step]


# Controles de uma reta, com o parâmetro proporcional à distância.
static func straight_controls(start: Vector2, end: Vector2) -> Array[Vector2]:
	return [start.lerp(end, 1.0 / 3.0), start.lerp(end, 2.0 / 3.0)]


static func is_straight(start: Vector2, c1: Vector2, c2: Vector2, end: Vector2) -> bool:
	return [c1, c2].all(func(c): return c.distance_to(
		Geometry2D.get_closest_point_to_segment(c, start, end)) < 0.5)


# Bézier quadrática, usada só nos enfeites (esquinas e faixas nas dobras).
static func quadratic_point(start: Vector2, control: Vector2, end: Vector2, t: float) -> Vector2:
	return start.lerp(control, t).lerp(control.lerp(end, t), t)


static func quadratic_points(start: Vector2, control: Vector2, end: Vector2,
		spacing: float) -> PackedVector2Array:
	var steps := maxi(1, ceili((start.distance_to(control) + control.distance_to(end)) / spacing))
	var points := PackedVector2Array()
	for i in steps + 1:
		points.append(quadratic_point(start, control, end, float(i) / steps))
	return points


static func length(points: PackedVector2Array) -> float:
	var total := 0.0
	for i in points.size() - 1:
		total += points[i].distance_to(points[i + 1])
	return total


static func accumulated_lengths(points: PackedVector2Array) -> PackedFloat32Array:
	var result := PackedFloat32Array([0.0])
	for i in points.size() - 1:
		result.append(result[i] + points[i].distance_to(points[i + 1]))
	return result


# Ponto mais próximo da polilinha: {point, distance, t}.
static func closest(points: PackedVector2Array, position: Vector2) -> Dictionary:
	var best := {"point": points[0], "distance": position.distance_to(points[0]), "t": 0.0}
	for i in points.size() - 1:
		var point := Geometry2D.get_closest_point_to_segment(position, points[i], points[i + 1])
		var distance := position.distance_to(point)
		if distance < best.distance:
			var fraction := points[i].distance_to(point) / maxf(points[i].distance_to(points[i + 1]), 0.000001)
			best = {"point": point, "distance": distance, "t": (i + fraction) / (points.size() - 1)}
	return best


# Interseção de dois segmentos, ou null. Em trechos quase paralelos a função
# da Godot pode devolver um ponto fora deles, por isso ele é conferido.
static func segment_hit(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> Variant:
	var point = Geometry2D.segment_intersects_segment(a, b, c, d)
	if point == null \
			or point.distance_to(Geometry2D.get_closest_point_to_segment(point, a, b)) > 0.05 \
			or point.distance_to(Geometry2D.get_closest_point_to_segment(point, c, d)) > 0.05:
		return null
	return point


# Todos os cruzamentos entre duas polilinhas: {point, tp, tq}, sem filtros
# além de não repetir o mesmo ponto na emenda entre dois trechos.
static func intersections(p: PackedVector2Array, q: PackedVector2Array) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for i in p.size() - 1:
		var box := Rect2(p[i], Vector2.ZERO).expand(p[i + 1]).grow(0.1)
		for j in q.size() - 1:
			if not box.intersects(Rect2(q[j], Vector2.ZERO).expand(q[j + 1]).grow(0.1)):
				continue
			var point = segment_hit(p[i], p[i + 1], q[j], q[j + 1])
			if point == null or found.any(func(f): return f.point.distance_to(point) < 0.1):
				continue
			found.append({"point": point,
				"tp": (i + p[i].distance_to(point) / p[i].distance_to(p[i + 1])) / (p.size() - 1),
				"tq": (j + q[j].distance_to(point) / q[j].distance_to(q[j + 1])) / (q.size() - 1)})
	return found


static func min_radius(a: Vector2, c1: Vector2, c2: Vector2, b: Vector2) -> float:
	var best := INF
	for i in 65:
		var t := i / 64.0
		var first := a.bezier_derivative(c1, c2, b, t)
		var second := 6.0 * (c2 - 2.0 * c1 + a).lerp(b - 2.0 * c2 + c1, t)
		var cross := absf(first.cross(second))
		if cross > 0.000001:
			best = minf(best, pow(first.length(), 3.0) / cross)
	return best
