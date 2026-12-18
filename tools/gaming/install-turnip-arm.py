#!/usr/bin/env python3
"""Download, SHA-256 verify, and install standalone ARM64 glibc Turnip drivers
into ~/.local/share/opd2413-turnip/ without touching system Mesa packages.

Usage examples:
  install-turnip-arm.py --source armada-turnip --set-default
  install-turnip-arm.py --source dd-turnip
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import tempfile
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path

SOURCES = {
    "armada-turnip": {
        "api": "https://api.github.com/repos/armada-os/armada-turnip/releases?per_page=10",
        "asset_re": re.compile(r"^armada-turnip\.zip$", re.IGNORECASE),
        "checksum_re": re.compile(r"^armada-turnip\.zip\.sha256$", re.IGNORECASE),
        "prefix": "armada-turnip",
    },
    "dd-turnip": {
        "api": "https://api.github.com/repos/Droid-Deck/Drivers/releases?per_page=10",
        "asset_re": re.compile(r"^DD-Turnip-v[0-9.]+\.zip$", re.IGNORECASE),
        "checksum_re": re.compile(r"^DD-Turnip-v[0-9.]+\.zip\.sha256$", re.IGNORECASE),
        "prefix": "dd-turnip",
    },
}

LIBRARY_NAME = "libvulkan_freedreno.so"
MAX_LIBRARY_SIZE = 256 * 1024 * 1024
USER_AGENT = "opd2413-turnip-arm/1.0"


def urlopen_retry(req: urllib.request.Request, timeout: int, attempts: int = 3):
    last_exc: Exception | None = None
    for idx in range(attempts):
        try:
            return urllib.request.urlopen(req, timeout=timeout)
        except Exception as exc:
            last_exc = exc
            if idx + 1 >= attempts:
                raise
    assert last_exc is not None
    raise last_exc


def fetch_json(url: str) -> list[dict]:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urlopen_retry(req, timeout=30) as r:
        return json.loads(r.read().decode("utf-8"))


def find_release(source: str, tag_filter: str | None) -> tuple[str, dict, dict | None]:
    cfg = SOURCES[source]
    releases = fetch_json(cfg["api"])
    for rel in releases:
        if rel.get("draft"):
            continue
        tag = rel.get("tag_name", "")
        if tag_filter and tag_filter.lower() not in tag.lower():
            continue
        assets = rel.get("assets", [])
        chosen = None
        for a in assets:
            name = a["name"]
            if cfg["asset_re"].match(name):
                chosen = a
                break
        if chosen:
            csum = None
            base = chosen["name"]
            for a in assets:
                if a["name"] == f"{base}.sha256" or cfg["checksum_re"].match(a["name"]):
                    csum = a
                    break
            return tag, chosen, csum
    raise RuntimeError(f"No Turnip release found for {source} (tag={tag_filter})")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_sha256(archive: Path, csum_asset: dict | None, asset_name: str) -> str:
    got = sha256_file(archive)
    if not csum_asset:
        raise RuntimeError(f"Missing .sha256 asset for {asset_name}; refusing unverified install")
    req = urllib.request.Request(csum_asset["browser_download_url"], headers={"User-Agent": USER_AGENT})
    with urlopen_retry(req, timeout=30) as r:
        text = r.read().decode("utf-8", errors="replace")
    expected = None
    for line in text.splitlines():
        parts = line.strip().split()
        if not parts:
            continue
        cand = parts[0].lower()
        if re.fullmatch(r"[0-9a-f]{64}", cand):
            if len(parts) == 1 or Path(parts[-1].lstrip("*")).name == asset_name:
                expected = cand
                break
    if not expected:
        raise RuntimeError(f"Could not parse sha256 from {csum_asset['name']}")
    if got != expected:
        raise RuntimeError(f"sha256 mismatch for {asset_name}: got {got}, expected {expected}")
    print(f"  verified sha256: {got[:16]}...")
    return got


def is_arm64_glibc(path: Path) -> bool:
    """Verify ELF64 little-endian AArch64 (e_machine=0xb7) linked against glibc (not Android bionic)."""
    try:
        st = path.stat()
        if not path.is_file() or st.st_size < 64 or st.st_size > MAX_LIBRARY_SIZE:
            return False
        data = path.read_bytes()
    except OSError:
        return False
    return (
        len(data) >= 64
        and data[:5] == b"\x7fELF\x02"
        and data[18:20] == b"\xb7\x00"
        and b"libc.so.6\0" in data
    )


def pick_arm64_glibc_so(extract_dir: Path) -> Path:
    candidates = sorted(p for p in extract_dir.rglob(LIBRARY_NAME) if is_arm64_glibc(p))
    if not candidates:
        raise RuntimeError(f"No ARM64 glibc {LIBRARY_NAME} found in archive")
    # Prefer paths explicitly under linux/ or aarch64/ if multiple exist.
    for pref in ("linux", "aarch64"):
        for c in candidates:
            if pref in [part.lower() for part in c.parts]:
                return c
    return candidates[0]


def atomic_symlink(target_name: str, link_path: Path) -> None:
    tmp = link_path.with_name(f".{link_path.name}.{os.getpid()}.tmp")
    try:
        tmp.symlink_to(target_name)
        os.replace(tmp, link_path)
    finally:
        if tmp.is_symlink() or tmp.exists():
            tmp.unlink(missing_ok=True)


def normalize_variant_name(source: str, tag: str) -> str:
    prefix = SOURCES[source]["prefix"]
    clean_tag = re.sub(r"[^A-Za-z0-9._-]+", "-", tag).strip("-")
    if clean_tag.lower().startswith(prefix.lower()):
        return clean_tag
    return f"{prefix}-{clean_tag}"


def main() -> int:
    ap = argparse.ArgumentParser(description="Install standalone ARM64 glibc Turnip driver for OPD2413")
    ap.add_argument("--source", choices=tuple(SOURCES.keys()), default="armada-turnip")
    ap.add_argument("--tag", default=None, help="Optional release tag substring")
    ap.add_argument("--dest", default=str(Path.home() / ".local/share/opd2413-turnip"))
    ap.add_argument("--cache", default=str(Path.home() / ".cache/opd2413-turnip"))
    ap.add_argument("--set-default", action="store_true", help="Point <dest>/default to this variant")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    tag, asset, csum = find_release(args.source, args.tag)
    size_mb = asset["size"] / (1024 * 1024)
    variant_name = normalize_variant_name(args.source, tag)
    print(f"==> Selected {args.source} {tag} -> {variant_name}: {asset['name']} ({size_mb:.2f} MiB)")
    if args.dry_run:
        print(f"    URL: {asset['browser_download_url']}")
        print(f"    Dest: {Path(args.dest) / variant_name}")
        return 0

    cache_dir = Path(args.cache)
    dest_dir = Path(args.dest)
    cache_dir.mkdir(parents=True, exist_ok=True)
    dest_dir.mkdir(parents=True, exist_ok=True)

    archive = cache_dir / f"{variant_name}-{asset['name']}"
    if not archive.is_file() or archive.stat().st_size != asset["size"]:
        print(f"==> Downloading {asset['name']} ...")
        part = cache_dir / f".{archive.name}.part"
        req = urllib.request.Request(asset["browser_download_url"], headers={"User-Agent": USER_AGENT})
        with urlopen_retry(req, timeout=120) as resp, part.open("wb") as out:
            shutil.copyfileobj(resp, out, length=1024 * 1024)
        part.replace(archive)

    digest = verify_sha256(archive, csum, asset["name"])

    with tempfile.TemporaryDirectory(prefix="opd-turnip-") as tmpdir:
        extract_dir = Path(tmpdir) / "extract"
        extract_dir.mkdir()
        with zipfile.ZipFile(archive, "r") as zf:
            zf.extractall(extract_dir)

        so_src = pick_arm64_glibc_so(extract_dir)
        print(f"  matched ARM64 glibc driver: {so_src.relative_to(extract_dir)}")

        variant_dir = dest_dir / variant_name
        stage_dir = dest_dir / f".{variant_name}.{os.getpid()}.stage"
        shutil.rmtree(stage_dir, ignore_errors=True)
        stage_dir.mkdir(parents=True, exist_ok=True)
        try:
            so_dst = variant_dir / LIBRARY_NAME
            stage_so = stage_dir / LIBRARY_NAME
            shutil.copy2(so_src, stage_so)
            os.chmod(stage_so, 0o755)

            icd = {
                "file_format_version": "1.0.1",
                "ICD": {
                    "library_path": str(so_dst),
                    "api_version": "1.4.0",
                },
            }
            (stage_dir / "icd.aarch64.json").write_text(json.dumps(icd, indent=2) + "\n", encoding="utf-8")

            meta = {
                "source": args.source,
                "tag": tag,
                "asset": asset["name"],
                "sha256": digest,
                "variant": variant_name,
                "installed_at": datetime.now(timezone.utc).isoformat(),
            }
            (stage_dir / "meta.json").write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")

            shutil.rmtree(variant_dir, ignore_errors=True)
            stage_dir.replace(variant_dir)
        finally:
            shutil.rmtree(stage_dir, ignore_errors=True)

    atomic_symlink(variant_name, dest_dir / args.source)
    if args.set_default:
        atomic_symlink(variant_name, dest_dir / "default")
        print(f"  updated default -> {variant_name}")

    print(f"==> Installed standalone Turnip at: {dest_dir / variant_name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
