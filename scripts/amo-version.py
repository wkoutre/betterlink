#!/usr/bin/env python3
"""Asks addons.mozilla.org about one version of an add-on we already uploaded.

Usage: AMO_JWT_ISSUER=... AMO_JWT_SECRET=... scripts/amo-version.py <guid> <version> <out.xpi>
Prints one word:
  signed   Mozilla signed that version; the file is now at <out.xpi>
  pending  the version is uploaded but Mozilla has not signed it yet
  none     Mozilla has no such version (it can be uploaded and signed)
Any other answer from AMO is an error (exit 1).

Mozilla signs each version once and refuses a second upload of it, and a
release run can time out while Mozilla is still approving. This is how a later
run picks up the file Mozilla signed after the earlier one gave up.
"""
import base64
import hashlib
import hmac
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

API = "https://addons.mozilla.org/api/v5/"


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def jwt(issuer: str, secret: str, now: int) -> str:
    """The short-lived token AMO's API takes (HS256, iss/jti/iat/exp)."""
    header = b64(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
    claims = {"iss": issuer, "jti": str(uuid.uuid4()), "iat": now, "exp": now + 60}
    body = b64(json.dumps(claims, separators=(",", ":")).encode())
    signature = hmac.new(secret.encode(), f"{header}.{body}".encode(), hashlib.sha256).digest()
    return f"{header}.{body}.{b64(signature)}"


def request(url: str) -> urllib.request.Request:
    token = jwt(os.environ["AMO_JWT_ISSUER"], os.environ["AMO_JWT_SECRET"], int(time.time()))
    return urllib.request.Request(url, headers={"Authorization": f"JWT {token}"})


def classify(version: dict) -> str:
    file = version.get("file") or {}
    return "signed" if file.get("status") == "public" and file.get("url") else "pending"


def main(guid: str, version: str, out: str) -> int:
    url = f"{API}addons/addon/{urllib.parse.quote(guid)}/versions/v{urllib.parse.quote(version)}/"
    try:
        with urllib.request.urlopen(request(url), timeout=30) as response:
            data = json.load(response)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            print("none")
            return 0
        print(f"AMO answered {error.code} for {guid} {version}", file=sys.stderr)
        return 1
    state = classify(data)
    if state == "signed":
        with urllib.request.urlopen(request(data["file"]["url"]), timeout=120) as response:
            payload = response.read()
        with open(out, "wb") as handle:
            handle.write(payload)
    print(state)
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "--self-test":
        token = jwt("user:1:2", "secret", 1000).split(".")
        claims = json.loads(base64.urlsafe_b64decode(token[1] + "=="))
        assert claims["iss"] == "user:1:2" and claims["exp"] == 1060
        expected = hmac.new(b"secret", f"{token[0]}.{token[1]}".encode(), hashlib.sha256).digest()
        assert token[2] == b64(expected)
        assert classify({"file": {"status": "public", "url": "https://x/y.xpi"}}) == "signed"
        assert classify({"file": {"status": "unreviewed", "url": "https://x/y.xpi"}}) == "pending"
        assert classify({"file": None}) == "pending"
        print("ok")
        sys.exit(0)
    if len(sys.argv) != 4:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        sys.exit(2)
    sys.exit(main(*sys.argv[1:]))
