class_name HandsRound
extends RefCounted

const CENTER := Vector3(-85.0, 0.0, 0.0)
const HALF_SIZE := 12.0
const FALL_Y := -3.0
const CHOP_MS := 2600
const WARNING_MS := 1500

# Online matches use the same public snapshot shape.
var state := {"participants": [], "round": 0, "nextAt": 2800, "alive": [], "falls": []}


func start(ids: Array[int]) -> void:
	state.participants.assign(ids)
	state.alive.assign(ids)


func advance(now: int, positions: Dictionary[int, Vector3]) -> void:
	if state.has("winner"):
		return
	var wave: Dictionary = state.get("wave", {})
	for id: int in state.alive.duplicate():
		var feet := positions[id]
		if feet.y < FALL_Y:
			state.alive.erase(id)
			state.falls.append({"at": now, "caught": {"id": id, "feet": [feet.x, feet.y, feet.z]}})
			if state.alive.size() <= 1:
				state.nextAt = now + CHOP_MS
	if now < state.nextAt:
		return
	if _finish_if_last():
		return
	if not wave.is_empty() and not wave.resolved:
		_resolve_wave(wave, positions)
		state.nextAt = now + CHOP_MS
		return

	state.round += 1
	var count := mini(state.round, 3)
	var quadrants := [Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]
	quadrants.shuffle()
	var grabs: Array[Dictionary] = []
	for index in count:
		var side: Vector2 = quadrants[index]
		grabs.append({"x": CENTER.x + side.x * randf_range(2.3, 10.8),
			"z": side.y * randf_range(2.3, 10.8), "radius": 3.7 + (count - 1) * 0.45})
	state.wave = {"warnAt": now, "grabAt": now + WARNING_MS, "resolved": false, "grabs": grabs}
	state.nextAt = now + WARNING_MS


func _resolve_wave(wave: Dictionary, positions: Dictionary[int, Vector3]) -> void:
	for grab: Dictionary in wave.grabs:
		var center := Vector2(grab.x, grab.z)
		var distance := float(grab.radius)
		var chosen := 0
		for id: int in state.alive:
			var feet := positions[id]
			if feet.y < -1.0:
				continue
			var offset := center.distance_to(Vector2(feet.x, feet.z))
			if offset <= distance:
				distance = offset
				chosen = id
		if chosen != 0:
			var feet := positions[chosen]
			grab.caught = {"id": chosen, "feet": [feet.x, feet.y, feet.z]}
			state.alive.erase(chosen)
	wave.resolved = true


func _finish_if_last() -> bool:
	if state.alive.size() > 1:
		return false
	state.winner = 0 if state.alive.is_empty() else state.alive[0]
	state.nextAt = 0
	state.erase("wave")
	return true


static func spawn(slot: int, total: int) -> Vector3:
	var angle := TAU * slot / total
	return CENTER + Vector3(cos(angle), 0.0, sin(angle)) * 7.0
