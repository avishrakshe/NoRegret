"use client";

import { motion } from "motion/react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";
import { useConnect, useConnection, useDisconnect, useSwitchChain } from "wagmi";
import { chain } from "@/lib/chain";

const links = [
  ["/", "Overview"],
  ["/curators", "Leaderboard"],
  ["/vault", "Deposit"],
  ["/swap", "Trade"],
  ["/simulation", "Backtest"],
] as const;

export function Nav() {
  const path = usePathname();
  const [open, setOpen] = useState(false);
  return (
    <header className="sticky top-0 z-40 px-5 pt-4">
      <div className="glass mx-auto flex max-w-7xl items-center gap-4 rounded-full px-4 py-2.5">
        <Link href="/" className="flex items-center gap-2 pl-1">
          <Logo />
          <span className="display text-2xl">
            No<span className="italic text-[var(--color-lime)]">Regret</span>
          </span>
        </Link>
        <nav className="relative ml-4 hidden gap-1 md:flex">
          {links.map(([href, label]) => {
            const active = path === href;
            return (
              <Link key={href} href={href} className="relative rounded-full px-4 py-1.5 text-sm">
                {active && (
                  <motion.span
                    layoutId="nav-pill"
                    className="absolute inset-0 rounded-full bg-[var(--color-paper)]"
                    transition={{ type: "spring", stiffness: 380, damping: 32 }}
                  />
                )}
                <span className={`relative ${active ? "text-[var(--color-ink)]" : "text-[var(--color-paper-2)] hover:text-[var(--color-paper)]"}`}>{label}</span>
              </Link>
            );
          })}
        </nav>
        <div className="ml-auto flex items-center gap-2">
          <ConnectButton />
          <button className="btn btn-ghost md:hidden" onClick={() => setOpen((o) => !o)} aria-label="menu">
            {open ? "✕" : "☰"}
          </button>
        </div>
      </div>
      {open && (
        <motion.nav initial={{ opacity: 0, y: -8 }} animate={{ opacity: 1, y: 0 }} className="glass mx-auto mt-2 grid max-w-7xl gap-1 p-3 md:hidden">
          {links.map(([href, label]) => (
            <Link key={href} href={href} onClick={() => setOpen(false)} className="rounded-xl px-4 py-2 text-sm hover:bg-white/5">
              {label}
            </Link>
          ))}
        </motion.nav>
      )}
    </header>
  );
}

function Logo() {
  // three stacked "slices" — the product in a mark
  return (
    <svg width="26" height="26" viewBox="0 0 26 26" aria-hidden>
      <rect x="2" y="15" width="22" height="7" rx="3.5" fill="#efe9dc" opacity="0.25" />
      <rect x="5" y="9" width="16" height="7" rx="3.5" fill="#efe9dc" opacity="0.55" />
      <rect x="8" y="3" width="10" height="7" rx="3.5" fill="#c6f432" />
    </svg>
  );
}

function ConnectButton() {
  const { address, chainId, status } = useConnection();
  const { mutate: connect, connectors } = useConnect();
  const { mutate: disconnect } = useDisconnect();
  const { mutate: switchChain } = useSwitchChain();
  if (status !== "connected" || !address) {
    return (
      <button className="btn btn-primary" onClick={() => connectors[0] && connect({ connector: connectors[0] })}>
        Connect wallet
      </button>
    );
  }
  if (chainId !== chain.id) {
    return (
      <button className="btn btn-ghost" onClick={() => switchChain({ chainId: chain.id })}>
        Switch to Unichain Sepolia
      </button>
    );
  }
  return (
    <button className="btn btn-ghost num" onClick={() => disconnect()} title="Disconnect">
      <span className="mr-2 inline-block h-2 w-2 rounded-full bg-[var(--color-lime)]" />
      {address.slice(0, 6)}…{address.slice(-4)}
    </button>
  );
}
