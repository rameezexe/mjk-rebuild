"""Sample each Firestore collection: doc count + up to N sample docs. Fast schema recon."""
import json
import os
from datetime import datetime

from google.cloud import firestore
from google.oauth2 import service_account

KEY_PATH = "/Users/rameez/Downloads/insta-95b85-firebase-adminsdk-4y4aw-43e4e8d87f.json"
OUT_DIR = os.path.join(os.path.dirname(__file__), "samples")
N = 50


def to_jsonable(v):
    if isinstance(v, datetime):
        return {"__type": "timestamp", "value": v.isoformat()}
    if isinstance(v, bytes):
        return {"__type": "bytes", "len": len(v)}
    if isinstance(v, dict):
        return {k: to_jsonable(x) for k, x in v.items()}
    if isinstance(v, list):
        return [to_jsonable(x) for x in v]
    if hasattr(v, "path"):
        return {"__type": "ref", "path": v.path}
    if hasattr(v, "latitude"):
        return {"__type": "geopoint", "lat": v.latitude, "lng": v.longitude}
    return v


def main():
    creds = service_account.Credentials.from_service_account_file(KEY_PATH)
    db = firestore.Client(project=creds.project_id, credentials=creds)
    os.makedirs(OUT_DIR, exist_ok=True)
    for coll in db.collections():
        count = coll.count().get()[0][0].value
        docs = [{"__id": s.id, **to_jsonable(s.to_dict() or {})}
                for s in coll.limit(N).stream(timeout=120)]
        with open(os.path.join(OUT_DIR, f"{coll.id}.json"), "w") as f:
            json.dump({"count": count, "samples": docs}, f, indent=1,
                      ensure_ascii=False, default=str)
        print(f"{coll.id}: {count} docs total, sampled {len(docs)}")
    print("done")


if __name__ == "__main__":
    main()
