#!/bin/bash

# Startup script to initialize and boot a nimbus instance.
#
# This script assumes the following files:
#  - `nimbus` binary is located in the filesystem root
#  - `genesis.json` file is located in the filesystem root (mandatory)
#  - `chain.rlp` file is located in the filesystem root (optional)
#  - `blocks` folder is located in the filesystem root (optional)
#  - `keys` folder is located in the filesystem root (optional)
#
# This script assumes the following environment variables:
#
#  - [x] HIVE_BOOTNODE                enode URL of the remote bootstrap node
#  - [x] HIVE_NETWORK_ID              network ID number to use for the eth protocol
#  - [x] HIVE_CHAIN_ID                chain ID is used in transaction signature process
#  - [ ] HIVE_NODETYPE                sync and pruning selector (archive, full, light)
#
# Forks:
#
#  - [x] HIVE_FORK_HOMESTEAD          block number of the homestead hard-fork transition
#  - [x] HIVE_FORK_DAO_BLOCK          block number of the DAO hard-fork transition
#  - [x] HIVE_FORK_DAO_VOTE           whether the node support (or opposes) the DAO fork
#  - [x] HIVE_FORK_TANGERINE          block number of Tangerine Whistle transition
#  - [x] HIVE_FORK_SPURIOUS           block number of Spurious Dragon transition
#  - [x] HIVE_FORK_BYZANTIUM          block number for Byzantium transition
#  - [x] HIVE_FORK_CONSTANTINOPLE     block number for Constantinople transition
#  - [x] HIVE_FORK_PETERSBURG         block number for ConstantinopleFix/PetersBurg transition
#  - [x] HIVE_FORK_ISTANBUL           block number for Istanbul transition
#  - [x] HIVE_FORK_MUIRGLACIER        block number for Muir Glacier transition
#  - [x] HIVE_FORK_BERLIN             block number for Berlin transition
#  - [x] HIVE_FORK_LONDON             block number for London transition
#  - [x] HIVE_FORK_MERGE              block number for Merge transition
#
# Clique PoA:
#
#  - [x] HIVE_CLIQUE_PERIOD           enables clique support. value is block time in seconds.
#  - [x] HIVE_CLIQUE_PRIVATEKEY       private key for clique mining
#
# Other:
#
#  - [ ] HIVE_MINER                   enable mining. value is coinbase address.
#  - [ ] HIVE_MINER_EXTRA             extra-data field to set for newly minted blocks
#  - [x] HIVE_LOGLEVEL                client loglevel (0-5)
#  - [x] HIVE_GRAPHQL_ENABLED         enables graphql on port 8545
#  - [x] HIVE_PARALLEL_STATE_ROOT     set to '1' to enable parallel state-root computation
#  - [x] HIVE_EAGER_STATE_ROOT        set to '1' to enable eager state-root computation
#  - [x] HIVE_STO_STATIC_LOOKUP_DISABLED  set to '1' to disable static storage lookup

# Immediately abort the script on any error encountered
set -e

nimbus="/usr/bin/nimbus executionClient"
FLAGS="--nat:extip:0.0.0.0 --debug-dynamic-batch-size:true"

if [ "${HIVE_PARALLEL_STATE_ROOT:-0}" = "1" ]; then
  FLAGS="$FLAGS --debug-parallel-state-root:true"
fi
if [ "${HIVE_EAGER_STATE_ROOT:-0}" = "1" ]; then
  FLAGS="$FLAGS --debug-eager-state-root:true"
fi
if [ "${HIVE_STO_STATIC_LOOKUP_DISABLED:-0}" = "1" ]; then
  FLAGS="$FLAGS --debug-sto-static-lookup:false"
fi

loglevel=DEBUG
case "$HIVE_LOGLEVEL" in
    0|1) loglevel=ERROR ;;
    2)   loglevel=WARN  ;;
    3)   loglevel=INFO  ;;
    4)   loglevel=DEBUG ;;
    5)   loglevel=TRACE ;;
esac
FLAGS="$FLAGS --log-level:$loglevel"

# Hive provides a directly reachable peer, not a discovery network.
if [ "$HIVE_BOOTNODE" != "" ]; then
  FLAGS="$FLAGS --static-peers:$HIVE_BOOTNODE"
fi

if [ "$HIVE_NETWORK_ID" != "" ]; then
  FLAGS="$FLAGS --network:$HIVE_NETWORK_ID"
fi

# Configure the chain.
FLAGS="$FLAGS --network:/genesis-start.json"

# Map the genesis and dump it in one jq pass, which saves parsing it twice:
# jq prints the dump, a marker line, then the mapped genesis, which awk
# writes to /genesis-start.json.
if [ "${HIVE_OMIT_GENESIS_ALLOC:-0}" = "1" ] && [ "$HIVE_LOGLEVEL" -lt 4 ]; then
  echo "Supplied genesis state (alloc omitted, use --sim.loglevel 4 or 5 for full output):"
  dump='.genesis.alloc |= "\(length) accounts omitted"'
else
  echo "Supplied genesis state:"
  dump='.'
fi
jq -r -f <(cat /mapper.jq; echo "| ($dump), \"#hive-genesis#\", .") /genesis.json \
    | awk 'w { print > "/genesis-start.json"; next } $0 == "#hive-genesis#" { w = 1; next } { print }'
[ "${PIPESTATUS[0]}" -eq 0 ]

# Don't immediately abort, some imports are meant to fail
set +e

# Load the test chain if present
if [ -f /chain.rlp ]; then
  FLAGS="$FLAGS --debug-bootstrap-blocks-file:/chain.rlp"
else
  echo "Warning: chain.rlp not found."
fi

# Load the remainder of the test chain
echo "Loading remaining individual blocks..."
if [ -d /blocks ]; then
  for f in $(ls /blocks | sort -n); do
    FLAGS="$FLAGS --debug-bootstrap-blocks-file:/blocks/$f"
  done
else
  echo "Warning: blocks folder not found."
fi

set -e

# Configure RPC
apis=eth,debug,admin
# Nimbus exits on unknown APIs, and --help omits trace even on builds that
# support it. Check for a method from each namespace in the installed binary.
if LC_ALL=C grep -aFq testing_buildBlockV1 /usr/bin/nimbus; then
  apis="$apis,testing"
fi
if LC_ALL=C grep -aFq trace_replayBlockTransactions /usr/bin/nimbus; then
  apis="$apis,trace"
fi
FLAGS="$FLAGS --http-address:0.0.0.0 --http-port:8545"
FLAGS="$FLAGS --rpc --rpc-api:$apis"
FLAGS="$FLAGS --ws --ws-api:$apis"

# Configure graphql
if [ "$HIVE_GRAPHQL_ENABLED" != "" ]; then
  FLAGS="$FLAGS --graphql"
fi

# Configure engine api
if [ "$HIVE_TERMINAL_TOTAL_DIFFICULTY" != "" ]; then
  echo "0x7365637265747365637265747365637265747365637265747365637265747365" > /jwtsecret
  FLAGS="$FLAGS --engine-api:true --engine-api-address:0.0.0.0 --engine-api-port:8551 --jwt-secret:/jwtsecret"
fi

echo "Running nimbus with flags $FLAGS"
$nimbus $FLAGS
