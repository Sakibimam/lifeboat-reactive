**Live demo: [lifeboat-reactive.vercel.app](https://lifeboat-reactive.vercel.app)** | **GitHub: [Sakibimam/lifeboat-reactive](https://github.com/Sakibimam/lifeboat-reactive)** | **Demo video: [demo.mp4](https://github.com/Sakibimam/lifeboat-reactive/blob/master/demo/demo.mp4)**

![Lifeboat live dial: the oracle says $1.00, Uniswap says $0.16](https://raw.githubusercontent.com/Sakibimam/lifeboat-reactive/master/docs/screens/01-hero.png)

**Lifeboat pulls a lender's money out of a Morpho Blue market the moment the market's oracle overvalues the collateral against its real Uniswap v3 price, before borrowers drain the cash.** Set it once. A Reactive Network contract does the watching, and the vault on the market chain does the leaving.

## The problem

A Morpho Blue market has one collateral, one loan token and one oracle, and anyone can create one. The oracle is the only thing that says what the collateral is worth. When it keeps quoting $1.00 for a token that trades at five cents, a borrower posts that token, borrows every dollar of cash in the market and walks away. The lender still sees a full-value position and a withdraw button that reverts.

Passive lenders and vault depositors lose. The three cases below are recorded, dated and sourced.

- **Resolv USR, 22 March 2026.** The first illicit transaction minted 50M USR at 02:21:35 UTC. The market oracles read a USR feed whose last update was 1.00 on 21 March, while USR traded at 0.05. All four affected Morpho markets were fully borrowed by 04:15 UTC, under two hours later, and two vaults with under 1% exposure could pay out nothing by 06:00. Source: [Datablocks, How to monitor a curated lending vault](https://datablocks.app/insights/monitor-curated-lending-vault). Bitquery counts $8.5M borrowed from three Resolv markets against tokens the feeds still priced at $1 or more: [Bitquery, Morpho Zombie Markets](https://bitquery.io/investigations/morpho-zombie-markets).
- **Stream Finance sdeUSD, from November 2025.** The market's feed priced sdeUSD at $1.07 while it traded for pennies, then stopped updating on 19 December 2025. No liquidation can run, and lenders cannot exit. Source: [Bitquery, Morpho Zombie Markets](https://bitquery.io/investigations/morpho-zombie-markets).
- **The standing count.** The Morpho bad-debt tracker snapshot of 2026-11-30 09:01 UTC shows $7.70M of bad debt written off and 58 stuck markets out of 275. GUARD/USDC and REMIT/USDC on Base have been stuck since 5 November 2026, with $25.26M and $25.25M lent when they stuck. Source: [Morphowatch bad debt](https://morphowatch.com/bad-debt).

A lender has exactly one defence: leave before the pool is empty. Nothing on the market chain watches the collateral's real price around the clock, so the lender has to be awake at 02:21 UTC. Lifeboat is awake.

## The solution

A lender opens a Lifeboat vault through the factory, deposits into the Morpho market through it, and picks a tolerance from 1% to 50%. From then on a Reactive Network contract follows the Uniswap v3 pool where the collateral really trades. When the market's oracle values the collateral above that real price by more than the tolerance, the vault withdraws every free dollar to the lender's wallet.

In the recorded run, tUSR breaks on Uniswap while the oracle still says $1.00. Five blocks and one second later, Alice's vault has paid her 20,000 tUSD. A drainer then borrows the remaining 80,000 tUSD, and Bob, who lent straight to Morpho, cannot withdraw 1 tUSD.

## How it works

![Origin event, react() on Lasna, callback on Base Sepolia](https://raw.githubusercontent.com/Sakibimam/lifeboat-reactive/master/docs/screens/04-loop.png)

1. **Origin event, Base Sepolia.** A swap on the Uniswap v3 pool emits `Swap` with `sqrtPriceX96`. Morpho emits `Supply`, `Withdraw`, `Borrow`, `Repay` and `AccrueInterest` for the market.
2. **react(), Reactive Lasna.** `LifeboatReactive` receives each log, updates its model of the market (price, supply, borrow, utilization) and, when a trigger fires, requests a callback.
3. **Callback, Base Sepolia.** The Reactive callback proxy calls `check()` on every vault. The vault reads `oracle.price()` itself, compares it with the price Lasna observed, and withdraws all free cash to the lender if the oracle is above the real price by the lender's tolerance.
4. **Loop closure.** The vault emits `Evacuated`, and Lasna reads that event too. If cash was missing, the contract retries on every later `Supply` or `Repay` until the lender is whole.

## Why Reactive is the core

The thing that goes wrong lives in one contract, and the signal that shows it lives in another. The Morpho oracle cannot check itself against Uniswap, Morpho never calls out, and a Uniswap pool does not know a lender exists. An EVM contract only runs when something calls it. Reactive Network is the one place where a contract runs because a different contract emitted an event, so `LifeboatReactive` watches the pool and the market and acts for the vault.

**What `react()` computes on-chain, on Lasna:**

- **The collateral's real price.** Each Uniswap v3 `Swap` carries `sqrtPriceX96`. The contract squares it, rescales to Morpho's 1e36 price scale and handles token ordering, so the price lands in the same units the oracle uses.
- **A price trigger.** The first swap sets a baseline. After that, a move of at least the tightest tolerance among all registered vaults requests a check from every vault.
- **A utilization trigger.** It rebuilds the market's total supply and total borrow from Morpho events, accrued interest included. A single borrow that lifts utilization by 8 percentage points requests a check. The live page compares the Lasna model with Morpho's own totals and reports a match.
- **Stranded balances.** When a vault reports `Evacuated` with money still locked because the market had no cash, the contract records the amount. Every later `Supply` or `Repay` requests another check for that vault.

**The eight subscriptions it holds:**

| # | Chain | Source | Event | Used for |
|---|---|---|---|---|
| 1 | Base Sepolia | Uniswap v3 pool | `Swap` | real price |
| 2 | Base Sepolia | LifeboatFactory | `VaultCreated` | learn each vault, filtered to this market |
| 3 | Base Sepolia | any contract (wildcard) | `Evacuated` | stranded balances, filtered to our vaults in react() |
| 4 to 8 | Base Sepolia | Morpho Blue, this market | `Supply`, `Withdraw`, `Borrow`, `Repay`, `AccrueInterest` | utilization and cash-return retries |

**Why a bot or a cron is the wrong tool.** A lender who wants this without Reactive runs a server that polls a pool and a market all day. That server needs a hot key with the authority to withdraw, a place to live, an uptime plan and a polling interval. The key can be stolen, the host can go down at 02:21 UTC, and the interval adds seconds in a race where borrowers need one block. It is also a single point of failure that guards money. With Lifeboat the watcher is the network's own subscription, the only party that can call `check()` is the Reactive callback proxy on behalf of the paired reactive contract, and the vault can only pay the owner. There is no key to steal and no call path that sends money anywhere but to the lender.

**Why Omni's roughly 1 s blocks change what is possible.** The exit is a race, and the race is measured in seconds. Instant finality lets `react()` act on an event the moment it lands, with no confirmation wait to guard against a reorg, which matters when the action is an irreversible withdrawal. In the recorded run the Lasna transaction carries the same timestamp as the origin block, and the callback follows one second later.

## Features

- Per-lender vault with a tolerance from 1% to 50%, set once at creation.
- One-sided trigger: an oracle that undervalues the collateral never causes an exit.
- Real price from Uniswap v3 `sqrtPriceX96`, converted to Morpho's 1e36 scale for either token ordering.
- Burst detection: an 8-point jump in utilization from one borrow requests a check.
- Stranded-balance retries: a vault that finds the market short of cash takes what exists, and Lasna retries on each `Supply` and `Repay`.
- The reference pool and the Morpho market take separate chain ids, so the price source can sit on a different chain from the market.
- Up to 32 vaults share one reactive contract.
- Each vault carries its own callback gas, funded by the `msg.value` sent to `createVault`.
- The owner can always call `withdraw()` directly, under the same liquidity rules as everyone else.
- A live page that reads the chains directly: oracle price, Uniswap price, Morpho cash, vault balances, the Lasna model and the recorded run, refreshed every 8 seconds.

## Live proof

One recorded run of `scripts/replay.sh`, logged in [evidence/replay.md](https://github.com/Sakibimam/lifeboat-reactive/blob/master/evidence/replay.md). Alice lends 20,000 tUSD through Lifeboat. Bob lends 80,000 tUSD straight to Morpho. tUSR then breaks on Uniswap while the oracle still says $1.

| Step | Chain | Block | UTC | Tx |
|---|---|---|---|---|
| **Origin event.** 150,000 tUSR sold on Uniswap | Base Sepolia | 67,824,330 | 16:05:34 | [`0xb9952de3...e574c3`](https://sepolia.basescan.org/tx/0xb9952de3749f73681cda1053a5aa58bb97a1092f9cf0da027e4dff3b95e574c3) |
| **Reactive tx.** Lasna processes the Swap and requests the callback | Lasna | 10,024,825 | 16:05:34 | [`0x960b1481...5fbd94`](https://lasna.reactscan.net/tx/0x960b14819a912f55cdafc19e0126819cf91d30d4ef6721fd7bf8bbc5b05fbd94) |
| **Callback.** Vault `check()` evacuates 20,000 tUSD to Alice | Base Sepolia | 67,824,335 | 16:05:35 | [`0xe691ceff...0ab69e`](https://sepolia.basescan.org/tx/0xe691ceff2bed5b21310ffe51eb7e2c76ad20417d16c25a13a335bdd60a0ab69e) |
| Drainer borrows the remaining 80,000 tUSD against worthless tUSR | Base Sepolia | 67,824,404 | 16:05:49 | [`0x3baa4b14...3372fb`](https://sepolia.basescan.org/tx/0x3baa4b142e9bb408dc126ac5522eade2a8ab994d73dbe7e590d7cd5d683372fb) |

**Measured latency: 5 blocks and 1 second** from the origin swap to the callback, by block timestamps (1796486734 to 1796486735). The Lasna transaction shares the origin block's second. The `Evacuated` event records the oracle at 1.0, Uniswap at 0.1593, a deviation of 52,773 bps against a 1,000 bps tolerance, and 20,000 tUSD leaving the market for Alice with nothing left behind.

The live page lines the whole run up on one timeline, with every block and timestamp read from the chains' receipts:

![Replay timeline, measured latency and recorded transactions](https://raw.githubusercontent.com/Sakibimam/lifeboat-reactive/master/docs/screens/03-replay.png)

The Reactscan page for the reactive transaction lists the callback as requested, relayed, sent, included and confirmed, and links the destination transaction:

![Reactscan Lasna reactive transaction with its callback to Base Sepolia](https://raw.githubusercontent.com/Sakibimam/lifeboat-reactive/master/docs/screens/06-lasna-react-tx.png)

The destination transaction on Base Sepolia, 20,000 tUSD moving from Morpho to Alice, sent by the Reactive callback proxy:

![Basescan callback transaction, block 67824335](https://raw.githubusercontent.com/Sakibimam/lifeboat-reactive/master/docs/screens/05-base-callback-tx.png)

The instrument panel reads every figure with an `eth_call` when the page loads. After the run, free cash is 0, utilization is 100%, Alice's vault holds 0 supplied, and Bob's 80,000 tUSD has nothing withdrawable.

![Live contract state: Base market, Lasna reactive model, lenders](https://raw.githubusercontent.com/Sakibimam/lifeboat-reactive/master/docs/screens/02-instruments.png)

## Tests

`forge test` runs four tests on a Base Sepolia fork, against the deployed Morpho Blue, its interest rate model and the Uniswap v3 factory, position manager and router. The Swap, Supply, Borrow and Repay logs those contracts emit are fed to `LifeboatReactive.react()`. Every callback it requests is executed from the callback proxy address into the vault, with the first argument overwritten exactly as the proxy does it.

| Test | What it proves |
|---|---|
| `test_lenderEscapesBeforeTheDrain` | Small trades raise no alarm. A 150,000 tUSR dump produces exactly one check, Alice leaves with her full 20,000 tUSD, a drainer borrows every remaining dollar, and Bob's withdrawal reverts. |
| `test_honestOracleMoveDoesNotEvacuate` | When the real price rises, the oracle undervalues the collateral. The reactive contract requests a check, the vault compares prices, and Alice stays lent. |
| `test_strandedLenderIsPaidAsCashReturns` | In a market that is 90% borrowed the vault takes all the free cash, the reactive contract records the stranded rest, and a later `Repay` of 20,000 tUSD is forwarded to Alice. |
| `test_onlyOurReactiveCanTrigger` | `check()` reverts for every caller except the callback proxy, and for the proxy when the paired reactive contract is not the sender. |

```
$ forge test
[PASS] test_honestOracleMoveDoesNotEvacuate()
[PASS] test_lenderEscapesBeforeTheDrain()
[PASS] test_onlyOurReactiveCanTrigger()
[PASS] test_strandedLenderIsPaidAsCashReturns()
Suite result: ok. 4 passed; 0 failed; 0 skipped
```

## Deployed contracts

**Base Sepolia (chain 84532)**

| Contract | Address |
|---|---|
| LifeboatFactory | [`0xcf2E3b4CA36D4c1C331D9bC7e3604F48c2bFDdd7`](https://sepolia.basescan.org/address/0xcf2E3b4CA36D4c1C331D9bC7e3604F48c2bFDdd7) |
| Demo vault (Alice's Lifeboat) | [`0x3e7Ec6465d0e4B08BA4c86BD0B93403e920Cf352`](https://sepolia.basescan.org/address/0x3e7Ec6465d0e4B08BA4c86BD0B93403e920Cf352) |
| tUSD loan token | [`0xA40593Bd7163b54d836eb550c5958DB1427C3da6`](https://sepolia.basescan.org/address/0xA40593Bd7163b54d836eb550c5958DB1427C3da6) |
| tUSR collateral token | [`0x05fcA5Ecd67e39562D30CDA16717C9592910a9eb`](https://sepolia.basescan.org/address/0x05fcA5Ecd67e39562D30CDA16717C9592910a9eb) |
| Hardcoded-price oracle (1 tUSR = 1 tUSD) | [`0x6d89A9De41EF0a728253e607787b120da212C430`](https://sepolia.basescan.org/address/0x6d89A9De41EF0a728253e607787b120da212C430) |
| Uniswap v3 pool tUSD/tUSR, 0.3% fee | [`0x8358b9433a226CA6FE69f2306ecfE7A99B8c2ace`](https://sepolia.basescan.org/address/0x8358b9433a226CA6FE69f2306ecfE7A99B8c2ace) |
| Morpho Blue | [`0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`](https://sepolia.basescan.org/address/0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb) |
| Reactive callback proxy | [`0x476F44b11F5C942c58f4c8E3d0300E5710743585`](https://sepolia.basescan.org/address/0x476F44b11F5C942c58f4c8E3d0300E5710743585) |

Morpho market id `0x62e32fea53c20fa0673ee53f868091e70c391b48466f3e5bddfe60c0d13b59e1`, 86% LLTV.

**Reactive Lasna (chain 5318007)**

| Contract | Address |
|---|---|
| LifeboatReactive | [`0xA40593Bd7163b54d836eb550c5958DB1427C3da6`](https://lasna.reactscan.net/address/0xA40593Bd7163b54d836eb550c5958DB1427C3da6), deploy tx [`0x3e4022b4...2f8249`](https://lasna.reactscan.net/tx/0x3e4022b4bcb718e96c4bb32dd1dc95a7aa48f68e2a6e9d707d5d5923802f8249) |
| Reactive system contract | [`0x8888888888888888888888888888888888888888`](https://lasna.reactscan.net/address/0x8888888888888888888888888888888888888888) |

The Base Sepolia tUSD token and the Lasna LifeboatReactive share one address because a fresh deployer's first contract lands at the same address on both chains. They are two contracts on two chains.

## What we learned building on Reactive Omni

1. **The callback proxy overwrites the first argument.** Whatever you put in the first slot of the callback payload, the proxy replaces it with the address of the reactive contract that requested it. `check(address sender, uint256 price, uint256 originBlock)` therefore starts with a placeholder, and the vault gates it twice: `onlyServiceProvider` proves the call came through the proxy, `onlyCallbackSender(sender)` proves which reactive contract asked. Either check alone leaves a hole: a bare proxy check lets anyone's reactive contract trigger an exit. The fork test overwrites the first argument the way the proxy does and proves the gate.
2. **Precompute the reactive address.** The factory needs the reactive address and the reactive constructor needs the factory address. `scripts/deploy.sh` reads the Lasna deployer nonce, computes the future address with `cast compute-address`, hands it to the Base contracts and aborts if the deployed address differs. The fork tests do the same with `vm.computeCreateAddress`. Nonce-determined addresses also explain why tUSD on Base and LifeboatReactive on Lasna sit at one address.
3. **A wildcard subscription finds contracts that do not exist yet.** Vaults are created by lenders after deployment, so their `Evacuated` events cannot be subscribed to by address. The reactive contract subscribes to `Evacuated` on any contract and keeps only the ones its factory announced. Morpho events and `VaultCreated` use topic filters on the market id, so the stream stays on one market.
4. **200 ms blocks make block counts a poor clock.** Five Base Sepolia blocks pass in one second. The replay script polls for the `Evacuated` event every half second and computes latency from block timestamps with `cast block --field timestamp`, and the live page does the same.
5. **Public RPCs cap `eth_getLogs` ranges.** The Base Sepolia endpoint rejects ranges beyond 200 blocks, so the live page scans in 190-block chunks and Lasna in 4,800-block chunks. A single wide query returns an error instead of the logs.
6. **Callback gas is paid by the contract that receives the callback.** The Basescan callback page shows the vault paying the proxy in an internal transfer. `createVault` is payable and forwards `msg.value` to the vault so it holds callback gas from its first block. The reactive transaction on Reactscan shows 106,319 gas used of the 900,000 the contract requests.

## Track

Set It and Forget It
