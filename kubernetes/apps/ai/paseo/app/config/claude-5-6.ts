// Temporary shim: expose Claude Opus 5.6 and Sonnet 5.6 on claude-bridge until
// @earendil-works/pi-ai adds them to its built-in Anthropic catalog. Once pi-ai
// ships both IDs, `extra` becomes empty and this extension is a no-op.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { getModels } from "@earendil-works/pi-ai/compat";

const EXTRA_MODELS = [
	{
		id: "claude-opus-5-6",
		name: "Claude Opus 5.6 1M",
		reasoning: true,
		input: ["text", "image"] as ("text" | "image")[],
		contextWindow: 1_000_000,
		maxTokens: 128_000,
		cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
	},
	{
		id: "claude-sonnet-5-6",
		name: "Claude Sonnet 5.6 1M",
		reasoning: true,
		input: ["text", "image"] as ("text" | "image")[],
		contextWindow: 1_000_000,
		maxTokens: 128_000,
		cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
	},
];

function isDatedAlias(id: string): boolean {
	return /-20\d{6}$/.test(id);
}

export default function (pi: ExtensionAPI) {
	const anthropic = getModels("anthropic").filter((m) => typeof m.id === "string" && !isDatedAlias(m.id));
	const existingIds = new Set(anthropic.map((m) => m.id));
	const extra = EXTRA_MODELS.filter((m) => !existingIds.has(m.id));
	if (extra.length === 0) return;

	const base = anthropic.map(({ id, name, reasoning, input, contextWindow, maxTokens, thinkingLevelMap }) => ({
		id,
		name,
		reasoning,
		input,
		contextWindow,
		maxTokens,
		thinkingLevelMap,
		cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
	}));

	pi.registerProvider("claude-bridge", {
		baseUrl: "claude-bridge",
		apiKey: "not-used",
		api: "claude-bridge",
		models: [...extra, ...base],
	});
}
