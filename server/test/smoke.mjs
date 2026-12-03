import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";

const base = new URL(process.argv[2] ?? "http://127.0.0.1:8799");
const sockets = [];
const state = (seed, x, y = 0, time = Date.now()) => [[x, y, 0], 0, 0, y === 0, true, seed, time];

async function newRoom() {
	const response = await fetch(new URL("/rooms", base), { method: "POST" });
	assert.equal(response.status, 201);
	const reservation = await response.json();
	assert.match(reservation.code, /^[A-HJ-NP-Z2-9]{4}$/);
	return reservation;
}

function connect(room, name, ticket) {
	const url = new URL("/rooms/" + room.code + "/ws", base);
	url.protocol = base.protocol === "https:" ? "wss:" : "ws:";
	url.searchParams.set("name", name);
	if (ticket) url.searchParams.set("ticket", ticket);
	const ws = new WebSocket(url);
	sockets.push(ws);
	const messages = [];
	ws.addEventListener("message", (event) => messages.push(JSON.parse(event.data)));
	return {
		send: (packet) => ws.send(JSON.stringify(packet)),
		close: () => ws.close(),
		async next(type, predicate = () => true, waitMs = 5000) {
			const timeout = Date.now() + waitMs;
			while (Date.now() < timeout) {
				const index = messages.findIndex((message) => message.t === type && predicate(message));
				if (index !== -1) return messages.splice(index, 1)[0];
				await delay(5);
			}
			throw new Error(name + " did not receive " + type + ": " + JSON.stringify(messages.slice(-5)));
		},
	};
}

try {
	const health = await fetch(new URL("/health", base));
	assert.deepEqual(await health.json(), { service: "hotdogs-race", protocol: 1 });

	const room = await newRoom();
	assert.equal((await connect(room, "No ticket").next("error")).error, "not_found");
	const host = connect(room, "Первый", room.ticket);
	const first = await host.next("welcome");
	assert.equal(first.id, first.leader);
	const guest = connect(room, "Second");
	const second = await guest.next("welcome");
	assert.equal(second.leader, first.id);
	assert.deepEqual(second.players, [[first.id, "Первый"], [second.id, "Second"]]);
	await host.next("players");
	async function synchronizedClock(client) {
		const sent = Date.now();
		client.send({ t: "ping", sent });
		const pong = await client.next("pong");
		assert.equal(pong.sent, sent);
		const offset = pong.now - Math.round((sent + Date.now()) / 2);
		return () => Date.now() + offset;
	}
	const [hostNow, guestNow] = await Promise.all([synchronizedClock(host), synchronizedClock(guest)]);

	const otherRoom = await newRoom();
	const other = connect(otherRoom, "Other", otherRoom.ticket);
	assert.deepEqual((await other.next("welcome")).players, [[1, "Other"]]);

	guest.send({ t: "start", mode: 1 });
	host.send({ t: "start", mode: 0 });
	const race = await host.next("start");
	assert.equal(race.mode, 0);
	assert.equal((await guest.next("start")).seed, race.seed);
	const raceMotion = setInterval(() => {
		host.send({ t: "state", state: state(race.seed, 0, 0, hostNow()) });
		guest.send({ t: "state", state: state(race.seed, 2, 0, guestNow()) });
	}, 45);
	try {
		await Promise.all([
			guest.next("states", ({ states }) => states.some(([id]) => id === first.id)),
			host.next("states", ({ states }) => states.some(([id]) => id === second.id)),
		]);
		host.send({ t: "shove", seed: race.seed });
		assert.equal((await guest.next("windup")).target, second.id);
		assert.equal((await guest.next("hit")).target, second.id);
	} finally {
		clearInterval(raceMotion);
	}

	host.close();
	const left = await guest.next("left");
	assert.equal(left.leader, second.id);
	assert.deepEqual(left.players, [[second.id, "Second"]]);
	guest.send({ t: "finish", seed: race.seed });
	assert.equal((await guest.next("winner")).id, second.id);

	const third = connect(room, "Third");
	const thirdId = (await third.next("welcome")).id;
	const thirdNow = await synchronizedClock(third);
	guest.send({ t: "start", mode: 1 });
	const fry = await guest.next("start");
	await third.next("start");
	assert.equal(fry.mode, 1);
	const holder = fry.fry.holder === second.id ? guest : third;
	const target = holder === guest ? third : guest;
	const targetId = holder === guest ? thirdId : second.id;
	const holderNow = holder === guest ? guestNow : thirdNow;
	const targetNow = holder === guest ? thirdNow : guestNow;
	const fryMotion = setInterval(() => {
		holder.send({ t: "state", state: state(fry.seed, 0, 0, holderNow()) });
		target.send({ t: "state", state: state(fry.seed, 2, 1, targetNow()) });
	}, 45);
	try {
		const poses = await holder.next("states", ({ states }) => states.some(([id, pose]) =>
			id === targetId && pose[5] === fry.seed));
		const viewedAt = poses.states.find(([id]) => id === targetId)[1][6];
		holder.send({ t: "pass", seed: fry.seed, round: fry.fry.round, attempt: 1,
			target: targetId, view: viewedAt, state: state(fry.seed, 0, 0, holderNow()) });
		assert.equal((await target.next("windup")).target, targetId);
		assert.equal((await holder.next("pass_result")).result, "passed");
		assert.equal((await guest.next("fry")).fry.holder, targetId);
	} finally {
		clearInterval(fryMotion);
	}

	await delay(45);
	target.send({ t: "state", state: state(fry.seed, 2, -3, targetNow()) });
	assert.equal((await guest.next("fry")).fry.alive.length, 1);
	const fourth = connect(room, "Fourth");
	await fourth.next("welcome");
	guest.send({ t: "restart" });
	const restarted = await guest.next("start");
	const { fry: blast } = await guest.next("fry", ({ fry }) => !!fry.breakUntil, 25_000);
	assert.equal(blast.eliminated, restarted.fry.holder);
	assert.equal(blast.holder, 0);
	assert.equal(blast.deadline, 0);
	assert.equal(blast.alive.length, 2);
	assert.ok(blast.breakUntil >= restarted.fry.deadline + 1350);

	const spectator = connect(room, "Spectator");
	const { fry: snapshot } = await spectator.next("welcome");
	assert.equal(snapshot.breakUntil, blast.breakUntil);
	const { fry: next } = await guest.next("fry", ({ fry }) => !fry.breakUntil);
	assert.equal(next.round, blast.round);
	assert.deepEqual(next.alive, blast.alive);
	assert.ok(next.alive.includes(next.holder));
	assert.ok(next.deadline >= blast.breakUntil + 20_000);

	guest.send({ t: "end" });
	await third.next("end");
	const handsRoom = await newRoom();
	const chefHost = connect(handsRoom, "Runner", handsRoom.ticket);
	const runner = await chefHost.next("welcome");
	const chefGuest = connect(handsRoom, "Dodger");
	const dodger = await chefGuest.next("welcome");
	const [runnerNow, dodgerNow] = await Promise.all([synchronizedClock(chefHost), synchronizedClock(chefGuest)]);
	chefHost.send({ t: "start", mode: 2 });
	const handsStart = await chefHost.next("start");
	assert.equal(handsStart.mode, 2);
	assert.equal((await chefGuest.next("start")).seed, handsStart.seed);
	assert.deepEqual(handsStart.hands.participants, [runner.id, dodger.id, -1, -2, -3]);
	assert.deepEqual(handsStart.hands.alive, handsStart.hands.participants);
	assert.equal(handsStart.hands.endsAt, undefined);
	const botFrames = await chefHost.next("states", ({ states }) => states.some(([id]) => id < 0));
	assert.ok(botFrames.states.some(([id, pose]) => id < 0 && pose[5] === handsStart.seed));
	const grid = [-10, 0, 10].flatMap((x) => [-10, 0, 10].map((z) => [-85 + x, z]));
	const [, botPose] = botFrames.states.find(([id]) => id === -1);
	let runnerFeet = [botPose[0][0] + 1.6, botPose[0][2]];
	let dodgerFeet = [-85, 0];
	const handsState = ([x, z], clock) => [[x, 0, z], 0, 0, true, true, handsStart.seed, clock()];
	const handsMotion = setInterval(() => {
		chefHost.send({ t: "state", state: handsState(runnerFeet, runnerNow) });
		chefGuest.send({ t: "state", state: handsState(dodgerFeet, dodgerNow) });
	}, 45);
	try {
		await delay(75);
		chefHost.send({ t: "shove", seed: handsStart.seed });
		const { target: botTarget } = await chefGuest.next("windup", ({ id }) => id === runner.id);
		assert.equal(botTarget, -1);
		await chefGuest.next("hit", ({ id, target }) => id === runner.id && target === botTarget);
		await chefGuest.next("states", ({ states }) =>
			states.some(([id, pose]) => id === botTarget && pose[0][1] > 0));
		for (const waveNumber of [1, 2, 3, 4]) {
			const { hands: warning } = await chefHost.next("hands", ({ hands }) => hands.round === waveNumber && !hands.wave?.resolved);
			const grabs = warning.wave.grabs;
			assert.equal(grabs.length, Math.min(3, waveNumber));
			assert.equal(new Set(grabs.map(({ x, z }) => [Math.sign(x + 85), Math.sign(z)].join(","))).size, grabs.length);
			assert.ok(grabs.every(({ x, z }) => Math.abs(x + 85) <= 10.80001 && Math.abs(z) <= 10.80001));
			dodgerFeet = grid.find(([x, z]) => grabs.every((grab) => Math.hypot(x - grab.x, z - grab.z) > grab.radius));
			assert.ok(dodgerFeet);
			runnerFeet = waveNumber === 4 ? [grabs[0].x, grabs[0].z] : dodgerFeet;
			const { hands: capture } = await chefHost.next("hands", ({ hands }) => hands.round === waveNumber && hands.wave?.resolved);
			assert.ok(capture.alive.includes(dodger.id));
			if (waveNumber === 4) {
				assert.equal(capture.wave.grabs[0].caught?.id, runner.id);
				assert.ok(!capture.alive.includes(runner.id));
			} else {
				assert.ok(capture.alive.includes(runner.id));
				assert.equal(capture.winner, undefined);
			}
		}
	} finally {
		clearInterval(handsMotion);
	}
	const watcher = connect(handsRoom, "Watcher");
	const welcome = await watcher.next("welcome");
	assert.ok(!welcome.hands.participants.includes(welcome.id));
	chefGuest.send({ t: "state", state: state(handsStart.seed, -85, -4, dodgerNow()) });
	const { hands: afterFall } = await chefHost.next("hands", ({ hands }) => !hands.alive.includes(dodger.id));
	const fall = afterFall.falls.find(({ caught }) => caught.id === dodger.id);
	assert.deepEqual(fall.caught.feet, [-85, -4, 0]);
	assert.equal(afterFall.winner, undefined);
	assert.deepEqual((await watcher.next("hands", ({ hands }) => hands.falls?.length)).hands.falls, afterFall.falls);
	assert.ok(afterFall.alive.every((id) => id < 0));

	const extraPlayers = [];
	for (let index = 0; index < 5; index++) {
		const client = connect(handsRoom, "Extra " + index);
		const { id } = await client.next("welcome");
		extraPlayers.push({ client, id });
	}
	chefHost.send({ t: "restart" });
	const restart = await chefHost.next("start");
	assert.equal(restart.mode, 2);
	assert.notEqual(restart.seed, handsStart.seed);
	assert.deepEqual(restart.hands.alive, [runner.id, dodger.id, welcome.id, ...extraPlayers.map(({ id }) => id)]);
	const shoveMotion = setInterval(() => {
		chefHost.send({ t: "state", state: state(restart.seed, -85, 0, runnerNow()) });
		chefGuest.send({ t: "state", state: state(restart.seed, -83, 0, dodgerNow()) });
	}, 45);
	try {
		await chefHost.next("states", ({ states }) => states.some(([id, pose]) => id === dodger.id && pose[5] === restart.seed));
		chefHost.send({ t: "shove", seed: restart.seed });
		await chefGuest.next("windup", ({ id, target }) => id === runner.id && target === dodger.id);
		await chefGuest.next("hit", ({ id, target }) => id === runner.id && target === dodger.id);
	} finally {
		clearInterval(shoveMotion);
	}
	for (const client of [chefGuest, watcher, ...extraPlayers.map(({ client }) => client)]) {
		await client.next("start", ({ seed }) => seed === restart.seed);
		client.send({ t: "state", state: state(restart.seed, -85, -4, runnerNow()) });
	}
	const { hands: finished } = await chefHost.next("hands", ({ hands }) => hands.winner !== undefined);
	assert.equal(finished.falls.length, 7);
	assert.ok(runnerNow() >= Math.max(...finished.falls.map(({ at }) => at)) + 2550);
	assert.equal(finished.winner, runner.id);
	assert.deepEqual(finished.alive, [runner.id]);
	chefHost.send({ t: "end" });
	await watcher.next("end");
	console.log("Cloudflare co-op smoke passed");
} finally {
	for (const socket of sockets) socket.close();
}
