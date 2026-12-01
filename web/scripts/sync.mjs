// Copies deployment addresses, ABIs and simulation outputs from the repo into web/gen (runs before dev/build).
import { copyFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";

const out = "gen";
// Standalone builds (e.g. Vercel uploading only web/) have no repo root: fall back to the committed gen/ snapshot.
if (!existsSync("../deployments/1301.json")) {
  if (!existsSync(`${out}/deployment.ts`)) throw new Error("no ../deployments and no committed web/gen snapshot");
  console.log("sync: repo root not available, using committed web/gen");
  process.exit(0);
}
mkdirSync(out, { recursive: true });
for (const f of ["NoRegretHook", "NoRegretLens", "MockOracle"]) copyFileSync(`../abi/${f}.ts`, `${out}/${f}.ts`);

const uni = JSON.parse(readFileSync("../deployments/1301.json", "utf8"));
const nrPath = "../deployments/1301.noregret.json";
const nr = existsSync(nrPath) ? JSON.parse(readFileSync(nrPath, "utf8")) : null;
writeFileSync(`${out}/deployment.ts`, `export const deployment = ${JSON.stringify({ ...uni, noregret: nr }, null, 2)} as const;\n`);

const csv = readFileSync("../sim/out/epochs.csv", "utf8");
const summary = readFileSync("../sim/out/summary.json", "utf8");
writeFileSync(`${out}/sim.ts`, `export const simCsv = ${JSON.stringify(csv)};\nexport const simSummary = ${summary.trim()};\n`);
console.log(`synced (noregret deployment: ${nr ? nr.hook : "not deployed yet"})`);
