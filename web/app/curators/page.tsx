"use client";

import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { Card, NotDeployed, PageTitle } from "@/components/ui";
import { CURATOR_NAMES, SERIES_HEX, fmt, pct } from "@/lib/chain";
import { useCurators, useHistory, usePool } from "@/lib/usePool";

type Row = {
  id: bigint;
  c: { owner: string; tickLower: number; tickUpper: number; active: boolean; liquidity: bigint; weight: bigint; alloc: bigint; lastScore: bigint; excessIndex: bigint; feeVote: number; nextTickLower: number; nextTickUpper: number };
  value: bigint;
};

export default function CuratorsPage() {
  const pool = usePool();
  const cur = useCurators();
  const hist = useHistory();
  const rows = ((cur.data?.[0]?.result ?? []) as unknown as Row[]).filter((r) => r.c.active || r.c.liquidity > 0n);
  const ids = rows.map((r) => Number(r.id));
  const spotTick = pool.spot?.[1];

  const chart = (hist.data ?? []).filter((p) => Object.keys(p.allocs).length > 0).map((p) => ({ epoch: p.epoch, ...Object.fromEntries(ids.map((i) => [`c${i}`, p.allocs[i] ?? 0])) }));

  return (
    <>
      <NotDeployed />
      <PageTitle kicker="Curators" title="Leaderboard">
        Weight and capital come only from measured excess return versus holding. Slot 0 is the passive full-range benchmark; it
        never leaves.
      </PageTitle>

      <Card>
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead className="text-left text-[11px] uppercase tracking-wider text-[var(--color-ink2)]">
              <tr>
                <th className="py-2 pr-3">Curator</th>
                <th className="pr-3 text-right">Capital</th>
                <th className="pr-3 text-right">Weight</th>
                <th className="pr-3 text-right">Last score vs hold</th>
                <th className="pr-3 text-right">Cumulative (index)</th>
                <th className="pr-3 text-right">Value</th>
                <th className="pr-3">Range (ticks)</th>
                <th className="text-right">Fee vote</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => {
                const i = Number(r.id);
                const score = Number(r.c.lastScore) / 1e18;
                const cum = Number(r.c.excessIndex) / 1e18 - 1;
                return (
                  <tr key={i} className="border-t border-white/5">
                    <td className="py-3 pr-3">
                      <div className="flex items-center gap-2">
                        <span className="h-2.5 w-2.5 rounded-sm" style={{ background: SERIES_HEX[i] }} />
                        <span className="font-medium">{CURATOR_NAMES[i] ?? `Curator #${i}`}</span>
                      </div>
                      <div className="num mt-0.5 text-[11px] text-[var(--color-ink2)]">{i === 0 ? "no owner" : `${r.c.owner.slice(0, 8)}…`}</div>
                    </td>
                    <td className="num pr-3 text-right font-semibold">{pct(r.c.alloc)}</td>
                    <td className="num pr-3 text-right">{pct(r.c.weight)}</td>
                    <td className={`num pr-3 text-right ${score >= 0 ? "text-emerald-300" : "text-rose-300"}`}>{(score * 100).toFixed(3)}%</td>
                    <td className={`num pr-3 text-right ${cum >= 0 ? "text-emerald-300" : "text-rose-300"}`}>{(cum * 100).toFixed(2)}%</td>
                    <td className="num pr-3 text-right">{fmt(r.value)}</td>
                    <td className="num pr-3 text-xs">
                      [{r.c.tickLower}, {r.c.tickUpper}]
                      {r.c.nextTickLower !== r.c.nextTickUpper && <span className="ml-1 text-[var(--color-cyan)]">→ [{r.c.nextTickLower}, {r.c.nextTickUpper}]</span>}
                    </td>
                    <td className="num text-right">{(r.c.feeVote / 10_000).toFixed(2)}%</td>
                  </tr>
                );
              })}
              {rows.length === 0 && (
                <tr>
                  <td colSpan={8} className="py-6 text-center text-[var(--color-ink2)]">No live data yet.</td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      <div className="mt-6 grid gap-6 lg:grid-cols-5">
        <Card className="lg:col-span-3" title="Capital allocation per epoch" sub="Rebuilt from CuratorScored events (getLogs, no backend).">
          <div className="h-72">
            {chart.length > 0 ? (
              <ResponsiveContainer>
                <AreaChart data={chart} stackOffset="expand" margin={{ left: 0, right: 8, top: 8 }}>
                  <CartesianGrid stroke="rgba(255,255,255,0.06)" vertical={false} />
                  <XAxis dataKey="epoch" stroke="#9aa0c3" fontSize={11} />
                  <YAxis stroke="#9aa0c3" fontSize={11} tickFormatter={(v) => `${Math.round(v * 100)}%`} />
                  <Tooltip
                    contentStyle={{ background: "#0d0f1c", border: "1px solid rgba(255,255,255,0.1)", borderRadius: 12 }}
                    formatter={(v, k) => [`${(Number(v) * 100).toFixed(1)}%`, CURATOR_NAMES[Number(String(k).slice(1))] ?? k]}
                    labelFormatter={(l) => `epoch ${l}`}
                  />
                  {ids.map((i) => (
                    <Area isAnimationActive={false} key={i} type="monotone" dataKey={`c${i}`} stackId="1" stroke="#05060d" strokeWidth={2} fill={SERIES_HEX[i]} fillOpacity={0.9} />
                  ))}
                </AreaChart>
              </ResponsiveContainer>
            ) : (
              <div className="grid h-full place-items-center text-sm text-[var(--color-ink2)]">{hist.isLoading ? "Loading events…" : "History appears after the first scored epoch."}</div>
            )}
          </div>
        </Card>

        <Card className="lg:col-span-2" title="Where each slice sits" sub="Live ranges vs the pool price (dashed).">
          <RangeChart rows={rows} spotTick={spotTick} />
        </Card>
      </div>
    </>
  );
}

function RangeChart({ rows, spotTick }: { rows: Row[]; spotTick?: number }) {
  const live = rows.filter((r) => r.c.tickUpper - r.c.tickLower < 200_000); // full-range drawn as a bar across
  const centre = spotTick ?? 0;
  const lo = centre - 4000;
  const hi = centre + 4000;
  const W = 360;
  const x = (t: number) => ((Math.max(lo, Math.min(hi, t)) - lo) / (hi - lo)) * W;
  const H = 44 * rows.length + 30;
  return (
    <svg viewBox={`0 0 ${W} ${H}`} className="w-full" role="img" aria-label="Curator ranges">
      {rows.map((r, k) => {
        const i = Number(r.id);
        const full = !live.includes(r);
        const x0 = full ? 0 : x(r.c.tickLower);
        const x1 = full ? W : x(r.c.tickUpper);
        return (
          <g key={i}>
            <rect x={x0} y={22 + k * 44} width={Math.max(2, x1 - x0)} height={14} rx={4} fill={SERIES_HEX[i]} opacity={r.c.alloc > 0n ? 0.9 : 0.3}>
              <title>{`${CURATOR_NAMES[i] ?? i}: [${r.c.tickLower}, ${r.c.tickUpper}]`}</title>
            </rect>
            <text x={Math.min(Math.max(0, x0), W - 120)} y={16 + k * 44} fontSize={10} fill="#efe9dc" fontFamily="var(--font-jetbrains)">
              {CURATOR_NAMES[i] ?? `#${i}`}
            </text>
          </g>
        );
      })}
      {spotTick !== undefined && <line x1={x(spotTick)} x2={x(spotTick)} y1={0} y2={H - 18} stroke="#eef0ff" strokeDasharray="4 4" />}
      <text x={0} y={H - 4} fontSize={10} fill="#9aa0c3">tick {lo}</text>
      <text x={W} y={H - 4} fontSize={10} fill="#9aa0c3" textAnchor="end">tick {hi}</text>
    </svg>
  );
}
