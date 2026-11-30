"use client";

import type { ReactNode } from "react";
import { deployed, explorer } from "@/lib/chain";

export function Card({ title, sub, children, className = "" }: { title?: ReactNode; sub?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <section className={`glass p-5 ${className}`}>
      {title && <h2 className="text-sm font-semibold tracking-wide text-white">{title}</h2>}
      {sub && <p className="mt-1 text-xs text-[var(--color-ink2)]">{sub}</p>}
      <div className={title || sub ? "mt-4" : ""}>{children}</div>
    </section>
  );
}

export function Stat({ label, value, hint, accent }: { label: string; value: ReactNode; hint?: ReactNode; accent?: boolean }) {
  return (
    <div className="glass p-4">
      <div className="text-[11px] uppercase tracking-[0.14em] text-[var(--color-ink2)]">{label}</div>
      <div className={`num mt-1 text-2xl font-semibold ${accent ? "neon-text" : ""}`}>{value}</div>
      {hint && <div className="mt-1 text-xs text-[var(--color-ink2)]">{hint}</div>}
    </div>
  );
}

export function NotDeployed() {
  if (deployed) return null;
  return (
    <div className="glass mb-6 border-[var(--color-pink)]/30 p-4 text-sm">
      <b className="text-[var(--color-pink)]">Not deployed yet.</b>{" "}
      <span className="text-[var(--color-ink2)]">
        Live data appears once <code>script/01_DeployNoRegret.s.sol</code> has been broadcast to Unichain Sepolia. The{" "}
        <a className="underline" href="/simulation">backtest</a> works now.
      </span>
    </div>
  );
}

export function TxLink({ hash }: { hash?: string }) {
  if (!hash) return null;
  return (
    <a className="text-xs text-[var(--color-cyan)] underline" href={`${explorer}/tx/${hash}`} target="_blank" rel="noreferrer">
      view tx ↗
    </a>
  );
}

export function PageTitle({ kicker, title, children }: { kicker: string; title: ReactNode; children?: ReactNode }) {
  return (
    <div className="mb-8">
      <div className="text-xs uppercase tracking-[0.2em] text-[var(--color-cyan)]">{kicker}</div>
      <h1 className="mt-2 text-3xl font-semibold tracking-tight md:text-4xl">{title}</h1>
      {children && <p className="mt-3 max-w-3xl text-[var(--color-ink2)]">{children}</p>}
    </div>
  );
}
