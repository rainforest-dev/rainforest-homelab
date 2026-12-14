export type Backend = {
	url: string;
	forwardGithubToken: boolean;
	hostnameOnly?: boolean;
	// Fixed backend path, for a backend that serves MCP somewhere other than /mcp.
	path?: string;
	gateway?: { header: string; secretEnv: string; prefix?: string }[];
};

export type Identity = {
	login: string;
	email: string;
	accessToken: string;
};

export const BACKENDS: Record<string, Backend> = {
	"calibre-mcp": {
		url: "https://personal-calibre-internal.rainforest.tools",
		forwardGithubToken: false,
		hostnameOnly: true,
		// Under calibre's base path; the app redirects /mcp here, but a redirect costs a round trip.
		path: "/books/mcp",
		gateway: [{ header: "x-calibre-gateway", secretEnv: "CALIBRE_GATEWAY_SECRET" }],
	},
	// The whole library: search_library over every collection, plus the book and notebook
	// tools, which the hall forwards to calibre and personal-notebook.
	"library-mcp": {
		url: "https://library-mcp-internal.rainforest.tools",
		forwardGithubToken: false,
		hostnameOnly: true,
		path: "/api/mcp",
		gateway: [{ header: "x-library-gateway", secretEnv: "LIBRARY_GATEWAY_SECRET" }],
	},
	"memories-mcp": {
		url: "https://memories-mcp-internal.rainforest.tools",
		forwardGithubToken: false,
		hostnameOnly: true,
		gateway: [{ header: "x-memories-gateway", secretEnv: "MEMORIES_GATEWAY_SECRET" }],
	},
	// n8n's instance-level MCP server. The Worker swaps its own OAuth token for the n8n MCP
	// access token, so clients never see the n8n token.
	"n8n-mcp": {
		url: "https://n8n-mcp-internal.rainforest.tools",
		forwardGithubToken: false,
		hostnameOnly: true,
		path: "/mcp-server/http",
		gateway: [{ header: "Authorization", secretEnv: "N8N_MCP_TOKEN", prefix: "Bearer " }],
	},
	// Shared agent memory (Hindsight), one host per bank. Each host reaches only its own bank's
	// MCP endpoint, and the tunnel rule on agentmem-internal matches nothing else. Hindsight
	// checks the API key; each bank's own tool allowlist keeps shared read-only.
	...agentmemBackends(["personal", "shared", "work"]),
};

function agentmemBackends(banks: string[]): Record<string, Backend> {
	return Object.fromEntries(
		banks.map((bank) => [
			`agentmem-${bank}-mcp`,
			{
				url: "https://agentmem-internal.rainforest.tools",
				forwardGithubToken: false,
				hostnameOnly: true,
				path: `/mcp/${bank}/`,
				gateway: [{ header: "Authorization", secretEnv: "AGENTMEM_API_KEY", prefix: "Bearer " }],
			},
		]),
	);
}

export const DEFAULT_BACKEND: Backend = {
	url: "https://docker-mcp-internal.rainforest.tools",
	forwardGithubToken: true,
	gateway: [
		{ header: "CF-Access-Client-Id", secretEnv: "CF_ACCESS_CLIENT_ID" },
		{ header: "CF-Access-Client-Secret", secretEnv: "CF_ACCESS_CLIENT_SECRET" },
	],
};

const IDENTITY_HEADERS = ["X-Forwarded-User", "X-Forwarded-Login", "X-GitHub-User", "X-GitHub-Token"];

export function resolveBackend(hostname: string, searchParams: URLSearchParams): Backend {
	const byHost = BACKENDS[hostname.split(".")[0]];
	if (byHost) return byHost;
	const named = searchParams.get("backend");
	const byQuery = named ? BACKENDS[named] : undefined;
	if (byQuery && !byQuery.hostnameOnly) return byQuery;
	return DEFAULT_BACKEND;
}

export function backendHeaders(
	incoming: Headers,
	backend: Backend,
	identity: Identity,
	env: Record<string, unknown>,
): Headers | { error: string } {
	const headers = new Headers(incoming);
	headers.delete("Authorization");
	for (const name of IDENTITY_HEADERS) headers.delete(name);
	for (const known of [...Object.values(BACKENDS), DEFAULT_BACKEND]) {
		for (const gate of known.gateway ?? []) headers.delete(gate.header);
	}

	headers.set("X-Forwarded-Login", identity.login);
	if (backend.forwardGithubToken) {
		headers.set("X-Forwarded-User", identity.email);
		headers.set("X-GitHub-User", identity.login);
		headers.set("X-GitHub-Token", identity.accessToken);
	}

	for (const gate of backend.gateway ?? []) {
		const secret = env[gate.secretEnv];
		if (typeof secret !== "string" || secret === "") {
			return { error: `${gate.secretEnv} is not configured` };
		}
		headers.set(gate.header, `${gate.prefix ?? ""}${secret}`);
	}
	return headers;
}
