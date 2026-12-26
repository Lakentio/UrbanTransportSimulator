extends Node2D

# O mouse sempre controla o nó final da via.
# Reta: clique no início e no fim. Curva: clique ponto a ponto, arraste pontos ou
# alças quando quiser e termine com Enter ou clique duplo.
# R reta, C curva, X apaga, G liga/desliga a grade, Shift desliga os encaixes,
# botão direito volta um passo e ESC sai.

enum Mode { NONE, BUILD, DELETE }

const SNAP_PIXELS: float = 16.0
const GUIDE_PIXELS: float = 7.0 # as guias puxam menos que nós e vias
const GUIDE_LENGTH: float = 300.0
const HANDLE_PIXELS: float = 14.0 # área de clique das alças
const GRID_CELL: float = 8.0 # encaixe; o desenho dobra quando fica apertado
const GRID_PIXELS: float = 28.0 # espaçamento mínimo da grade na tela
const ANGLE_STEP: float = PI / 12.0 # 15 graus
const VALID_COLOR := Color(0.25, 0.65, 1.0, 0.7)
const INVALID_COLOR := Color(0.95, 0.25, 0.2, 0.7)
const GUIDE_COLOR := Color(1.0, 1.0, 1.0, 0.6)
const GRID_COLOR := Color(1.0, 1.0, 1.0, 0.16)

@onready var network: RoadNetwork = $"../RoadNetwork"
@onready var marker: Node2D = $"../SelectionMarker"

var mode := Mode.NONE
var road_type: RoadType = RoadNetwork.LOCAL
var grid_enabled := true
var curved := false
var _start := {} # ponta inicial (ver RoadNetwork.snap)
var _draft: PathDraft # curva sendo desenhada
var _drag := {} # {index, side}: side vazio arrasta o ponto
var _mouse := Vector2.ZERO
var _label := Label.new()
var _info := Label.new()


func _ready() -> void:
	z_index = 5
	var layer := CanvasLayer.new()
	_label.position = Vector2(12, 34)
	for label in [_label, _info]:
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 6)
		layer.add_child(label)
	add_child(layer)
	_set_mode(Mode.NONE)


func _set_mode(value: Mode) -> void:
	mode = value
	if mode != Mode.NONE:
		marker.visible = false
	_cancel()
	_update_label()


func _cancel() -> void:
	_start = {}
	_draft = null
	_drag = {}
	_info.text = ""
	queue_redraw()


func _update_label() -> void:
	_label.text = [
		"R: estrada reta  |  C: estrada curva  |  X: apagar  |  1/2/3: %s" % _type_name(),
		"%s (%s)  |  1/2/3: tipo  |  G: grade (%s)  |  Shift: livre  |  ESC: sair" % [
			_type_name(),
			"Curva: clique os pontos, Enter termina" if curved else "Reta: início, fim",
			"ligada" if grid_enabled else "desligada"],
		"Apagando: clique em uma estrada  |  ESC: sair",
	][mode]


func _type_name() -> String:
	return "%s, %d m" % [road_type.display_name, roundi(road_type.total_width())]


func _process(_delta: float) -> void:
	if mode != Mode.NONE:
		queue_redraw() # o zoom e a câmera mudam o encaixe sem mover o mouse


# Tamanho de um pixel da tela em unidades do mundo.
func _pixel() -> float:
	return 1.0 / get_viewport().get_canvas_transform().get_scale().x


# A grade dobra de tamanho quando o zoom a deixaria apertada demais.
func _grid_cell() -> float:
	var cell := GRID_CELL
	while cell / _pixel() < GRID_PIXELS:
		cell *= 2.0
	return cell


# Prolongamentos das pontas soltas: alinhar-se a eles liga as vias em linha reta.
func _guides() -> Array:
	var guides := []
	for id in network.nodes:
		var node: Dictionary = network.nodes[id]
		if node.segments.size() != 1:
			continue
		var anchor := {"node": id, "segment": -1}
		for direction in network.exit_directions(anchor):
			guides.append([node.position, direction])
	return guides


# Onde o ponto sob o mouse vai parar, em ordem de prioridade: nó ou via,
# prolongamento de uma via, grade ou ângulo. `guide` é a origem da guia usada.
func _snap_point(position: Vector2) -> Dictionary:
	if Input.is_key_pressed(KEY_SHIFT):
		return network.snap(position, _pixel() * 4.0)
	var radius := _pixel() * SNAP_PIXELS
	var anchor := network.snap(position, radius)
	if anchor.node >= 0 or anchor.segment >= 0:
		return anchor

	var point := position
	var reach := _pixel() * GUIDE_PIXELS
	var best := reach
	for guide in _guides():
		var origin: Vector2 = guide[0]
		var direction: Vector2 = guide[1]
		var along := (position - origin).dot(direction)
		var closest := origin + direction * along
		if along < radius or along > GUIDE_LENGTH or position.distance_to(closest) > best:
			continue
		best = position.distance_to(closest)
		point = closest
		anchor["guide"] = origin
		# Onde a guia cruza o ângulo encaixado a partir do início.
		if not grid_enabled and not _start.is_empty():
			var snapped := _snap_angle(closest)
			var crossing = Geometry2D.line_intersects_line(
				_start.position, snapped - _start.position, origin, direction)
			if crossing != null and position.distance_to(crossing) < reach:
				point = crossing

	if not anchor.has("guide"):
		if grid_enabled:
			point = position.snappedf(GRID_CELL)
		elif not _start.is_empty() and not curved:
			point = _snap_angle(position)
	anchor.position = point
	return anchor


# Múltiplos de 15 graus, contados a partir da via de onde se sai (ou do eixo x).
func _snap_angle(target: Vector2) -> Vector2:
	var offset: Vector2 = target - _start.position
	var directions := network.exit_directions(_start)
	var base := directions[0].angle() if not directions.is_empty() else 0.0
	var angle := base + snappedf(offset.angle() - base, ANGLE_STEP)
	var direction := Vector2.from_angle(angle)
	return _start.position + direction * offset.dot(direction)


# A reta que seria construída agora. A prévia e o clique usam o mesmo plano.
func _plan() -> RoadPlan:
	var start: Vector2 = _start.position
	var end: Vector2 = _snap_point(_mouse).position
	return RoadPlanner.plan(network, start, (start + end) / 2.0, end, road_type, 1.0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode in [KEY_1, KEY_2, KEY_3]:
			road_type = [RoadNetwork.LOCAL, RoadNetwork.COLLECTOR, RoadNetwork.AVENUE][event.keycode - KEY_1]
			_update_label()
			queue_redraw()
		elif event.keycode == KEY_R:
			_set_mode(Mode.BUILD)
			curved = false
			_update_label()
		elif event.keycode == KEY_C:
			_set_mode(Mode.BUILD)
			curved = true
			_update_label()
		elif event.keycode == KEY_X:
			_set_mode(Mode.DELETE)
		elif event.keycode == KEY_ESCAPE:
			_set_mode(Mode.NONE)
		elif event.keycode == KEY_G and mode == Mode.BUILD:
			grid_enabled = not grid_enabled
			_update_label()
		elif event.keycode in [KEY_ENTER, KEY_KP_ENTER]:
			_confirm()
		return
	if not event is InputEventMouse:
		return
	_mouse = make_input_local(event).position
	if mode == Mode.NONE:
		return
	if event is InputEventMouseMotion and not _drag.is_empty():
		_drag_to(_mouse)
	if not event is InputEventMouseButton:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			if _draft != null:
				_draft.points.pop_back() # desfaz o último ponto
				_drag = {}
				if _draft.points.is_empty():
					_cancel()
			elif not _start.is_empty():
				_cancel()
			else:
				_set_mode(Mode.NONE)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if event.double_click and _draft != null:
				_confirm()
			else:
				_on_click()
		else:
			_drag = {}
	else:
		return # a roda do mouse continua com a câmera
	get_viewport().set_input_as_handled()
	queue_redraw()


func _on_click() -> void:
	if mode == Mode.DELETE:
		network.remove_segment(network.find_segment(_mouse, _pixel() * SNAP_PIXELS))
	elif curved:
		_click_path()
	elif _start.is_empty():
		_start = _snap_point(_mouse)
	else:
		var plan := _plan()
		if not network.apply(plan).is_empty():
			# A próxima via começa onde esta terminou.
			_start = network.snap(plan.end(), 1.0)


func _click_path() -> void:
	if _draft == null:
		_draft = PathDraft.new()
		_draft.add(_snap_point(_mouse))
		return
	_drag = _grab(_mouse)
	if _drag.is_empty():
		_draft.add(_snap_point(_mouse))


# Ponto ou alça sob o cursor.
func _grab(position: Vector2) -> Dictionary:
	var found := {}
	var distance := _pixel() * HANDLE_PIXELS
	# O primeiro ponto fica onde foi preso.
	for i in range(1, _draft.points.size()):
		if position.distance_to(_draft.points[i].position) <= distance:
			distance = position.distance_to(_draft.points[i].position)
			found = {"index": i, "side": ""}
	for handle in _draft.handles(network):
		if position.distance_to(handle.position) < distance:
			distance = position.distance_to(handle.position)
			found = {"index": handle.index, "side": handle.side}
	return found


func _drag_to(position: Vector2) -> void:
	if _drag.side == "":
		var anchor := _snap_point(position)
		var before: Vector2 = _draft.points[_drag.index - 1].position
		if anchor.position.distance_to(before) >= RoadNetwork.MIN_LENGTH:
			_draft.move(_drag.index, anchor)
	else:
		_draft.move_handle(network, _drag.index, _drag.side, position, Input.is_key_pressed(KEY_SHIFT))
	queue_redraw()


# Constrói o que está em linha cheia: os pontos já clicados.
func _confirm() -> void:
	if _draft != null and _draft.build(network, road_type):
		_cancel()


func _draw_draft(pixel: float) -> void:
	var color := VALID_COLOR
	var error := ""
	var length := 0.0
	var radius := INF
	var placed := _draft.points.size()
	# Enquanto há só um ponto, a prévia segue o mouse; depois, o próximo trecho
	# aparece tracejado até ser clicado.
	var hovering := _drag.is_empty() and _grab(_mouse).is_empty()
	var shown := _draft.copy()
	if hovering:
		shown.add(_snap_point(_mouse))
	var built := shown if placed < 2 else _draft

	if built.points.size() >= 2:
		for plan in built.plans(network, road_type):
			if not plan.ok():
				error = plan.errors[0]
		if error != "":
			color = INVALID_COLOR
		for c in built.curves(network):
			var line := RoadGeometry.curve_points(c[0], c[1], c[2], c[3], 4.0)
			draw_polyline(line, color, road_type.total_width(), true)
			length += RoadGeometry.length(line)
			if not RoadGeometry.is_straight(c[0], c[1], c[2], c[3]):
				radius = minf(radius, RoadGeometry.min_radius(c[0], c[1], c[2], c[3]))

	if placed >= 2 and shown.points.size() > placed:
		var c: Array = shown.curves(network)[-1]
		var line := RoadGeometry.curve_points(c[0], c[1], c[2], c[3], 4.0)
		for i in range(0, line.size() - 1, 2):
			draw_line(line[i], line[i + 1], GUIDE_COLOR, pixel * 3.0, true)

	for handle in built.handles(network):
		draw_line(built.points[handle.index].position, handle.position, GUIDE_COLOR, pixel * 1.5, true)
		_dot(handle.position, pixel * 5.0, Color(1.0, 0.8, 0.2))
	for point in _draft.points:
		_dot(point.position, pixel * 6.0, Color.WHITE)

	var details := "%d m" % roundi(length)
	if radius != INF:
		details += " | raio mín. %d m" % roundi(radius)
	if error != "":
		details += "\n" + error
	elif placed >= 2:
		details += "\nEnter ou clique duplo: construir"
	else:
		details += "\nclique para marcar o próximo ponto"
	_info.text = details
	_info.position = get_viewport().get_canvas_transform() * _mouse + Vector2(18, 14)


func _dot(position: Vector2, size: float, color: Color) -> void:
	draw_circle(position, size + _pixel() * 2.0, Color.BLACK)
	draw_circle(position, size, color)


func _draw() -> void:
	_info.text = ""
	var pixel := _pixel()
	if mode == Mode.DELETE:
		var id := network.find_segment(_mouse, pixel * SNAP_PIXELS)
		if id >= 0:
			draw_polyline(network.segments[id].points, INVALID_COLOR, network.segments[id].type.total_width(), true)
		return
	if mode != Mode.BUILD:
		return
	var width := road_type.total_width()
	if grid_enabled:
		_draw_grid(pixel)
	var anchor := _snap_point(_mouse)
	if anchor.has("guide") and _draft == null:
		draw_dashed_line(anchor.guide, anchor.position, GUIDE_COLOR, pixel * 1.5, pixel * 8.0)
	if _draft != null:
		_draw_draft(pixel)
		return
	if _start.is_empty():
		draw_circle(anchor.position, width / 2.0, VALID_COLOR)
		return

	var plan := _plan()
	var color := VALID_COLOR if plan.ok() else INVALID_COLOR
	var length := 0.0
	var lines: Array = plan.curves.map(plan.polyline)
	if plan.retype >= 0:
		lines = [network.segments[plan.retype].points]
	for points in lines:
		draw_polyline(points, color, width, true)
		length += RoadGeometry.length(points)
	draw_circle(plan.start(), width / 2.0, color)
	draw_circle(plan.end(), width / 2.0, color)
	# Onde as vias existentes serão ligadas ou divididas.
	for point in plan.points:
		if point.node >= 0 or point.segment >= 0:
			draw_circle(point.position, pixel * 5.0, GUIDE_COLOR)
	if not plan.ok():
		_info.text = plan.errors[0]
	elif plan.retype >= 0:
		_info.text = "trocar para %s" % road_type.display_name
	else:
		_info.text = "%d m" % roundi(length)
	_info.position = get_viewport().get_canvas_transform() * plan.end() + Vector2(18, 10)


func _draw_grid(pixel: float) -> void:
	var cell := _grid_cell()
	var size := get_viewport_rect().size * pixel
	var center := get_viewport().get_camera_2d().get_screen_center_position()
	var low := ((center - size / 2.0) / cell).floor() * cell
	var high := center + size / 2.0
	for i in int((high.x - low.x) / cell) + 1:
		var x := low.x + i * cell
		draw_line(Vector2(x, low.y), Vector2(x, high.y), GRID_COLOR, pixel)
	for i in int((high.y - low.y) / cell) + 1:
		var y := low.y + i * cell
		draw_line(Vector2(low.x, y), Vector2(high.x, y), GRID_COLOR, pixel)
