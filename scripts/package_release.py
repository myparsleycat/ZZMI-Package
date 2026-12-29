"""Build the ZZMI importer, optional dependency archive and manifest from HEAD."""

import argparse
import io
import json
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


def tree_files(root):
    tree = subprocess.check_output(
        ["git", "-c", "core.autocrlf=false", "archive", "--format=tar", f"HEAD:{root}"], cwd=ROOT
    )
    with tarfile.open(fileobj=io.BytesIO(tree)) as source:
        return {entry.name: source.extractfile(entry).read() for entry in source if entry.isfile()}


def validate_packages(packages, files):
    folders = {path.partition("/")[0] for path in files}
    if not isinstance(packages, list) or not packages or any("/" not in path for path in files):
        raise SystemExit("Expected Dependency/packages.json and one folder per package")
    ids = set()
    for package in packages:
        if not isinstance(package, dict) or package.keys() != {"id", "name", "apis"}:
            raise SystemExit("Each dependency must declare id, name and apis")
        key, name, apis = package["id"], package["name"], package["apis"]
        if not isinstance(key, str) or not re.fullmatch(r"[a-z][a-z0-9_]*", key) or key in ids:
            raise SystemExit(f"Invalid or duplicate dependency id: {key!r}")
        if not isinstance(name, str) or name not in folders:
            raise SystemExit(f"Missing or duplicate dependency folder: {name!r}")
        if (not isinstance(apis, list) or not apis or any(api not in ("dx11", "dx12", "vulkan") for api in apis)
                or len(set(apis)) != len(apis)):
            raise SystemExit(f"Invalid graphics APIs for {name}")
        ids.add(key)
        folders.remove(name)
    if folders:
        raise SystemExit(f"Undeclared dependency folders: {sorted(folders)}")


def write_archive(path, files, empty_dirs=()):
    with zipfile.ZipFile(path, "w") as zf:
        for name in (*empty_dirs, *sorted(files)):
            entry = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            if entry.is_dir():
                entry.external_attr = 0o40755 << 16
                zf.writestr(entry, b"")
            else:
                entry.external_attr = 0o644 << 16
                zf.writestr(entry, files[name], compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    print(f"{path} ({len(files)} files)")


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("version", help="Upstream version and fork revision, e.g. 1.5.3.1")
parser.add_argument("--output-dir", type=Path, required=True)
args = parser.parse_args()
if not re.fullmatch(r"[0-9]+\.[0-9]\.[0-9]\.[1-9][0-9]*", args.version):
    parser.error("Expected X.Y.Z.N with single-digit Y and Z and a positive revision")

dependencies = tree_files("Dependency")
deps_version = dependencies.pop("VERSION", b"").decode("ascii").strip()
if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", deps_version):
    parser.error("Dependency/VERSION must contain a version in X.Y.Z format")
packages = json.loads(dependencies.pop("packages.json", b"[]"))
validate_packages(packages, dependencies)

files = tree_files("ZZMI")
files[MAIN_INI] = versioned_ini(files[MAIN_INI], args.version)
out = args.output_dir
out.mkdir(parents=True, exist_ok=True)
deps_archive = out / f"ZZMI-DEPS-v{deps_version}.zip"
write_archive(out / f"ZZMI-PACKAGE-v{args.version}.zip", files, ("Mods/",))
write_archive(deps_archive, dependencies)
manifest = {
    "schema": 1,
    "component": "deps:ZZMI",
    "source": "myparsleycat",
    "version": deps_version,
    "asset": deps_archive.name,
    "packages": packages,
}
(out / "dependencies.json").write_bytes((json.dumps(manifest, indent=2) + "\n").encode("utf-8"))
(out / "zzmi-package-release-version").write_bytes(args.version.encode("ascii"))
