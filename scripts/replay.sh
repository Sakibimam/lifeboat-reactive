#!/usr/bin/env bash
# Live replay of a Resolv-style break on Base Sepolia: Alice (Lifeboat) and Bob (plain lender) supply,
# tUSR breaks on Uniswap while the oracle still says $1, Lifeboat pulls Alice out, then a drainer borrows
# every dollar left and Bob is stuck. Every tx hash goes to evidence/replay.md.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; set +a
BASE=${BASE_SEPOLIA_RPC:-https://sepolia.base.org}
LASNA=${LASNA_RPC:-https://lasna-rpc.rnk.dev/}
D=deployments/all.json
USD=$(jq -r .tUSD $D); USR=$(jq -r .tUSR $D); ORACLE=$(jq -r .oracle $D); MORPHO=$(jq -r .morpho $D)
FACTORY=$(jq -r .factory $D); RX=$(jq -r .reactive $D); ID=$(jq -r .marketId $D)
MP="($USD,$USR,$ORACLE,0x46415998764C29aB2a25CbeA6254146D50D22687,860000000000000000)"
ROUTER=0x94cC0AaC535CCDB3C01d6787D6413C739ae12bc4
key() { cast keccak "$(cast abi-encode 'f(uint256,string)' "$PRIVATE_KEY" "$1")"; }
ALICE_PK=$(key alice); BOB_PK=$(key bob); DRAIN_PK=$(key drainer)
ALICE=$(cast wallet address --private-key "$ALICE_PK"); BOB=$(cast wallet address --private-key "$BOB_PK"); DRAINER=$(cast wallet address --private-key "$DRAIN_PK")
tx() { cast send "$@" --rpc-url "$BASE" --json | jq -r .transactionHash; }
mkdir -p evidence; log=evidence/replay.md
echo "# Lifeboat live replay $(date -u +%FT%TZ)" > $log
for a in $ALICE $BOB $DRAINER; do
  (( $(echo "$(cast balance $a --rpc-url $BASE --ether) < 0.001" | bc -l) )) && tx $a --value 0.002ether --private-key "$PRIVATE_KEY" >/dev/null
done

h=$(tx $USD "mint(address,uint256)" $ALICE 20000000000000000000000 --private-key "$ALICE_PK")
vh=$(cast send $FACTORY "createVault((address,address,address,address,uint256),uint256)" "$MP" 1000 --value 0.001ether --rpc-url $BASE --private-key "$ALICE_PK" --json)
VAULT=$(echo "$vh" | jq -r '.logs[] | select(.topics[0]=="'"$(cast keccak 'VaultCreated(address,address,bytes32,uint256)')"'") | .topics[1]' | sed 's/0x000000000000000000000000/0x/')
echo "- Alice vault $VAULT (create tx $(echo "$vh" | jq -r .transactionHash))" >> $log
tx $USD "approve(address,uint256)" $VAULT "$(cast max-uint)" --private-key "$ALICE_PK" >/dev/null
echo "- Alice deposits 20,000 tUSD: $(tx $VAULT 'deposit(uint256)' 20000000000000000000000 --private-key "$ALICE_PK")" >> $log
tx $USD "mint(address,uint256)" $BOB 80000000000000000000000 --private-key "$BOB_PK" >/dev/null
tx $USD "approve(address,uint256)" $MORPHO "$(cast max-uint)" --private-key "$BOB_PK" >/dev/null
echo "- Bob supplies 80,000 tUSD directly: $(tx $MORPHO 'supply((address,address,address,address,uint256),uint256,uint256,address,bytes)' "$MP" 80000000000000000000000 0 $BOB 0x --private-key "$BOB_PK")" >> $log

tx $USR "mint(address,uint256)" $DRAINER 400000000000000000000000 --private-key "$DRAIN_PK" >/dev/null
tx $USR "approve(address,uint256)" $ROUTER "$(cast max-uint)" --private-key "$DRAIN_PK" >/dev/null
echo "- Baseline swap (sets reference price): $(tx $ROUTER 'exactInputSingle((address,address,uint24,address,uint256,uint256,uint160))' "($USR,$USD,3000,$DRAINER,1000000000000000000000,0,0)" --private-key "$DRAIN_PK")" >> $log
sleep 8
r=$(cast send $ROUTER 'exactInputSingle((address,address,uint24,address,uint256,uint256,uint160))' "($USR,$USD,3000,$DRAINER,150000000000000000000000,0,0)" --rpc-url $BASE --private-key "$DRAIN_PK" --json)
b1=$(cast to-dec "$(echo "$r" | jq -r .blockNumber)"); t1=$(cast block $b1 --field timestamp --rpc-url $BASE)
echo "- tUSR breaks on Uniswap (block $b1): $(echo "$r" | jq -r .transactionHash)" >> $log
EV=$(cast keccak "Evacuated(uint256,uint256,uint256,uint256,uint256,uint256)")
found=""
for _ in $(seq 1 120); do
  found=$(cast logs --address $VAULT $EV --from-block $b1 --rpc-url $BASE --json | jq -c '.[0] // empty')
  [ -n "$found" ] && break; sleep 0.5
done
[ -n "$found" ] || { echo "no evacuation within 60s"; exit 1; }
b2=$(cast to-dec "$(echo "$found" | jq -r .blockNumber)"); t2=$(cast block $b2 --field timestamp --rpc-url $BASE)
rtx=$(cast logs --address $RX "$(cast keccak 'CheckRequested(address,uint8,uint256,uint256)')" --from-block $(( $(cast block-number --rpc-url $LASNA) - 300 )) --rpc-url $LASNA --json | jq -r '.[-1].transactionHash')
echo "- Lasna reactive tx: $rtx" >> $log
echo "- Alice evacuated (block $b2, $((b2-b1)) blocks / $((t2-t1))s after the break): $(echo "$found" | jq -r .transactionHash)" >> $log
echo "- Alice wallet tUSD: $(cast call $USD 'balanceOf(address)(uint256)' $ALICE --rpc-url $BASE)" >> $log

tx $USR "approve(address,uint256)" $MORPHO "$(cast max-uint)" --private-key "$DRAIN_PK" >/dev/null
tx $MORPHO 'supplyCollateral((address,address,address,address,uint256),uint256,address,bytes)' "$MP" 200000000000000000000000 $DRAINER 0x --private-key "$DRAIN_PK" >/dev/null
m=$(cast call $MORPHO 'market(bytes32)(uint128,uint128,uint128,uint128,uint128,uint128)' $ID --rpc-url $BASE | awk '{print $1}')
free=$(echo "$(echo "$m" | sed -n 1p) - $(echo "$m" | sed -n 3p)" | bc)
echo "- Drainer borrows the remaining $free wei of tUSD against worthless tUSR: $(tx $MORPHO 'borrow((address,address,address,address,uint256),uint256,uint256,address,address)' "$MP" $free 0 $DRAINER $DRAINER --private-key "$DRAIN_PK")" >> $log
if cast send $MORPHO 'withdraw((address,address,address,address,uint256),uint256,uint256,address,address)' "$MP" 1000000000000000000 0 $BOB $BOB --rpc-url $BASE --private-key "$BOB_PK" >/dev/null 2>&1; then
  echo "- UNEXPECTED: Bob could still withdraw" >> $log; exit 1
else
  echo "- Bob tries to withdraw 1 tUSD: reverts, the market has no cash" >> $log
fi
cat $log
