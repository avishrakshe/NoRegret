"use client";

import type { ReactNode } from "react";
import { Reveal } from "@/components/motion";
import { deployed, explorer } from "@/lib/chain";

export function Card({ title, sub, children, className = "" }: { title?: ReactNode; sub?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <Reveal className={className}>
      <section className="glass h-full p-6">
        {title && <h2 className="display text-2xl">{title}</h2>}
        {sub && <p className="mt-1 text-sm text-[var(--color-paper-2)]">{sub}</p>}
        <div className={title || sub ? "mt-5" : ""}>{children}</div>
      </section>
    </Reveal>
  );
}

export function Stat({ label, value, hint, accent }: { label: ReactNode; value: ReactNode; hint?: ReactNode; accent?: boolean }) {
  return (
    <Reveal>
      <div className="glass h-full p-5">
        <div className="font-mono text-[10px] uppercase tracking-[0.2em] text-[var(--color-paper-2)]">{label}</div>
        <div className={`num mt-2 text-3xl ${accent ? "text-[var(--color-lime)]" : ""}`}>{value}</div>
        {hint && <div className="mt-2 text-xs text-[var(--color-paper-2)]">{hint}</div>}
      </div>
    </Reveal>
  );
}

export function NotDeployed() {
  if (deployed) return null;
  return (
    <div className="glass mb-6 border-[var(--color-coral)]/40 p-4 text-sm">
      <b className="text-[var(--color-coral)]">Not deployed yet.</b>{" "}
      <span className="text-[var(--color-paper-2)]">
        Live data appears once the deploy script has been broadcast. The <a className="underline" href="/simulation">backtest</a> works now.
      </span>
    </div>
  );
}

export function TxLink({ hash }: { hash?: string }) {
  if (!hash) return null;
  return (
    <a className="font-mono text-xs text-[var(--color-lime)] underline" href={`${explorer}/tx/${hash}`} target="_blank" rel="noreferrer">
      view transaction ↗
    </a>
  );
}

export function PageTitle({ kicker, title, children }: { kicker: string; title: ReactNode; children?: ReactNode }) {
  return (
    <div className="mb-12 mt-10">
      <Reveal>
        <div className="kicker">{kicker}</div>
        <h1 className="display mt-4 text-5xl md:text-7xl">{title}</h1>
      </Reveal>
      {children && (
        <Reveal delay={0.15}>
          <p className="mt-5 max-w-3xl text-lg leading-relaxed text-[var(--color-paper-2)]">{children}</p>
        </Reveal>
      )}
    </div>
  );
}
