// Keeper + testnet market: (1) moves the MockOracle along a random walk (the "true" market price),
// (2) noise-trades and arbitrages the pool to the oracle through Uniswap's PoolSwapTest router,
// (3) calls the permissionless rollEpoch() whenever it is due (and earns the keeper reward).
// On mainnet only (3) would run; prices would come from Chainlink and flow from real traders.
import { maxUint256, parseEther } from "viem";
import {
  addr, erc20Abi, hookAbi, logTx, oracleAbi, oracleTick, poolSwapTestAbi, publicClient,
  sleep, spotTick, sqrtPriceAtTick, wallet,
} from "./common.ts";

const MODE = process.env.MARKET_MODE ?? "range"; // "trend" | "range"
const STEP_MS = Number(process.env.MARKET_STEP_MS ?? 60_000);
const w = wallet("PRIVATE_KEY");
const me = w.account.address;
let level: number | null = null;

async function ensureFunds() {
  for (const t of [addr.token0, addr.token1]) {
    const bal = await publicClient.readContract({ address: t, abi: erc20Abi, functionName: "balanceOf", args: [me] });
    if (bal < parseEther("100000")) {
      await publicClient.waitForTransactionReceipt({ timeout: 90_000, hash: await w.writeContract({ address: t, abi: erc20Abi, functionName: "mint", args: [me, parseEther("1000000")] }) });
    }
    const al = await publicClient.readContract({ address: t, abi: erc20Abi, functionName: "allowance", args: [me, addr.poolSwapTest] });
    if (al < parseEther("1000000")) {
      await publicClient.waitForTransactionReceipt({ timeout: 90_000, hash: await w.writeContract({ address: t, abi: erc20Abi, functionName: "approve", args: [addr.poolSwapTest, maxUint256] }) });
    }
  }
}

async function swap(zeroForOne: boolean, amountIn: bigint, limitTick: number) {
  const key = await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "poolKey" });
  const hash = await w.writeContract({
    address: addr.poolSwapTest, abi: poolSwapTestAbi, functionName: "swap",
    args: [key, { zeroForOne, amountSpecified: -amountIn, sqrtPriceLimitX96: sqrtPriceAtTick(limitTick) }, { takeClaims: false, settleUsingBurn: false }, "0x"],
  });
  await publicClient.waitForTransactionReceipt({ hash, timeout: 90_000 });
  return hash;
}

const gauss = () => { let s = 0; for (let i = 0; i < 12; i++) s += Math.random(); return s - 6; };

async function marketStep() {
  const t = await oracleTick();
  if (level === null) level = t;
  const next = MODE === "trend" ? t + 20 + Math.round(15 * gauss()) : t + Math.round(-(t - level) * 0.35 + 45 * gauss());
  await publicClient.waitForTransactionReceipt({ timeout: 90_000, hash: await w.writeContract({ address: addr.oracle, abi: oracleAbi, functionName: "setTick", args: [next] }) });
  // noise trader
  const dir = Math.random() < 0.5;
  await swap(dir, parseEther((0.5 + Math.random() * 3).toFixed(3)), dir ? next - 400 : next + 400);
  // arbitrageur: bring spot back to the oracle
  const s = await spotTick();
  if (s !== next) await swap(next < s, parseEther("100000"), next);
  console.log(`[market] oracle ${t} -> ${next}, spot ${await spotTick()}`);
}

async function maybeRoll() {
  const left = await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "timeUntilRoll" });
  if (left > 0n) return;
  const hash = await w.writeContract({ address: addr.hook, abi: hookAbi, functionName: "rollEpoch" });
  const r = await publicClient.waitForTransactionReceipt({ hash, timeout: 90_000 });
  // pin the read to the roll's block: the public RPC is load-balanced and may serve a node that is one block behind
  const epoch = await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "epoch", blockNumber: r.blockNumber });
  logTx("keeper", `rollEpoch -> epoch ${epoch}`, hash, { gasUsed: r.gasUsed.toString(), status: r.status });
}

async function main() {
  await ensureFunds();
  console.log(`[keeper] ${me}, market mode=${MODE}, step=${STEP_MS}ms`);
  for (;;) {
    try {
      await marketStep();
      await maybeRoll();
    } catch (e) {
      console.error("[keeper]", (e as Error).message.split("\n")[0]);
    }
    await sleep(STEP_MS);
  }
}
main();
