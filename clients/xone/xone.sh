#!/bin/bash
# Hive entrypoint for xone (xOneRS, https://xone.sh).
# Hive injects /genesis.json, optional /chain.rlp and /blocks/*.rlp, and HIVE_* env.

set -e

XONE="${XONE_BIN:-/usr/local/bin/xone}"
DATADIR="${XONE_DATADIR:-/xone-hive-datadir}"
LOG="${HIVE_LOGLEVEL:-3}"

if [ ! -x "$XONE" ]; then
    echo "xone binary not found at $XONE" >&2
    exit 1
fi
# discv4/discv5 do not inject a genesis. Use the image default so
# discovery can bind. When Hive injects /genesis.json, that file wins.
if [ ! -f /genesis.json ]; then
    if [ ! -f /default-genesis.json ]; then
        echo "Hive did not inject /genesis.json and the image has no default-genesis.json" >&2
        exit 1
    fi
    echo "Hive did not inject /genesis.json; using the image default genesis."
    cp /default-genesis.json /genesis.json
fi

mkdir -p "$DATADIR"

mv /genesis.json /genesis-input.json
python3 /mapper.py < /genesis-input.json > /genesis.json
CHAIN_ID=$(python3 -c 'import json; print(json.load(open("/genesis.json"))["config"]["chainId"])')
echo "Mapped genesis for xOneRS, chain id $CHAIN_ID"

COMMON=(--datadir "$DATADIR" --override.genesis /genesis.json --verbosity "$LOG")

echo "Initializing datadir from genesis..."
"$XONE" "${COMMON[@]}" init /genesis.json

# Some imports are expected to fail (invalid last block). Do not abort the script.
set +e
if [ -f /chain.rlp ]; then
    echo "Importing /chain.rlp..."
    "$XONE" "${COMMON[@]}" import /chain.rlp
else
    echo "No /chain.rlp."
fi
if [ -d /blocks ]; then
    # One file per block (consume-rlp writes /blocks/0001.rlp, ...). Import them
    # one at a time in numeric order, so an invalid block does not stop the
    # valid blocks after it.
    mapfile -t BLOCKS < <(ls /blocks/*.rlp 2>/dev/null | sort -t/ -k3 -n)
    if [ ${#BLOCKS[@]} -eq 0 ]; then
        echo "No /blocks/*.rlp."
    else
        echo "Importing ${#BLOCKS[@]} block files one at a time..."
        for b in "${BLOCKS[@]}"; do
            "$XONE" "${COMMON[@]}" import "$b" || echo "Import of $b failed, continuing."
        done
    fi
fi
set -e

# Hive Engine JWT (hivesim.ENGINEAPI_JWT_SECRET): 32 ASCII bytes of "secret".
echo "0x7365637265747365637265747365637265747365637265747365637265747365" > /jwtsecret

FLAGS=(
    "${COMMON[@]}"
    --http --http.addr 0.0.0.0 --http.port 8545
    --http.api eth,net,web3,txpool,admin,debug,trace,testing
    --http.vhosts "*"
    --http.corsdomain "*"
    --authrpc.addr 0.0.0.0 --authrpc.port 8551
    --authrpc.vhosts "*"
    --authrpc.jwtsecret /jwtsecret
    --rpc.bucket.burst 1000000
    --rpc.bucket.rate 1000000
    --rpc.rangelimit 0
    --txpool.pricelimit 1
    --rpc.batch-response-max-size 67108864
    --ws --ws.addr 0.0.0.0 --ws.port 8546
    --ws.api eth,net,web3,txpool,admin,debug,trace,testing
    --ws.origins "*"
    --port 30303
    --discovery.port 30303
    --discovery.v4.standard
    --snap.offer2
)

IP=$(hostname -i 2>/dev/null | awk '{print $1}')
if [ -n "$IP" ]; then
    FLAGS+=(--nat "extip:${IP}")
else
    FLAGS+=(--nat none)
fi

if [ -n "${HIVE_DISCV5:-}" ] && [ "$HIVE_DISCV5" != "0" ]; then
    FLAGS+=(--discovery.v5)
fi

if [ -n "${HIVE_GRAPHQL_ENABLED:-}" ] && [ "$HIVE_GRAPHQL_ENABLED" != "0" ]; then
    FLAGS+=(--graphql)
fi

if [ -n "${HIVE_BOOTNODE:-}" ]; then
    FLAGS+=(--bootnodes "$HIVE_BOOTNODE")
fi

if [ -n "${HIVE_NETWORK_ID:-}" ]; then
    FLAGS+=(--networkid "$HIVE_NETWORK_ID")
else
    FLAGS+=(--networkid "$CHAIN_ID")
fi

if [ ! -f /version.txt ]; then
    "$XONE" version > /version.txt 2>/dev/null || echo "xone" > /version.txt
fi

echo "Starting xone: ${FLAGS[*]}"
exec "$XONE" "${FLAGS[@]}"
