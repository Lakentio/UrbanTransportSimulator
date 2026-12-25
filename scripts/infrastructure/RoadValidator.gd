class_name RoadValidator

# Confere as regras que a rede de vias sempre deve respeitar.


static func validate(net: RoadNetwork) -> PackedStringArray:
	var errors := PackedStringArray()
	for id in net.nodes:
		if net.nodes[id].segments.is_empty():
			errors.append("nó isolado %d" % id)
	var ids := net.segments.keys()
	for i in ids.size():
		var s: Dictionary = net.segments[ids[i]]
		if not net.nodes.has(s.a) or not net.nodes.has(s.b) or s.a == s.b:
			errors.append("segmento %d com nós inválidos" % ids[i])
			continue
		var length := 0.0
		for k in s.points.size() - 1:
			length += s.points[k].distance_to(s.points[k + 1])
		if length < RoadNetwork.MIN_LENGTH - 0.1:
			errors.append("segmento %d curto demais" % ids[i])
		for j in range(i + 1, ids.size()):
			var o: Dictionary = net.segments[ids[j]]
			var shared: Array[Vector2] = []
			for n in [s.a, s.b]:
				if n == o.a or n == o.b:
					shared.append(net.nodes[n].position)
			if _crosses(s.points, o.points, shared):
				errors.append("cruzamento sem nó: %d x %d" % [ids[i], ids[j]])
			if _covers(s.points, o.points) or _covers(o.points, s.points):
				errors.append("sobreposição: %d x %d" % [ids[i], ids[j]])
	return errors


static func _crosses(p: PackedVector2Array, q: PackedVector2Array, shared: Array[Vector2]) -> bool:
	for i in p.size() - 1:
		for j in q.size() - 1:
			var hit = Geometry2D.segment_intersects_segment(p[i], p[i + 1], q[j], q[j + 1])
			if hit != null and not shared.any(func(n): return n.distance_to(hit) < 0.5):
				return true
	return false


# O meio de uma via está em cima da outra (pega trechos colineares).
static func _covers(p: PackedVector2Array, q: PackedVector2Array) -> bool:
	var middle := p[p.size() / 2] if p.size() % 2 == 1 else p[p.size() / 2 - 1].lerp(p[p.size() / 2], 0.5)
	for j in q.size() - 1:
		if middle.distance_to(Geometry2D.get_closest_point_to_segment(middle, q[j], q[j + 1])) < 0.5:
			return true
	return false
