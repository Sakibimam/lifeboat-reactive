#!/usr/bin/env bash
# Deploys Lifeboat end to end with one funded Base Sepolia key from .env (PRIVATE_KEY).
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; set +a
BASE=${BASE_SEPOLIA_RPC:-https://sepolia.base.org}
LASNA=${LASNA_RPC:-https://lasna-rpc.rnk.dev/}
ME=$(cast wallet address --private-key "$PRIVATE_KEY")
echo "deployer $ME"
bal=$(cast balance "$ME" --rpc-url "$LASNA" --ether)
if (( $(echo "$bal < 2.5" | bc -l) )); then
  cast send 0x2afaFD298b23b62760711756088F75B7409f5967 "request(address)" "$ME" --value 0.03ether --rpc-url "$BASE" --private-key "$PRIVATE_KEY" >/dev/null
  for _ in $(seq 1 60); do bal=$(cast balance "$ME" --rpc-url "$LASNA" --ether); (( $(echo "$bal >= 2.5" | bc -l) )) && break; sleep 5; done
fi
echo "Lasna balance $bal lREACT"
RX_ADDR=$(cast compute-address "$ME" --nonce "$(cast nonce "$ME" --rpc-url "$LASNA")" | awk '{print $NF}')
export RX_ADDR
mkdir -p deployments
forge script script/DeployBase.s.sol --rpc-url "$BASE" --broadcast --slow -q
D=deployments/base-sepolia.json
out=$(forge create src/LifeboatReactive.sol:LifeboatReactive --rpc-url "$LASNA" --private-key "$PRIVATE_KEY" --broadcast --value 2ether \
  --constructor-args 84532 "$(jq -r .morpho $D)" "$(jq -r .marketId $D)" "$(jq -r .factory $D)" 84532 "$(jq -r .pool $D)" "$(jq -r .usrIsToken0 $D)")
deployed=$(echo "$out" | awk '/Deployed to:/{print $3}')
[ "$(echo "$deployed" | tr A-F a-f)" = "$(echo "$RX_ADDR" | tr A-F a-f)" ] || { echo "reactive address mismatch: $deployed vs $RX_ADDR"; exit 1; }
jq --arg tx "$(echo "$out" | awk '/Transaction hash:/{print $3}')" '. + {reactiveDeployTx: $tx}' $D > deployments/all.json
echo "done: deployments/all.json"
