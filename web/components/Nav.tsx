"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useConnect, useConnection, useDisconnect, useSwitchChain } from "wagmi";
import { chain } from "@/lib/chain";

const links = [
  ["/", "Pool"],
  ["/curators", "Curators"],
  ["/vault", "Deposit / Withdraw"],
  ["/swap", "Swap"],
  ["/simulation", "Backtest"],
] as const;

export function Nav() {
  const path = usePathname();
  return (
    <header className="sticky top-0 z-20 border-b border-white/5 bg-[#05060d]/70 backdrop-blur-xl">
      <div className="mx-auto flex max-w-6xl items-center gap-6 px-5 py-3">
        <Link href="/" className="flex items-center gap-2 font-semibold tracking-tight">
          <span className="inline-block h-6 w-6 rounded-lg bg-gradient-to-br from-[var(--color-cyan)] via-[var(--color-violet)] to-[var(--color-pink)]" />
          <span>NoRegret</span>
        </Link>
        <nav className="hidden gap-1 md:flex">
          {links.map(([href, label]) => (
            <Link
              key={href}
              href={href}
              className={`rounded-lg px-3 py-1.5 text-sm transition ${path === href ? "bg-white/10 text-white" : "text-[var(--color-ink2)] hover:text-white"}`}
            >
              {label}
            </Link>
          ))}
        </nav>
        <div className="ml-auto">
          <ConnectButton />
        </div>
      </div>
    </header>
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
      {address.slice(0, 6)}…{address.slice(-4)}
    </button>
  );
}
