// Shared plumbing for NoRegret agents: clients, addresses, ABIs, and small helpers.
import { config as loadEnv } from "dotenv";
import { appendFileSync, mkdirSync, readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  createPublicClient,
  createWalletClient,
  http,
  parseAbi,
  type Address,
  type Hex,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { unichainSepolia } from "viem/chains";
import { NoRegretHookAbi } from "../../abi/NoRegretHook.ts";
import { MockOracleAbi } from "../../abi/MockOracle.ts";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
loadEnv({ path: resolve(root, ".env") });

export const chain = unichainSepolia;
const chainId = chain.id;
const uni = JSON.parse(readFileSync(resolve(root, `deployments/${chainId}.json`), "utf8")).uniswap;
const nr = JSON.parse(readFileSync(resolve(root, `deployments/${chainId}.noregret.json`), "utf8"));

export const addr = {
  hook: nr.hook as Address,
  oracle: nr.oracle as Address,
  token0: nr.token0 as Address,
  token1: nr.token1 as Address,
  poolSwapTest: uni.PoolSwapTest as Address,
  stateView: uni.StateView as Address,
};

export const rpc = process.env.UNICHAIN_SEPOLIA_RPC_URL || "https://sepolia.unichain.org";
// explicit timeout + retries: the public RPC rate-limits, and a hung request must not stall the keeper
const transport = () => http(rpc, { timeout: 20_000, retryCount: 4, retryDelay: 1_500 });
export const publicClient = createPublicClient({ chain, transport: transport(), pollingInterval: 2_000 });

export function wallet(envKey: string) {
  const pk = process.env[envKey];
  if (!pk) throw new Error(`missing ${envKey} in .env`);
  const account = privateKeyToAccount(pk as Hex);
  return createWalletClient({ account, chain, transport: transport() });
}

export const hookAbi = NoRegretHookAbi;
export const oracleAbi = MockOracleAbi;
export const erc20Abi = parseAbi([
  "function approve(address,uint256) returns (bool)",
  "function allowance(address,address) view returns (uint256)",
  "function balanceOf(address) view returns (uint256)",
  "function mint(address,uint256)",
]);
export const poolSwapTestAbi = parseAbi([
  "struct PoolKey { address currency0; address currency1; uint24 fee; int24 tickSpacing; address hooks; }",
  "struct SwapParams { bool zeroForOne; int256 amountSpecified; uint160 sqrtPriceLimitX96; }",
  "struct TestSettings { bool takeClaims; bool settleUsingBurn; }",
  "function swap(PoolKey key, SwapParams params, TestSettings testSettings, bytes hookData) payable returns (int256)",
]);
export const stateViewAbi = parseAbi([
  "function getSlot0(bytes32 poolId) view returns (uint160 sqrtPriceX96, int24 tick, uint24 protocolFee, uint24 lpFee)",
]);

export const TICK_SPACING = 60;
export const MAX_CENTER_DEV = 1080; // inside the hook's 1200-tick mandate, leaving room for drift before mining

/** Oracle tick: the price NoRegret values everything at. */
export async function oracleTick(): Promise<number> {
  const [sqrtP] = await publicClient.readContract({ address: addr.oracle, abi: oracleAbi, functionName: "latestSqrtPriceX96" });
  return tickFromSqrtPrice(sqrtP);
}

/** Pool spot tick via the official StateView lens. */
export async function spotTick(): Promise<number> {
  const poolId = await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "poolId" });
  const [, tick] = await publicClient.readContract({ address: addr.stateView, abi: stateViewAbi, functionName: "getSlot0", args: [poolId] });
  return tick;
}

export function tickFromSqrtPrice(sqrtPriceX96: bigint): number {
  const p = Number(sqrtPriceX96) / 2 ** 96;
  return Math.floor(Math.log(p * p) / Math.log(1.0001));
}

export function sqrtPriceAtTick(tick: number): bigint {
  // float is fine for price LIMITS (the pool validates bounds); never used for accounting
  const s = Math.sqrt(Math.pow(1.0001, tick)) * 2 ** 96;
  return BigInt(Math.floor(s));
}

export const align = (t: number) => Math.round(t / TICK_SPACING) * TICK_SPACING;

/** Range of half-width `half` around `centre`, aligned and clamped into the mandate around the oracle tick. */
export function mandateRange(centre: number, half: number, oTick: number): [number, number] {
  const c = Math.max(oTick - MAX_CENTER_DEV, Math.min(oTick + MAX_CENTER_DEV, centre));
  const ca = align(c);
  const h = align(half);
  return [ca - h, ca + h];
}

const logDir = resolve(root, "agents/logs");
mkdirSync(logDir, { recursive: true });
/** Append a tx record (for the README's live-epoch evidence). */
export function logTx(agent: string, action: string, hash: Hex, extra: Record<string, unknown> = {}) {
  const rec = { t: new Date().toISOString(), agent, action, hash, explorer: `https://sepolia.uniscan.xyz/tx/${hash}`, ...extra };
  appendFileSync(resolve(logDir, "txs.jsonl"), JSON.stringify(rec) + "\n");
  console.log(`[${agent}] ${action} ${rec.explorer}`);
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
