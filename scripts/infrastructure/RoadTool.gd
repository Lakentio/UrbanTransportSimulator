extends Node2D

# O mouse sempre controla o nó final da via.
# Reta: clique no início e no fim. Curva: cada clique constrói um arco que
# continua o anterior; numa ponta solta, o segundo clique escolhe a direção de
# saída. E liga o modo de ajuste: o clique abre as alças e Enter constrói.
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
var _direction := Vector2.ZERO # sentido de saída escolhido ou herdado
var ramp := false # via de acesso: sai e entra quase paralela
var _ramp_side := 1.0 # lado da via em que o mouse passou por último
var adjust := false # o clique abre as alças em vez de construir
var _edit: Array = [] # [início, c1, c2, fim] enquanto as alças estão abertas
var _drag := -1 # índice em _edit sendo arrastado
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
	_direction = Vector2.ZERO
	_edit = []
	_drag = -1
	_info.text = ""
	queue_redraw()


func _update_label() -> void:
	_label.text = [
		"R: estrada reta  |  C: estrada curva  |  X: apagar  |  1/2/3: %s" % _type_name(),
		"%s (%s)  |  1/2/3: tipo  |  G: grade (%s)  |  Shift: livre  |  Ctrl+Z: desfazer  |  ESC: sair" % [
			_type_name(),
			("Curva com ajuste: clique, mova as alças, Enter  (E: desligar)" if adjust
			else "Curva: um clique por trecho  (E: ajustar antes de construir)") + ("  |  V: via de acesso (%s)"
			% ("ligada, via estreita própria" if ramp else "desligada")) if curved else "Reta: início, fim",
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
		elif event.ctrl_pressed and event.keycode in [KEY_Z, KEY_Y]:
			# Ctrl+Z desfaz; Ctrl+Y ou Ctrl+Shift+Z refaz.
			var forward: bool = event.keycode == KEY_Y or event.shift_pressed
			if network.redo() if forward else network.undo():
				_cancel()
				get_viewport().set_input_as_handled()
		elif event.keycode == KEY_G and mode == Mode.BUILD:
			grid_enabled = not grid_enabled
			_update_label()
		elif event.keycode in [KEY_ENTER, KEY_KP_ENTER]:
			_confirm()
		elif event.keycode == KEY_E:
			_toggle_edit()
		elif event.keycode == KEY_V:
			_toggle_ramp()
		return
	if not event is InputEventMouse:
		return
	_mouse = make_input_local(event).position
	if mode == Mode.NONE:
		return
	if event is InputEventMouseMotion and _drag >= 0:
		_drag_to(_mouse)
	if not event is InputEventMouseButton:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			if not _edit.is_empty():
				_edit = [] # volta ao arco que segue o mouse
				_drag = -1
			elif not _start.is_empty():
				_cancel()
			else:
				_set_mode(Mode.NONE)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_on_click()
		else:
			_drag = -1
	else:
		return # a roda do mouse continua com a câmera
	get_viewport().set_input_as_handled()
	queue_redraw()


func _on_click() -> void:
	if mode == Mode.DELETE:
		var id := network.find_segment(_mouse, _pixel() * SNAP_PIXELS)
		if id >= 0:
			network.checkpoint()
			network.remove_segment(id)
	elif curved:
		_click_path()
	elif _start.is_empty():
		_start = _snap_point(_mouse)
	else:
		var plan := _plan()
		if not plan.ok():
			return
		network.checkpoint()
		if not network.apply(plan).is_empty():
			# A próxima via começa onde esta terminou.
			_start = network.snap(plan.end(), 1.0)


# No modo de acesso a via é sempre a estreita própria para isso.
func _build_type() -> RoadType:
	return RoadNetwork.RAMP if curved and ramp else road_type


# Sentido em que a curva sai: o herdado ou o da via de onde ela parte.
func _departure(end: Vector2) -> Vector2:
	if _direction != Vector2.ZERO:
		return _direction
	var chord: Vector2 = end - _start.position
	if ramp:
		var road := RoadArc.road_direction(network, _start, chord)
		if road != Vector2.ZERO:
			# Com o mouse em cima da própria via, vale o último lado escolhido.
			var away := road.cross(_mouse - _start.position)
			if absf(away) > 4.0:
				_ramp_side = signf(away)
			return road.rotated(RoadPlanner.RAMP_ANGLE * _ramp_side)
	var best := Vector2.ZERO
	for exit in network.exit_directions(_start):
		if best == Vector2.ZERO or exit.dot(chord) > best.dot(chord):
			best = exit
	return best


# Trechos que o próximo clique construiria.
func _curves() -> Array:
	if not _edit.is_empty():
		return [_edit]
	var end: Vector2 = _snap_point(_mouse).position
	var departure := _departure(end)
	if ramp:
		# Terminando numa via, chega quase paralela a ela.
		var chord: Vector2 = end - _start.position
		var road := RoadArc.road_direction(network, _snap_point(_mouse), chord)
		if road != Vector2.ZERO:
			# Vindo de um lado, a chegada se inclina para o outro.
			var away := road.cross(_start.position - end)
			var side := signf(away) if absf(away) > 4.0 else _ramp_side
			var arrival := road.rotated(-side * RoadPlanner.RAMP_ANGLE)
			return [RoadArc.joined(_start.position, departure, end, arrival)]
	return RoadArc.pieces(_start.position, departure, end)


func _problem(curves: Array) -> String:
	var last: Vector2 = curves[-1][3]
	if _edit.is_empty() and absf(RoadArc.turn(_start.position, _departure(last), last)) > PI * 1.01:
		return "o fim está atrás da saída"
	for plan in RoadArc.plans(network, curves, _build_type(), ramp and curved):
		if not plan.ok():
			return plan.errors[0]
	return ""


func _click_path() -> void:
	if _start.is_empty():
		_start = _snap_point(_mouse)
	elif not _edit.is_empty():
		_drag = _grab(_mouse)
		if _drag < 0: # clique fora das alças: o fim vai para lá
			_drag = 3
			_drag_to(_mouse)
	elif _departure(_mouse) == Vector2.ZERO:
		var offset: Vector2 = _snap_point(_mouse).position - _start.position
		if offset.length() >= RoadNetwork.MIN_LENGTH:
			_direction = offset.normalized()
	elif adjust:
		_open_edit()
	else:
		_build_curves(_curves())


func _build_curves(curves: Array) -> void:
	if _problem(curves) != "":
		return
	var last: Array = curves[-1]
	var end: Vector2 = last[3]
	var leaving: Vector2 = (end - last[2]).normalized()
	# Chegando numa via existente a estrada termina; no vazio, ela continua.
	var joined := _snap_point(end)
	var finished: bool = joined.node >= 0 or joined.segment >= 0
	network.checkpoint()
	if not RoadArc.build(network, curves, _build_type(), ramp and curved):
		return
	_cancel()
	if not finished:
		_start = network.snap(end, 1.0)
		_direction = leaving


func _toggle_ramp() -> void:
	if not curved:
		return
	ramp = not ramp
	_edit = []
	_drag = -1
	_update_label()
	queue_redraw()


# Liga ou desliga o ajuste; pode ser antes ou no meio de uma estrada.
func _toggle_edit() -> void:
	if not curved:
		return
	adjust = not adjust
	_edit = []
	_drag = -1
	_update_label()
	queue_redraw()


func _open_edit() -> void:
	var end: Vector2 = _snap_point(_mouse).position
	var direction := _departure(end)
	if direction != Vector2.ZERO and end.distance_to(_start.position) >= RoadNetwork.MIN_LENGTH:
		_edit = _curves()[0].duplicate()


func _grab(position: Vector2) -> int:
	var found := -1
	var distance := _pixel() * HANDLE_PIXELS
	for i in [1, 2, 3]:
		if position.distance_to(_edit[i]) <= distance:
			distance = position.distance_to(_edit[i])
			found = i
	return found


func _drag_to(position: Vector2) -> void:
	if _drag == 3:
		var end: Vector2 = _snap_point(position).position
		_edit[2] += end - _edit[3]
		_edit[3] = end
	elif _drag == 1:
		# A saída fica alinhada com a via; Shift solta.
		var direction := _departure(_edit[3])
		if direction != Vector2.ZERO and not Input.is_key_pressed(KEY_SHIFT):
			position = _edit[0] + direction * maxf((position - _edit[0]).dot(direction), 4.0)
		_edit[1] = position
	else:
		_edit[2] = position
	queue_redraw()


func _confirm() -> void:
	if not _edit.is_empty():
		_build_curves([_edit])


func _draw_curve(pixel: float) -> void:
	var mouse_end: Vector2 = _snap_point(_mouse).position
	if _edit.is_empty() and _departure(mouse_end) == Vector2.ZERO:
		# Ponta solta: falta dizer para onde a estrada sai.
		draw_line(_start.position, mouse_end, GUIDE_COLOR, pixel * 2.0, true)
		_dot(_start.position, pixel * 6.0, Color.WHITE)
		_info.text = "clique para definir a direção de saída"
		_info.position = get_viewport().get_canvas_transform() * _mouse + Vector2(18, 14)
		return

	var curves := _curves()
	var error := _problem(curves)
	var color := VALID_COLOR if error == "" else INVALID_COLOR
	var length := 0.0
	var radius := INF
	for c in curves:
		var line := RoadGeometry.curve_points(c[0], c[1], c[2], c[3], 4.0)
		draw_polyline(line, color, _build_type().total_width(), true)
		length += RoadGeometry.length(line)
		if not RoadGeometry.is_straight(c[0], c[1], c[2], c[3]):
			radius = minf(radius, RoadGeometry.min_radius(c[0], c[1], c[2], c[3]))
	if not _edit.is_empty():
		draw_line(_edit[0], _edit[1], GUIDE_COLOR, pixel * 1.5, true)
		draw_line(_edit[3], _edit[2], GUIDE_COLOR, pixel * 1.5, true)
		_dot(_edit[1], pixel * 6.0, Color(1.0, 0.8, 0.2))
		_dot(_edit[2], pixel * 6.0, Color(1.0, 0.8, 0.2))
		_dot(_edit[3], pixel * 6.0, Color.WHITE)

	var details := "%d m" % roundi(length)
	if radius != INF:
		details += " | raio %d m" % roundi(radius)
	if error != "":
		details += "\n" + error
	elif not _edit.is_empty():
		details += "\nEnter: construir"
	_info.text = details
	_info.position = get_viewport().get_canvas_transform() * curves[-1][3] + Vector2(18, 14)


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
	if anchor.has("guide") and _edit.is_empty():
		draw_dashed_line(anchor.guide, anchor.position, GUIDE_COLOR, pixel * 1.5, pixel * 8.0)
	if curved and not _start.is_empty():
		_draw_curve(pixel)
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
