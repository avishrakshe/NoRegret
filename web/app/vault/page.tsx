"use client";

import { useState } from "react";
import { maxUint256, parseEther } from "viem";
import { useConnection, usePublicClient, useReadContracts, useWriteContract } from "wagmi";
import { Card, NotDeployed, PageTitle, TxLink } from "@/components/ui";
import { addr, deployed, erc20Abi, fmt, hookAbi, lensAbi } from "@/lib/chain";

export default function VaultPage() {
  const { address } = useConnection();
  const client = usePublicClient();
  const { mutateAsync } = useWriteContract();
  const [a0, setA0] = useState("10");
  const [a1, setA1] = useState("10");
  const [shares, setShares] = useState("");
  const [busy, setBusy] = useState<string | null>(null);
  const [hash, setHash] = useState<string>();
  const [err, setErr] = useState<string>();

  const me = address ?? "0x0000000000000000000000000000000000000000";
  const reads = useReadContracts({
    query: { enabled: deployed },
    allowFailure: true,
    contracts: [
      { address: addr.token0, abi: erc20Abi, functionName: "balanceOf", args: [me] },
      { address: addr.token1, abi: erc20Abi, functionName: "balanceOf", args: [me] },
      { address: addr.hook, abi: hookAbi, functionName: "balanceOf", args: [me] },
      { address: addr.token0, abi: erc20Abi, functionName: "allowance", args: [me, addr.hook] },
      { address: addr.token1, abi: erc20Abi, functionName: "allowance", args: [me, addr.hook] },
      { address: addr.lens, abi: lensAbi, functionName: "previewDeposit", args: [addr.hook, safe(a0), safe(a1)] },
      { address: addr.lens, abi: lensAbi, functionName: "previewWithdraw", args: [addr.hook, safe(shares, 0)] },
    ],
  });
  const v = (reads.data ?? []).map((x) => x.result) as unknown[];
  const [bal0, bal1, myShares, al0, al1, prevShares] = v as (bigint | undefined)[];
  const prevOut = v[6] as readonly [bigint, bigint] | undefined;

  async function run(label: string, fn: () => Promise<`0x${string}`>) {
    setBusy(label);
    setErr(undefined);
    try {
      const h = await fn();
      setHash(h);
      await client!.waitForTransactionReceipt({ hash: h });
      await reads.refetch();
    } catch (e) {
      setErr((e as Error).message.split("\n")[0]);
    } finally {
      setBusy(null);
    }
  }

  async function deposit() {
    const x0 = parseEther(a0 || "0");
    const x1 = parseEther(a1 || "0");
    if ((al0 ?? 0n) < x0) await run("Approving token0…", () => mutateAsync({ address: addr.token0, abi: erc20Abi, functionName: "approve", args: [addr.hook, maxUint256] }));
    if ((al1 ?? 0n) < x1) await run("Approving token1…", () => mutateAsync({ address: addr.token1, abi: erc20Abi, functionName: "approve", args: [addr.hook, maxUint256] }));
    const min = ((prevShares ?? 0n) * 99n) / 100n; // 1% slippage on oracle-priced shares
    await run("Depositing…", () => mutateAsync({ address: addr.hook, abi: hookAbi, functionName: "deposit", args: [x0, x1, min, address!] }));
  }

  return (
    <>
      <NotDeployed />
      <PageTitle kicker="Vault" title="Deposit & withdraw">
        Deposits are priced at oracle NAV and wait as ERC-6909 claims until the next roll. Withdrawals pull your pro-rata slice of every
        position plus idle — in kind, immediately, with no oracle involved.
      </PageTitle>

      <div className="grid gap-6 md:grid-cols-2">
        <Card title="Deposit" sub="Any ratio of the two tokens. Permit2 signature deposits are supported on-chain through NoRegretRouter.">
          <label className="text-xs text-[var(--color-ink2)]">nrETH (token0) · balance {bal0 !== undefined ? fmt(bal0) : "—"}</label>
          <input className="input mt-1" value={a0} onChange={(e) => setA0(e.target.value)} inputMode="decimal" />
          <label className="mt-3 block text-xs text-[var(--color-ink2)]">nrUSD (token1) · balance {bal1 !== undefined ? fmt(bal1) : "—"}</label>
          <input className="input mt-1" value={a1} onChange={(e) => setA1(e.target.value)} inputMode="decimal" />
          <div className="mt-3 text-sm text-[var(--color-ink2)]">You receive ≈ <b className="num text-white">{prevShares !== undefined ? fmt(prevShares, 18, 4) : "—"}</b> nrLP</div>
          <div className="mt-4 flex gap-2">
            <button className="btn btn-primary flex-1" disabled={!address || !!busy} onClick={deposit}>{busy ?? "Deposit"}</button>
            <button
              className="btn btn-ghost"
              disabled={!address || !!busy}
              title="Test tokens have a public mint"
              onClick={async () => {
                await run("Minting nrETH…", () => mutateAsync({ address: addr.token0, abi: erc20Abi, functionName: "mint", args: [address!, parseEther("1000")] }));
                await run("Minting nrUSD…", () => mutateAsync({ address: addr.token1, abi: erc20Abi, functionName: "mint", args: [address!, parseEther("1000")] }));
              }}
            >
              Faucet
            </button>
          </div>
        </Card>

        <Card title="Withdraw" sub="Works even if every curator is hostile or the oracle is dead — by construction.">
          <label className="text-xs text-[var(--color-ink2)]">nrLP shares · you hold {myShares !== undefined ? fmt(myShares, 18, 4) : "—"}</label>
          <div className="mt-1 flex gap-2">
            <input className="input" value={shares} onChange={(e) => setShares(e.target.value)} placeholder="0.0" inputMode="decimal" />
            <button className="btn btn-ghost" onClick={() => myShares !== undefined && setShares((Number(myShares) / 1e18).toString())}>Max</button>
          </div>
          <div className="mt-3 text-sm text-[var(--color-ink2)]">
            You receive ≈ <b className="num text-white">{prevOut ? fmt(prevOut[0], 18, 4) : "—"}</b> nrETH + <b className="num text-white">{prevOut ? fmt(prevOut[1], 18, 4) : "—"}</b> nrUSD
          </div>
          <button
            className="btn btn-primary mt-4 w-full"
            disabled={!address || !!busy || !shares}
            onClick={() => {
              const s = safe(shares, 0);
              const m0 = ((prevOut?.[0] ?? 0n) * 98n) / 100n;
              const m1 = ((prevOut?.[1] ?? 0n) * 98n) / 100n;
              return run("Withdrawing…", () => mutateAsync({ address: addr.hook, abi: hookAbi, functionName: "withdraw", args: [s, m0, m1, address!] }));
            }}
          >
            {busy ?? "Withdraw in kind"}
          </button>
        </Card>
      </div>
      <div className="mt-4 flex items-center gap-3 text-sm">
        <TxLink hash={hash} />
        {err && <span className="text-rose-300">{err}</span>}
      </div>
    </>
  );
}

function safe(s: string, fallback = 0): bigint {
  try {
    return parseEther(s && Number(s) > 0 ? s : String(fallback));
  } catch {
    return 0n;
  }
}
