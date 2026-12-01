"use client";

import { useQuery } from "@tanstack/react-query";
import { usePublicClient, useReadContracts } from "wagmi";
import { addr, deployBlock, deployed, hookAbi, lensAbi } from "./chain";

/** Headline pool/vault state in one multicall. */
export function usePool() {
  const hook = { address: addr.hook, abi: hookAbi } as const;
  const q = useReadContracts({
    allowFailure: true,
    query: { enabled: deployed },
    contracts: [
      { ...hook, functionName: "totalValue" },
      { ...hook, functionName: "totalSupply" },
      { ...hook, functionName: "curatedFee" },
      { ...hook, functionName: "epoch" },
      { ...hook, functionName: "timeUntilRoll" },
      { ...hook, functionName: "idleBalances" },
      { ...hook, functionName: "curatorCount" },
      { ...hook, functionName: "config" },
      { address: addr.lens, abi: lensAbi, functionName: "spot", args: [addr.hook] },
    ],
  });
  const r = q.data?.map((x) => x.result);
  return {
    loading: q.isLoading,
    refetch: q.refetch,
    nav: r?.[0] as bigint | undefined,
    supply: r?.[1] as bigint | undefined,
    fee: r?.[2] as number | undefined,
    epoch: r?.[3] as number | undefined,
    untilRoll: r?.[4] as bigint | undefined,
    idle: r?.[5] as readonly [bigint, bigint] | undefined,
    curatorCount: r?.[6] as bigint | undefined,
    config: r?.[7] as { epochLength: number; etaWad: bigint; floorWad: bigint; capWad: bigint } | undefined,
    spot: r?.[8] as readonly [bigint, number, bigint] | undefined,
  };
}

/** Leaderboard rows from the Lens (curator record + live value + uncollected fees). */
export function useCurators() {
  return useReadContracts({
    query: { enabled: deployed },
    contracts: [{ address: addr.lens, abi: lensAbi, functionName: "curators", args: [addr.hook] }],
  });
}

export type EpochPoint = { epoch: number; nav: number; fee: number; allocs: Record<number, number>; scores: Record<number, number> };

/** History rebuilt from events (no backend): EpochRolled + CuratorScored, chunked getLogs from the deploy block. */
export function useHistory() {
  const client = usePublicClient();
  return useQuery({
    queryKey: ["history", addr.hook],
    enabled: deployed && !!client,
    refetchInterval: 30_000,
    queryFn: async (): Promise<EpochPoint[]> => {
      const latest = await client!.getBlockNumber();
      const rolled: { epoch: number; nav: number; fee: number }[] = [];
      const scored: { epoch: number; id: number; alloc: number; score: number }[] = [];
      // the public Unichain Sepolia RPC caps eth_getLogs at 1,000 blocks: fetch 999-block windows, 8 at a time
      const step = 999n;
      const windows: [bigint, bigint][] = [];
      for (let from = deployBlock; from <= latest; from += step + 1n) windows.push([from, from + step > latest ? latest : from + step]);
      for (let k = 0; k < windows.length; k += 8) {
        const batch = await Promise.all(
          windows.slice(k, k + 8).map(([fromBlock, toBlock]) =>
            Promise.all([
              client!.getContractEvents({ address: addr.hook, abi: hookAbi, eventName: "EpochRolled", fromBlock, toBlock }),
              client!.getContractEvents({ address: addr.hook, abi: hookAbi, eventName: "CuratorScored", fromBlock, toBlock }),
            ]),
          ),
        );
        for (const [r, s] of batch) {
          for (const e of r) rolled.push({ epoch: Number(e.args.epoch), nav: Number(e.args.nav) / 1e18, fee: Number(e.args.curatedFee) });
          for (const e of s)
            scored.push({ epoch: Number(e.args.epoch), id: Number(e.args.id), alloc: Number(e.args.alloc) / 1e18, score: Number(e.args.scoreWad) / 1e18 });
        }
      }
      return rolled.map((p) => {
        const allocs: Record<number, number> = {};
        const scores: Record<number, number> = {};
        for (const s of scored.filter((x) => x.epoch === p.epoch)) {
          allocs[s.id] = s.alloc;
          scores[s.id] = s.score;
        }
        return { ...p, allocs, scores };
      });
    },
  });
}
