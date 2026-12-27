class_name RoadPlan
extends RefCounted

# O que uma construção vai fazer. Montar o plano não altera a rede.

var errors := PackedStringArray()
var points: Array[Dictionary] = [] # pontas e cruzamentos: {position, node, segment, t}
var curves: Array[Dictionary] = [] # a criar: {a, c1, c2, b, type}, com a/b índices de points
var retype := -1 # segmento que só muda de tipo
var type: RoadType
var ramp := false # via de acesso: aceita ângulos pequenos


func ok() -> bool:
	return errors.is_empty()


# Onde a via começa e termina depois dos encaixes.
func start() -> Vector2:
	return points[0].position


func end() -> Vector2:
	return points[-1].position


func polyline(curve: Dictionary) -> PackedVector2Array:
	return RoadGeometry.curve_points(points[curve.a].position, curve.c1, curve.c2,
		points[curve.b].position)
