import { DurableObject } from "cloudflare:workers";
import type { Env } from "./index";
import { advanceFry, blocked, History, inReach, parseState, passFry, removePlayer, startFry, windup } from "./match";
import type { Attempt, Fry, State } from "./match";

import { advanceHands, catchHandsFall, HANDS_FALL_Y, handsSnapshot, moveHandsBots, removeHandsPlayer, startHands } from "./hands";
import type { Hands } from "./hands";

const MAX_PLAYERS = 8;
const MAX_BOTS = 10;
const EMPTY_ROOM_MS = 60_000;

interface RoomState {
	ticket: string;
	emptyUntil: number;
	nextId: number;
	leader: number;
	seed: number;
	started: number;
	mode: number;
	botCount?: number;
	difficulty?: number;
	revision?: number;
	participants?: number[];
	fry?: Fry;
	hands?: Hands;
}

interface Player {
	id: number;
	nick: string;
	readyRevision?: number;
	lastAttempt: number;
	readyAt: number;
	protectedUntil: number;
}

export class Room extends DurableObject<Env> {
	private room = this.ctx.storage.kv.get<RoomState>("room");
	private hostedBots = new Map<number, Pick<Player, "readyAt" | "protectedUntil">>();
	private histories = new Map<number, History>();
	private latest = new Map<number, State>();
	private attempts = new Map<number, Attempt>();
	private buffered = new Map<number, number>();
	private pendingStates = new Map<number, State>();
	private tick?: ReturnType<typeof setTimeout>;

	async reserve() {
		if (this.room && (!this.room.emptyUntil || this.room.emptyUntil > Date.now())) return null;
		const ticket = crypto.randomUUID();
		this.room = { ticket, emptyUntil: Date.now() + EMPTY_ROOM_MS, nextId: 1, leader: 0,
			seed: 0, started: 0, mode: 0 };
		this.save();
		await this.scheduleAlarm();
		return ticket;
	}

	async fetch(request: Request): Promise<Response> {
		if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") return new Response(null, { status: 426 });
		const [client, server] = Object.values(new WebSocketPair());
		this.ctx.acceptWebSocket(server);
		const sockets = this.players();
		const url = new URL(request.url);
		const nick = Array.from((url.searchParams.get("name") ?? "").trim()).slice(0, 16).join("");
		let error = "";
		if (!this.room || (this.room.emptyUntil && this.room.emptyUntil <= Date.now())) error = "not_found";
		else if (!nick) error = "bad_name";
		else if (sockets.length >= MAX_PLAYERS) error = "full";
		else if (this.room.ticket && url.searchParams.get("ticket") !== this.room.ticket) error = "not_found";
		if (error || !this.room) {
			this.send(server, { t: "error", error });
			server.close(4000, error);
			return new Response(null, { status: 101, webSocket: client });
		}
		const room = this.room;
		const id = room.nextId++;
		if (!room.leader) room.leader = id;
		room.ticket = "";
		room.emptyUntil = 0;
		this.attach(server, { id, nick, lastAttempt: 0, readyAt: 0, protectedUntil: 0 });
		this.save();
		this.send(server, { t: "welcome", id, now: Date.now(), ...this.snapshot() });
		this.broadcast({ t: "players", ...this.roster() }, server);
		await this.scheduleAlarm();
		return new Response(null, { status: 101, webSocket: client });
	}

	async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer) {
		const player = this.player(ws);
		const room = this.room;
		if (!player || !room || typeof raw !== "string" || raw.length > 4096) return;
		let msg: Record<string, unknown>;
		try {
			msg = JSON.parse(raw);
		} catch {
			return;
		}
		if (!msg || typeof msg !== "object") return;
		const now = Date.now();
		if (msg.t === "ping" && Number.isSafeInteger(msg.sent)) {
			this.send(ws, { t: "pong", sent: msg.sent, now });
			return;
		}
		if (room.fry && advanceFry(room.fry, now)) await this.fryChanged();
		switch (msg.t) {
			case "setup": {
				const { mode, botCount, difficulty } = msg;
				if (room.started || player.id !== room.leader ||
					(mode !== 0 && mode !== 1 && mode !== 2) ||
					typeof botCount !== "number" || !Number.isInteger(botCount) || botCount < 0 || botCount > MAX_BOTS ||
					(difficulty !== 1 && difficulty !== 2 && difficulty !== 3)) return;
				if (mode === room.mode && botCount === (room.botCount ?? 0) && difficulty === (room.difficulty ?? 2)) return;
				Object.assign(room, { mode, botCount, difficulty, revision: (room.revision ?? 0) + 1 });
				this.save();
				this.broadcast({ t: "players", ...this.roster() });
				return;
			}
			case "ready":
				if (room.started || msg.revision !== (room.revision ?? 0) || typeof msg.ready !== "boolean") return;
				player.readyRevision = msg.ready ? (room.revision ?? 0) : undefined;
				this.attach(ws, player);
				this.broadcast({ t: "players", ...this.roster() });
				return;
			case "start": {
				if (room.started || player.id !== room.leader || msg.revision !== (room.revision ?? 0)) return;
				const players = this.players();
				if (players.some(({ readyRevision }) => readyRevision !== (room.revision ?? 0))) return;
				if (room.mode !== 0 && players.length + (room.botCount ?? 0) < 2) return;
				await this.start(players.map(({ id }) => id), now);
				return;
			}
			case "bot_states": {
				if (!room.started || room.mode === 2 || player.id !== room.leader ||
					!Array.isArray(msg.states) || msg.states.length > MAX_BOTS) return;
				let changed = false;
				for (const entry of msg.states) {
					if (!Array.isArray(entry) || !this.isHostedBot(entry[0])) continue;
					const [id, value] = entry;
					const state = parseState(value, room.seed, now);
					if (!state || (room.fry && !room.fry.alive.includes(id))) continue;
					if (!this.storeState(id, state, !!room.fry && state[0][1] < -2.4)) continue;
					if (room.fry && state[0][1] < -2.4 && removePlayer(room.fry, id, now)) changed = true;
				}
				if (changed) await this.fryChanged();
				return;
			}
			case "end":
				if (player.id === room.leader && room.started) await this.end({ t: "end" });
				return;
			case "state": {
				const state = parseState(msg.state, room.seed, now);
				if (!state) return;
				const fallingOut = (room.fry && state[0][1] < -2.4) || (room.hands && state[0][1] < HANDS_FALL_Y);
				if (!this.storeState(player.id, state, !!fallingOut)) return;
				if (room.fry && fallingOut && removePlayer(room.fry, player.id, now)) {
					await this.fryChanged();
				}
				if (room.hands) {
					const fell = fallingOut && catchHandsFall(room.hands, player.id, state[0], now);
					if (advanceHands(room.hands, now, this.histories) || fell) await this.handsChanged();
				}
				return;
			}
		}
		if (!room.started || msg.seed !== room.seed) return;
		if (msg.t === "finish" && room.mode === 0) {
			if (msg.bot !== undefined && (player.id !== room.leader || !this.isHostedBot(msg.bot))) return;
			const id = typeof msg.bot === "number" ? msg.bot : player.id;
			await this.end({ t: "winner", id, nick: id < 0 ? "" : player.nick, time: Math.max(0, (now - room.started) / 1000) });
		} else if (msg.t === "shove" && (room.mode === 0 || (room.hands && this.handsCanShove(room.hands, player.id))) &&
			player.readyAt <= now) {
			this.buffered.set(player.id, now + 180);
			this.queueTick();
		} else if (msg.t === "bot_shove" && player.id === room.leader && this.isHostedBot(msg.id)) {
			const id = msg.id;
			const fry = room.fry;
			const bot = this.hostedBot(id);
			const attacker = this.latest.get(id);
			if (!attacker || now - attacker[6] > 250 || bot.readyAt > now ||
				(fry && (fry.holder !== id || !fry.deadline))) return;
			const nearest = this.nearestShoveTarget(id, attacker, now, undefined, fry);
			if (!nearest) return;
			const attempt = windup(attacker, nearest[1], nearest[0], now, fry);
			attempt.carrying = !!fry;
			bot.readyAt = now + 4000;
			this.attempts.set(id, attempt);
			this.broadcast({ t: "windup", id, target: nearest[0], direction: attempt.direction });
			this.queueTick();
		} else if (msg.t === "pass" && room.fry) {
			this.startPass(ws, player, msg, room.fry, now);
		}
	}

	async webSocketClose(ws: WebSocket) {
		const player = this.player(ws);
		const room = this.room;
		if (!player || !room) return;
		ws.serializeAttachment(null);
		this.histories.delete(player.id);
		this.latest.delete(player.id);
		this.pendingStates.delete(player.id);
		this.attempts.delete(player.id);
		this.buffered.delete(player.id);
		const remaining = this.players();
		const hostLeft = room.leader === player.id;
		if (hostLeft) room.leader = remaining[0]?.id ?? 0;
		this.broadcast({ t: "left", id: player.id, ...this.roster() }, ws);
		if (!remaining.length) {
			room.emptyUntil = Date.now() + EMPTY_ROOM_MS;
			await this.end({ t: "end" });
		} else if (hostLeft && room.started && room.mode !== 2 && (room.botCount ?? 0) > 0) {
			await this.end({ t: "end", reason: "host_left" });
		} else if (room.fry && removePlayer(room.fry, player.id, Date.now())) {
			await this.fryChanged();
		} else if (room.hands && removeHandsPlayer(room.hands, player.id, Date.now())) {
			await this.handsChanged();
		} else {
			this.save();
		}
	}

	async webSocketError(ws: WebSocket) {
		await this.webSocketClose(ws);
	}

	async alarm() {
		if (!this.room) return;
		const now = Date.now();
		if (this.room.emptyUntil && now >= this.room.emptyUntil) {
			this.ctx.storage.kv.delete("room");
			this.room = undefined;
			return;
		}
		if (this.room.hands && this.room.hands.winner === undefined) this.queueTick();
		if (this.room.fry && advanceFry(this.room.fry, now)) await this.fryChanged();
		else if (this.room.hands && advanceHands(this.room.hands, now, this.histories)) await this.handsChanged();
		else await this.scheduleAlarm();
	}

	private async start(ids: number[], now: number) {
		const room = this.room!;
		const botCount = room.botCount ?? 0;
		const botIds = Array.from({ length: botCount }, (_, index) => -1 - index);
		room.seed = (crypto.getRandomValues(new Uint32Array(1))[0] || 1);
		room.started = now;
		room.participants = [...ids, ...botIds];
		room.fry = room.mode === 1 ? startFry([...room.participants], now) : undefined;
		room.hands = room.mode === 2 ? startHands(ids, now, botCount, room.difficulty ?? 2) : undefined;
		this.resetMotion();
		for (const ws of this.ctx.getWebSockets()) {
			const player = this.player(ws);
			if (player) this.attach(ws, { ...player, readyRevision: undefined, lastAttempt: 0, readyAt: 0, protectedUntil: 0 });
		}
		this.save();
		this.broadcast({ t: "start", ...this.snapshot() });
		if (room.hands) this.queueTick();
		await this.scheduleAlarm();
	}

	private async end(message: object) {
		this.room!.started = 0;
		this.room!.fry = undefined;
		this.room!.hands = undefined;
		this.room!.participants = undefined;
		this.room!.revision = (this.room!.revision ?? 0) + 1;
		this.resetMotion();
		this.save();
		this.broadcast({ ...message, ...this.roster() });
		await this.scheduleAlarm();
	}

	private resetMotion() {
		this.hostedBots.clear();
		this.histories.clear();
		this.latest.clear();
		this.attempts.clear();
		this.buffered.clear();
		this.pendingStates.clear();
	}

	private async fryChanged() {
		this.save();
		this.broadcast({ t: "fry", fry: this.room!.fry });
		await this.scheduleAlarm();
	}

	private async handsChanged() {
		this.save();
		this.broadcast({ t: "hands", seed: this.room!.seed, hands: handsSnapshot(this.room!.hands) });
		await this.scheduleAlarm();
	}

	private async scheduleAlarm() {
		const time = this.room?.emptyUntil || this.room?.fry?.breakUntil || this.room?.fry?.deadline || this.room?.hands?.nextAt;
		if (time) await this.ctx.storage.setAlarm(time);
		else await this.ctx.storage.deleteAlarm();
	}

	private startPass(ws: WebSocket, player: Player, msg: Record<string, unknown>, fry: Fry, now: number) {
		const { attempt, target, view } = msg;
		if (typeof attempt !== "number" || !Number.isSafeInteger(attempt) || attempt <= player.lastAttempt) return;
		player.lastAttempt = attempt;
		this.attach(ws, player);
		const attacker = parseState(msg.state, this.room!.seed, now);
		let reason = "";
		if (msg.round !== fry.round || !fry.deadline || now >= fry.deadline) reason = "round ended";
		else if (typeof target !== "number" || target === player.id ||
			!fry.alive.includes(player.id) || !fry.alive.includes(target)) reason = "no eligible target";
		else if (target === blocked(fry, player.id, now)) reason = "return lock";
		else if (player.readyAt > now || this.protectedPair(player.id, target, now)) reason = "cooldown or protection";
		else if (!attacker || typeof view !== "number" || !Number.isSafeInteger(view) ||
			view < attacker[6] - 300 || view > attacker[6] + 50) reason = "stale input";
		else {
			const victim = this.histories.get(target)?.at(view);
			if (victim && inReach(attacker, victim, false, true)) {
				this.record(player.id, attacker);
				const pending = windup(attacker, victim, target, now, fry, attempt);
				pending.carrying = fry.holder === player.id;
				this.beginAttempt(ws, player, pending, now);
				return;
			}
			reason = "out of reach or missing samples";
		}
		this.send(ws, { t: "pass_result", attempt, result: "reject " + reason });
	}

	private isHostedBot(id: unknown): id is number {
		return this.room!.mode !== 2 && typeof id === "number" && Number.isInteger(id) &&
			id < 0 && id >= -(this.room!.botCount ?? 0);
	}

	private hostedBot(id: number) {
		let bot = this.hostedBots.get(id);
		if (!bot) {
			bot = { readyAt: 0, protectedUntil: 0 };
			this.hostedBots.set(id, bot);
		}
		return bot;
	}

	private storeState(id: number, state: State, fallingOut: boolean) {
		const previous = this.latest.get(id);
		if (previous && (state[6] <= previous[6] ||
			(!fallingOut && state[6] - previous[6] < 30 && state[3] === previous[3] && state[4] === previous[4]))) return false;
		this.record(id, state);
		this.pendingStates.set(id, state);
		this.queueTick();
		return true;
	}

	private record(id: number, state: State) {
		let history = this.histories.get(id);
		if (!history) this.histories.set(id, history = new History());
		if (history.add(state)) this.latest.set(id, state);
	}

	private beginAttempt(ws: WebSocket, player: Player, attempt: Attempt, now: number) {
		player.readyAt = now + 4000;
		this.attach(ws, player);
		this.attempts.set(player.id, attempt);
		this.broadcast({ t: "windup", id: player.id, target: attempt.target, direction: attempt.direction });
		this.queueTick();
	}

	private queueTick() {
		this.tick ??= setTimeout(() => {
			this.tick = undefined;
			this.updateMotion();
		}, 25);
	}

	private updateMotion() {
		const room = this.room;
		if (!room) return;
		const now = Date.now();
		const hands = room.hands;
		if (hands && hands.winner === undefined) {
			let changed = false;
			for (const [id, state] of moveHandsBots(hands, now, room.seed)) {
				this.record(id, state);
				this.pendingStates.set(id, state);
				if (state[0][1] < HANDS_FALL_Y && catchHandsFall(hands, id, state[0], now)) changed = true;
			}
			if (advanceHands(hands, now, this.histories) || changed) void this.handsChanged();
			if (hands.winner === undefined && hands.bots.some(({ id }) => hands.alive.includes(id))) this.queueTick();
		}
		if (this.pendingStates.size) {
			for (const ws of this.ctx.getWebSockets()) {
				const player = this.player(ws);
				if (player) {
					const states = [...this.pendingStates].filter(([id]) => id !== player.id);
					if (states.length) this.send(ws, { t: "states", states });
				}
			}
			this.pendingStates.clear();
		}
		const connections = new Map(this.ctx.getWebSockets().flatMap((ws) => {
			const player = this.player(ws);
			return player ? [[player.id, { ws, player }] as const] : [];
		}));
		for (const [id, expires] of this.buffered) {
			const sender = connections.get(id);
			if (!sender || expires < now) {
				this.buffered.delete(id);
				continue;
			}
			const attacker = this.latest.get(id);
			if (!attacker || now - attacker[6] > 250 || sender.player.readyAt > now) continue;
			if (hands && !this.handsCanShove(hands, id)) {
				this.buffered.delete(id);
				continue;
			}
			const nearest = this.nearestShoveTarget(id, attacker, now, hands);
			if (nearest) {
				this.buffered.delete(id);
				this.beginAttempt(sender.ws, sender.player, windup(attacker, nearest[1], nearest[0], now), now);
			}
		}
		for (const bot of hands?.bots ?? []) {
			if (bot.readyAt > now || !hands || !this.handsCanShove(hands, bot.id)) continue;
			const attacker = this.latest.get(bot.id);
			if (!attacker || now - attacker[6] > 250) continue;
			const nearest = this.nearestShoveTarget(bot.id, attacker, now, hands);
			if (!nearest) continue;
			const attempt = windup(attacker, nearest[1], nearest[0], now);
			bot.readyAt = now + 4000;
			this.attempts.set(bot.id, attempt);
			this.broadcast({ t: "windup", id: bot.id, target: attempt.target, direction: attempt.direction });
		}
		for (const [id, attempt] of this.attempts) {
			if (attempt.contact > now) continue;
			const sender = connections.get(id);
			const victim = connections.get(attempt.target);
			const fry = room.fry;
			const live = (!fry || (fry.round === attempt.round && fry.deadline > now &&
				fry.alive.includes(id) && fry.alive.includes(attempt.target))) &&
				(!hands || (this.handsCanShove(hands, id) && this.handsCanShove(hands, attempt.target)));
			const attacker = this.latest.get(id);
			const target = this.latest.get(attempt.target);
			if (fry && live && attacker && target && now < attempt.contact + 200 &&
				Math.min(attacker[6], target[6]) < attempt.contact) continue;
			this.attempts.delete(id);
			const a = fry ? this.histories.get(id)?.at(attempt.contact) : attacker;
			const b = fry ? this.histories.get(attempt.target)?.at(attempt.contact) : target;
			let result = "miss contact range";
			const victimBot = hands?.bots.find((bot) => bot.id === attempt.target);
			const hostedVictim = this.isHostedBot(attempt.target) ? this.hostedBot(attempt.target) : undefined;
			if (live && (sender || id < 0) && (victim || victimBot || hostedVictim) && a && b && (fry || now - Math.min(a[6], b[6]) <= 250) &&
				inReach(a, b, true, !!fry) && !this.protectedPair(id, attempt.target, now)) {
				if (victim) {
					victim.player.protectedUntil = now + 900;
					this.attach(victim.ws, victim.player);
				}
				if (hostedVictim) hostedVictim.protectedUntil = now + 900;
				if (victimBot) {
					victimBot.protectedUntil = now + 900;
					victimBot.knock = [attempt.direction[0] * 10.5, attempt.direction[2] * 10.5];
					victimBot.fallSpeed = -3.4;
				}
				const passed = fry && attempt.carrying && passFry(fry, id, attempt.target, now);
				if (passed) {
					this.save();
					this.broadcast({ t: "fry", fry });
				}
				this.broadcast({ t: "hit", id, target: attempt.target, direction: attempt.direction, position: b[0] });
				result = passed ? "passed" : "hit without pass";
			}
			if (sender && attempt.id !== undefined) this.send(sender.ws, { t: "pass_result", attempt: attempt.id, result });
		}
		if (this.buffered.size || this.attempts.size) this.queueTick();
	}

	private handsCanShove(hands: Hands, id: number) {
		return hands.winner === undefined && hands.alive.includes(id);
	}

	private nearestShoveTarget(id: number, attacker: State, now: number, hands?: Hands, fry?: Fry) {
		const rivals = [...this.latest].filter(([target, state]) => target !== id &&
			(!hands || this.handsCanShove(hands, target)) &&
			(!fry || (fry.alive.includes(target) && target !== blocked(fry, id, now))) && now - state[6] <= 250 &&
			inReach(attacker, state, false, !!fry) && !this.protectedPair(id, target, now));
		rivals.sort((a, b) => this.distance(attacker, a[1]) - this.distance(attacker, b[1]));
		return rivals[0];
	}

	private distance(a: State, b: State) {
		return Math.hypot(a[0][0] - b[0][0], a[0][2] - b[0][2]);
	}

	private protectedPair(id: number, target: number, now: number) {
		return this.players().some((player) => (player.id === id || player.id === target) && player.protectedUntil > now) ||
			(this.hostedBots.get(id)?.protectedUntil ?? 0) > now || (this.hostedBots.get(target)?.protectedUntil ?? 0) > now ||
			!!this.room?.hands?.bots.some((bot) => (bot.id === id || bot.id === target) && bot.protectedUntil > now);
	}

	private roster() {
		const { leader, mode, botCount = 0, difficulty = 2, revision = 0 } = this.room!;
		const players = this.players();
		return { leader, players: players.map(({ id, nick }) => [id, nick]),
			setup: { mode, botCount, difficulty, revision },
			ready: players.filter((player) => player.readyRevision === revision).map(({ id }) => id) };
	}

	private snapshot() {
		const { seed, started, mode, fry, hands, participants } = this.room!;
		return { ...this.roster(), seed, started, mode, participants, fry, hands: handsSnapshot(hands) };
	}

	private players() {
		return this.ctx.getWebSockets()
			.map((ws) => this.player(ws))
			.filter((player): player is Player => player != null)
			.sort((a, b) => a.id - b.id);
	}

	private player(ws: WebSocket): Player | null {
		return ws.deserializeAttachment() as Player | null;
	}

	private attach(ws: WebSocket, player: Player) {
		ws.serializeAttachment(player);
	}

	private send(ws: WebSocket, message: object) {
		if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(message));
	}

	private broadcast(message: object, except?: WebSocket) {
		for (const ws of this.ctx.getWebSockets()) if (ws !== except) this.send(ws, message);
	}

	private save() {
		this.ctx.storage.kv.put("room", this.room!);
	}
}
