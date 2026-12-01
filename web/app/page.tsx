"use client";

import dynamic from "next/dynamic";
import Link from "next/link";
import { useEffect, useMemo, useRef, useState } from "react";
import { useWaitForTransactionReceipt, useWriteContract } from "wagmi";
import { EpochScrubber } from "@/components/EpochScrubber";
import type { Slab } from "@/components/LiquidityScene";
import { CountUp, Reveal, SplitWords, Term } from "@/components/motion";
import { TxLink } from "@/components/ui";
import { addr, CURATOR_NAMES, deployed, hookAbi, SERIES_HEX, tickToPrice } from "@/lib/chain";
import { useCurators, usePool } from "@/lib/usePool";

// 3D is decoration-with-meaning: load it after the HTML, client-only.
const LiquidityScene = dynamic(() => import("@/components/LiquidityScene"), {
  ssr: false,
  loading: () => <div className="grid h-full place-items-center font-mono text-xs text-[var(--color-paper-2)]">rendering the pool…</div>,
});

type CRow = { id: bigint; c: { tickLower: number; tickUpper: number; alloc: bigint; active: boolean } };

const DEMO: Slab[] = [
  { id: 0, label: "Passive full-range", lo: -887220, hi: 887220, weight: 0.02, color: SERIES_HEX[0], share: 0.08 },
  { id: 1, label: "Momentum agent", lo: -1800, hi: 1800, weight: 0.25, color: SERIES_HEX[1], share: 0.08 },
  { id: 2, label: "Mean-reversion agent", lo: -420, hi: 420, weight: 1, color: SERIES_HEX[2], share: 0.7 },
  { id: 3, label: "Claude (LLM) agent", lo: 360, hi: 960, weight: 0.45, color: SERIES_HEX[3], share: 0.14 },
];

export default function Home() {
  const p = usePool();
  const cur = useCurators();
  const raw = cur.data?.[0]?.result;
  const spot = p.spot?.[1] ?? 0;

  const slabs: Slab[] = useMemo(() => {
    const rows = (raw ?? []) as unknown as CRow[];
    const live = rows.filter((r) => r.c.active && r.c.alloc > 0n);
    if (live.length === 0) return DEMO;
    // true capital density: capital / width in ticks (full range is spread over ~1.77M ticks, so it is a thin layer)
    const dens = live.map((r) => Number(r.c.alloc) / 1e18 / Math.max(120, r.c.tickUpper - r.c.tickLower));
    const max = Math.max(...dens);
    return live.map((r, k) => ({
      id: Number(r.id),
      label: CURATOR_NAMES[Number(r.id)] ?? `Curator #${r.id}`,
      lo: r.c.tickLower,
      hi: r.c.tickUpper,
      weight: dens[k] / max,
      color: SERIES_HEX[Number(r.id)],
      share: Number(r.c.alloc) / 1e18,
    }));
  }, [raw]);

  return (
    <>
      {/* ───────── HERO ───────── */}
      <section className="relative grid min-h-[min(86vh,860px)] items-center gap-8 pt-8 lg:grid-cols-[1.05fr_1fr]">
        <div className="relative z-10">
          <Reveal>
            <div className="kicker">Uniswap v4 hook · UHI11 curated liquidity</div>
          </Reveal>
          <h1 className="display mt-6 text-[13vw] sm:text-7xl lg:text-[5.6rem]">
            <SplitWords text="The pool that" />
            <br />
            <span className="italic text-[var(--color-lime)]">
              <SplitWords text="learns" />
            </span>
            <SplitWords text="who should manage it." />
          </h1>
          <Reveal delay={0.5}>
            <p className="mt-8 max-w-xl text-lg leading-relaxed text-[var(--color-paper-2)]">
              You deposit once. Several managers — people or AI agents — each run a slice of the same Uniswap pool.
              Every day NoRegret checks who actually beat simply holding your tokens, and{" "}
              <span className="text-[var(--color-paper)]">gives more of your money to the ones who did.</span> Managers
              can never touch the funds.
            </p>
          </Reveal>
          <Reveal delay={0.7}>
            <div className="mt-10 flex flex-wrap gap-3">
              <Link href="/vault" className="btn btn-primary">Deposit →</Link>
              <Link href="#play" className="btn btn-ghost">See it learn (64-day replay)</Link>
            </div>
          </Reveal>
        </div>
        <div className="relative h-[460px] lg:h-[620px]">
          <div className="absolute inset-0">
            <LiquidityScene slabs={slabs} spotTick={spot} />
          </div>
          <div className="pointer-events-none absolute left-0 top-2 flex flex-wrap gap-2">
            {slabs.map((s) => (
              <span key={s.id} className="flex items-center gap-2 rounded-full border border-[var(--color-line)] bg-black/50 px-3 py-1 font-mono text-[11px] backdrop-blur">
                <span className="h-2 w-2 rounded-full" style={{ background: s.color }} />
                {s.label}
                <span className="text-[var(--color-lime)]">{(s.share * 100).toFixed(0)}%</span>
              </span>
            ))}
          </div>
          <div className="pointer-events-none absolute bottom-3 left-0 right-0 flex justify-between whitespace-nowrap font-mono text-[10px] uppercase tracking-[0.2em] text-[var(--color-paper-2)]">
            <span>{deployed && (raw as unknown as CRow[] | undefined)?.length ? "● live · Unichain Sepolia" : "○ demo layout"}</span>
            <span>taller = more capital per tick</span>
          </div>
        </div>
      </section>

      {/* ───────── TICKER ───────── */}
      <Ticker p={p} curators={slabs.length} />

      {/* ───────── 4 STEPS ───────── */}
      <section className="mt-28">
        <Reveal>
          <div className="kicker">How it works</div>
          <h2 className="display mt-4 text-5xl md:text-6xl">Four steps. <span className="italic text-[var(--color-paper-2)]">No trust required.</span></h2>
        </Reveal>
        <div className="mt-12 grid gap-5 md:grid-cols-2 lg:grid-cols-4">
          {[
            ["01", "You deposit", "Add both tokens (any mix). You get nrLP shares, priced at a fair outside price — not the pool's own, which could be pushed around.", "oracle-priced ERC-20 shares"],
            ["02", "Managers pick ranges", "Each manager chooses the price range their slice provides liquidity in. That's the only thing they can do.", "proposeRange(id, lower, upper, fee)"],
            ["03", "Everyone is graded", "Each day, every slice is compared with simply holding its tokens. Same pool, same traders — a fair race.", "score = (V_end + fees − V_hold) / V_start"],
            ["04", "Money follows skill", "Winners get more capital, losers less, newcomers a small trial slice. A passive benchmark is always in the race.", "Hedge: w ← w · e^(η·score)"],
          ].map(([n, t, d, nerd], k) => (
            <Reveal key={n} delay={k * 0.08}>
              <div className="glass group h-full p-6 transition duration-500 hover:-translate-y-1 hover:border-[var(--color-lime)]/40">
                <div className="display text-6xl text-[var(--color-lime)] transition group-hover:italic">{n}</div>
                <div className="mt-6 text-xl font-semibold">{t}</div>
                <p className="mt-3 text-sm leading-relaxed text-[var(--color-paper-2)]">{d}</p>
                <div className="mt-6 border-t border-[var(--color-line)] pt-4 font-mono text-[11px] text-[var(--color-paper-2)]">{nerd}</div>
              </div>
            </Reveal>
          ))}
        </div>
      </section>

      {/* ───────── SCRUBBER ───────── */}
      <section id="play" className="mt-28 scroll-mt-24">
        <Reveal>
          <h2 className="display mb-8 text-5xl md:text-6xl">Watch it <span className="italic text-[var(--color-lime)]">learn.</span></h2>
        </Reveal>
        <Reveal delay={0.1}>
          <EpochScrubber />
        </Reveal>
      </section>

      {/* ───────── LIVE POOL ───────── */}
      <LivePool p={p} />

      {/* ───────── PROMISES ───────── */}
      <section className="mt-28 grid gap-5 md:grid-cols-3">
        {[
          ["Managers can't take your money", "Their keys can only submit a price range. Performance fees are paid in vault shares, never in your tokens.", "var(--color-lime)"],
          ["You can always leave", "Withdrawals return your share of every position, immediately. No price needed — they work even if every manager is hostile.", "var(--color-ice)"],
          ["Can't be gamed by pumping the price", "Grades use an outside price, and the daily update refuses to run if the pool price is being pushed around.", "var(--color-coral)"],
        ].map(([t, d, c], k) => (
          <Reveal key={t} delay={k * 0.1}>
            <div className="h-full border-t-2 pt-6" style={{ borderColor: c }}>
              <div className="display text-3xl">{t}</div>
              <p className="mt-3 text-sm leading-relaxed text-[var(--color-paper-2)]">{d}</p>
            </div>
          </Reveal>
        ))}
      </section>
    </>
  );
}

function Ticker({ p, curators }: { p: ReturnType<typeof usePool>; curators: number }) {
  const items = [
    `NAV ${p.nav !== undefined ? (Number(p.nav) / 1e18).toFixed(2) : "—"}`,
    `fee ${p.fee !== undefined ? (p.fee / 10_000).toFixed(2) + "%" : "—"}`,
    `epoch ${p.epoch ?? "—"}`,
    `${curators} curators in the race`,
    `price ${p.spot ? tickToPrice(p.spot[1]).toFixed(4) : "—"}`,
    "managers hold zero custody",
    "withdraw any time",
    "graded vs holding @ oracle",
  ];
  const line = [...items, ...items];
  return (
    <div className="relative -mx-5 overflow-hidden border-y border-[var(--color-line)] py-4">
      <div className="marquee gap-10 font-mono text-xs uppercase tracking-[0.2em] text-[var(--color-paper-2)]">
        {line.map((t, i) => (
          <span key={i} className="flex items-center gap-10">
            {t}
            <span className="text-[var(--color-lime)]">✦</span>
          </span>
        ))}
      </div>
    </div>
  );
}

function LivePool({ p }: { p: ReturnType<typeof usePool> }) {
  const { mutateAsync, data: hash, isPending } = useWriteContract();
  const receipt = useWaitForTransactionReceipt({ hash });
  // countdown: remember the on-chain deadline, and only set state from the 1 s ticker (no setState inside effects)
  const deadline = useRef<number | undefined>(undefined);
  const [left, setLeft] = useState<number | undefined>(undefined);
  useEffect(() => {
    if (p.untilRoll !== undefined) deadline.current = Date.now() / 1000 + Number(p.untilRoll);
  }, [p.untilRoll]);
  useEffect(() => {
    const id = setInterval(() => {
      if (deadline.current !== undefined) setLeft(Math.max(0, Math.round(deadline.current - Date.now() / 1000)));
    }, 1000);
    return () => clearInterval(id);
  }, []);
  useEffect(() => {
    if (receipt.isSuccess) p.refetch();
  }, [receipt.isSuccess]); // eslint-disable-line react-hooks/exhaustive-deps

  const stats = [
    { label: <Term tip="Net asset value: everything the vault owns (positions, uncollected fees, idle tokens), valued at the outside oracle price, in nrUSD.">Vault value</Term>, value: p.nav !== undefined ? Number(p.nav) / 1e18 : undefined, dec: 2 },
    { label: <Term tip="Traders pay this on every swap. It's the capital-weighted median of what the managers voted for, so no single manager can set it.">Swap fee</Term>, value: p.fee !== undefined ? p.fee / 10_000 : undefined, dec: 2, suffix: "%" },
    { label: <Term tip="One round of the game. At the end of each epoch, every slice is graded and capital is reallocated.">Epoch</Term>, value: p.epoch, dec: 0 },
    { label: <Term tip="Price of 1 nrETH in nrUSD in the pool right now.">Pool price</Term>, value: p.spot ? tickToPrice(p.spot[1]) : undefined, dec: 4 },
  ];
  return (
    <section className="mt-28">
      <Reveal>
        <div className="flex flex-wrap items-end justify-between gap-6">
          <div>
            <div className="kicker">{deployed ? "Live · Unichain Sepolia" : "Not deployed"}</div>
            <h2 className="display mt-4 text-5xl md:text-6xl">The pool, right now.</h2>
          </div>
          <div className="text-right">
            <div className="font-mono text-xs uppercase tracking-[0.2em] text-[var(--color-paper-2)]">next grading in</div>
            <div className="num text-4xl text-[var(--color-lime)]">
              {left === undefined ? "—" : left === 0 ? "now" : `${String(Math.floor(left / 60)).padStart(2, "0")}:${String(left % 60).padStart(2, "0")}`}
            </div>
          </div>
        </div>
      </Reveal>
      <div className="mt-10 grid grid-cols-2 gap-px overflow-hidden rounded-[22px] border border-[var(--color-line)] bg-[var(--color-line)] lg:grid-cols-4">
        {stats.map((s, k) => (
          <div key={k} className="bg-[var(--color-ink)] p-6">
            <div className="text-xs text-[var(--color-paper-2)]">{s.label}</div>
            <div className="mt-3 text-3xl md:text-4xl">
              {s.value === undefined ? <span className="num">—</span> : <CountUp value={s.value} decimals={s.dec} suffix={s.suffix ?? ""} />}
            </div>
          </div>
        ))}
      </div>
      <div className="mt-6 flex flex-wrap items-center gap-4">
        <button
          className="btn btn-primary"
          disabled={!deployed || left !== 0 || isPending || receipt.isLoading}
          onClick={() => mutateAsync({ address: addr.hook, abi: hookAbi, functionName: "rollEpoch" })}
        >
          {isPending ? "Confirm in wallet…" : receipt.isLoading ? "Grading…" : left === 0 ? "Run the grading now (earn a keeper reward)" : "Grading not due yet"}
        </button>
        <Link href="/curators" className="btn btn-ghost">See the leaderboard →</Link>
        <TxLink hash={hash} />
      </div>
    </section>
  );
}
