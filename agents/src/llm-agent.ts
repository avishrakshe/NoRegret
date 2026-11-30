// LLM curator: Claude reads recent oracle ticks and picks a range. Disabled unless ANTHROPIC_API_KEY is set
// (or another Anthropic credential the SDK can resolve). The agent key can ONLY submit ranges, so even a bad or
// manipulated model output can at worst earn a low score; it can never move funds.
import Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import { z } from "zod";
import { runCurator, type Strategy } from "./curator.ts";

const Decision = z.object({
  centre_offset_ticks: z.number().int().describe("range centre relative to the current oracle tick, within +-1000"),
  half_width_ticks: z.number().int().describe("half the range width, between 120 and 3000 ticks"),
  fee_pips: z.number().int().describe("fee vote in hundredths of a bip, between 100 and 30000"),
  reasoning: z.string().describe("one sentence"),
});

const client = new Anthropic();

export const llm: Strategy = async (h, t) => {
  const recent = h.slice(-30).map((x) => x - t);
  const response = await client.messages.parse({
    model: "claude-opus-5-5",
    max_tokens: 2000,
    output_config: { effort: "low", format: zodOutputFormat(Decision) },
    system:
      "You are a liquidity curator for a Uniswap v4 pool. Each epoch your slice is scored as " +
      "(position value + fees - value of simply holding) / starting value, at an oracle price. " +
      "Narrow ranges earn more fees per unit capital while the price stays inside but lose more when it trends through. " +
      "Pick the range for the next 10-minute epoch.",
    messages: [
      {
        role: "user",
        content: `Oracle ticks over recent observations, relative to now (oldest first): ${JSON.stringify(recent)}. ` +
          `1 tick = 0.01% price move. Tick spacing is 60.`,
      },
    ],
  });
  if (response.stop_reason === "refusal" || !response.parsed_output) {
    throw new Error(`no decision (stop_reason=${response.stop_reason}); keeping the current range`);
  }
  const d = response.parsed_output;
  const half = Math.max(120, Math.min(3000, d.half_width_ticks));
  const fee = Math.max(100, Math.min(30000, d.fee_pips));
  return { centre: t + Math.max(-1000, Math.min(1000, d.centre_offset_ticks)), half, fee, why: `claude: ${d.reasoning}` };
};

if (import.meta.url === `file:///${process.argv[1]?.replace(/\\/g, "/")}`) {
  if (!process.env.ANTHROPIC_API_KEY && !process.env.ANTHROPIC_AUTH_TOKEN) {
    console.log("[llm] ANTHROPIC_API_KEY not set: LLM curator disabled (the deterministic agents still run).");
  } else {
    runCurator("llm", "AGENT_LLM_KEY", llm, { once: process.argv.includes("--once") });
  }
}
