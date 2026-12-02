class_name FryPassHistory
extends RefCounted

const WINDOW_MS := 650
const MAX_SAMPLE_GAP_MS := 100

class Sample extends RaceShoulderChecks.Racer:
	var msec: int
	var eligible: bool

	func _init(state: Array) -> void:
		super(state[0], state[1])
		eligible = state[4]
		msec = state[6]

var _samples: Array[Sample] = []


func add(sample: Sample) -> bool:
	if not _samples.is_empty() and sample.msec <= _samples.back().msec:
		return false
	_samples.append(sample)
	while _samples.front().msec < sample.msec - WINDOW_MS:
		_samples.pop_front()
	return true


func covers(msec: int) -> bool:
	return not _samples.is_empty() and _samples.back().msec >= msec


func at(msec: int) -> Sample:
	for index in range(_samples.size() - 1, -1, -1):
		var before := _samples[index]
		if before.msec > msec:
			continue
		if msec - before.msec > MAX_SAMPLE_GAP_MS:
			return null
		if index == _samples.size() - 1 or before.msec == msec:
			return before
		var after := _samples[index + 1]
		if after.msec - before.msec > MAX_SAMPLE_GAP_MS or before.feet.distance_to(after.feet) > 4.0:
			return before
		var weight := float(msec - before.msec) / (after.msec - before.msec)
		return Sample.new([before.feet.lerp(after.feet, weight), lerp_angle(before.heading, after.heading, weight),
			0.0, false, before.eligible, 0, msec])
	return null
