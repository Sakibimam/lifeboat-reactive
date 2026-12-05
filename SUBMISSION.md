# Lifeboat: DoraHacks submission text

## Project name

Lifeboat

## One-line vision

Lifeboat pulls a lender out of a Morpho Blue market the moment its oracle overvalues the collateral against the real Uniswap price, before borrowers drain it. Set it once and forget it.

## Track

Set It and Forget It

## Description

Morpho Blue lets anyone open a lending market with one collateral and one price oracle. When that oracle keeps quoting a price the collateral no longer trades at, borrowers deposit near-worthless collateral, borrow every dollar of cash in the market, and lenders are locked in. It has happened repeatedly. In March 2026 the oracles of four Resolv markets read 1.00 for USR while it traded at 0.05, and all four markets were fully borrowed within two hours of the first illicit transaction. Morphowatch counts 58 stuck markets out of 275 and $7.70M of bad debt written off as of 2026-11-30. A lender's only defence is to leave first, and nothing on the market chain watches the real price around the clock.

Lifeboat is that watcher. A lender opens a Lifeboat vault through the factory, deposits into the Morpho market through it, and picks a tolerance between 1% and 50%. From then on the Reactive Network does the watching.

The reactive contract on Lasna holds eight subscriptions. It follows every Swap on the Uniswap v3 pool where the collateral really trades and converts sqrtPriceX96 into the collateral's price at Morpho's 1e36 scale. It follows Morpho's Supply, Withdraw, Borrow, Repay and AccrueInterest events to rebuild the market's utilization, so a single borrow that jumps utilization by 8 points also triggers a check. It learns every vault from the factory's VaultCreated event and tracks stranded balances from each vault's Evacuated event. When the real price moves past the tightest lender tolerance, it requests a callback on Base Sepolia for every vault.

The vault finishes the job on-chain. It reads the market's oracle, compares it with the price the reactive contract observed, and when the oracle overvalues the collateral by more than the lender's tolerance, it withdraws every dollar of free cash straight to the lender. An oracle that undervalues the collateral never triggers an exit. If the market is already short on cash, the vault takes what is there and the reactive contract requests another check on every later Supply or Repay, so the lender is paid as cash returns.

The loop runs live. Alice lends 20,000 tUSD through Lifeboat and Bob lends 80,000 tUSD directly. tUSR is sold into the Uniswap pool at block 67824330 while the oracle still says $1. The reactive contract on Lasna processes the Swap and requests the callback, and the vault on Base Sepolia evacuates Alice's 20,000 tUSD at block 67824335, 5 blocks and 1 second after the break. A drainer then borrows the remaining 80,000 tUSD and Bob's withdrawal reverts.

Four fork tests run against the real Morpho Blue and Uniswap v3 contracts on a Base Sepolia fork: the escape before a drain, an honest price move that leaves the lender in place, a stranded lender paid as cash returns, and a callback gate that only the paired reactive contract can pass. The demo video walks through the full loop with the explorer pages for each transaction.

## GitHub

https://github.com/Sakibimam/lifeboat-reactive

## Demo video

demo/demo.mp4 in the repository: https://github.com/Sakibimam/lifeboat-reactive/blob/master/demo/demo.mp4

## Deployed addresses

Base Sepolia (84532)

| Contract | Address |
|---|---|
| LifeboatFactory | [`0xcf2E3b4CA36D4c1C331D9bC7e3604F48c2bFDdd7`](https://sepolia.basescan.org/address/0xcf2E3b4CA36D4c1C331D9bC7e3604F48c2bFDdd7) |
| Demo vault | [`0x3e7Ec6465d0e4B08BA4c86BD0B93403e920Cf352`](https://sepolia.basescan.org/address/0x3e7Ec6465d0e4B08BA4c86BD0B93403e920Cf352) |
| tUSD loan token | [`0xA40593Bd7163b54d836eb550c5958DB1427C3da6`](https://sepolia.basescan.org/address/0xA40593Bd7163b54d836eb550c5958DB1427C3da6) |
| tUSR collateral token | [`0x05fcA5Ecd67e39562D30CDA16717C9592910a9eb`](https://sepolia.basescan.org/address/0x05fcA5Ecd67e39562D30CDA16717C9592910a9eb) |
| Hardcoded-price oracle | [`0x6d89A9De41EF0a728253e607787b120da212C430`](https://sepolia.basescan.org/address/0x6d89A9De41EF0a728253e607787b120da212C430) |
| Uniswap v3 pool | [`0x8358b9433a226CA6FE69f2306ecfE7A99B8c2ace`](https://sepolia.basescan.org/address/0x8358b9433a226CA6FE69f2306ecfE7A99B8c2ace) |

Reactive Lasna (5318007)

| Contract | Address |
|---|---|
| LifeboatReactive | [`0xA40593Bd7163b54d836eb550c5958DB1427C3da6`](https://lasna.reactscan.net/address/0xA40593Bd7163b54d836eb550c5958DB1427C3da6) |

The Base Sepolia tUSD token and the Lasna LifeboatReactive share one address because the same fresh deployer sent its first transaction on each chain. They are separate contracts on separate chains.

## Full-loop transactions

| Step | Chain | Tx |
|---|---|---|
| Origin event: tUSR sold on Uniswap, block 67824330 | Base Sepolia | [`0xb9952de3749f73681cda1053a5aa58bb97a1092f9cf0da027e4dff3b95e574c3`](https://sepolia.basescan.org/tx/0xb9952de3749f73681cda1053a5aa58bb97a1092f9cf0da027e4dff3b95e574c3) |
| Reactive transaction: Swap processed, callback requested, block 10,024,825 | Lasna | [`0x960b14819a912f55cdafc19e0126819cf91d30d4ef6721fd7bf8bbc5b05fbd94`](https://lasna.reactscan.net/tx/0x960b14819a912f55cdafc19e0126819cf91d30d4ef6721fd7bf8bbc5b05fbd94) |
| Callback: vault evacuates 20,000 tUSD, block 67824335 | Base Sepolia | [`0xe691ceff2bed5b21310ffe51eb7e2c76ad20417d16c25a13a335bdd60a0ab69e`](https://sepolia.basescan.org/tx/0xe691ceff2bed5b21310ffe51eb7e2c76ad20417d16c25a13a335bdd60a0ab69e) |
| Alice opens her Lifeboat vault | Base Sepolia | [`0x37232d9c938ea5650be94fb16eccf2a8ab0e6a489a0f95223a0c2f148397accf`](https://sepolia.basescan.org/tx/0x37232d9c938ea5650be94fb16eccf2a8ab0e6a489a0f95223a0c2f148397accf) |
| Drainer borrows the remaining 80,000 tUSD | Base Sepolia | [`0x3baa4b142e9bb408dc126ac5522eade2a8ab994d73dbe7e590d7cd5d683372fb`](https://sepolia.basescan.org/tx/0x3baa4b142e9bb408dc126ac5522eade2a8ab994d73dbe7e590d7cd5d683372fb) |

Measured latency: 5 blocks and 1 second from the origin swap to the callback.

## Tags

reactive-network, morpho-blue, defi, lending, uniswap-v3, automation, lender-protection, oracle, base, set-it-and-forget-it
