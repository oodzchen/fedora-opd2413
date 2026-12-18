#!/usr/bin/env python3
"""Download and install ARM64EC Proton builds (Proton-CachyOS arm64 or GE-Proton aarch64)
into ~/.local/share/Steam/compatibilitytools.d/ and apply mandatory ARM64 fixes:
  1. Strip "require_tool_appid" from toolmanifest.vdf
  2. Create files/bin -> bin-arm64 symlink if missing
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import tarfile
import tempfile
import urllib.request
from pathlib import Path

SOURCES = {
    "proton-cachyos": {
        "api": "https://api.github.com/repos/CachyOS/proton-cachyos/releases?per_page=15",
        "patterns": ("slr-arm64", "slr-aarch64", "arm64", "aarch64"),
        "exclude_patterns": ("-base-",),
    },
    "proton-ge": {
        "api": "https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases?per_page=15",
        "patterns": ("aarch64", "arm64"),
    },
    "armada-proton": {
        "api": "https://api.github.com/repos/armada-os/armada-proton/releases?per_page=10",
        "asset_re": re.compile(r"^armada-proton\.tar\.(gz|xz|zst)$", re.IGNORECASE),
        "checksum_re": re.compile(r"^armada-proton\.tar\.(gz|xz|zst)\.sha256$", re.IGNORECASE),
    },
}

REQUIRE_TOOL_APPID_RE = re.compile(
    r'^[ \t]*"require_tool_appid"[ \t]+"[^"]*"[ \t]*\r?\n?',
    re.MULTILINE | re.IGNORECASE,
)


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
    req = urllib.request.Request(url, headers={"User-Agent": "opd2413-proton-arm/1.0"})
    with urlopen_retry(req, timeout=30) as r:
        return json.loads(r.read().decode("utf-8"))


def find_arm_release(source: str, tag_filter: str | None) -> tuple[str, dict, dict | None]:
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
        asset_re = cfg.get("asset_re")
        for a in assets:
            name = a["name"]
            if asset_re is not None:
                if asset_re.match(name):
                    chosen = a
                    break
            else:
                low = name.lower()
                excludes = cfg.get("exclude_patterns", ())
                if any(ex in low for ex in excludes):
                    continue
                if not any(p in low for p in cfg["patterns"]):
                    continue
                if low.endswith((".tar.xz", ".tar.gz", ".tar.zst")):
                    chosen = a
                    break
        if chosen:
            # Look for matching checksum asset
            csum = None
            base = chosen["name"]
            csum_re = cfg.get("checksum_re")
            for a in assets:
                if a["name"] in (
                    f"{base}.sha512sum",
                    f"{base}.sha256sum",
                    f"{base}.sha256",
                    f"{tag}.sha512sum",
                    f"{tag}.sha256sum",
                    f"{tag}.sha256",
                ) or (csum_re is not None and csum_re.match(a["name"])):
                    csum = a
                    break
            return tag, chosen, csum
    raise RuntimeError(f"No ARM64 release found for {source} (tag={tag_filter})")


def hash_file(path: Path, algo: str) -> str:
    h = hashlib.new(algo)
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_checksum(archive: Path, csum_asset: dict | None, asset_name: str) -> None:
    if not csum_asset:
        print("  (no published checksum asset for this release)")
        return
    req = urllib.request.Request(csum_asset["browser_download_url"],
                                 headers={"User-Agent": "opd2413-proton-arm/1.0"})
    with urlopen_retry(req, timeout=30) as r:
        text = r.read().decode("utf-8", errors="replace")
    algo = "sha512" if "512" in csum_asset["name"] else "sha256"
    expected = None
    for line in text.splitlines():
        parts = line.strip().split()
        if len(parts) >= 2 and Path(parts[1].lstrip("*")).name == asset_name:
            expected = parts[0].lower()
            break
    if not expected:
        print(f"  (checksum file {csum_asset['name']} had no entry for {asset_name})")
        return
    got = hash_file(archive, algo)
    if got != expected:
        raise RuntimeError(f"{algo} mismatch for {asset_name}: got {got}, expected {expected}")
    print(f"  verified {algo}: {got[:16]}...")


def apply_arm_fixes(proton_dir: Path) -> None:
    tm = proton_dir / "toolmanifest.vdf"
    if tm.is_file():
        orig = tm.read_text(encoding="utf-8", errors="replace")
        patched = REQUIRE_TOOL_APPID_RE.sub("", orig)
        if patched != orig:
            bak = tm.with_suffix(".vdf.bak")
            if not bak.exists():
                bak.write_text(orig, encoding="utf-8")
            tm.write_text(patched, encoding="utf-8")
            print(f"  patched {tm.name}: removed require_tool_appid")

    files_dir = proton_dir / "files"
    arm_bin = files_dir / "bin-arm64"
    bin_link = files_dir / "bin"
    if arm_bin.is_dir() and not bin_link.exists() and not bin_link.is_symlink():
        bin_link.symlink_to("bin-arm64")
        print("  created symlink: files/bin -> bin-arm64")


def main() -> int:
    ap = argparse.ArgumentParser(description="Install ARM64EC Proton for Steam on OPD2413")
    ap.add_argument("--source", choices=tuple(SOURCES.keys()), default="proton-cachyos")
    ap.add_argument("--tag", default=None, help="Optional release tag substring")
    ap.add_argument("--dest", default=str(Path.home() / ".local/share/Steam/compatibilitytools.d"))
    ap.add_argument("--cache", default=str(Path.home() / ".cache/opd2413-proton-arm"))
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    tag, asset, csum = find_arm_release(args.source, args.tag)
    size_mb = asset["size"] / (1024 * 1024)
    print(f"==> Selected {args.source} {tag}: {asset['name']} ({size_mb:.1f} MiB)")
    if args.dry_run:
        print(f"    URL: {asset['browser_download_url']}")
        return 0

    cache_dir = Path(args.cache)
    dest_dir = Path(args.dest)
    cache_dir.mkdir(parents=True, exist_ok=True)
    dest_dir.mkdir(parents=True, exist_ok=True)

    cache_name = f"{args.source}-{tag}-{asset['name']}" if asset["name"].startswith("armada-proton.") else asset["name"]
    archive = cache_dir / cache_name
    if not archive.is_file() or archive.stat().st_size != asset["size"]:
        print(f"==> Downloading {asset['name']} ...")
        part = cache_dir / f".{cache_name}.part"
        req = urllib.request.Request(asset["browser_download_url"],
                                     headers={"User-Agent": "opd2413-proton-arm/1.0"})
        with urlopen_retry(req, timeout=600) as resp, part.open("wb") as out:
            shutil.copyfileobj(resp, out, length=1024 * 1024)
        part.replace(archive)

    verify_checksum(archive, csum, asset["name"])

    print(f"==> Extracting into {dest_dir} ...")
    with tempfile.TemporaryDirectory(prefix="opd-proton-", dir=dest_dir) as tmpdir:
        tmp_path = Path(tmpdir)
        with tarfile.open(archive, "r:*") as tf:
            try:
                tf.extractall(tmp_path, filter="tar")
            except TypeError:
                tf.extractall(tmp_path)

        entries = list(tmp_path.iterdir())
        if len(entries) == 1 and entries[0].is_dir():
            src_dir = entries[0]
            target_dir = dest_dir / src_dir.name
        else:
            # Flat archive (no single top-level directory)
            src_dir = tmp_path
            target_dir = dest_dir / f"{args.source}-{tag}"

        if not (src_dir / "compatibilitytool.vdf").is_file():
            raise RuntimeError(f"Missing compatibilitytool.vdf in extracted {args.source} ({tag})")

        if target_dir.exists():
            shutil.rmtree(target_dir)
        if src_dir is tmp_path:
            target_dir.mkdir(parents=True, exist_ok=True)
            for item in entries:
                shutil.move(str(item), str(target_dir / item.name))
        else:
            shutil.move(str(src_dir), str(target_dir))

    apply_arm_fixes(target_dir)
    print(f"==> Installed ARM64EC Proton at: {target_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
