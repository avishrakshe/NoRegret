import { createConfig, http } from "wagmi";
import { injected } from "wagmi/connectors";
import { unichainSepolia } from "viem/chains";
import { deployment } from "@/gen/deployment";
import { NoRegretHookAbi } from "@/gen/NoRegretHook";
import { NoRegretLensAbi } from "@/gen/NoRegretLens";
import { MockOracleAbi } from "@/gen/MockOracle";
import { parseAbi, type Address } from "viem";

export const chain = unichainSepolia;
export const wagmiConfig = createConfig({
  chains: [unichainSepolia],
  connectors: [injected()],
  transports: { [unichainSepolia.id]: http("https://sepolia.unichain.org") },
  ssr: true,
});

const nr = deployment.noregret as null | {
  hook: Address; lens: Address; oracle: Address; token0: Address; token1: Address; router: Address; deployBlock: number;
};
export const deployed = nr !== null;
export const addr = {
  hook: nr?.hook as Address,
  lens: nr?.lens as Address,
  oracle: nr?.oracle as Address,
  token0: nr?.token0 as Address,
  token1: nr?.token1 as Address,
  router: nr?.router as Address,
  poolSwapTest: deployment.uniswap.PoolSwapTest as Address,
  stateView: deployment.uniswap.StateView as Address,
  poolManager: deployment.uniswap.PoolManager as Address,
};
export const deployBlock = BigInt(nr?.deployBlock ?? 0);
export const explorer = deployment.explorer;

export const hookAbi = NoRegretHookAbi;
export const lensAbi = NoRegretLensAbi;
export const oracleAbi = MockOracleAbi;
export const erc20Abi = parseAbi([
  "function approve(address,uint256) returns (bool)",
  "function allowance(address,address) view returns (uint256)",
  "function balanceOf(address) view returns (uint256)",
  "function mint(address,uint256)",
  "function symbol() view returns (string)",
]);
export const poolSwapTestAbi = parseAbi([
  "struct PoolKey { address currency0; address currency1; uint24 fee; int24 tickSpacing; address hooks; }",
  "struct SwapParams { bool zeroForOne; int256 amountSpecified; uint160 sqrtPriceLimitX96; }",
  "struct TestSettings { bool takeClaims; bool settleUsingBurn; }",
  "function swap(PoolKey key, SwapParams params, TestSettings testSettings, bytes hookData) payable returns (int256)",
]);

export const CURATOR_NAMES: Record<number, string> = {
  0: "Passive full-range",
  1: "Momentum agent",
  2: "Mean-reversion agent",
  3: "Claude (LLM) agent",
};
export const SERIES = ["var(--color-s0)", "var(--color-s1)", "var(--color-s2)", "var(--color-s3)", "#e24d8b", "#0aac23", "#9887ef", "#eb6263"];
export const SERIES_HEX = ["#338ced", "#e76624", "#00a888", "#d28e05", "#e24d8b", "#0aac23", "#9887ef", "#eb6263"];

export const fmt = (x: bigint | number, d = 18, dp = 2) => {
  const v = typeof x === "bigint" ? Number(x) / 10 ** d : x;
  return v.toLocaleString(undefined, { maximumFractionDigits: dp, minimumFractionDigits: dp });
};
export const pct = (wad: bigint | number, dp = 1) => `${((typeof wad === "bigint" ? Number(wad) : wad) / 1e16).toFixed(dp)}%`;
export const tickToPrice = (t: number) => Math.pow(1.0001, t);
