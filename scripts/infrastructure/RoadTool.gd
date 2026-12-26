extends Node2D

# O mouse sempre controla o nó final da via.
# Reta: clique no início e no fim. Curva: clique no início, no ponto da dobra e
# no fim; saindo de uma ponta solta, a dobra é automática.
# R reta, C curva, X apaga, G liga/desliga a grade, Shift desliga os encaixes,
# botão direito volta um passo e ESC sai.

enum Mode { NONE, BUILD, DELETE }

const SNAP_PIXELS: float = 16.0
const GUIDE_PIXELS: float = 7.0 # as guias puxam menos que nós e vias
const GUIDE_LENGTH: float = 300.0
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
var _bend = null # ponto da dobra escolhido com o segundo clique (Vector2)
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
	_bend = null
	_info.text = ""
	queue_redraw()


func _update_label() -> void:
	_label.text = [
		"R: estrada reta  |  C: estrada curva  |  X: apagar  |  1/2/3: %s" % _type_name(),
		"%s (%s)  |  1/2/3: tipo  |  G: grade (%s)  |  Shift: livre  |  ESC: sair" % [
			_type_name(),
			"Curva: início, dobra, fim" if curved else "Reta: início, fim",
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
		elif not _start.is_empty() and (not curved or _choosing_bend()):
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


# Saindo de uma ponta solta, a curva continua a via sem quina.
func _is_dead_end_start() -> bool:
	return _start.node >= 0 and network.nodes[_start.node].segments.size() == 1


# Curva aguardando o clique que define a dobra.
func _choosing_bend() -> bool:
	return curved and _bend == null and not _start.is_empty() and not _is_dead_end_start()


# Controle do arco que sai tangente à via e termina exatamente em `end`.
func _tangent_control(end: Vector2) -> Variant:
	var offset: Vector2 = end - _start.position
	for direction in network.exit_directions(_start):
		var forward := direction.dot(offset)
		if forward > 0.001:
			return _start.position + direction * offset.length_squared() / (2.0 * forward)
	return null


# O que seria construído agora. A prévia e o clique usam o mesmo plano.
func _plan() -> RoadPlan:
	var start: Vector2 = _start.position
	var end: Vector2 = _snap_point(_mouse).position
	var control := (start + end) / 2.0
	var error := ""
	if curved:
		if _bend != null:
			control = _bend
		else:
			var tangent = _tangent_control(end)
			if tangent == null:
				error = "o fim está atrás da ponta"
			else:
				control = tangent
	var plan := RoadPlanner.plan(network, start, control, end, road_type, 1.0)
	if error != "":
		plan.errors.insert(0, error)
	return plan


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
		return
	if not event is InputEventMouse:
		return
	_mouse = make_input_local(event).position
	if mode == Mode.NONE:
		return
	if not event is InputEventMouseButton:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			if _bend != null:
				_bend = null
			elif not _start.is_empty():
				_cancel()
			else:
				_set_mode(Mode.NONE)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_on_click()
	else:
		return # a roda do mouse continua com a câmera
	get_viewport().set_input_as_handled()
	queue_redraw()


func _on_click() -> void:
	if mode == Mode.DELETE:
		network.remove_segment(network.find_segment(_mouse, _pixel() * SNAP_PIXELS))
	elif _start.is_empty():
		_start = _snap_point(_mouse)
	elif _choosing_bend():
		var bend: Vector2 = _snap_point(_mouse).position
		if bend.distance_to(_start.position) >= RoadNetwork.MIN_LENGTH:
			_bend = bend
	else:
		var plan := _plan()
		if not network.apply(plan).is_empty():
			# A próxima via começa onde esta terminou.
			_start = network.snap(plan.end(), 1.0)
			_bend = null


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
	if anchor.has("guide"):
		draw_dashed_line(anchor.guide, anchor.position, GUIDE_COLOR, pixel * 1.5, pixel * 8.0)
	if _start.is_empty():
		draw_circle(anchor.position, width / 2.0, VALID_COLOR)
		return

	if _choosing_bend():
		draw_dashed_line(_start.position, anchor.position, GUIDE_COLOR, pixel * 2.0, pixel * 8.0)
		draw_circle(_start.position, width / 2.0, VALID_COLOR)
		draw_circle(anchor.position, pixel * 6.0, GUIDE_COLOR)
		_info.text = "clique no ponto da dobra"
		_info.position = get_viewport().get_canvas_transform() * anchor.position + Vector2(18, 10)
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
	if _bend != null:
		draw_dashed_line(_start.position, _bend, GUIDE_COLOR, pixel * 1.5, pixel * 8.0)
		draw_dashed_line(_bend, plan.end(), GUIDE_COLOR, pixel * 1.5, pixel * 8.0)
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
