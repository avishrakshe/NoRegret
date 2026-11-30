// Copies ABIs from forge's out/ into abi/ (committed) for the agents and the web app. Run after `forge build`.
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";

const contracts = [
  ["NoRegretHook.sol", "NoRegretHook"],
  ["NoRegretLens.sol", "NoRegretLens"],
  ["NoRegretRouter.sol", "NoRegretRouter"],
  ["MockOracle.sol", "MockOracle"],
];
mkdirSync("abi", { recursive: true });
for (const [file, name] of contracts) {
  const { abi } = JSON.parse(readFileSync(`out/${file}/${name}.json`, "utf8"));
  writeFileSync(`abi/${name}.json`, JSON.stringify(abi, null, 2));
  // TS module with `as const` so viem infers types
  writeFileSync(`abi/${name}.ts`, `export const ${name}Abi = ${JSON.stringify(abi, null, 2)} as const;\n`);
  console.log(`abi/${name} (${abi.length} entries)`);
}
