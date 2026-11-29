#!/usr/bin/env python3
"""Map a Hive/geth genesis into the shape xOneRS will accept.

Hive genesis files often omit header fields, use Ethereum-only fork rows, and
have no XDPoS object. xOneRS requires every header field, a fixed list of fork
rows, and an XDPoS config, and it rejects unmodelled *Block keys such as
daoForkBlock. This mapper fills those gaps without changing alloc or extraData,
so the genesis header hash stays the same as geth's for the same header fields.
"""
from __future__ import annotations

import json
import os
import sys
from pathlib import Path

REQUIRED = [
    "homesteadBlock",
    "eip150Block",
    "eip155Block",
    "eip158Block",
    "byzantiumBlock",
    "constantinopleBlock",
    "istanbulBlock",
    "berlinBlock",
    "londonBlock",
    "tip2019Block",
    "tipSigningBlock",
    "tipRandomizeBlock",
    "tipNoHalvingMNRewardBlock",
    "tipXDCXBlock",
    "tipXDCXCancellationFeeBlock",
    "tipTRC21FeeBlock",
    "gas50xBlock",
    "tipXDCXMinerDisableBlock",
    "tipXDCXReceiverDisableBlock",
]

ALLOWED_BLOCKS = {
    "homesteadBlock",
    "eip150Block",
    "eip155Block",
    "eip158Block",
    "byzantiumBlock",
    "constantinopleBlock",
    "petersburgBlock",
    "istanbulBlock",
    "berlinBlock",
    "londonBlock",
    "eip1559Block",
    "cancunBlock",
    "pragueBlock",
    "osakaBlock",
    "amsterdamBlock",
    "tipFixedRewardBlock",
    "tipUpgradePenaltyBlock",
    "tipProportionalRewardBlock",
    "gas2500xBlock",
    "dynamicGasLimitBlock",
    "signingTxBoundBlock",
    "validatorOrderBlock",
    "paroleDedupBlock",
    "tipSigningBlock",
    "tip2019Block",
    "tipRandomizeBlock",
    "tipIncreaseMasternodesBlock",
    "denylistBlock",
    "tipNoHalvingMNRewardBlock",
    "tipXDCXBlock",
    "tipXDCXLendingBlock",
    "tipXDCXCancellationFeeBlock",
    "tipTRC21FeeBlock",
    "gas50xBlock",
    "tipXDCXMinerDisableBlock",
    "tipXDCXReceiverDisableBlock",
    "tipEpochHalvingBlock",
    "mergeBlock",
    "shanghaiBlock",
    "muirGlacierBlock",
    "arrowGlacierBlock",
    "grayGlacierBlock",
    "mergeNetsplitBlock",
    "daoForkBlock",
}

# Hive env -> xOneRS config *Block. Timestamp forks have no *Block equivalent
# and are left unset (they never activate).
ENV_FORK = {
    "homesteadBlock": "HIVE_FORK_HOMESTEAD",
    "eip150Block": "HIVE_FORK_TANGERINE",
    "eip155Block": "HIVE_FORK_SPURIOUS",
    "eip158Block": "HIVE_FORK_SPURIOUS",
    "byzantiumBlock": "HIVE_FORK_BYZANTIUM",
    "constantinopleBlock": "HIVE_FORK_CONSTANTINOPLE",
    "petersburgBlock": "HIVE_FORK_PETERSBURG",
    "istanbulBlock": "HIVE_FORK_ISTANBUL",
    "berlinBlock": "HIVE_FORK_BERLIN",
    "londonBlock": "HIVE_FORK_LONDON",
    "mergeBlock": "HIVE_MERGE_BLOCK_ID",
}

FAR = 999_999_999

# Ethereum timestamp forks -> xOneRS *Block and *Time, resolved from /chain.rlp and /blocks/*.rlp when present.
TIME_FORKS = {
    "shanghaiBlock": ("shanghaiTime", "HIVE_SHANGHAI_TIMESTAMP"),
    "cancunBlock": ("cancunTime", "HIVE_CANCUN_TIMESTAMP"),
    "pragueBlock": ("pragueTime", "HIVE_PRAGUE_TIMESTAMP"),
    "osakaBlock": ("osakaTime", "HIVE_OSAKA_TIMESTAMP"),
    "amsterdamBlock": ("amsterdamTime", "HIVE_AMSTERDAM_TIMESTAMP"),
}


def rlp_item(buf: bytes, i: int):
    b = buf[i]
    if 0xC0 <= b <= 0xF7:
        return i, i + 1, i + 1 + (b - 0xC0)
    if b >= 0xF8:
        n = b - 0xF7
        ln = int.from_bytes(buf[i + 1 : i + 1 + n], "big")
        return i, i + 1 + n, i + 1 + n + ln
    if 0x80 <= b <= 0xB7:
        return i, i + 1, i + 1 + (b - 0x80)
    if b <= 0x7F:
        return i, i, i + 1
    n = b - 0xB7
    ln = int.from_bytes(buf[i + 1 : i + 1 + n], "big")
    return i, i + 1 + n, i + 1 + n + ln


def chain_headers(path: Path):
    """(number, timestamp) for each block in a geth export file."""
    data = path.read_bytes()
    i = 0
    out = []
    while i < len(data):
        _, ps, e = rlp_item(data, i)
        _, hps, he = rlp_item(data, ps)
        fields = []
        j = hps
        while j < he:
            _, ps2, fe = rlp_item(data, j)
            fields.append(data[ps2:fe])
            j = fe
        if len(fields) > 11:
            num = int.from_bytes(fields[8], "big") if fields[8] else 0
            ts = int.from_bytes(fields[11], "big") if fields[11] else 0
            out.append((num, ts))
        i = e
    return out


def _numeric_rlp_key(path: Path):
    """Sort key matching `ls | sort -n` on /blocks filenames."""
    name = path.name
    i = 0
    while i < len(name) and name[i].isdigit():
        i += 1
    return (int(name[:i]) if i else float("inf"), name)


def block_files() -> list[Path]:
    """RLP sources for apply_time_forks: /chain.rlp, then sorted /blocks/*.rlp."""
    paths: list[Path] = []
    seen: set[Path] = set()
    for p in (Path("/chain.rlp"), Path(os.environ.get("CHAIN_RLP") or "")):
        if p.is_file():
            resolved = p.resolve()
            if resolved not in seen:
                seen.add(resolved)
                paths.append(p)
    blocks = Path("/blocks")
    if blocks.is_dir():
        paths.extend(sorted(blocks.glob("*.rlp"), key=_numeric_rlp_key))
    return paths


def apply_time_forks(cfg: dict, genesis_ts: int) -> None:
    """Set shanghaiBlock/*Time (and later) from Hive env, /chain.rlp, and /blocks/*.rlp."""
    headers: list[tuple[int, int]] = []
    for path in block_files():
        headers.extend(chain_headers(path))
    headers.sort(key=lambda ht: ht[0])
    for block_key, (time_key, env_name) in TIME_FORKS.items():
        t = env_int(env_name)
        if t is None:
            raw = cfg.get(time_key)
            if raw not in (None, ""):
                t = int(raw, 0) if isinstance(raw, str) else int(raw)
        if t is not None:
            cfg[time_key] = t
        if block_key in cfg and cfg[block_key] not in (None, ""):
            continue
        if t is None:
            continue
        if genesis_ts >= t:
            cfg[block_key] = 0
            continue
        hit = next((n for n, ts in headers if ts >= t), None)
        if hit is not None:
            cfg[block_key] = hit

# EIP-7892 blob parameter only forks and the blob schedule. Hive passes each fork's
# schedule as HIVE_<FORK>_BLOB_{TARGET,MAX,BASE_FEE_UPDATE_FRACTION} and the BPO forks as
# HIVE_BPO<n>_TIMESTAMP; xOneRS reads them as geth does, from `bpo<n>Time` and `blobSchedule`.
# Without them a BPO chain ran on the Osaka schedule (target 6, max 9).
BLOB_FORKS = ["cancun", "prague", "osaka", "bpo1", "bpo2", "bpo3", "bpo4", "bpo5", "amsterdam"]


def apply_blob_schedule(cfg: dict) -> None:
    for n in range(1, 6):
        t = env_int(f"HIVE_BPO{n}_TIMESTAMP")
        if t is not None:
            cfg[f"bpo{n}Time"] = t
    sched = cfg.get("blobSchedule")
    if not isinstance(sched, dict):
        sched = {}
    for fork in BLOB_FORKS:
        up = fork.upper()
        vals = {
            "target": env_int(f"HIVE_{up}_BLOB_TARGET"),
            "max": env_int(f"HIVE_{up}_BLOB_MAX"),
            "baseFeeUpdateFraction": env_int(f"HIVE_{up}_BLOB_BASE_FEE_UPDATE_FRACTION"),
        }
        if all(v is not None for v in vals.values()):
            sched[fork] = vals
    if sched:
        cfg["blobSchedule"] = sched


ZERO32 = "0x" + "00" * 32
ZERO_ADDR = "0x" + "00" * 20


def default_xdpos():
    for p in (
        Path(__file__).resolve().parent / "default_xdpos.json",
        Path("/default_xdpos.json"),
    ):
        if p.is_file():
            return json.loads(p.read_text())
    raise SystemExit("mapper: default_xdpos.json is missing")


def env_int(name: str):
    v = os.environ.get(name)
    if v is None or v == "":
        return None
    return int(v, 0)


def hex32(value, default=ZERO32) -> str:
    if value in (None, ""):
        return default
    if isinstance(value, int):
        h = f"{value:x}"
    else:
        s = str(value)
        h = s[2:] if s.startswith(("0x", "0X")) else s
    return "0x" + h.zfill(64)


def qty(value, default="0x0"):
    if value in (None, ""):
        return default
    if isinstance(value, int):
        return hex(value)
    return str(value)


def address(value, default=ZERO_ADDR) -> str:
    if value in (None, ""):
        return default
    s = str(value)
    if s.startswith("xdc"):
        s = "0x" + s[3:]
    if s.startswith(("0x", "0X")):
        body = s[2:]
    else:
        body = s
    return "0x" + body.zfill(40)


def extra(value) -> str:
    # Do not pad. Short Hive extraData (e.g. "hivechain") is an Ethereum
    # genesis; padding it changes the genesis hash.
    if value in (None, ""):
        return "0x"
    s = str(value)
    if s.startswith(("0x", "0X")):
        return "0x" + s[2:]
    return "0x" + s


def main() -> int:
    src = sys.stdin.read()
    if not src.strip():
        print("mapper: empty genesis", file=sys.stderr)
        return 1
    g = json.loads(src)
    if not isinstance(g, dict):
        print("mapper: genesis is not an object", file=sys.stderr)
        return 1

    g["nonce"] = qty(g.get("nonce"), "0x0")
    g["timestamp"] = qty(g.get("timestamp"), "0x0")
    g["extraData"] = extra(g.get("extraData"))
    g["gasLimit"] = qty(g.get("gasLimit"), "0x47b760")
    g["difficulty"] = qty(g.get("difficulty"), "0x1")
    g["mixHash"] = hex32(g.get("mixHash"))
    g["coinbase"] = address(g.get("coinbase"))
    g["number"] = qty(g.get("number"), "0x0")
    g["gasUsed"] = qty(g.get("gasUsed"), "0x0")
    g["parentHash"] = hex32(g.get("parentHash"))

    cfg = g.get("config")
    if not isinstance(cfg, dict):
        cfg = {}

    cid = env_int("HIVE_CHAIN_ID")
    if cid is None:
        cid = env_int("HIVE_NETWORK_ID")
    if cid is not None:
        cfg["chainId"] = cid
    elif "chainId" not in cfg or cfg["chainId"] in (None, ""):
        cfg["chainId"] = 1337
    else:
        if isinstance(cfg["chainId"], str):
            cfg["chainId"] = int(cfg["chainId"], 0)

    for key, name in ENV_FORK.items():
        n = env_int(name)
        if n is not None:
            cfg[key] = n

    for k in list(cfg.keys()):
        if k.endswith("Block") and k not in ALLOWED_BLOCKS:
            del cfg[k]

    for k in REQUIRED:
        if k not in cfg or cfg[k] is None:
            cfg[k] = FAR

    if not isinstance(cfg.get("XDPoS"), dict):
        cfg["XDPoS"] = default_xdpos()
    else:
        cfg["XDPoS"].setdefault("SkipV1Validation", False)
        if cfg["XDPoS"].get("SkipV1Validation") not in (False, 0, "0", "false"):
            cfg["XDPoS"]["SkipV1Validation"] = False

    if not isinstance(g.get("alloc"), dict):
        g["alloc"] = {}
    genesis_ts = int(str(g.get("timestamp", "0x0")), 0)
    apply_time_forks(cfg, genesis_ts)
    apply_blob_schedule(cfg)

    g["config"] = cfg
    json.dump(g, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
