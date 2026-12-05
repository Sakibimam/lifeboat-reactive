# Lifeboat

**Live demo: [lifeboat-reactive-live.vercel.app](https://lifeboat-reactive-live.vercel.app)** reads Base Sepolia and Reactive Lasna state directly from public RPCs.

**Lifeboat pulls a lender's money out of a Morpho Blue market the moment the market's oracle starts overvaluing its collateral against the real Uniswap v3 price, before borrowers can drain it.**

Set it once. A Reactive Network contract watches where the collateral actually trades, and the lender's vault on the market chain checks the oracle against that price and evacuates on its own. Track: Set It and Forget It, Reactive Omni Buildathon.

Live run: the collateral broke on Uniswap, the reactive contract on Lasna saw the swap, and the lender's vault on Base Sepolia evacuated 5 blocks and 1 second later. A lender without Lifeboat was then locked in the market.

## The problem

A Morpho Blue market has one collateral, one loan token and one oracle, and anyone can create one. When the oracle keeps quoting a price the collateral no longer trades at, borrowers post near-worthless collateral, borrow every dollar of cash in the market, and lenders cannot withdraw. Lenders have one defence: leave before the pool is empty. Nothing on the market chain watches the collateral's real price against the oracle around the clock.

- **Resolv USR, 22 March 2026.** The first illicit transaction minted 50M USR at 02:21:35 UTC. The market oracles read a USR feed whose last update was 1.00 on 21 March, while USR traded at 0.05. All four affected Morpho markets were fully borrowed by 04:15 UTC, and two vaults with under 1% exposure could pay out nothing by 06:00. Source: [Datablocks, How to monitor a curated lending vault](https://datablocks.app/insights/monitor-curated-lending-vault). Bitquery counts $8.5M borrowed from three Resolv markets against tokens the feeds still priced at $1 or more: [Bitquery, Morpho Zombie Markets](https://bitquery.io/investigations/morpho-zombie-markets).
- **Stream Finance sdeUSD, November 2025 onward.** The market's feed kept pricing sdeUSD at $1.07 while it traded for pennies, then stopped updating on 19 December 2025, so no liquidation can run and lenders cannot exit. Source: [Bitquery, Morpho Zombie Markets](https://bitquery.io/investigations/morpho-zombie-markets).
- **The standing count.** Morpho bad-debt tracker snapshot of 2026-11-30 09:01 UTC: $7.70M of bad debt written off and 58 stuck markets out of 275. GUARD/USDC and REMIT/USDC on Base have been stuck since 5 November 2026 with $25.26M and $25.25M lent when they stuck. Source: [Morphowatch bad debt](https://morphowatch.com/bad-debt).

Lifeboat is the lender's automatic exit for exactly this pattern: a hardcoded or stale oracle on one side, a collapsing DEX price on the other.

## How it works

```mermaid
sequenceDiagram
    participant U as Uniswap v3 pool (Base Sepolia)
    participant M as Morpho Blue (Base Sepolia)
    participant R as LifeboatReactive (Lasna)
    participant P as Callback proxy (Base Sepolia)
    participant V as LifeboatVault (Base Sepolia)
    U->>R: Swap event
    M->>R: Supply, Withdraw, Borrow, Repay, AccrueInterest
    R->>R: price from sqrtPriceX96, utilization from events
    R->>P: requestCallback check(price, originBlock)
    P->>V: check(sender, price, originBlock)
    V->>M: oracle.price() against the real price
    V->>M: withdraw all free cash to the lender
    V-->>R: Evacuated event (amount left, retried as cash returns)
```

1. A lender opens a Lifeboat with `LifeboatFactory.createVault(marketParams, toleranceBps)`. The vault supplies to the Morpho market on the lender's behalf and holds the position. The factory emits `VaultCreated`, and the reactive contract adds the vault to its watch list from that event.
2. The reactive contract on Lasna holds eight subscriptions: the Uniswap v3 pool's `Swap`, the factory's `VaultCreated`, every vault's `Evacuated`, and Morpho's `Supply`, `Withdraw`, `Borrow`, `Repay` and `AccrueInterest` for this market.
3. On a qualifying event `react()` requests a callback on the market chain. The callback proxy calls `check()` on each vault.
4. The vault reads `oracle.price()` on-chain, compares it with the price the reactive contract observed, and withdraws everything the market has in free cash to the lender when the oracle overvalues the collateral by more than the lender's tolerance. An oracle that undervalues the collateral never triggers an exit.

## What the reactive contract computes

`LifeboatReactive.react()` keeps a live model of the market from origin events alone:

- **Real collateral price.** Each Uniswap v3 `Swap` carries `sqrtPriceX96`. The contract converts it to the collateral's price in loan-token units at Morpho's 1e36 scale, handling token ordering.
- **Price trigger.** The first swap sets the baseline. After that, a price move of at least the tightest tolerance among all registered vaults requests a check from every vault.
- **Utilization trigger.** The contract rebuilds total supply and total borrow of the market from Morpho events, including accrued interest. A single borrow that lifts utilization by 8 percentage points or more requests a check from every vault.
- **Stranded-balance retries.** When a vault reports `Evacuated` with money still locked because the market had no cash, the contract records it. Every later `Supply` or `Repay` in the market requests another check for that vault, so the lender is paid as cash returns.

The vault holds the final decision on-chain: `check()` is callable only by the Reactive callback proxy on behalf of the paired reactive contract, and it exits only when the oracle's price is above the real price by at least the lender's tolerance (1% to 50%).

## Live deployment

Addresses are labelled by chain. A fresh deployer's first contract on each chain can land on the same address when the nonce matches, so the Base Sepolia tUSD token and the Lasna reactive contract share `0xA40593Bd7163b54d836eb550c5958DB1427C3da6`. They are two different contracts on two different chains.

### Base Sepolia (chain 84532)

| Contract | Address | Deploy tx |
|---|---|---|
| LifeboatFactory | [`0xcf2E3b4CA36D4c1C331D9bC7e3604F48c2bFDdd7`](https://sepolia.basescan.org/address/0xcf2E3b4CA36D4c1C331D9bC7e3604F48c2bFDdd7) | [`0xecd33994...57bc84`](https://sepolia.basescan.org/tx/0xecd3399477b99f4f2042ae13357d1786fdfe4d4297cf3d165abc29678857bc84) |
| Demo vault (Alice's Lifeboat) | [`0x3e7Ec6465d0e4B08BA4c86BD0B93403e920Cf352`](https://sepolia.basescan.org/address/0x3e7Ec6465d0e4B08BA4c86BD0B93403e920Cf352) | [`0x37232d9c...97accf`](https://sepolia.basescan.org/tx/0x37232d9c938ea5650be94fb16eccf2a8ab0e6a489a0f95223a0c2f148397accf) |
| tUSD loan token | [`0xA40593Bd7163b54d836eb550c5958DB1427C3da6`](https://sepolia.basescan.org/address/0xA40593Bd7163b54d836eb550c5958DB1427C3da6) | [`0xe8fa58b8...797e79`](https://sepolia.basescan.org/tx/0xe8fa58b85b949b18105df867281fe181c79e11d25c1e865ec407fc8f8d797e79) |
| tUSR collateral token | [`0x05fcA5Ecd67e39562D30CDA16717C9592910a9eb`](https://sepolia.basescan.org/address/0x05fcA5Ecd67e39562D30CDA16717C9592910a9eb) | [`0x1f9defbd...450557`](https://sepolia.basescan.org/tx/0x1f9defbd651c1f07c908da0d3451a5da0da3db7346ebe2ba98e05c1455450557) |
| Hardcoded-price oracle (1 tUSR = 1 tUSD) | [`0x6d89A9De41EF0a728253e607787b120da212C430`](https://sepolia.basescan.org/address/0x6d89A9De41EF0a728253e607787b120da212C430) | [`0xc490fed3...5cbed2`](https://sepolia.basescan.org/tx/0xc490fed38a9e49acfc928e22b843a21dffee7b0c798b667d248f354a375cbed2) |
| Uniswap v3 pool tUSD/tUSR, 0.3% fee | [`0x8358b9433a226CA6FE69f2306ecfE7A99B8c2ace`](https://sepolia.basescan.org/address/0x8358b9433a226CA6FE69f2306ecfE7A99B8c2ace) | n/a |
| Morpho Blue | [`0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`](https://sepolia.basescan.org/address/0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb) | n/a |
| Reactive callback proxy | [`0x476F44b11F5C942c58f4c8E3d0300E5710743585`](https://sepolia.basescan.org/address/0x476F44b11F5C942c58f4c8E3d0300E5710743585) | n/a |

Morpho market id: `0x62e32fea53c20fa0673ee53f868091e70c391b48466f3e5bddfe60c0d13b59e1` (86% LLTV).

### Reactive Lasna (chain 5318007)

| Contract | Address | Deploy tx |
|---|---|---|
| LifeboatReactive | [`0xA40593Bd7163b54d836eb550c5958DB1427C3da6`](https://lasna.reactscan.net/address/0xA40593Bd7163b54d836eb550c5958DB1427C3da6) | [`0x3e4022b4...2f8249`](https://lasna.reactscan.net/tx/0x3e4022b4bcb718e96c4bb32dd1dc95a7aa48f68e2a6e9d707d5d5923802f8249) |
| Reactive system contract | [`0x8888888888888888888888888888888888888888`](https://lasna.reactscan.net/address/0x8888888888888888888888888888888888888888) | n/a |

## Full-loop evidence

One recorded run of `scripts/replay.sh`, logged in [evidence/replay.md](evidence/replay.md). Alice lends 20,000 tUSD through Lifeboat. Bob lends 80,000 tUSD straight to Morpho. tUSR then breaks on Uniswap while the oracle still says $1.

| Step | Chain | Tx |
|---|---|---|
| Alice opens her Lifeboat vault | Base Sepolia | [`0x37232d9c...97accf`](https://sepolia.basescan.org/tx/0x37232d9c938ea5650be94fb16eccf2a8ab0e6a489a0f95223a0c2f148397accf) |
| Alice deposits 20,000 tUSD | Base Sepolia | [`0xc831a923...6e2315`](https://sepolia.basescan.org/tx/0xc831a923772f7509c7642e271051e323a0ecaf6705ea09bb1c50310f826e2315) |
| Bob supplies 80,000 tUSD directly | Base Sepolia | [`0x91e7b198...05519b`](https://sepolia.basescan.org/tx/0x91e7b19804e1f59aa58738eac6a3d6c6ee78f11d53bf1ef14866886d5205519b) |
| Baseline swap sets the reference price | Base Sepolia | [`0xfa2ee54c...b1fb0d`](https://sepolia.basescan.org/tx/0xfa2ee54ccaeaf86c6d9cc9409407d68626a686a86f3bfd8ebe52acb800b1fb0d) |
| **Origin event.** 150,000 tUSR sold on Uniswap, block 67824330, 16:05:34 UTC | Base Sepolia | [`0xb9952de3...e574c3`](https://sepolia.basescan.org/tx/0xb9952de3749f73681cda1053a5aa58bb97a1092f9cf0da027e4dff3b95e574c3) |
| **Reactive transaction.** Lasna processes the Swap and requests the callback, block 10,024,825 | Lasna | [`0x960b1481...5fbd94`](https://lasna.reactscan.net/tx/0x960b14819a912f55cdafc19e0126819cf91d30d4ef6721fd7bf8bbc5b05fbd94) |
| **Callback.** Vault `check()` evacuates 20,000 tUSD to Alice, block 67824335, 16:05:35 UTC | Base Sepolia | [`0xe691ceff...0ab69e`](https://sepolia.basescan.org/tx/0xe691ceff2bed5b21310ffe51eb7e2c76ad20417d16c25a13a335bdd60a0ab69e) |
| Drainer borrows the remaining 80,000 tUSD against worthless tUSR | Base Sepolia | [`0x3baa4b14...3372fb`](https://sepolia.basescan.org/tx/0x3baa4b142e9bb408dc126ac5522eade2a8ab994d73dbe7e590d7cd5d683372fb) |
| Bob tries to withdraw 1 tUSD and reverts, the market has no cash | Base Sepolia | n/a |

**Measured latency:** origin swap in block 67824330, callback in block 67824335, which is 5 blocks and 1 second by block timestamps (1796486734 to 1796486735). The Lasna transaction carries the same timestamp as the origin block.

What the callback transaction shows on the `Evacuated` event: the oracle priced tUSR at 1.0, the Uniswap price read 0.1593, a deviation of 52,773 bps against a 1,000 bps tolerance, and 20,000 tUSD left the market for Alice with nothing left behind. The Lasna page for the reactive transaction lists the callback as requested, relayed, sent, included and confirmed, and links the destination transaction above. The vault pays the callback proxy for its own gas, funded when the vault is created.

## Tests

`forge test` runs four tests on a Base Sepolia fork, against the real deployed Morpho Blue, Morpho's interest rate model and the real Uniswap v3 factory, position manager and router. Swap, Supply, Borrow and Repay logs emitted by those contracts are fed to `LifeboatReactive.react()`, and every callback it requests is executed from the callback proxy address into the vault.

| Test | What it proves |
|---|---|
| `test_lenderEscapesBeforeTheDrain` | Small trades raise no alarm. A 150,000 tUSR dump produces exactly one check, Alice leaves with her full 20,000 tUSD, a drainer then borrows every remaining dollar, and Bob's withdrawal reverts. |
| `test_honestOracleMoveDoesNotEvacuate` | When the real price rises the oracle undervalues the collateral. The reactive contract requests a check, the vault compares prices and Alice stays lent. |
| `test_strandedLenderIsPaidAsCashReturns` | In a market that is 90% borrowed, the vault takes all the free cash, the reactive contract records the stranded rest, and a later `Repay` of 20,000 tUSD is forwarded to Alice. |
| `test_onlyOurReactiveCanTrigger` | `check()` reverts for any caller other than the callback proxy, and for the proxy when the paired reactive contract is not the sender. |

```
$ forge test
[PASS] test_honestOracleMoveDoesNotEvacuate()
[PASS] test_lenderEscapesBeforeTheDrain()
[PASS] test_onlyOurReactiveCanTrigger()
[PASS] test_strandedLenderIsPaidAsCashReturns()
Suite result: ok. 4 passed; 0 failed; 0 skipped
```

## Run it yourself

Requirements: [Foundry](https://book.getfoundry.sh), `jq`, `bc`. Dependencies are vendored in `lib/`.

```bash
git clone https://github.com/Sakibimam/lifeboat-reactive && cd lifeboat-reactive
forge test                      # fork tests, uses the public Base Sepolia RPC from foundry.toml
```

Deploy a fresh copy on Base Sepolia and Lasna:

```bash
cp .env.example .env            # set PRIVATE_KEY to a wallet funded with Base Sepolia ETH
bash scripts/deploy.sh          # tokens, oracle, Morpho market, Uniswap pool, factory, then LifeboatReactive on Lasna
```

`scripts/deploy.sh` precomputes the reactive contract's address from the Lasna nonce so the factory can point at it, tops up lREACT through the Reactive faucet contract on Base Sepolia when the Lasna balance is low, deploys `LifeboatReactive` with 2 lREACT, checks the deployed address matches, and writes `deployments/all.json`.

Rerun the live loop against the deployed contracts:

```bash
bash scripts/replay.sh          # supply, break the collateral on Uniswap, wait for the evacuation, drain, write evidence/replay.md
```

`scripts/replay.sh` derives Alice, Bob and the drainer from the deployer key, waits up to 60 seconds for the vault's `Evacuated` event, measures blocks and seconds from the origin swap, finds the reactive transaction on Lasna, and writes every hash to `evidence/replay.md`.

### Repository layout

| Path | Role |
|---|---|
| `src/LifeboatReactive.sol` | Reactive contract on Lasna: subscriptions, price and utilization model, callback requests |
| `src/LifeboatVault.sol` | Per-lender vault on the market chain: deposit, oracle check, evacuation, own exit |
| `src/LifeboatFactory.sol` | Opens vaults and announces them to the reactive contract |
| `src/FixedPriceOracle.sol` | Hardcoded-price Morpho oracle, the pattern behind the zombie markets |
| `src/TestToken.sol` | tUSD and tUSR tokens |
| `test/Lifeboat.t.sol` | Fork tests |
| `script/DeployBase.s.sol`, `scripts/*.sh` | Deployment and live replay |
| `deployments/`, `evidence/` | Recorded addresses and tx hashes |
| `demo/` | Demo video, narration script and slides |
