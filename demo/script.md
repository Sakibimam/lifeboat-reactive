# Lifeboat demo script

Track: Set It and Forget It. Narration, one breath group per line. Paragraph breaks mark the longer pauses. Scenes in order: problem with its cited incident, solution, key features, live on-chain proof (origin transaction, Lasna reactive transaction, callback transaction, measured latency), close.

A price board says one dollar. The real price is five cents.
That happened this March, to a stablecoin called USR.
An attacker minted fifty million of it out of thin air.
Morpho's price feeds still said one dollar.
So borrowers took the worthless tokens, and borrowed real money against them.
Within two hours, every dollar in four lending markets was gone.
Lenders could not withdraw. Two vaults with under one percent exposure could pay out nothing.

A lender has one defence. Leave before the pool is empty.
But nobody is watching the real price in the middle of the night.

Lifeboat is that watcher. You set it once, and you forget it.
You open a vault, and choose how much price gap you accept, from one percent to fifty.
Reactive Network follows the Uniswap pool where the collateral really trades.
If the oracle overvalues it by more than your limit, the vault pulls out everything the market holds, straight to you.
No alert. No keeper. No click.

A few details.
If the oracle undervalues the collateral, nothing happens, so you never leave for nothing.
If the market is short on cash, Lifeboat takes what is there, and collects the rest as cash returns.
And only the paired reactive contract can trigger it.

Here is the live run.
Alice lends twenty thousand through Lifeboat. Bob lends eighty thousand directly.
Then the collateral is sold into Uniswap. The oracle still says one dollar. Uniswap says sixteen cents.
That swap is the origin transaction.
Five blocks and one second later, Alice's vault has pulled all twenty thousand back to her.
Then a drainer borrows the last eighty thousand.
Bob tries to withdraw one dollar. It fails. The market is empty.

Lifeboat. Set it once.
Keep your money.
