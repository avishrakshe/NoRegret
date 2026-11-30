"use client";

import { useState } from "react";
import { maxUint256, parseEther } from "viem";
import { useConnection, usePublicClient, useReadContracts, useWriteContract } from "wagmi";
import { Card, NotDeployed, PageTitle, TxLink } from "@/components/ui";
import { addr, deployed, erc20Abi, fmt, hookAbi, poolSwapTestAbi, tickToPrice } from "@/lib/chain";
import { usePool } from "@/lib/usePool";

const MIN_SQRT = 4295128740n;
const MAX_SQRT = 1461446703485210103287273052203988822378723970341n;

export default function SwapPage() {
  const { address } = useConnection();
  const client = usePublicClient();
  const pool = usePool();
  const { mutateAsync } = useWriteContract();
  const [zeroForOne, setDir] = useState(true);
  const [amount, setAmount] = useState("1");
  const [busy, setBusy] = useState<string | null>(null);
  const [hash, setHash] = useState<string>();
  const [err, setErr] = useState<string>();
  const me = address ?? "0x0000000000000000000000000000000000000000";
  const tokenIn = zeroForOne ? addr.token0 : addr.token1;
  const reads = useReadContracts({
    query: { enabled: deployed },
    contracts: [
      { address: addr.hook, abi: hookAbi, functionName: "poolKey" },
      { address: tokenIn, abi: erc20Abi, functionName: "allowance", args: [me, addr.poolSwapTest] },
      { address: tokenIn, abi: erc20Abi, functionName: "balanceOf", args: [me] },
    ],
  });
  const key = reads.data?.[0]?.result;
  const allowance = reads.data?.[1]?.result as bigint | undefined;
  const bal = reads.data?.[2]?.result as bigint | undefined;

  async function step(label: string, fn: () => Promise<`0x${string}`>) {
    setBusy(label);
    const h = await fn();
    setHash(h);
    await client!.waitForTransactionReceipt({ hash: h });
  }

  async function swap() {
    setErr(undefined);
    try {
      const amt = parseEther(amount || "0");
      if ((allowance ?? 0n) < amt) await step("Approving…", () => mutateAsync({ address: tokenIn, abi: erc20Abi, functionName: "approve", args: [addr.poolSwapTest, maxUint256] }));
      await step("Swapping…", () =>
        mutateAsync({
          address: addr.poolSwapTest,
          abi: poolSwapTestAbi,
          functionName: "swap",
          args: [key!, { zeroForOne, amountSpecified: -amt, sqrtPriceLimitX96: zeroForOne ? MIN_SQRT : MAX_SQRT }, { takeClaims: false, settleUsingBurn: false }, "0x"],
        }),
      );
      await Promise.all([reads.refetch(), pool.refetch()]);
    } catch (e) {
      setErr((e as Error).message.split("\n")[0]);
    } finally {
      setBusy(null);
    }
  }

  return (
    <>
      <NotDeployed />
      <PageTitle kicker="Order flow" title="Swap through the NoRegret pool">
        Every swap pays the curated fee — the capital-weighted median of curator votes — via the hook&apos;s beforeSwap override, and those
        fees are what the curators are scored on. Routed through Uniswap&apos;s official PoolSwapTest router on Unichain Sepolia.
      </PageTitle>
      <div className="max-w-md">
        <Card>
          <div className="flex gap-2">
            <button className={`btn flex-1 ${zeroForOne ? "btn-primary" : "btn-ghost"}`} onClick={() => setDir(true)}>Sell nrETH</button>
            <button className={`btn flex-1 ${!zeroForOne ? "btn-primary" : "btn-ghost"}`} onClick={() => setDir(false)}>Sell nrUSD</button>
          </div>
          <label className="mt-4 block text-xs text-[var(--color-ink2)]">Amount in · balance {bal !== undefined ? fmt(bal) : "—"}</label>
          <input className="input mt-1" value={amount} onChange={(e) => setAmount(e.target.value)} inputMode="decimal" />
          <div className="mt-3 text-xs text-[var(--color-ink2)]">
            Price {pool.spot ? tickToPrice(pool.spot[1]).toFixed(4) : "—"} nrUSD per nrETH · fee {pool.fee !== undefined ? `${(pool.fee / 10_000).toFixed(2)}%` : "—"}
          </div>
          <button className="btn btn-primary mt-4 w-full" disabled={!address || !key || !!busy} onClick={swap}>{busy ?? "Swap"}</button>
          <div className="mt-2 flex justify-between text-xs">
            <TxLink hash={hash} />
            {err && <span className="text-rose-300">{err}</span>}
          </div>
        </Card>
      </div>
    </>
  );
}
