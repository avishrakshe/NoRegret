import { simCsv, simSummary } from "@/gen/sim";

export const SIM_NAMES = ["Passive", "Momentum", "Mean-reversion", "Jumper"];
export const SIM_COLORS = ["#338ced", "#e76624", "#00a888", "#d28e05"];
export { simSummary };

export type SimRow = { epoch: number; regime: "trend" | "range"; price: number; alloc: number[]; score: number[]; navOverHodl: number };

export function simRows(): SimRow[] {
  const [head, ...lines] = simCsv.trim().split(/\r?\n/);
  const h = head.split(",");
  return lines.map((l) => {
    const r = Object.fromEntries(l.split(",").map((v, i) => [h[i], v]));
    return {
      epoch: Number(r.epoch),
      regime: r.regime as "trend" | "range",
      price: Math.pow(1.0001, Number(r.tick)),
      alloc: [0, 1, 2, 3].map((i) => Number(r[`a${i}`]) / 1e18),
      score: [0, 1, 2, 3].map((i) => Number(r[`s${i}`]) / 1e18),
      navOverHodl: Number(r.nav) / Number(r.hodl),
    };
  });
}
