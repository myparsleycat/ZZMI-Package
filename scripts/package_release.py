"""Build a ZZMI fork release from the committed package tree."""

import argparse
import io
from pathlib import Path
import re
import subprocess
import tarfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
MAIN_INI = "Core/ZZMI/main.ini"


def versioned_ini(data, version):
    major, minor, patch, revision = version.split(".")
    base = f"{major}.{minor}.{patch}"
    number = f"{major}.{minor}{patch}"
    lines = data.decode("utf-8").splitlines(keepends=True)
    # Mods compare the numeric version, while the notification shows all four components.
    for old, new in (
        (f"global $version = {number}", f"global $version = {number}{revision}"),
        (f'data = "ZZMI {base} (PRESS F12 TO SHOW GUIDE)"',
         f'data = "ZZMI {version} (PRESS F12 TO SHOW GUIDE)"'),
    ):
        matches = [i for i, line in enumerate(lines) if line.rstrip("\r\n") == old]
        if len(matches) != 1:
            raise SystemExit(f"Expected exactly one {old!r} in {MAIN_INI}")
        index = matches[0]
        lines[index] = new + lines[index][len(old):]
    return "".join(lines).encode("utf-8")


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("version", help="Upstream version and fork revision, e.g. 1.5.3.1")
parser.add_argument("--output-dir", type=Path, required=True)
args = parser.parse_args()
if not re.fullmatch(r"[0-9]+\.[0-9]\.[0-9]\.[1-9][0-9]*", args.version):
    parser.error("Expected X.Y.Z.N with single-digit Y and Z and a positive revision")

tree = subprocess.check_output(
    ["git", "-c", "core.autocrlf=false", "archive", "--format=tar", "HEAD:ZZMI"], cwd=ROOT
)
with tarfile.open(fileobj=io.BytesIO(tree)) as source:
    files = {entry.name: source.extractfile(entry).read() for entry in source if entry.isfile()}
files[MAIN_INI] = versioned_ini(files[MAIN_INI], args.version)

args.output_dir.mkdir(parents=True, exist_ok=True)
archive = args.output_dir / f"ZZMI-PACKAGE-v{args.version}.zip"
with zipfile.ZipFile(archive, "w") as package:
    # ZipInfo's fixed timestamp keeps the archive reproducible across builds.
    package.writestr(zipfile.ZipInfo("Mods/"), b"")
    for name, data in sorted(files.items()):
        package.writestr(zipfile.ZipInfo(name), data, zipfile.ZIP_DEFLATED, compresslevel=9)
(args.output_dir / "zzmi-package-release-version").write_bytes(args.version.encode("ascii"))
print(f"{archive} ({len(files)} files)")
