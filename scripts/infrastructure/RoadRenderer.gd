extends Node2D

# Desenha a rede. Um nó por segmento, para a engine descartar o que está fora
# da tela. Cada elemento fica numa camada própria, para os encontros não se
# cortarem. O nível de detalhe depende do zoom (pixels por metro):
# perto, tudo; médio, só calçada e asfalto; longe, um traço por via.

enum Layer { SIDEWALK, CURB, ASPHALT, MARKS }

const FAR_ZOOM: float = 0.6
const DETAIL_ZOOM: float = 1.4
const GORE_WIDTH: float = 3.0 # largura máxima do "bico" pintado
const CURB_WIDTH: float = 0.4
const LINE_WIDTH: float = 0.3
const DASH: float = 3.0
const MEDIAN_COLOR := Color(0.36, 0.50, 0.28)
const WHITE := Color(0.88, 0.88, 0.86)

@onready var network: RoadNetwork = $"../RoadNetwork"

var _layers: Array[Node2D] = []
var _nodes := {} # id do segmento -> um nó por camada
var _zoom := 0.0
var _junctions := {} # id do nó -> ver JunctionBuilder.build
var _junction_nodes: Array[Node2D] = []
var _dirty := false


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
	for node in _junction_nodes:
		node.visible = not far
		for child in node.get_children():
			child.visible = zoom >= DETAIL_ZOOM
	# De longe a largura acompanha o zoom; de perto, só muda ao trocar de nível.
	if far or was_far:
		for parts in _nodes.values():
			for layer in [Layer.SIDEWALK, Layer.CURB, Layer.ASPHALT]:
				parts[layer].queue_redraw()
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
	_mark_dirty()


func _remove(id: int) -> void:
	for node in _nodes.get(id, []):
		node.queue_free()
	_nodes.erase(id)
	_mark_dirty()


# Os encontros antigos deixam de valer na hora: a Godot pode desenhar antes da
# reconstrução, que acontece uma vez, depois de todas as mudanças.
func _mark_dirty() -> void:
	_junctions.clear()
	if not _dirty:
		_dirty = true
		_rebuild_junctions.call_deferred()


func _rebuild_junctions() -> void:
	_dirty = false
	_junctions.clear()
	for node in _junction_nodes:
		node.queue_free()
	_junction_nodes.clear()
	for id in network.nodes:
		var junction := JunctionBuilder.build(network, id)
		if junction.is_empty():
			continue
		_junctions[id] = junction
		for layer in [Layer.SIDEWALK, Layer.CURB, Layer.ASPHALT]:
			var node := Node2D.new()
			node.position = network.nodes[id].position
			node.draw.connect(_draw_junction.bind(node, id, layer))
			node.visible = _zoom <= 0.0 or _zoom >= FAR_ZOOM
			_layers[layer].add_child(node)
			_junction_nodes.append(node)
		if not junction.ramp.is_empty():
			var gore := Node2D.new()
			gore.position = network.nodes[id].position
			gore.draw.connect(_draw_gore.bind(gore, id))
			gore.visible = _zoom <= 0.0 or _zoom >= FAR_ZOOM
			_layers[Layer.MARKS].add_child(gore)
			_junction_nodes.append(gore)
		# Dobra de uma mesma via: as faixas continuam em curva pelo miolo.
		var ids: Array = junction.segments
		if ids.size() == 2 and network.segments[ids[0]].type == network.segments[ids[1]].type:
			var median := Node2D.new()
			median.position = network.nodes[id].position
			median.draw.connect(_draw_bend.bind(median, id, false))
			median.visible = _zoom <= 0.0 or _zoom >= FAR_ZOOM
			_layers[Layer.MARKS].add_child(median)
			_junction_nodes.append(median)
			var lines := Node2D.new()
			lines.draw.connect(_draw_bend.bind(lines, id, true))
			lines.visible = _zoom >= DETAIL_ZOOM
			median.add_child(lines)
	for parts in _nodes.values():
		for part in parts:
			part.queue_redraw()
		for line in parts[Layer.MARKS].get_children():
			line.queue_redraw()


# Boca do acesso: tracejado na borda da via principal e zebrado no bico.
func _draw_gore(node: Node2D, id: int) -> void:
	if not _junctions.has(id) or not network.nodes.has(id):
		return
	var junction: Dictionary = _junctions[id]
	var main: RoadType = network.segments[junction.ramp.main[0]].type
	var edge := main.asphalt_width / 2.0
	var center: Vector2 = network.nodes[id].position
	for ramp in junction.ramp.ramps:
		var half: float = network.segments[ramp].type.asphalt_width / 2.0
		var mouth := PackedVector2Array()
		var outer := PackedVector2Array()
		var inner := PackedVector2Array()
		for sample in JunctionBuilder.ramp_samples(network, id, junction, ramp):
			var gap: float = sample.distance - half # borda interna do acesso
			if gap > edge:
				break
			var point: Vector2 = sample.axis - center + sample.normal * edge
			if gap < edge - GORE_WIDTH:
				if sample.distance > edge - half:
					mouth.append(point)
			else:
				outer.append(point)
				inner.append(sample.axis - center + sample.normal * gap)
		for i in range(0, mouth.size() - 2, 6):
			node.draw_line(mouth[i], mouth[i + 2], WHITE, 0.3, true)
		if outer.size() < 2:
			continue
		node.draw_polyline(outer, WHITE, 0.3, true)
		node.draw_polyline(inner, WHITE, 0.3, true)
		for i in range(0, outer.size() - 3, 3):
			node.draw_line(inner[i], outer[i + 3], WHITE, 0.6, true)


func _draw_bend(node: Node2D, id: int, lines: bool) -> void:
	if not _junctions.has(id) or not network.nodes.has(id):
		return
	var junction: Dictionary = _junctions[id]
	var first: int = junction.segments[0]
	var second: int = junction.segments[1]
	var type: RoadType = network.segments[first].type
	if not lines:
		if type.median_width > 0.0:
			node.draw_polyline(_bend_curve(id, junction, 0.0), MEDIAN_COLOR, type.median_width, true)
		return
	if type.median_width > 0.0:
		var lane := (type.lane_offsets[0] + type.lane_offsets[1]) / 2.0
		for side in [-1.0, 1.0]:
			_line(node, _bend_curve(id, junction, lane * side), WHITE, true)
		return
	_line(node, _bend_curve(id, junction, 0.0), type.line_color, type.parking_width == 0.0)
	if type.parking_width > 0.0:
		for side in [-1.0, 1.0]:
			_line(node, _bend_curve(id, junction, (type.asphalt_width / 2.0 - type.parking_width) * side),
				WHITE, false)


# Curva, relativa ao nó, que une as duas pontas de uma marca a `offset` do eixo.
func _bend_curve(node: int, junction: Dictionary, offset: float) -> PackedVector2Array:
	var center: Vector2 = network.nodes[node].position
	var ends := []
	for i in 2:
		var id: int = junction.segments[i]
		var sample := JunctionBuilder._sample(network, id, node, junction.setbacks[id])
		var direction: Vector2 = sample[1]
		# As direções apontam para fora do nó: de um lado o desvio se inverte.
		var side := direction.orthogonal() * (offset if i == 0 else -offset)
		ends.append([sample[0] - center + side, direction])
	var control = Geometry2D.line_intersects_line(ends[0][0], ends[0][1], ends[1][0], ends[1][1])
	if control == null or control.length() > ends[0][0].length() + ends[1][0].length():
		control = (ends[0][0] + ends[1][0]) / 2.0
	return RoadGeometry.quadratic_points(ends[0][0], control, ends[1][0], 1.0)


func _draw_junction(node: Node2D, id: int, layer: int) -> void:
	if not _junctions.has(id) or not network.nodes.has(id):
		return
	var widest: RoadType = null
	for segment in network.nodes[id].segments:
		var type: RoadType = network.segments[segment].type
		if widest == null or type.total_width() > widest.total_width():
			widest = type
	var half: Callable
	var color: Color
	match layer:
		Layer.SIDEWALK:
			half = func(t: RoadType): return t.total_width() / 2.0
			color = widest.sidewalk_color
		Layer.CURB:
			half = func(t: RoadType): return t.asphalt_width / 2.0 + CURB_WIDTH
			color = widest.curb_color
		_:
			half = func(t: RoadType): return t.asphalt_width / 2.0
			color = widest.asphalt_color
	var outline := JunctionBuilder.polygon(network, id, _junctions[id], half)
	# Em casos muito apertados o contorno pode se cruzar: usa o envoltório.
	if Geometry2D.triangulate_polygon(outline).is_empty():
		outline = Geometry2D.convex_hull(outline)
		outline.remove_at(outline.size() - 1) # o último repete o primeiro
	node.draw_colored_polygon(outline, color)
	outline.append(outline[0])
	node.draw_polyline(outline, color, 0.3, true) # suaviza a borda


func _draw_part(node: Node2D, id: int, layer: int) -> void:
	if not network.segments.has(id):
		return
	var segment: Dictionary = network.segments[id]
	var type: RoadType = segment.type
	var points: PackedVector2Array = segment.points
	var far := _zoom > 0.0 and _zoom < FAR_ZOOM
	var caps := [true, true]
	if layer != Layer.MARKS and not far:
		var from := _setback(segment.a, id)
		var to := _setback(segment.b, id)
		points = _cut(points, from, to)
		# Ponta redonda só em via sem saída; nos encontros o miolo cobre.
		caps = [network.nodes[segment.a].segments.size() == 1, network.nodes[segment.b].segments.size() == 1]
		if points.size() < 2:
			return
	match layer:
		Layer.SIDEWALK:
			if far:
				_band(node, points, maxf(type.asphalt_width, type.far_pixels / _zoom), type.far_color, caps)
			else:
				_band(node, points, type.total_width(), type.sidewalk_color, caps)
		Layer.CURB:
			_band(node, points, type.asphalt_width + CURB_WIDTH * 2.0, type.curb_color, caps)
		Layer.ASPHALT:
			_band(node, points, type.asphalt_width, type.asphalt_color, caps)
		Layer.MARKS:
			var middle := _trimmed(id)
			if type.median_width > 0.0 and middle.size() > 1:
				node.draw_polyline(middle, MEDIAN_COLOR, type.median_width, true)


func _draw_lines(node: Node2D, id: int) -> void:
	if not network.segments.has(id):
		return
	var segment: Dictionary = network.segments[id]
	var type: RoadType = segment.type
	var points := _trimmed(id)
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


func _band(node: Node2D, points: PackedVector2Array, width: float, color: Color, caps: Array) -> void:
	node.draw_polyline(points, color, width, true)
	if caps[0]:
		node.draw_circle(points[0], width / 2.0, color)
	if caps[1]:
		node.draw_circle(points[points.size() - 1], width / 2.0, color)


func _setback(node: int, segment: int) -> float:
	return _junctions[node].setbacks.get(segment, 0.0) if _junctions.has(node) else 0.0


# As marcas param onde começa o miolo do encontro.
func _trimmed(id: int) -> PackedVector2Array:
	var segment: Dictionary = network.segments[id]
	return _cut(segment.points, _mark_setback(segment.a, id), _mark_setback(segment.b, id))


# Numa via de acesso, a principal segue pintada e o acesso só começa a ser
# pintado quando o eixo dele sai do asfalto dela.
func _mark_setback(node: int, id: int) -> float:
	var junction: Dictionary = _junctions.get(node, {})
	if junction.get("ramp", {}).is_empty():
		return _setback(node, id)
	if id in junction.ramp.main:
		return 0.0
	if not id in junction.ramp.ramps:
		return _setback(node, id)
	# Só depois que a borda de dentro do acesso deixa o asfalto da principal.
	var edge: float = (network.segments[junction.ramp.main[0]].type.asphalt_width
		+ network.segments[id].type.asphalt_width) / 2.0
	for sample in JunctionBuilder.ramp_samples(network, node, junction, id):
		if sample.distance >= edge:
			return sample.along
	return _setback(node, id)


# A polilinha sem `from` metros no começo e `end_cut` no fim.
func _cut(points: PackedVector2Array, from: float, end_cut: float) -> PackedVector2Array:
	var to := RoadGeometry.length(points) - end_cut
	var result := PackedVector2Array()
	var walked := 0.0
	for i in points.size() - 1:
		var step := points[i].distance_to(points[i + 1])
		var low := maxf(from, walked)
		var high := minf(to, walked + step)
		if high - low > 0.001:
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
