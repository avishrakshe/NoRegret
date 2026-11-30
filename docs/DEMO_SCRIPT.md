# NoRegret — 3-minute demo script

Target: 2:50. Screen-record the web app (`cd web && pnpm dev`) plus one terminal. Speak slowly; the numbers are on screen.

| Time | Screen | Say |
|---|---|---|
| 0:00–0:20 | Pool page hero | "Curated vaults are a fast-growing part of DeFi, but a depositor can't verify whether a curator is skilled. NoRegret is a Uniswap v4 hook where curators — people or AI agents — compete inside **one** pool, and capital follows the ones who actually beat holding." |
| 0:20–0:50 | "How it works" cards | "Three ideas. One: every curator's slice is a real v4 position owned by the hook with its own salt, so they all face the same order flow — a controlled experiment. Two: each epoch every slice is scored against simply holding its tokens, at an **oracle** price, never spot. Three: capital moves with Hedge, the exponential-weights rule from online learning, with a provable regret bound versus the best curator in hindsight." |
| 0:50–1:20 | Backtest page | "We backtested against the real v4 PoolManager in Foundry: 32 trending days, then a mean-reverting market. During the trend every curator loses to holding, so NoRegret keeps capital in the passive benchmark. After the switch, it moves capital to the mean-reversion curator in about two weeks. Overall: +1.65% excess over holding, versus −0.06% passive and −0.32% equal-weight. And the honest twist: the curator we designed to be *bad* was the best in hindsight — you can't judge skill in advance, which is exactly why you measure it." |
| 1:20–1:45 | Curators page (live testnet) | "Live on Unichain Sepolia: these curators are agents — a momentum bot, a mean-reversion bot and a Claude-powered agent. Their keys can do exactly one thing: propose a range. Capital share, weight and score update every epoch from on-chain events." |
| 1:45–2:05 | Pool page → Roll epoch | "Rolling is permissionless. One unlock: remove every slice, score it, Hedge-update, pay performance fees as shares above a high-water mark, rebalance with a bounded zero-fee self-swap, redeploy — settling only net deltas." *(click Roll, show tx)* |
| 2:05–2:25 | Deposit/Withdraw page | "Deposits are priced at oracle NAV. Withdrawals are in kind and pro-rata from every slice; they need no price, so even hostile curators or a dead oracle can't trap you." *(withdraw a little)* |
| 2:25–2:45 | Terminal: `forge test` summary + THREAT_MODEL table | "Security: unit, fuzz, invariant and an attack suite — spot manipulation, curator theft, wash trading, sybils, share inflation, reentrancy — each with a test. Withdraw-always-succeeds is an invariant." |
| 2:45–2:55 | README theme table | "NoRegret hits every UHI11 bullet — reputation-weighted curation, where top performers earn more capital. The pool that learns who should manage it." |

Before recording: run the agents for a few epochs (`cd agents && pnpm all`), make sure a roll is due, have a funded
browser wallet on Unichain Sepolia, and use the Faucet button on the Deposit page for test tokens.
