// Momentum curator: a wide range shifted ahead of the recent trend.
import { runCurator, type Strategy } from "./curator.ts";

export const momentum: Strategy = async (h, t) => {
  const lookback = Math.min(h.length - 1, 10);
  const trend = lookback > 0 ? t - h[h.length - 1 - lookback] : 0;
  return { centre: t + trend, half: 1800, fee: 3000, why: `trend over last ${lookback} obs = ${trend} ticks` };
};

if (import.meta.url === `file:///${process.argv[1]?.replace(/\\/g, "/")}`) {
  runCurator("momentum", "AGENT_MOMENTUM_KEY", momentum, { once: process.argv.includes("--once") });
}
