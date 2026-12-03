#!/bin/bash
set -e
# Print the enode URL of the running xone node (admin_nodeInfo).
python3 - <<'PY'
import json, urllib.request, sys, time
url = "http://127.0.0.1:8545"
payload = json.dumps({"jsonrpc": "2.0", "method": "admin_nodeInfo", "params": [], "id": 1}).encode()
last = None
for _ in range(30):
    try:
        req = urllib.request.Request(url, data=payload, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=2) as r:
            body = json.loads(r.read().decode())
        enode = (body.get("result") or {}).get("enode")
        if enode:
            print(enode)
            sys.exit(0)
        last = body
    except Exception as e:
        last = str(e)
    time.sleep(0.5)
print(f"enode.sh: admin_nodeInfo failed: {last}", file=sys.stderr)
sys.exit(1)
PY
