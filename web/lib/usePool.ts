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
      const step = 50_000n;
      for (let from = deployBlock; from <= latest; from += step) {
        const to = from + step - 1n > latest ? latest : from + step - 1n;
        const [r, s] = await Promise.all([
          client!.getContractEvents({ address: addr.hook, abi: hookAbi, eventName: "EpochRolled", fromBlock: from, toBlock: to }),
          client!.getContractEvents({ address: addr.hook, abi: hookAbi, eventName: "CuratorScored", fromBlock: from, toBlock: to }),
        ]);
        for (const e of r) rolled.push({ epoch: Number(e.args.epoch), nav: Number(e.args.nav) / 1e18, fee: Number(e.args.curatedFee) });
        for (const e of s)
          scored.push({ epoch: Number(e.args.epoch), id: Number(e.args.id), alloc: Number(e.args.alloc) / 1e18, score: Number(e.args.scoreWad) / 1e18 });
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
