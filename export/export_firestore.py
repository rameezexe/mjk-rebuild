"""Dump every Firestore collection (incl. subcollections) to JSON for schema analysis.

Paginated (cursor + limit) so large collections don't hit gRPC stream deadlines.
Skips collections already fully dumped (resume-friendly).
"""
import json
import os
import sys
from datetime import datetime

from google.cloud import firestore
from google.oauth2 import service_account

KEY_PATH = "/Users/rameez/Downloads/insta-95b85-firebase-adminsdk-4y4aw-43e4e8d87f.json"
OUT_DIR = os.path.join(os.path.dirname(__file__), "dump")
BATCH = 300


def to_jsonable(v):
    if isinstance(v, datetime):
        return {"__type": "timestamp", "value": v.isoformat()}
    if isinstance(v, bytes):
        return {"__type": "bytes", "len": len(v)}
    if isinstance(v, dict):
        return {k: to_jsonable(x) for k, x in v.items()}
    if isinstance(v, list):
        return [to_jsonable(x) for x in v]
    if hasattr(v, "path"):  # DocumentReference
        return {"__type": "ref", "path": v.path}
    if hasattr(v, "latitude"):  # GeoPoint
        return {"__type": "geopoint", "lat": v.latitude, "lng": v.longitude}
    return v


def stream_paginated(coll):
    last = None
    while True:
        q = coll.order_by("__name__").limit(BATCH)
        if last is not None:
            q = q.start_after(last)
        batch = list(q.stream(timeout=120))
        if not batch:
            return
        yield from batch
        last = batch[-1]


def dump_collection(coll, out_root, prefix=""):
    name = prefix + coll.id
    path = os.path.join(out_root, f"{name}.json")
    if os.path.exists(path):
        print(f"{name}: already dumped, skipping")
        return
    docs = []
    subs = []  # (subcoll, prefix) to dump after parent file is written
    for snap in stream_paginated(coll):
        docs.append({"__id": snap.id, **to_jsonable(snap.to_dict() or {})})
        for sub in snap.reference.collections():
            subs.append((sub, f"{name}__{snap.id}__"))
        if len(docs) % 1500 == 0:
            print(f"  {name}: {len(docs)} so far...")
    with open(path, "w") as f:
        json.dump(docs, f, indent=1, ensure_ascii=False, default=str)
    print(f"{name}: {len(docs)} docs -> {path}")
    for sub, pre in subs:
        dump_collection(sub, out_root, prefix=pre)


def main():
    creds = service_account.Credentials.from_service_account_file(KEY_PATH)
    db = firestore.Client(project=creds.project_id, credentials=creds)
    os.makedirs(OUT_DIR, exist_ok=True)
    for coll in db.collections():
        dump_collection(coll, OUT_DIR)
    print("done")


if __name__ == "__main__":
    sys.exit(main())
