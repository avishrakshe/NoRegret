// Runs the keeper/market and every curator agent in one process (handy for the live demo).
import { runCurator } from "./curator.ts";
import { llm } from "./llm-agent.ts";
import { meanReversion } from "./mean-reversion-agent.ts";
import { momentum } from "./momentum-agent.ts";

await import("./keeper.ts");
runCurator("momentum", "AGENT_MOMENTUM_KEY", momentum);
runCurator("mean-reversion", "AGENT_MEANREV_KEY", meanReversion);
if (process.env.ANTHROPIC_API_KEY || process.env.ANTHROPIC_AUTH_TOKEN) runCurator("llm", "AGENT_LLM_KEY", llm);
else console.log("[llm] disabled (no ANTHROPIC_API_KEY)");
