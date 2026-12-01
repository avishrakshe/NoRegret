"use client";

import { AnimatePresence, motion } from "motion/react";
import { useEffect, useMemo, useState } from "react";
import { SIM_COLORS, SIM_NAMES, simRows } from "@/lib/sim";

/** Drag through the backtest and watch capital move between curators. */
export function EpochScrubber() {
  const rows = useMemo(() => simRows(), []);
  const [i, setI] = useState(0);
  const [playing, setPlaying] = useState(false);
  useEffect(() => {
    if (!playing) return;
    const id = setInterval(() => setI((x) => (x + 1 >= rows.length ? (setPlaying(false), x) : x + 1)), 220);
    return () => clearInterval(id);
  }, [playing, rows.length]);

  const r = rows[i];
  const prices = rows.map((x) => x.price);
  const lo = Math.min(...prices);
  const hi = Math.max(...prices);
  const W = 520;
  const H = 90;
  const px = (k: number) => (k / (rows.length - 1)) * W;
  const py = (p: number) => H - ((p - lo) / (hi - lo)) * (H - 10) - 5;
  const path = rows.map((x, k) => `${k ? "L" : "M"}${px(k).toFixed(1)},${py(x.price).toFixed(1)}`).join("");
  const leader = r.alloc.indexOf(Math.max(...r.alloc));
  const caption =
    r.epoch === 0
      ? "Day 0. Every curator starts with a small trial slice; the passive benchmark holds the rest."
      : r.regime === "trend"
        ? "The market is trending. Every curator loses a little to simply holding (the price runs through their ranges), so NoRegret keeps most capital in the passive benchmark — the least-bad option."
        : r.alloc[2] > 0.5
          ? "The market now swings around a level. The mean-reversion curator keeps earning fees inside its tight range, and Hedge has handed it the most capital (capped at 70%)."
          : "The regime just changed. Mean reversion starts beating holding every day — watch its share grow as the evidence accumulates.";

  return (
    <div className="glass overflow-hidden p-6 md:p-8">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <div className="kicker">Interactive backtest · drag the timeline</div>
          <div className="mt-2 flex items-baseline gap-3">
            <span className="display text-6xl">Day</span>
            <span className="num text-6xl text-[var(--color-lime)]">{String(r.epoch).padStart(2, "0")}</span>
            <AnimatePresence mode="wait">
              <motion.span
                key={r.regime}
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -8 }}
                className={`ml-2 rounded-full px-3 py-1 font-mono text-[11px] uppercase tracking-widest ${r.regime === "trend" ? "bg-[var(--color-coral)]/15 text-[var(--color-coral)]" : "bg-[var(--color-ice)]/15 text-[var(--color-ice)]"}`}
              >
                {r.regime === "trend" ? "trending market" : "ranging market"}
              </motion.span>
            </AnimatePresence>
          </div>
        </div>
        <button className="btn btn-primary" onClick={() => (i >= rows.length - 1 ? (setI(0), setPlaying(true)) : setPlaying((p) => !p))}>
          {playing ? "❚❚ Pause" : i >= rows.length - 1 ? "↺ Replay" : "▶ Play 64 days"}
        </button>
      </div>

      <svg viewBox={`0 0 ${W} ${H}`} className="mt-6 h-24 w-full" preserveAspectRatio="none" aria-label="market price">
        <path d={path} fill="none" stroke="rgba(239,233,220,0.35)" strokeWidth="1.5" vectorEffect="non-scaling-stroke" />
        <line x1={px(i)} x2={px(i)} y1={0} y2={H} stroke="#c6f432" strokeWidth="1" vectorEffect="non-scaling-stroke" />
        <circle cx={px(i)} cy={py(r.price)} r="4" fill="#c6f432" />
      </svg>
      <input
        type="range"
        className="scrub mt-3"
        min={0}
        max={rows.length - 1}
        value={i}
        style={{ ["--p" as string]: `${(i / (rows.length - 1)) * 100}%` }}
        onChange={(e) => {
          setPlaying(false);
          setI(Number(e.target.value));
        }}
        aria-label="epoch"
      />

      <div className="mt-8 space-y-3">
        {SIM_NAMES.map((n, k) => (
          <div key={n} className="grid grid-cols-[130px_1fr_70px] items-center gap-3 md:grid-cols-[160px_1fr_80px]">
            <div className="flex items-center gap-2 text-sm">
              <span className="h-2.5 w-2.5 rounded-sm" style={{ background: SIM_COLORS[k] }} />
              <span className={k === leader ? "font-semibold text-[var(--color-paper)]" : "text-[var(--color-paper-2)]"}>{n}</span>
            </div>
            <div className="h-7 overflow-hidden rounded-full bg-white/5">
              <motion.div
                className="h-full rounded-full"
                style={{ background: SIM_COLORS[k] }}
                animate={{ width: `${Math.max(1.5, r.alloc[k] * 100)}%` }}
                transition={{ type: "spring", stiffness: 140, damping: 22 }}
              />
            </div>
            <div className="num text-right text-sm">{(r.alloc[k] * 100).toFixed(1)}%</div>
          </div>
        ))}
      </div>
      <AnimatePresence mode="wait">
        <motion.p
          key={caption}
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          className="mt-6 max-w-2xl text-sm leading-relaxed text-[var(--color-paper-2)]"
        >
          {caption}
        </motion.p>
      </AnimatePresence>
    </div>
  );
}
