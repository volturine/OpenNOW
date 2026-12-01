import argparse
import base64
import binascii
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


def decode_key(value):
    try:
        key = base64.b64decode(value, validate=True)
    except (ValueError, binascii.Error):
        raise ValueError("Expected a canonical base64-encoded 32-byte Ed25519 key") from None
    if len(key) != 32 or base64.b64encode(key).decode() != value:
        raise ValueError("Expected a canonical base64-encoded 32-byte Ed25519 key")
    return key


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def payload(manifest):
    return ("OpenNOW update manifest v1\n"
            f"version={manifest['version']}\nasset={manifest['asset']}\n"
            f"size={manifest['size']}\nsha256={manifest['sha256']}\n").encode()


def openssl(*args):
    subprocess.run(["openssl", *map(str, args)], check=True, capture_output=True)


def verify_manifests(source, version, assets, public_key):
    key = decode_key(public_key)
    with tempfile.TemporaryDirectory(prefix="opennow-update-verify-") as directory:
        root = Path(directory)
        public = root / "public.der"
        public.write_bytes(bytes.fromhex("302a300506032b6570032100") + key)
        for asset in assets:
            manifest = json.loads((source / (asset["name"] + ".manifest.json")).read_text())
            unsigned = {"schemaVersion": 1, "version": version, "asset": asset["name"],
                        "size": asset["size"], "sha256": asset["sha256"]}
            if set(manifest) != set(unsigned) | {"signature"} or any(
                    type(manifest[name]) is not type(value) or manifest[name] != value
                    for name, value in unsigned.items()):
                raise ValueError("Manifest does not match its exact package")
            signature = base64.b64decode(manifest["signature"], validate=True)
            if len(signature) != 64:
                raise ValueError("Expected a 64-byte Ed25519 signature")
            (root / "payload").write_bytes(payload(manifest))
            (root / "signature").write_bytes(signature)
            openssl("pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
                    "-inkey", public, "-in", root / "payload", "-sigfile", root / "signature")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("preflight",))
    parser.parse_args()
    public_key = os.environ.get("OPENNOW_UPDATE_PUBLIC_KEY", "")
    if public_key or os.environ.get("PUBLISH_RELEASE") == "true":
        decode_key(public_key)
    if os.environ.get("PUBLISH_RELEASE") == "true":
        pinned = Path(__file__).with_name("update-public-key.base64").read_text().strip()
        if public_key != pinned:
            raise ValueError("Publication requires the pinned production update public key")

if __name__ == "__main__":
    main()
