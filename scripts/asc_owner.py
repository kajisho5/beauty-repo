"""Send at most one internal TestFlight invite, never invite other App Store Connect admins."""

import os
from pathlib import Path
import re
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import asc_beta as asc


def account_holder():
    users = asc.get(
        "users",
        **{
            "filter[roles]": "ACCOUNT_HOLDER",
            "fields[users]": "username,roles",
            "limit": 2,
        },
    )
    if len(users) != 1 or "ACCOUNT_HOLDER" not in users[0]["attributes"].get(
        "roles", []
    ):
        asc.die("Expected exactly one Apple account holder")
    email = (users[0]["attributes"].get("username") or "").strip()
    if not re.fullmatch(r"[^@\s,]+@[^@\s,]+\.[^@\s,]+", email):
        asc.die("No email address for the account holder")
    return email


def match(items, email):
    found = [
        t
        for t in items
        if (t["attributes"].get("email") or "").strip().casefold() == email.casefold()
    ]
    if len(found) > 1:
        asc.die("Ambiguous tester match")
    return found[0] if found else None


def main():
    if asc.get(f"apps/{asc.APP}")["attributes"].get("bundleId") != asc.BUNDLE:
        asc.die("Unexpected app")
    group = asc.choose(
        asc.get(f"apps/{asc.APP}/betaGroups", limit=200),
        isInternalGroup=True,
        name="Internal",
    )
    if not group or not group["attributes"].get("hasAccessToAllBuilds"):
        asc.die("Expected the existing internal group with automatic access")
    group_id = group["id"]
    path = f"betaGroups/{group_id}"
    email = account_holder()
    members = asc.get(path + "/betaTesters", limit=100)
    owner = match(members, email)
    print("Account holder verified. Internal member:", bool(owner))
    if not owner and os.getenv("INVITE") == "true":
        # One Apple Account can have a separate beta tester ID for each app.
        results = asc.get(
            "betaTesters",
            **{"filter[apps]": asc.APP, "filter[email]": email, "limit": 200},
        )
        existing = match(results, email)
        if existing:
            asc.call(
                "POST",
                path + "/relationships/betaTesters",
                [{"type": "betaTesters", "id": existing["id"]}],
            )
        elif not results:
            asc.call(
                "POST",
                "betaTesters",
                {
                    "type": "betaTesters",
                    "attributes": {"email": email},
                    "relationships": {
                        "betaGroups": {"data": [{"type": "betaGroups", "id": group_id}]}
                    },
                },
            )
        else:
            asc.die("Tester lookup was not an exact match")
        print("Added only the Apple account holder. Apple handles invitations.")
        for attempt in range(6):
            if attempt:
                time.sleep(4)
            owner = match(asc.get(path + "/betaTesters", limit=100), email)
            if owner and owner["attributes"].get("state") in (
                "INVITED",
                "ACCEPTED",
                "INSTALLED",
            ):
                break
        if not owner:
            asc.die("Owner membership not yet visible")
    if owner:
        print("Internal account holder state:", owner["attributes"].get("state"))
    builds = asc.get(f"apps/{asc.APP}/builds", limit=10)
    for b in builds:
        if (
            b["attributes"].get("expired")
            or b["attributes"].get("processingState") != "VALID"
        ):
            continue
        detail = asc.get(f"builds/{b['id']}/buildBetaDetail")["attributes"]
        print(
            "Build:",
            b["attributes"]["version"],
            "internal:",
            detail.get("internalBuildState"),
            "external:",
            detail.get("externalBuildState"),
        )
        break


if __name__ == "__main__":
    main()
