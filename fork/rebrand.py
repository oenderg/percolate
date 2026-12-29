#!/usr/bin/env python3
"""Turn this checkout into Percolate, the name this fork's builds ship under.

Usage: python3 fork/rebrand.py [--build NUMBER]

Keepresso's TRADEMARK.md asks published builds to use another name, icon,
bundle identifier and update feed. Doing that here, in a throwaway checkout,
keeps the committed source close to upstream. It rewrites tracked files in
place and refuses to run on a checkout with local changes.
"""
import argparse
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OVERLAY = ROOT / "fork" / "overlay"
SCOPE = ["Sources", "Tests", "tools/localization", "scripts", "project.yml", "Package.swift"]
CREDIT = "Keepresso contributors"


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout


def rename(text):
    text = text.replace("sh.gyorgy.keepresso", "io.github.oenderg.percolate")
    text = text.replace("bundleIdPrefix: sh.gyorgy", "bundleIdPrefix: io.github.oenderg")
    text = text.replace(CREDIT, "\0")
    for old, new in (("Keepresso", "Percolate"), ("keepresso", "percolate"), ("KEEPRESSO", "PERCOLATE")):
        text = text.replace(old, new)
    return text.replace("\0", CREDIT)


def replace_once(text, pattern, new, what):
    text, count = re.subn(pattern, new, text, flags=re.M)
    if count == 0:
        sys.exit(f"error: {what} not found, upstream has changed; update fork/rebrand.py")
    return text


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--build", type=int, help="build number to stamp on the app")
    build = parser.parse_args().build

    if git("status", "--porcelain").strip():
        sys.exit("error: the checkout has local changes; run this in a clean clone")

    for name in git("ls-files", "-z", "--", *SCOPE).split("\0"):
        if not name:
            continue
        source, target = ROOT / name, ROOT / rename(name)
        data = source.read_bytes()
        try:
            data = rename(data.decode()).encode()
        except UnicodeDecodeError:
            pass
        mode = source.stat().st_mode
        source.unlink()
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        target.chmod(mode)
    for folder in sorted((p for p in (ROOT / "Sources").rglob("*") if p.is_dir()), reverse=True):
        if not any(folder.iterdir()):
            folder.rmdir()

    for path in OVERLAY.rglob("*"):
        if path.is_file():
            target = ROOT / path.relative_to(OVERLAY)
            if not target.exists():
                sys.exit(f"error: {target.relative_to(ROOT)} no longer exists upstream; update fork/overlay")
            shutil.copyfile(path, target)
    (ROOT / "Sources/Percolate/AuthorAvatar.png").unlink()

    # No Sparkle: these builds have no signed update feed.
    project = ROOT / "project.yml"
    text = project.read_text()
    text = replace_once(text, r'^  Sparkle:\n(?:    .*\n)+', "", "the Sparkle package")
    text = replace_once(text, r'^      - package: Sparkle\n        product: Sparkle\n', "", "the Sparkle dependency")
    text = replace_once(text, r'^        SU[A-Za-z]+:.*\n', "", "the Sparkle settings")
    if build is not None:
        text = replace_once(text, r'((?:CURRENT_PROJECT_VERSION|CFBundleVersion): )"\d+"', rf'\g<1>"{build}"', "the build number")
    project.write_text(text)

    symbol = ROOT / "Sources/PercolateWidget/Assets.xcassets/percolate.cup.symbolset/percolate.cup.svg"
    tool = ROOT / ".build/make-symbol"
    tool.parent.mkdir(exist_ok=True)
    subprocess.run(["swiftc", "-parse-as-library", "-o", tool, "scripts/make-symbol.swift",
                    "Sources/Percolate/BrandCupMark.swift"], cwd=ROOT, check=True)
    symbol.write_text(subprocess.run([tool], cwd=ROOT, check=True, capture_output=True, text=True).stdout)


if __name__ == "__main__":
    main()
