#!/bin/bash

# This script can be configured using the following environment variables:
#
#  - HIVE_BAL_PARALLEL_DISABLED  set to '1' to disable BAL parallel execution and trie computation
#  - HIVE_RPC_GAS_CAP            RPC gas cap of eth_call and similar methods
#
# Immediately abort the script on any error encountered
set -ex

# no ansi colors
export RUST_LOG_STYLE=never

ethrex=./ethrex

# Configure log level
LOG=info
case "$HIVE_LOGLEVEL" in
    0|1) LOG=error ;;
    2)   LOG=warn  ;;
    3)   LOG=info  ;;
    4)   LOG=debug ;;
    5)   LOG=trace ;;
esac
FLAGS="$FLAGS --log.level=$LOG"

if [ "${HIVE_BAL_PARALLEL_DISABLED:-0}" = "1" ]; then
    FLAGS="$FLAGS --no-bal-parallel-exec --no-bal-parallel-trie"
fi

# Configure the chain.
mv /genesis.json /genesis-input.json

# Map the genesis and dump it in one jq pass, which saves parsing it twice:
# jq prints the dump, a marker line, then the mapped genesis, which awk
# writes to /genesis.json.
if [ "${HIVE_OMIT_GENESIS_ALLOC:-0}" = "1" ] && [ "$HIVE_LOGLEVEL" -lt 4 ]; then
    echo "Supplied genesis state (alloc omitted, use --sim.loglevel 4 or 5 for full output):"
    dump='.alloc |= "\(length) accounts omitted"'
else
    echo "Supplied genesis state:"
    dump='.'
fi
jq -r -f <(cat /mapper.jq; echo "| ($dump), \"#hive-genesis#\", .") /genesis-input.json \
    | awk 'w { print > "/genesis.json"; next } $0 == "#hive-genesis#" { w = 1; next } { print }'
[ "${PIPESTATUS[0]}" -eq 0 ]

echo "Command flags till now:"
echo $FLAGS

# Initialize the local testchain with the genesis state
# echo "Initializing database with genesis state..."
# $ethrex init $FLAGS --chain /genesis.json
FLAGS="$FLAGS --network /genesis.json"

# Don't immediately abort, some imports are meant to fail
set +ex

# Load the test chain if present
echo "Loading initial blockchain..."
if [ -f /chain.rlp ]; then
    echo "Importing chain.rlp..."
    $ethrex $FLAGS $HIVE_ETHREX_FLAGS import /chain.rlp
else
    echo "Warning: chain.rlp not found."
fi

# Load the remainder of the test chain
# Import the whole directory in one process. One process keeps the recent
# state in memory between files, where an import per file re-executes up to
# 128 blocks each time it starts. Some test fixtures (e.g. EEST consume-rlp
# fork-transition tests) deliberately include rejected blocks; a directory
# import skips a file that fails, applies the rest, and then exits non-zero
# with "<n> of <m> files failed to import".
# ethrex builds that predate that behaviour stop at the first file that
# fails, or panic on a block they cannot decode, without that message. Fall
# back to importing one file at a time for them.
if [ -d /blocks ]; then
    echo "Loading remaining individual blocks..."
    $ethrex $FLAGS $HIVE_ETHREX_FLAGS import /blocks 2>&1 | tee /tmp/import-blocks.log
    if [ "${PIPESTATUS[0]}" -ne 0 ] && ! grep -q "files failed to import" /tmp/import-blocks.log; then
        echo "Directory import stopped early, importing blocks one file at a time..."
        for file in $(ls /blocks | sort -n); do
            echo "Importing /blocks/$file..."
            $ethrex $FLAGS $HIVE_ETHREX_FLAGS import "/blocks/$file"
        done
    fi
else
    echo "Warning: blocks folder not found."
fi

# Only set boot nodes in online steps
# It doesn't make sense to dial out, use only a pre-set bootnode.
if [ "$HIVE_BOOTNODE" != "" ]; then
    FLAGS="$FLAGS --bootnodes=$HIVE_BOOTNODE"
fi

# Configure sync mode.
case "$HIVE_NODETYPE" in
    "" | full | archive)
        syncmode="full" ;;
    snap)
        syncmode="snap" ;;
    *)
        echo "Unsupported HIVE_NODETYPE = $HIVE_NODETYPE"
        exit 1 ;;
esac
FLAGS="$FLAGS --syncmode=$syncmode"

# Configure any mining operation
if [ "$HIVE_MINER" != "" ]; then
   echo "Warning: miner not supported."
   exit 1
fi
if [ "$HIVE_MINER_EXTRA" != "" ]; then
    echo "Warning: miner extra data not supported."
    exit 1
fi
if [ "$HIVE_TARGET_GAS_LIMIT" != "" ]; then
    FLAGS="$FLAGS --builder.gas-limit $HIVE_TARGET_GAS_LIMIT"
fi
if [ "$HIVE_RPC_GAS_CAP" != "" ]; then
    FLAGS="$FLAGS --rpc.gascap=$HIVE_RPC_GAS_CAP"
fi

# Import clique signing key.
if [ "$HIVE_CLIQUE_PRIVATEKEY" != "" ]; then
    echo "Warning: clique private key not supported."
    exit 1
fi

# Configure RPC.
# Hive tests exercise admin/debug/txpool namespaces over the public HTTP port,
# which ethrex (v13.0.0 onward) serves only when they are opted in.
FLAGS="$FLAGS --http.addr=0.0.0.0 --authrpc.addr=0.0.0.0 --http.api=eth,net,web3,debug,admin,txpool"

# We don't support pre merge
if [ "$HIVE_TERMINAL_TOTAL_DIFFICULTY" != "" ]; then
    JWT_SECRET="7365637265747365637265747365637265747365637265747365637265747365"
    echo -n $JWT_SECRET > /jwt.secret
    FLAGS="$FLAGS  --authrpc.jwtsecret=/jwt.secret"
else
    # We dont exit because some tests require this
    echo "Warning: HIVE_TERMINAL_TOTAL_DIFFICULTY not supported."
fi

# Set amount of milliseconds between each transaction broadcast
FLAGS="$FLAGS --p2p.tx-broadcasting-interval=5"

FLAGS="$FLAGS  $HIVE_ETHREX_FLAGS"

# Launch the main client.
echo "Running ethrex with flags: $FLAGS"
$ethrex $FLAGS
