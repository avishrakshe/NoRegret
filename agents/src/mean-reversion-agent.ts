// Mean-reversion curator: a narrow range anchored on the EMA of the oracle price.
import { runCurator, type Strategy } from "./curator.ts";

export const meanReversion: Strategy = async (h, t) => {
  let ema = h[0] ?? t;
  for (const x of h) ema += (x - ema) / 6;
  return { centre: Math.round(ema), half: 420, fee: 2500, why: `EMA(6) = ${Math.round(ema)}` };
};

if (import.meta.url === `file:///${process.argv[1]?.replace(/\\/g, "/")}`) {
  runCurator("mean-reversion", "AGENT_MEANREV_KEY", meanReversion, { once: process.argv.includes("--once") });
}
