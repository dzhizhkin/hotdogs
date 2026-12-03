import { Room } from "./room";

export { Room };

export interface Env {
	ROOMS: DurableObjectNamespace<Room>;
}

const ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

export default {
	async fetch(request, env) {
		const path = new URL(request.url).pathname;
		if (path === "/health" && request.method === "GET") {
			return Response.json({ service: "hotdogs-race", protocol: 2 });
		}
		if (path === "/rooms" && request.method === "POST") {
			for (let retry = 0; retry < 8; retry++) {
				const code = Array.from(crypto.getRandomValues(new Uint8Array(4)), (value) =>
					ALPHABET[value % ALPHABET.length]).join("");
				const ticket = await env.ROOMS.getByName(code).reserve();
				if (ticket) return Response.json({ code, ticket }, { status: 201 });
			}
			return Response.json({ error: "create_failed" }, { status: 503 });
		}
		const route = /^\/rooms\/([A-HJ-NP-Z2-9]{4})\/ws$/.exec(path);
		if (route && request.method === "GET") {
			return env.ROOMS.getByName(route[1]).fetch(request);
		}
		return new Response("Not found", { status: 404 });
	},
} satisfies ExportedHandler<Env>;
