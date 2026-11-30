"use client";

import { useEffect, useState } from "react";
import { useWaitForTransactionReceipt, useWriteContract } from "wagmi";
import { Card, NotDeployed, PageTitle, Stat, TxLink } from "@/components/ui";
import { addr, deployed, fmt, hookAbi, tickToPrice } from "@/lib/chain";
import { usePool } from "@/lib/usePool";

export default function PoolPage() {
  const p = usePool();
  const { mutateAsync, data: hash, isPending } = useWriteContract();
  const receipt = useWaitForTransactionReceipt({ hash });
  const [now, setNow] = useState(0);
  useEffect(() => {
    const id = setInterval(() => setNow((n) => n + 1), 1000);
    return () => clearInterval(id);
  }, []);
  useEffect(() => setNow(0), [p.untilRoll]);
  useEffect(() => {
    if (receipt.isSuccess) p.refetch();
  }, [receipt.isSuccess]); // eslint-disable-line react-hooks/exhaustive-deps

  const left = p.untilRoll === undefined ? undefined : Math.max(0, Number(p.untilRoll) - now);
  const idleValue = p.idle && p.spot ? Number(p.idle[1]) / 1e18 + (Number(p.idle[0]) / 1e18) * tickToPrice(p.spot[1]) : undefined;

  return (
    <>
      <NotDeployed />
      <PageTitle kicker="Uniswap v4 hook · UHI11 curated liquidity" title={<>The pool that <span className="neon-text">learns</span> who should manage it.</>}>
        Curators — people or AI agents — each run a slice of one Uniswap v4 pool. Every epoch NoRegret scores each slice against
        simply holding its tokens, at an oracle price, and moves capital toward the curators who actually make LPs money using the
        Hedge rule from online learning. Curators can only submit ranges. They can never touch the funds.
      </PageTitle>

      <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="Net asset value" value={p.nav !== undefined ? fmt(p.nav) : "—"} hint="token1 units, at the oracle price" accent />
        <Stat label="Curated swap fee" value={p.fee !== undefined ? `${(p.fee / 10_000).toFixed(2)}%` : "—"} hint="capital-weighted median of curator votes" />
        <Stat label="Epoch" value={p.epoch ?? "—"} hint={left === undefined ? "" : left === 0 ? "roll is due" : `next roll in ${Math.floor(left / 60)}m ${left % 60}s`} />
        <Stat label="Spot price" value={p.spot ? tickToPrice(p.spot[1]).toFixed(4) : "—"} hint={p.spot ? `tick ${p.spot[1]} · idle ${idleValue?.toFixed(2)}` : ""} />
      </div>

      <div className="mt-6 grid gap-4 md:grid-cols-3">
        <Card title="Roll the epoch" sub="Permissionless. Scores every slice, Hedge-updates weights, pays performance fees, redeploys every slice — in one PoolManager unlock. The caller earns a keeper reward.">
          <button
            className="btn btn-primary w-full"
            disabled={!deployed || left !== 0 || isPending || receipt.isLoading}
            onClick={() => mutateAsync({ address: addr.hook, abi: hookAbi, functionName: "rollEpoch" })}
          >
            {isPending ? "Confirm in wallet…" : receipt.isLoading ? "Rolling…" : left === 0 ? "Roll epoch" : "Not due yet"}
          </button>
          <div className="mt-2 flex items-center justify-between text-xs text-[var(--color-ink2)]">
            <span>{receipt.isSuccess ? "Rolled ✓" : receipt.isError ? "Reverted" : ""}</span>
            <TxLink hash={hash} />
          </div>
        </Card>
        <Card title="Shares outstanding" sub="nrLP is the vault token. Withdrawals are in kind, pro-rata, need no price, and can never be paused.">
          <div className="num text-2xl font-semibold">{p.supply !== undefined ? fmt(p.supply, 18, 0) : "—"}</div>
          <div className="mt-1 text-xs text-[var(--color-ink2)]">{p.curatorCount !== undefined ? `${p.curatorCount} curator slots (slot 0 = passive benchmark)` : ""}</div>
        </Card>
        <Card title="Learning rule" sub="Hedge / exponential weights with a trial floor and a concentration cap.">
          <code className="block rounded-lg bg-black/40 p-3 text-xs leading-relaxed text-[var(--color-cyan)]">
            w<sub>i</sub> ← w<sub>i</sub> · exp(η · clip(score<sub>i</sub>))
            <br />
            alloc = clamp(λ·w, floor, cap), Σ = 1
          </code>
          {p.config && (
            <div className="mt-2 text-xs text-[var(--color-ink2)]">
              η = {Number(p.config.etaWad) / 1e18} · floor {(Number(p.config.floorWad) / 1e16).toFixed(0)}% · cap {(Number(p.config.capWad) / 1e16).toFixed(0)}% · epoch {p.config.epochLength / 60} min
            </div>
          )}
        </Card>
      </div>

      <h2 className="mt-12 text-lg font-semibold">How it works</h2>
      <div className="mt-4 grid gap-4 md:grid-cols-3">
        {[
          ["1 · Same pool, salted slices", "The hook owns every position. Curator i's slice is a real v4 position keyed by salt = i, so all curators face identical order flow, arbitrage and volatility. A controlled experiment, not a cross-pool comparison.", "var(--color-cyan)"],
          ["2 · Scored against holding", "Each epoch: score = (V_end + fees − V_hodl) / V_start, all at the oracle price — never spot. Fees come from v4's own accounting. Pumping spot moves nothing.", "var(--color-violet)"],
          ["3 · Capital follows skill", "Hedge reweights curators; the floor gives newcomers a trial slice, the cap stops anyone dominating, slot 0 is always a passive benchmark. Regret vs the best curator in hindsight is O(√(T ln N)).", "var(--color-pink)"],
        ].map(([t, d, c]) => (
          <div key={t} className="glass relative overflow-hidden p-5">
            <div className="absolute inset-x-0 top-0 h-px" style={{ background: `linear-gradient(90deg, transparent, ${c}, transparent)` }} />
            <div className="font-semibold" style={{ color: c }}>{t}</div>
            <p className="mt-2 text-sm leading-relaxed text-[var(--color-ink2)]">{d}</p>
          </div>
        ))}
      </div>
    </>
  );
}
