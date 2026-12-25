class_name GutTest
extends RefCounted

## Bazowa klasa testowa kompatybilna z konwencją GUT (assert_eq, assert_almost_eq, assert_true, assert_false)
## oraz z dotychczasowymi helperami (_check, _check_near). Działa bez interfejsu graficznego (Z0.3).

var failures: Array[String] = []
var assertions_count: int = 0
var tree: SceneTree = null


func assert_true(cond: bool, msg: String = "assert_true failed") -> void:
	assertions_count += 1
	if not cond:
		failures.append(msg)


func assert_false(cond: bool, msg: String = "assert_false failed") -> void:
	assertions_count += 1
	if cond:
		failures.append(msg)


func assert_eq(actual: Variant, expected: Variant, msg: String = "") -> void:
	assertions_count += 1
	if actual != expected:
		var prefix := (msg + ": ") if not msg.is_empty() else ""
		failures.append("%sgot %s, expected %s" % [prefix, str(actual), str(expected)])


func assert_ne(actual: Variant, expected: Variant, msg: String = "") -> void:
	assertions_count += 1
	if actual == expected:
		var prefix := (msg + ": ") if not msg.is_empty() else ""
		failures.append("%sexpected value != %s" % [prefix, str(expected)])


func assert_almost_eq(actual: float, expected: float, eps: float, msg: String = "") -> void:
	assertions_count += 1
	if absf(actual - expected) > eps:
		var prefix := (msg + ": ") if not msg.is_empty() else ""
		failures.append("%sgot %.6f, expected %.6f (eps=%.6f)" % [prefix, actual, expected, eps])


func assert_gt(actual: float, bound: float, msg: String = "") -> void:
	assertions_count += 1
	if not (actual > bound):
		var prefix := (msg + ": ") if not msg.is_empty() else ""
		failures.append("%sexpected %.6f > %.6f" % [prefix, actual, bound])


func assert_lt(actual: float, bound: float, msg: String = "") -> void:
	assertions_count += 1
	if not (actual < bound):
		var prefix := (msg + ": ") if not msg.is_empty() else ""
		failures.append("%sexpected %.6f < %.6f" % [prefix, actual, bound])


func assert_ge(actual: float, bound: float, msg: String = "") -> void:
	assertions_count += 1
	if not (actual >= bound):
		var prefix := (msg + ": ") if not msg.is_empty() else ""
		failures.append("%sexpected %.6f >= %.6f" % [prefix, actual, bound])


func assert_le(actual: float, bound: float, msg: String = "") -> void:
	assertions_count += 1
	if not (actual <= bound):
		var prefix := (msg + ": ") if not msg.is_empty() else ""
		failures.append("%sexpected %.6f <= %.6f" % [prefix, actual, bound])


func assert_not_null(val: Variant, msg: String = "assert_not_null failed") -> void:
	assertions_count += 1
	if val == null:
		failures.append(msg)


func assert_null(val: Variant, msg: String = "assert_null failed") -> void:
	assertions_count += 1
	if val != null:
		failures.append(msg)


func _check(cond: bool, msg: String) -> void:
	assert_true(cond, msg)


func _check_near(actual: float, expected: float, eps: float, label: String) -> void:
	assert_almost_eq(actual, expected, eps, label)
