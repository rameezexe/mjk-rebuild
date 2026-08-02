"""Full Firestore export for migration.

Deliberately does NOT scan each document for subcollections — that per-doc round
trip is what made the first attempt crawl, and this database has none (verified
against the app code and the sampled data).

Resumable: a collection whose .json already exists is skipped.
"""
import json
import os
import sys
from datetime import datetime

from google.cloud import firestore
from google.oauth2 import service_account

KEY_PATH = "/Users/rameez/Downloads/insta-95b85-firebase-adminsdk-4y4aw-43e4e8d87f.json"
OUT_DIR = os.path.join(os.path.dirname(__file__), "full")
BATCH = 1000


def to_jsonable(v):
    if isinstance(v, datetime):
        return v.isoformat()
    if isinstance(v, bytes):
        return None
    if isinstance(v, dict):
        return {k: to_jsonable(x) for k, x in v.items()}
    if isinstance(v, list):
        return [to_jsonable(x) for x in v]
    if hasattr(v, "path"):  # DocumentReference
        return v.path
    if hasattr(v, "latitude"):  # GeoPoint
        return {"lat": v.latitude, "lng": v.longitude}
    return v


def dump(coll):
    path = os.path.join(OUT_DIR, f"{coll.id}.json")
    if os.path.exists(path):
        print(f"{coll.id}: already exported, skipping")
        return

    docs = []
    last = None
    while True:
        q = coll.order_by("__name__").limit(BATCH)
        if last is not None:
            q = q.start_after(last)
        batch = list(q.stream(timeout=180))
        if not batch:
            break
        for snap in batch:
            docs.append({"__id": snap.id, **to_jsonable(snap.to_dict() or {})})
        last = batch[-1]
        print(f"  {coll.id}: {len(docs)}…", flush=True)

    with open(path, "w") as f:
        json.dump(docs, f, ensure_ascii=False, default=str)
    print(f"{coll.id}: {len(docs)} docs -> {path}", flush=True)


def main():
    creds = service_account.Credentials.from_service_account_file(KEY_PATH)
    db = firestore.Client(project=creds.project_id, credentials=creds)
    os.makedirs(OUT_DIR, exist_ok=True)
    for coll in db.collections():
        dump(coll)
    print("export complete")


if __name__ == "__main__":
    sys.exit(main())
