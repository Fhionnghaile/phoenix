#!/usr/bin/env python3
"""Signed, append-only log of backup integrity manifests (phoenix drill 3).

Each time a backup is taken, its integrity manifest (sha256 of every file) is *sealed*: the
manifest's own sha256 is appended to a Merkle log (RFC 9162, the Certificate Transparency
tree, reused from crypto-audit-log) and the new tree head is signed with Ed25519.

Before a restore, the drill rebuilds the manifest from the backup and *verifies* it:
  1. every signed tree head has a valid signature from the committed public key;
  2. every tree head matches the log entries it covers, and each one extends the one before
     it (RFC 9162 consistency proof), so no earlier entry was edited or removed;
  3. the last signed head covers every entry (no unsigned additions at the end);
  4. the manifest's sha256 is in the log, proven by an inclusion proof against the last head.
If any check fails the drill stops before restoring anything.

What this proves: the backup is byte-for-byte the one that was sealed when it was taken.
What it does not prove: that the backup was clean when sealed. Someone holding the signing
key can seal anything; the key lives outside the repo, on P's PC only.

Usage:
  manifest_log.py keygen <private-key-file> <public-key-file>
  manifest_log.py seal   <manifest> --log <dir> --key <private-key-file>
  manifest_log.py verify <manifest> --log <dir> --pub <public-key-file>
  manifest_log.py check-log --log <dir> --pub <public-key-file>   (checks 1-3 only; used by CI)
"""
from __future__ import annotations
import argparse, hashlib, json, os, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
try:
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
except ImportError:  # pragma: no cover
    sys.exit("manifest_log: needs the 'cryptography' package:  python -m pip install cryptography")
from auditlog import merkle

ENTRIES, HEADS = "entries.txt", "checkpoints.jsonl"


def _sha_file(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def _signed_bytes(size: int, root: bytes) -> bytes:
    return b"phoenix-manifest-log-v1\n" + size.to_bytes(8, "big") + root


def _load(log: Path) -> tuple[list[bytes], list[dict]]:
    e = log / ENTRIES
    entries = [l.encode() for l in e.read_text().splitlines() if l.strip()] if e.exists() else []
    h = log / HEADS
    heads = [json.loads(l) for l in h.read_text().splitlines() if l.strip()] if h.exists() else []
    return entries, heads


def keygen(priv: Path, pub: Path) -> int:
    if priv.exists():
        print(f"refusing to overwrite {priv}"); return 1
    sk = Ed25519PrivateKey.generate()
    priv.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(priv, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(sk.private_bytes_raw().hex() + "\n")
    pub.parent.mkdir(parents=True, exist_ok=True)
    pub.write_text(sk.public_key().public_bytes_raw().hex() + "\n")
    print(f"private key: {priv} (keep it off GitHub; back it up offline)\npublic key:  {pub} (commit this)")
    return 0


def seal(manifest: Path, log: Path, keyfile: Path) -> int:
    sk = Ed25519PrivateKey.from_private_bytes(bytes.fromhex(keyfile.read_text().strip()))
    entries, heads = _load(log)
    line = f"{_sha_file(manifest)}  {manifest.name}"
    if line.encode() in entries:
        print(f"already sealed: {manifest.name}"); return 0
    entries.append(line.encode())
    root = merkle.merkle_root(entries)
    sig = sk.sign(_signed_bytes(len(entries), root))
    log.mkdir(parents=True, exist_ok=True)
    with open(log / ENTRIES, "a", newline="\n") as f:
        f.write(line + "\n")
    with open(log / HEADS, "a", newline="\n") as f:
        f.write(json.dumps({"size": len(entries), "root": root.hex(), "sig": sig.hex()}) + "\n")
    print(f"sealed {manifest.name} as entry {len(entries) - 1}; signed tree head size {len(entries)}")
    return 0


def verify_log(log: Path, pubfile: Path) -> tuple[bool, str, list[bytes], int, bytes]:
    """Checks 1-3 (signatures, heads match entries and extend each other, nothing unsigned)."""
    pk = Ed25519PublicKey.from_public_bytes(bytes.fromhex(pubfile.read_text().strip()))
    entries, heads = _load(log)
    if not heads:
        return False, "no signed tree heads in the log", entries, 0, b""
    prev = None
    for i, h in enumerate(heads):
        size, root, sig = h["size"], bytes.fromhex(h["root"]), bytes.fromhex(h["sig"])
        try:
            pk.verify(sig, _signed_bytes(size, root))
        except Exception:
            return False, f"tree head {i}: bad signature", entries, 0, b""
        if not 0 < size <= len(entries) or merkle.merkle_root(entries[:size]) != root:
            return False, f"tree head {i}: does not match the log entries (log edited?)", entries, 0, b""
        if prev is not None:
            psize, proot = prev
            if size < psize or not merkle.verify_consistency(
                    psize, size, merkle.consistency_proof(entries[:size], psize), proot, root):
                return False, f"tree head {i}: does not extend tree head {i - 1}", entries, 0, b""
        prev = (size, root)
    size, root = prev
    if size != len(entries):
        return False, f"{len(entries) - size} log entr(y/ies) not covered by any signature", entries, 0, b""
    return True, f"log intact: {len(heads)} signed tree heads, {size} entries", entries, size, root


def verify(manifest: Path, log: Path, pubfile: Path) -> tuple[bool, str]:
    ok, why, entries, size, root = verify_log(log, pubfile)
    if not ok:
        return False, why
    digest = _sha_file(manifest)
    idx = [m for m, e in enumerate(entries) if e.decode().split("  ", 1)[0] == digest]
    if not idx:
        return False, "this manifest matches no sealed manifest (backup changed since it was sealed?)"
    m = idx[-1]
    if not merkle.verify_inclusion(merkle.leaf_hash(entries[m]), m, size, merkle.inclusion_proof(entries[:size], m), root):
        return False, "inclusion proof failed"
    name = entries[m].decode().split("  ", 1)[1]
    return True, f"matches sealed manifest {name} (entry {m} of {size}, signature and proofs valid)"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    k = sub.add_parser("keygen"); k.add_argument("priv", type=Path); k.add_argument("pub", type=Path)
    s = sub.add_parser("seal"); s.add_argument("manifest", type=Path)
    s.add_argument("--log", type=Path, required=True); s.add_argument("--key", type=Path, required=True)
    c = sub.add_parser("check-log")
    c.add_argument("--log", type=Path, required=True); c.add_argument("--pub", type=Path, required=True)
    v = sub.add_parser("verify"); v.add_argument("manifest", type=Path)
    v.add_argument("--log", type=Path, required=True); v.add_argument("--pub", type=Path, required=True)
    a = ap.parse_args(argv)
    if a.cmd == "keygen":
        return keygen(a.priv, a.pub)
    if a.cmd == "seal":
        return seal(a.manifest, a.log, a.key)
    if a.cmd == "check-log":
        ok, why = verify_log(a.log, a.pub)[:2]
    else:
        ok, why = verify(a.manifest, a.log, a.pub)
    print(("VERIFIED: " if ok else "REJECTED: ") + why)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
