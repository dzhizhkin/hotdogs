export type Vec3 = [number, number, number];
export type State = [Vec3, number, number, boolean, boolean, number, number];

const ROUND_MS = 20_000;
const BLAST_BREAK_MS = 1_350;
const REWIND_MS = 300;
const MAX_SAMPLE_GAP = 100;
const REACH = 3.2;
const CONTACT_REACH = 4.1;
const WINDUP_MS = 300;

export interface Fry {
	round: number;
	holder: number;
	deadline: number;
	breakUntil?: number;
	alive: number[];
	eliminated: number;
	returnTarget: number;
	returnUntil: number;
}

export function startFry(ids: number[], now: number): Fry {
	return { round: 1, holder: pick(ids), deadline: now + ROUND_MS, alive: ids,
		eliminated: 0, returnTarget: 0, returnUntil: 0 };
}

function pick(ids: number[]) {
	return ids[Math.floor(Math.random() * ids.length)];
}

function clearLock(fry: Fry) {
	fry.returnTarget = 0;
	fry.returnUntil = 0;
}

export function advanceFry(fry: Fry, now: number) {
	if (fry.breakUntil) {
		if (now < fry.breakUntil) return false;
		delete fry.breakUntil;
		if (fry.alive.length > 1) {
			fry.holder = pick(fry.alive);
			fry.deadline = now + ROUND_MS;
		}
		return true;
	}
	if (!fry.deadline || now < fry.deadline) return false;
	fry.eliminated = fry.holder;
	fry.alive = fry.alive.filter((id) => id !== fry.holder);
	fry.round++;
	fry.holder = fry.deadline = 0;
	fry.breakUntil = now + BLAST_BREAK_MS;
	clearLock(fry);
	return true;
}

export function removePlayer(fry: Fry, id: number, now: number) {
	if (!fry.alive.includes(id) || (!fry.breakUntil && fry.alive.length <= 1)) return false;
	fry.alive = fry.alive.filter((player) => player !== id);
	if (fry.holder === id) {
		fry.round++;
		fry.eliminated = 0;
		fry.holder = fry.alive.length > 1 ? pick(fry.alive) : 0;
		fry.deadline = fry.holder ? now + ROUND_MS : 0;
		clearLock(fry);
	} else if (fry.alive.length <= 1) {
		fry.holder = fry.deadline = 0;
		clearLock(fry);
	} else if (fry.returnTarget === id) {
		clearLock(fry);
	}
	return true;
}

export const blocked = (fry: Fry, id: number, now: number) =>
	fry.holder === id && now < fry.returnUntil ? fry.returnTarget : 0;

export function passFry(fry: Fry, attacker: number, target: number, now: number) {
	if (fry.holder !== attacker || now >= fry.deadline || target === blocked(fry, attacker, now)) return false;
	fry.holder = target;
	if (fry.alive.length === 2 && fry.deadline - now <= 10_000) {
		clearLock(fry);
	} else {
		fry.returnTarget = attacker;
		fry.returnUntil = now + 3000;
	}
	return true;
}

function bounded(value: unknown, limit: number): value is number {
	return typeof value === "number" && Number.isFinite(value) && Math.abs(value) <= limit;
}

export function parseState(value: unknown, seed: number, now: number): State | undefined {
	if (!Array.isArray(value) || value.length !== 7) return;
	const [pos, heading, pace, floor, eligible, epoch, time] = value;
	if (!Array.isArray(pos) || pos.length !== 3 || !pos.every((v) => bounded(v, 20_000)) ||
		!bounded(heading, 1000) || !bounded(pace, 1000) || typeof floor !== "boolean" ||
		typeof eligible !== "boolean" || epoch !== seed || !Number.isSafeInteger(time) ||
		time < now - REWIND_MS || time > now + MAX_SAMPLE_GAP) return;
	return value as State;
}

export function inReach(attacker: State, target: State, contact: boolean, fry: boolean) {
	const [a, b] = [attacker[0], target[0]];
	return attacker[4] && target[4] &&
		Math.hypot(b[0] - a[0], b[2] - a[2]) <= (contact ? CONTACT_REACH : REACH) &&
		Math.abs(b[1] - a[1]) <= (fry ? 2 : 0.32);
}

export interface Attempt {
	target: number;
	contact: number;
	direction: Vec3;
	round: number;
	carrying: boolean;
	id?: number;
}

export function windup(attacker: State, target: State, targetId: number, now: number, fry?: Fry, id?: number): Attempt {
	const dx = target[0][0] - attacker[0][0];
	const dz = target[0][2] - attacker[0][2];
	const length = Math.hypot(dx, dz);
	return { target: targetId, contact: (fry ? Math.min(attacker[6], now) : now) + WINDUP_MS,
		direction: length ? [dx / length, 0, dz / length] : [Math.sin(attacker[1]), 0, Math.cos(attacker[1])],
		round: fry?.round ?? 0, carrying: false, id };
}

export class History {
	private samples: State[] = [];

	get latest() { return this.samples.at(-1); }

	add(state: State) {
		if (this.latest && state[6] <= this.latest[6]) return false;
		this.samples.push(state);
		while (this.samples[0][6] < state[6] - 650) this.samples.shift();
		return true;
	}

	at(time: number): State | undefined {
		const index = this.samples.findLastIndex((sample) => sample[6] <= time);
		if (index < 0) return;
		const before = this.samples[index];
		if (time - before[6] > MAX_SAMPLE_GAP) return;
		const after = this.samples[index + 1];
		if (!after || before[6] === time || after[6] - before[6] > MAX_SAMPLE_GAP ||
			Math.hypot(...before[0].map((coordinate, axis) => coordinate - after[0][axis])) > 4) return before;
		const weight = (time - before[6]) / (after[6] - before[6]);
		const pos = before[0].map((coordinate, axis) => coordinate + (after[0][axis] - coordinate) * weight) as Vec3;
		return [pos, before[1], before[2], before[3], before[4], before[5], time];
	}
}
