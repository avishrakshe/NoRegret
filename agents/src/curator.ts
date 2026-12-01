// Generic curator loop: a strategy maps (oracle tick history) -> (range, fee vote); the agent submits it.
// The agent key can ONLY call proposeRange: it never holds or moves vault funds.
import { addr, hookAbi, logTx, mandateRange, oracleTick, publicClient, sleep, wallet } from "./common.ts";

export type Strategy = (history: number[], oTick: number) => Promise<{ centre: number; half: number; fee: number; why: string }>;

export async function runCurator(name: string, envKey: string, strategy: Strategy, opts: { once?: boolean } = {}) {
  const w = wallet(envKey);
  const me = w.account.address;
  const count = Number(await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "curatorCount" }));
  let id = -1;
  for (let i = 1; i < count; i++) {
    const c = await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "getCurator", args: [BigInt(i)] });
    if (c.owner.toLowerCase() === me.toLowerCase()) id = i;
  }
  if (id < 0) throw new Error(`${name}: ${me} is not a registered curator (run the deploy script first)`);
  const cooldown = Number((await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "config" })).proposalCooldown);
  console.log(`[${name}] curator #${id} (${me}), cooldown ${cooldown}s`);

  const history: number[] = [];
  for (;;) {
    try {
      const t = await oracleTick();
      history.push(t);
      if (history.length > 120) history.shift();
      const c = await publicClient.readContract({ address: addr.hook, abi: hookAbi, functionName: "getCurator", args: [BigInt(id)] });
      const now = Math.floor(Date.now() / 1000);
      if (now >= Number(c.lastProposal) + cooldown + 5) {
        const d = await strategy(history, t);
        const [lo, hi] = mandateRange(d.centre, d.half, t);
        const hash = await w.writeContract({ address: addr.hook, abi: hookAbi, functionName: "proposeRange", args: [BigInt(id), lo, hi, d.fee] });
        await publicClient.waitForTransactionReceipt({ hash, timeout: 90_000 });
        logTx(name, `proposeRange [${lo}, ${hi}] fee=${d.fee}`, hash, { oracleTick: t, why: d.why });
        if (opts.once) return;
      }
    } catch (e) {
      console.error(`[${name}]`, (e as Error).message.split("\n")[0]);
    }
    await sleep(30_000);
  }
}
