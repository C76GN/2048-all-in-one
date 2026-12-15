"""Run the project checks from the exact GF source commit recorded in vendor.lock.json."""

import argparse
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LOCK = ROOT / ".gf/vendor.lock.json"
DEFAULT_SUITES = (
    "test_gf_vendor_validation",
    "test_asset_library_tooling_contracts",
    "test_progress_stats_system",
    "test_game_pause_utility",
    "test_game_platform_utility",
    "test_game_performance_acceptance_evidence",
    "test_game_diagnostics_utility",
    "test_board_editor",
    "test_gameplay_input_mapping",
    "test_wechat_minigame_artifact_verifier",
)


def extract_tools(repo, destination):
    commit = json.loads(LOCK.read_text("utf-8"))["source_commit"]
    if not re.fullmatch("[0-9a-f]{40}", commit):
        raise ValueError("Expected a pinned GF commit")
    git = ["git", "--no-replace-objects", "-C", str(repo)]
    tree = subprocess.check_output([*git, "ls-tree", "-rz", commit, "--", "tools/"], timeout=60)
    sources = []
    for row in tree.split(b"\0"):
        if not row:
            continue
        meta, raw_name = row.split(b"\t", 1)
        mode, kind, oid = meta.split()
        name = raw_name.decode("utf-8")
        if not name.endswith((".py", ".gd.txt")):
            continue
        path = destination / name
        if (kind != b"blob" or mode not in (b"100644", b"100755")
                or not path.resolve().is_relative_to(destination / "tools")):
            raise ValueError("Unexpected GF tools path")
        sources.append((path, oid))
    # The source repository marks maintenance scripts export-ignore.
    stream = io.BytesIO(subprocess.check_output(
        [*git, "cat-file", "--batch"], input=b"".join(oid + b"\n" for _, oid in sources), timeout=60,
    ))
    for path, expected in sources:
        oid, kind, length = stream.readline().split()
        data = stream.read(int(length))
        if oid != expected or kind != b"blob" or len(data) != int(length) or stream.read(1) != b"\n":
            raise ValueError("Incomplete GF tools snapshot")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    return destination / "tools/gf_project_checks.py"


def check(cli, action, *args):
    result = subprocess.run(
        [sys.executable, "-B", "-X", "utf8", str(cli), action, *map(str, args)],
        stdout=subprocess.PIPE, encoding="utf-8", cwd=ROOT, timeout=360,
    )
    if not result.stdout.strip():
        raise RuntimeError(f"{action} returned no report ({result.returncode})")
    report = json.loads(result.stdout)
    if result.returncode or not report.get("ok") or not report.get("complete"):
        raise RuntimeError(f"{action} failed: {result.stdout[:3200]}")
    summary = {k: report[k] for k in ("source_commit", "tests", "assertions", "entries", "target") if k in report}
    print(f"PASS {action} {summary}", flush=True)


def check_release_font():
    # Recompute the source set before trusting the subset and manifest hashes.
    subprocess.run(
        [sys.executable, "-B", "-X", "utf8", str(ROOT / "tools/wechat_minigame/release_font_coverage.py"),
         "--project-root", str(ROOT), "--check"],
        cwd=ROOT, check=True, timeout=60,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--framework", type=Path, default=ROOT.parents[1] / "gf-framework/develop")
    parser.add_argument("--godot", default=shutil.which("godot.windows.opt.tools.64.exe") or "godot")
    parser.add_argument("--script", action="append", help="Project-relative GUT suite. May be repeated.")
    parser.add_argument("--import", dest="do_import", action="store_true")
    parser.add_argument("--windows-pck", type=Path, help="Also verify a finished Windows Release PCK.")
    args = parser.parse_args()
    check_release_font()
    repo = args.framework.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="all-in-one-check-") as temp:
        cli = extract_tools(repo, Path(temp).resolve())
        check(cli, "vendor", "--repo", repo, "--project", ROOT, "--lock", LOCK)
        suites = args.script or [f"tests/gut/{n}.gd" for n in DEFAULT_SUITES]
        options = ["--import"] if args.do_import else []
        for script in suites:
            options.extend(["--script", script])
        check(cli, "gut", "--project", ROOT, "--godot", args.godot, "--timeout", 240, *options)
        if args.windows_pck:
            check(cli, "export", "--plan", ROOT / ".gf/windows_export.json",
                  "--target", "windows-release", "--archive", args.windows_pck.resolve(strict=True))


if __name__ == "__main__":
    main()
