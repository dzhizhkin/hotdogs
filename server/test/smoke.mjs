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
		async next(type, predicate = () => true) {
			const timeout = Date.now() + 5000;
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
	guest.send({ t: "end" });
	await third.next("end");
	console.log("Cloudflare co-op smoke passed");
} finally {
	for (const socket of sockets) socket.close();
}
