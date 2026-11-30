"use client";

import { Area, AreaChart, CartesianGrid, Legend, Line, LineChart, ReferenceLine, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { Card, PageTitle, Stat } from "@/components/ui";
import { simCsv, simSummary } from "@/gen/sim";

const NAMES = ["Passive", "Momentum", "Mean-reversion", "Jumper"];
const COL = ["#338ced", "#e76624", "#00a888", "#d28e05"];
const tip = { background: "#0d0f1c", border: "1px solid rgba(255,255,255,0.1)", borderRadius: 12 };

function parse() {
  const [head, ...lines] = simCsv.trim().split(/\r?\n/);
  const h = head.split(",");
  const rows = lines.map((l) => Object.fromEntries(l.split(",").map((v, i) => [h[i], v])));
  const W = 1e18;
  const alloc = rows.map((r) => ({ epoch: Number(r.epoch), ...Object.fromEntries(NAMES.map((n, i) => [n, Number(r[`a${i}`]) / W])) }));
  const cum = [0, 0, 0, 0];
  let nr = 0;
  let eq = 0;
  const excess: Record<string, number>[] = [];
  for (let t = 1; t < rows.length; t++) {
    const s = [0, 1, 2, 3].map((i) => Number(rows[t][`s${i}`]) / W);
    s.forEach((v, i) => (cum[i] += v));
    nr += s.reduce((a, v, i) => a + (Number(rows[t - 1][`a${i}`]) / W) * v, 0);
    eq += s.reduce((a, v) => a + v, 0) / 4;
    excess.push({ epoch: t, NoRegret: nr * 100, "Equal weight": eq * 100, ...Object.fromEntries(NAMES.map((n, i) => [n, cum[i] * 100])) });
  }
  const sw = rows.find((r) => r.regime === "range")?.epoch;
  return { alloc, excess, switchEpoch: sw ? Number(sw) - 1 : undefined };
}

export default function SimulationPage() {
  const { alloc, excess, switchEpoch } = parse();
  const s = simSummary.cumulativeExcessVsHodl;
  const p = (x: number) => `${(x * 100).toFixed(2)}%`;
  return (
    <>
      <PageTitle kicker="Backtest · Foundry simulation against real v4 PoolManager" title="Does capital find the right curator?">
        64 one-day epochs. The market trends for 32 days, then switches to mean-reverting with higher volatility. Noise traders generate
        fees, an arbitrageur keeps the pool on the oracle price, and an external market maker provides depth. Four curators compete in
        the same pool. Numbers below are exactly what <code>forge test --match-contract SimulationTest</code> produced.
      </PageTitle>

      <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="NoRegret" value={p(s.noRegret)} hint="cumulative excess vs holding" accent />
        <Stat label="Passive only" value={p(s.passiveOnly)} />
        <Stat label="Equal weight" value={p(s.equalWeight)} />
        <Stat label="Best in hindsight" value={p(s.bestSingleInHindsight.value)} hint={s.bestSingleInHindsight.curator} />
      </div>

      <div className="mt-6 grid gap-6 lg:grid-cols-2">
        <Card title="Capital allocation" sub="Hedge weights → floor 4% / cap 70%. Dashed line: regime switch.">
          <div className="mb-2 flex flex-wrap gap-4 text-xs text-[var(--color-ink2)]">
            {NAMES.map((n, i) => (
              <span key={n} className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-sm" style={{ background: COL[i] }} />{n}</span>
            ))}
          </div>
          <div className="h-80">
            <ResponsiveContainer>
              <AreaChart data={alloc} stackOffset="expand">
                <CartesianGrid stroke="rgba(255,255,255,0.06)" vertical={false} />
                <XAxis dataKey="epoch" stroke="#9aa0c3" fontSize={11} />
                <YAxis stroke="#9aa0c3" fontSize={11} tickFormatter={(v) => `${Math.round(v * 100)}%`} />
                <Tooltip contentStyle={tip} formatter={(v) => `${(Number(v) * 100).toFixed(1)}%`} labelFormatter={(l) => `epoch ${l}`} />
                
                {NAMES.map((n, i) => (
                  <Area isAnimationActive={false} key={n} type="monotone" dataKey={n} stackId="1" stroke="#05060d" strokeWidth={2} fill={COL[i]} fillOpacity={0.92} />
                ))}
                {switchEpoch && <ReferenceLine x={switchEpoch} stroke="#eef0ff" strokeDasharray="4 4" />}
              </AreaChart>
            </ResponsiveContainer>
          </div>
        </Card>
        <Card title="Cumulative excess return vs holding (%)" sub="Σ per-epoch (V_end + fees − V_hodl)/V_start at the oracle price.">
          <div className="h-80">
            <ResponsiveContainer>
              <LineChart data={excess}>
                <CartesianGrid stroke="rgba(255,255,255,0.06)" vertical={false} />
                <XAxis dataKey="epoch" stroke="#9aa0c3" fontSize={11} />
                <YAxis stroke="#9aa0c3" fontSize={11} tickFormatter={(v) => `${v}%`} />
                <Tooltip contentStyle={tip} formatter={(v) => `${Number(v).toFixed(2)}%`} labelFormatter={(l) => `epoch ${l}`} />
                <Legend wrapperStyle={{ fontSize: 12 }} />
                <ReferenceLine y={0} stroke="#9aa0c3" />
                {switchEpoch && <ReferenceLine x={switchEpoch} stroke="#eef0ff" strokeDasharray="4 4" />}
                {NAMES.map((n, i) => (
                  <Line isAnimationActive={false} key={n} dataKey={n} stroke={COL[i]} strokeWidth={1.5} strokeDasharray="5 4" dot={false} />
                ))}
                <Line isAnimationActive={false} dataKey="Equal weight" stroke="#e24d8b" strokeWidth={1.5} strokeDasharray="2 3" dot={false} />
                <Line isAnimationActive={false} dataKey="NoRegret" stroke="#9887ef" strokeWidth={3} dot={false} />
              </LineChart>
            </ResponsiveContainer>
          </div>
        </Card>
      </div>

      <Card className="mt-6" title="Honest reading">
        <ul className="list-disc space-y-2 pl-5 text-sm leading-relaxed text-[var(--color-ink2)]">
          <li>
            During the trend every curator lost to holding (LVR beats fees). NoRegret kept the bulk in the passive benchmark (best in that
            regime, {p(simSummary.perRegime.trend["Passive full-range (benchmark)"])}) but paid for the trial floors on the losers:{" "}
            {p(simSummary.perRegime.trend.noRegret)}.
          </li>
          <li>
            After the switch, mean reversion became the winner ({p(simSummary.perRegime.range["Mean-reversion (narrow)"])}) and Hedge moved
            capital to it within ~16 epochs, earning {p(simSummary.perRegime.range.noRegret)} in that regime.
          </li>
          <li>
            The curator designed to be bad (an overshooting narrow &quot;jumper&quot;) turned out best in hindsight: it sat out of the market during
            the trend and earned concentrated fees afterwards. You can&apos;t judge skill in advance — NoRegret measured it and finished{" "}
            {p(simSummary.regretVsBestInHindsight)} behind it, ahead of passive, equal-weight and two of four curators.
          </li>
          <li>
            Idle inventory averaged {p(simSummary.meanIdleShareOfNav)} of NAV (max {p(simSummary.maxIdleShareOfNav)}): rebalances use a
            bounded zero-fee self-swap, so large moves can leave some inventory idle until the next roll.
          </li>
        </ul>
      </Card>
    </>
  );
}
