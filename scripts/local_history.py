"""Run the ats-history sweep on this PC instead of Apify (2026-12-06: $0 instead of ~$25/month).

    python scripts/local_history.py pull        # one-time: copy the Apify `ats-history` store here
    python scripts/local_history.py status      # keys and observation days in the local copy

The local copy is the same named key-value store, in Crawlee's file storage under
``LOCAL_STORAGE`` — `scripts/local_snapshot.sh` points the unchanged Actor code at it.
Pull needs `apify auth token`; the Actor runs themselves never see a token, so they can only
read and write the local files.
"""

from __future__ import annotations

import asyncio
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCAL_STORAGE = ROOT / ".local_history"
STORE = "ats-history"
API = "https://api.apify.com/v2"


def _token() -> str:
    tok = subprocess.run(["apify", "auth", "token"], capture_output=True, text=True).stdout.strip()
    if not tok.startswith("apify_api_"):
        sys.exit("no Apify token: run `apify login` first")
    return tok


def _get(path: str, token: str, raw: bool = False):
    req = urllib.request.Request(API + path, headers={"Authorization": f"Bearer {token}"})
    for wait in (5, 20, 60, None):  # a 502 stopped the first pull at key 2,042 of 6,092
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                body, ctype = r.read(), r.headers.get("Content-Type", "application/octet-stream")
            break
        except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError) as e:
            if wait is None or (isinstance(e, urllib.error.HTTPError) and e.code < 500):
                raise
            time.sleep(wait)
    return (body, ctype) if raw else json.loads(body)["data"]


async def pull() -> None:
    token = _token()
    store_id = next(
        s["id"]
        for s in _get("/key-value-stores?limit=1000", token)["items"]
        if s.get("name") == STORE
    )
    keys, start = [], None
    while True:
        q = f"/key-value-stores/{store_id}/keys?limit=1000" + (
            f"&exclusiveStartKey={urllib.parse.quote(start)}" if start else ""
        )
        page = _get(q, token)
        keys += [k["key"] for k in page["items"]]
        if not page.get("isTruncated"):
            break
        start = page["nextExclusiveStartKey"]
    os.environ.pop("APIFY_TOKEN", None)  # the local store must never be mistaken for the cloud one
    os.environ["CRAWLEE_STORAGE_DIR"] = str(LOCAL_STORAGE)
    from apify import Actor

    async with Actor:
        store = await Actor.open_key_value_store(name=STORE)
        have = {
            f.name.split(".__metadata__")[0]
            for f in (LOCAL_STORAGE / "key_value_stores" / STORE).glob("*.__metadata__.json")
        }
        todo = [k for k in keys if k not in have]  # resumable: a rerun only fetches what is missing
        print(f"{len(keys)} keys remote, {len(have)} already local, {len(todo)} to fetch")
        for i, key in enumerate(todo, 1):
            body, ctype = _get(
                f"/key-value-stores/{store_id}/records/{urllib.parse.quote(key)}", token, raw=True
            )
            value = json.loads(body) if ctype.startswith("application/json") else body
            await store.set_value(key, value, content_type=ctype.split(";")[0])
            if i % 500 == 0:
                print(f"  {i}/{len(todo)}")
    print(f"pulled {len(keys)} keys into {LOCAL_STORAGE}")


def status() -> None:
    d = LOCAL_STORAGE / "key_value_stores" / STORE
    files = [f.name for f in d.glob("*") if "__metadata__" not in f.name] if d.exists() else []
    days = sorted({f.split(".")[1] for f in files if f.startswith("events.")})
    print(
        f"{len(files)} keys, {len(days)} event days"
        + (f" ({days[0]} -> {days[-1]})" if days else "")
    )


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "pull":
        asyncio.run(pull())
    elif cmd == "status":
        status()
    else:
        sys.exit(__doc__)
