import type { History, State, Vec3 } from "./match";

const FIRST_WAVE_MS = 2800;
const WARNING_MS = 1500;
const SAMPLE_GRACE_MS = 100;
const LIFT_AND_CHOP_MS = 2600;
const ARENA_X = -85;
const HALF_SIZE = 12;
export const HANDS_FALL_Y = -3;

interface Grab {
	x: number;
	z: number;
	radius: number;
	caught?: { id: number; feet: Vec3 };
}

interface Wave {
	warnAt: number;
	grabAt: number;
	resolved: boolean;
	grabs: Grab[];
}

interface Bot {
	id: number;
	feet: Vec3;
	heading: number;
	fallSpeed: number;
	knock: [number, number];
	readyAt: number;
	protectedUntil: number;
	goal: [number, number];
	chooseAt: number;
}

export interface Hands {
	participants: number[];
	nextAt: number;
	round: number;
	alive: number[];
	wave?: Wave;
	falls?: { at: number; caught: { id: number; feet: Vec3 } }[];
	winner?: number;
	bots: Bot[];
	botTime: number;
	difficulty?: number;
}

export function startHands(ids: number[], now: number, botCount: number, difficulty: number): Hands {
	const botIds = Array.from({ length: botCount }, (_, index) => -1 - index);
	const participants = [...ids, ...botIds];
	const bots = botIds.map((id, index): Bot => {
		const angle = Math.PI * 2 * (ids.length + index) / participants.length;
		const feet: Vec3 = [ARENA_X + Math.cos(angle) * 7, 0, Math.sin(angle) * 7];
		return { id, feet, heading: angle, fallSpeed: 0, knock: [0, 0], readyAt: now + 900,
			protectedUntil: 0, goal: [feet[0], feet[2]], chooseAt: now + 900 };
	});
	return { participants, nextAt: now + FIRST_WAVE_MS, round: 0, alive: [...participants], bots, botTime: now, difficulty };
}

function finishIfLast(match: Hands) {
	if (match.alive.length > 1) return false;
	match.winner = match.alive[0] ?? 0;
	match.nextAt = 0;
	delete match.wave;
	return true;
}

export function advanceHands(match: Hands, now: number, histories: ReadonlyMap<number, History>) {
	if (!match.nextAt || now < match.nextAt) return false;
	const wave = match.wave;
	if (finishIfLast(match)) return true;
	if (wave && !wave.resolved) {
		for (const grab of wave.grabs) {
			let distance = grab.radius;
			for (const id of match.alive) {
				const history = histories.get(id);
				const last = history?.latest;
				const feet = (history?.at(wave.grabAt) ?? (last && last[6] <= wave.grabAt ? last : undefined))?.[0];
				if (!feet || feet[1] < -1) continue;
				const offset = Math.hypot(feet[0] - grab.x, feet[2] - grab.z);
				if (offset > distance) continue;
				distance = offset;
				grab.caught = { id, feet };
			}
			const caught = grab.caught;
			if (caught) match.alive = match.alive.filter((id) => id !== caught.id);
		}
		wave.resolved = true;
		match.nextAt = now + LIFT_AND_CHOP_MS;
		return true;
	}
	match.round++;
	const count = Math.min(match.round, 3);
	const quadrants = [[-1, -1], [-1, 1], [1, -1], [1, 1]];
	const grabs: Grab[] = [];
	for (let index = 0; index < count; index++) {
		const [[sx, sz]] = quadrants.splice(Math.floor(Math.random() * quadrants.length), 1);
		grabs.push({
			x: ARENA_X + sx * (2.3 + Math.random() * 8.5),
			z: sz * (2.3 + Math.random() * 8.5),
			radius: 3.7 + (count - 1) * 0.45,
		});
	}
	match.wave = { warnAt: now, grabAt: now + WARNING_MS, resolved: false, grabs };
	match.nextAt = match.wave.grabAt + SAMPLE_GRACE_MS;
	return true;
}

export function catchHandsFall(match: Hands, id: number, feet: Vec3, now: number) {
	if (match.winner !== undefined || !match.alive.includes(id)) return false;
	(match.falls ??= []).push({ at: now, caught: { id, feet } });
	match.alive = match.alive.filter((alive) => alive !== id);
	if (match.alive.length <= 1) match.nextAt = now + LIFT_AND_CHOP_MS;
	return true;
}

export function removeHandsPlayer(match: Hands, id: number, now: number) {
	if (match.winner !== undefined || !match.alive.includes(id)) return false;
	match.alive = match.alive.filter((alive) => alive !== id);
	if (match.alive.length <= 1) {
		const lastFall = match.falls?.at(-1);
		const fallEnd = lastFall ? lastFall.at + LIFT_AND_CHOP_MS : 0;
		const waveEnd = match.wave?.resolved && match.wave.grabs.some((grab) => grab.caught) ? match.nextAt : 0;
		if (Math.max(fallEnd, waveEnd) > now) match.nextAt = Math.max(fallEnd, waveEnd);
		else finishIfLast(match);
	}
	return true;
}

export function moveHandsBots(match: Hands, now: number, seed: number) {
	const states: [number, State][] = [];
	const delta = Math.min(0.1, (now - match.botTime) / 1000);
	if (delta < 0.045 || match.winner !== undefined) return states;
	match.botTime = now;
	const wave = match.wave;
	const difficulty = (match.difficulty ?? 2) - 1;
	for (const [index, bot] of match.bots.entries()) {
		if (!match.alive.includes(bot.id)) continue;
		let [x, y, z] = bot.feet;
		if (now >= bot.chooseAt) {
			const limit = Math.random() < 0.07 ? 13.2 : 10.4;
			bot.goal = [ARENA_X + (Math.random() * 2 - 1) * limit, (Math.random() * 2 - 1) * limit];
			bot.chooseAt = now + 1400 + Math.random() * 2100;
		}
		let [dx, dz] = [bot.goal[0] - x, bot.goal[1] - z];
		if (wave && !wave.resolved && now >= wave.warnAt + [1080, 850, 620][difficulty] - (index % 3) * 65) {
			const threats = wave.grabs.filter((grab) => Math.hypot(x - grab.x, z - grab.z) < grab.radius + 0.65);
			if (threats.length) {
				const awayX = threats.reduce((sum, grab) => sum + x - grab.x, 0);
				const awayZ = threats.reduce((sum, grab) => sum + z - grab.z, 0);
				dx = Math.max(ARENA_X - 11, Math.min(ARENA_X + 11, x + awayX * 5)) - x;
				dz = Math.max(-11, Math.min(11, z + awayZ * 5)) - z;
			}
		}
		const distance = Math.hypot(dx, dz);
		const speed = Math.min([3.9, 4.95, 5.8][difficulty] - (index % 3) * 0.12, distance * 4);
		if (distance > 0.001) {
			x += dx / distance * speed * delta;
			z += dz / distance * speed * delta;
			bot.heading = Math.atan2(dx, dz);
		}
		x += bot.knock[0] * delta;
		z += bot.knock[1] * delta;
		const knockSpeed = Math.hypot(...bot.knock);
		const damping = knockSpeed > 0 ? Math.max(0, 1 - 16 * delta / knockSpeed) : 0;
		bot.knock = [bot.knock[0] * damping, bot.knock[1] * damping];
		const overBoard = Math.max(Math.abs(x - ARENA_X), Math.abs(z)) <= HALF_SIZE;
		if (y !== 0 || bot.fallSpeed < 0 || !overBoard) {
			const startedAbove = y >= 0;
			bot.fallSpeed += 20 * delta;
			y -= bot.fallSpeed * delta;
			if (startedAbove && y <= 0 && overBoard) {
				y = 0;
				bot.fallSpeed = 0;
			}
		}
		const grounded = y === 0 && overBoard;
		bot.feet = [x, y, z];
		states.push([bot.id, [bot.feet, bot.heading, (speed + knockSpeed) / 3.2, grounded, grounded, seed, now]]);
	}
	return states;
}

export function handsSnapshot(match?: Hands) {
	if (!match) return undefined;
	const { participants, nextAt, round, alive, wave, falls, winner } = match;
	return { participants, nextAt, round, alive, wave, falls, winner };
}
