class_name FryMatch
extends RefCounted

const ROUND_SECONDS := 20.0
const BLAST_BREAK_SECONDS := 1.35
const HOLDER_SPEED_MULTIPLIER := 1.25
const RETURN_LOCK_SECONDS := 3.0
const DUEL_NO_LOCK_SECONDS := 10.0
const FALL_OUT_Y := -2.4

var round_number := 0
var holder := 0
var deadline := 0.0
var break_until := 0.0
var alive: Array[int] = []
var last_eliminated := 0
var return_target := 0
var return_unlock_at := 0.0


func start(players: Array, now: float) -> void:
	alive.assign(players)
	last_eliminated = 0
	break_until = 0.0
	round_number = 1
	holder = players.pick_random()
	deadline = now + ROUND_SECONDS
	clear_return_lock()


func finished() -> bool:
	return round_number > 0 and break_until == 0.0 and alive.size() <= 1


static func run_speed(carrying: bool) -> float:
	return RaceRunner.RUN_SPEED * HOLDER_SPEED_MULTIPLIER if carrying else RaceRunner.RUN_SPEED


func pass_to(attacker_id: int, target_id: int, now: float) -> bool:
	if round_number == 0 or deadline == 0.0 or finished() or attacker_id != holder or target_id == holder \
			or not alive.has(target_id) or now >= deadline or target_id == blocked_target(attacker_id, now):
		return false
	holder = target_id
	if alive.size() == 2 and deadline - now <= DUEL_NO_LOCK_SECONDS:
		clear_return_lock()
	else:
		return_target = attacker_id
		return_unlock_at = now + RETURN_LOCK_SECONDS
	return true


func blocked_target(attacker_id: int, now: float) -> int:
	return return_target if attacker_id == holder and now < return_unlock_at else 0


func clear_return_lock() -> void:
	return_target = 0
	return_unlock_at = 0.0


func advance(now: float) -> void:
	if break_until > 0.0:
		if now >= break_until:
			break_until = 0.0
			if alive.size() > 1:
				holder = alive.pick_random()
				deadline = now + ROUND_SECONDS
		return
	if deadline == 0.0 or now < deadline:
		return
	last_eliminated = holder
	alive.erase(holder)
	round_number += 1
	holder = 0
	deadline = 0.0
	break_until = now + BLAST_BREAK_SECONDS
	clear_return_lock()


func eliminate_fall(id: int, now: float) -> bool:
	if finished() or not alive.has(id):
		return false
	if id == holder:
		round_number += 1
		last_eliminated = 0
	remove_player(id, now)
	return true


func remove_player(id: int, now: float) -> void:
	alive.erase(id)
	if finished():
		holder = 0
		deadline = 0.0
		clear_return_lock()
	elif holder == id:
		holder = alive.pick_random()
		deadline = now + ROUND_SECONDS
		clear_return_lock()
	elif return_target == id:
		clear_return_lock()
