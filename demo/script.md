# Lifeboat demo narration

Voice: macOS Samantha. Each section is one slide and one audio clip. Plain words, no jargon an outsider cannot follow.

## 1. Title

This is Lifeboat. It pulls a lender's money out of a lending market the moment the market starts lying about a price, before borrowers drain it.

## 2. The problem

The problem. On Morpho, anyone can open a lending market with its own price feed. When that feed keeps calling a crashed coin a dollar, borrowers pledge the worthless coin and borrow every dollar the lenders put in. In March 2026, a stablecoin called USR traded at five cents while four markets still priced it at one dollar. All four were fully borrowed within two hours.

## 3. The lender is stuck

A lender's only defense is to leave first. But nobody compares the real market price with the lending market's feed, every second, on the lender's behalf. Lifeboat gives that job to Reactive Network.

## 4. Architecture

How it works. The lender opens a Lifeboat vault on Base and deposits through it. A reactive contract on Reactive Network, a program that watches events on other chains, follows every swap in the Uniswap pool where the collateral really trades, and every borrow in the Morpho market. From each swap it works out the real price. When the price moves past the lender's tolerance, it sends a callback to every vault. The vault compares the market's own price feed with the real price, and if the feed is too high, withdraws all the free cash to the lender.

## 5. Live run: setup

The live run, on Base Sepolia and Reactive Lasna. Alice lends twenty thousand dollars through Lifeboat. Bob lends eighty thousand straight to the same market. Then the collateral, tUSR, breaks.

## 6. Live run: origin event

One. The origin event, on Base. Someone sells one hundred fifty thousand tUSR into the Uniswap pool. The price feed still says one dollar. The real price is about sixteen cents.

## 7. Live run: reactive transaction

Two. The reactive transaction on Lasna. The reactive contract saw that swap, worked out the price, and requested a callback to Alice's vault. Reactscan shows it requested, relayed, sent, included and confirmed, with the Base transaction it caused.

## 8. Live run: callback

Three. The callback on Base. Alice's vault compared the feed with the real price, found the feed more than five times too high, and withdrew all twenty thousand dollars to Alice.

## 9. Result

Five blocks, one second after the break. Then a drainer borrows the last eighty thousand dollars against worthless collateral. Bob tries to withdraw one dollar and the transaction reverts: the market has no cash left. Alice is out, in full. Bob is stuck.

## 10. Tests

The repository has four fork tests against the real Morpho Blue and Uniswap contracts: the escape before a drain, an honest price move that leaves the lender in place, a partly stranded lender paid as cash returns, and a gate that only the paired reactive contract can pass. All four pass.

## 11. Close

Lifeboat. Set it once, and forget it. The code, the addresses and every transaction hash are in the repository.
