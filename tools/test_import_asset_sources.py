"""Exercise preview, approval and stale-plan refusal in a disposable Godot project."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LIB = Path("features/asset_library")


def verify(home, godot):
    project = home / "project"
    source = home / "input"
    source.mkdir()
    project.mkdir()
    resources = project / LIB / "resources"
    resources.mkdir(parents=True)
    env = dict(os.environ, APPDATA=str(home), LOCALAPPDATA=str(home), XDG_DATA_HOME=str(home))
    for folder in ("addons/gf", LIB / "scripts/data", LIB / "tools/support/data"):
        shutil.copytree(ROOT / folder, project / folder)
    worker = LIB / "tools/import_asset_sources.gd"
    shutil.copy2(ROOT / worker, project / worker)
    script = Path("tools/import_asset_sources.gd")
    (project / "tools").mkdir()
    shutil.copy2(ROOT / script, project / script)
    (project / "project.godot").write_text('config_version=5\n[application]\nconfig/name="SourcePreview"\n'
                                          '[autoload]\nGf="*uid://dftf1eh06apl0"\n', encoding="utf8")
    target = resources / "source_packs/probe/files"
    records = resources / "review"
    config = resources / "import_sources.json"
    exclusions = resources / "source_exclusions.json"
    policy = {"source_pack_id": "probe", "source_path": source.as_posix(), "author": "Initial"}
    config.write_text(json.dumps({"source_packs": [policy]}), encoding="utf8")
    exclusions.write_text('{"entries":[],"schema_version":1}', encoding="utf8")
    asset = source / "example.svg"
    shutil.copyfile(ROOT / "icon.svg", asset)
    item = target / asset.name
    note = source / "note.txt"
    note.write_bytes(b"test")
    report = project / "build/asset_library/source_import_report.json"

    def execute(*args, ok=True):
        proc = subprocess.run([godot, "--headless", "--path", str(project), *args], env=env, cwd=project,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
        if (proc.returncode == 0) != ok or b"SCRIPT ERROR" in proc.stdout or b"ERROR:" in proc.stdout:
            raise AssertionError(proc.stdout.decode("utf8", errors="replace")[-3200:])

    def run(approval=None, ok=True, wrapper=False):
        if wrapper and os.name == "nt":
            # Exercise the actual confirmation boundary including script-argument forwarding.
            cmd = [shutil.which("pwsh") or "powershell.exe", "-NoProfile", "-File",
                   str(ROOT / "tools/import_asset_sources.ps1"), "-GodotExecutable", godot,
                   "-ProjectRoot", str(project)]
            if approval:
                cmd.extend(["-Approve", approval])
            subprocess.run(cmd, cwd=project, env=dict(env, TEMP=str(home), TMP=str(home)),
                           check=True, timeout=120)
        else:
            args = ["--", "--approve=" + approval] if approval else []
            execute("--script", "res://" + script.as_posix(), *args, ok=ok)
        result = json.loads(report.read_bytes())
        assert result["ok"] is ok, result["issues"]
        return result

    execute("--import")
    initial = run(wrapper=True)
    assert initial["mode"] == "preview" and initial["applied_count"] == 0
    assert {c["kind"] for c in initial["changes"]} == {"asset", "pack", "record", "manifest", "slots"}
    assert not target.parent.exists() and not records.exists()
    note.write_bytes(b"modified")
    stale = run(initial["plan_sha256"], ok=False)
    assert stale["applied_count"] == 0 and not target.exists() and not records.exists()
    plan = run()
    saved = run(plan["plan_sha256"], wrapper=True)
    assert saved["applied_count"] == len(plan["changes"]) and saved["copied_count"] == 2
    assert item.read_bytes() == asset.read_bytes() and (target / note.name).read_bytes() == b"modified"
    # Run-specific counts must not change the next plan or require a second approval.
    repeated = run()
    assert repeated["changes"] == [], repeated["changes"]
    assert repeated["unchanged_count"] == 2 and not repeated["recovery_directories"]
    note.write_bytes(b"new")
    plan = run()
    assert any(c["action"] == "replace" and c["kind"] == "asset" for c in plan["changes"])
    item.write_bytes(b"edited on disk")
    assert run(plan["plan_sha256"], ok=False)["applied_count"] == 0
    assert (target / note.name).read_bytes() == b"modified" and item.read_bytes() == b"edited on disk"
    item.write_bytes(asset.read_bytes())
    entry = dict(source_pack_id="probe", relative_path=asset.name, sha256=hashlib.sha256(asset.read_bytes()).hexdigest())
    exclusions.write_text(json.dumps({"schema_version": 1, "entries": [entry]}), encoding="utf8")
    plan = run()
    assert item.exists() and any(c["action"] == "delete" for c in plan["changes"])
    policy["author"] = "Edited"
    config.write_text(json.dumps({"source_packs": [policy]}), encoding="utf8")
    assert run(plan["plan_sha256"], ok=False)["applied_count"] == 0 and item.exists()
    run(run()["plan_sha256"])
    assert not item.exists() and (target / note.name).read_bytes() == b"new"
    # A missing second pack must not allow writes for a valid first pack.
    note.write_bytes(b"would be partially applied")
    missing = dict(source_pack_id="missing", source_path=(home / "missing").as_posix())
    config.write_text(json.dumps({"source_packs": [policy, missing]}), encoding="utf8")
    invalid = run(plan["plan_sha256"], ok=False)
    assert not invalid["plan_sha256"] and invalid["applied_count"] == 0
    assert (target / note.name).read_bytes() == b"new"
    print("PASS asset import preview, apply, stale inputs, exclusions and incomplete scan")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=os.environ.get("GF_GODOT_EXECUTABLE", "godot"))
    with tempfile.TemporaryDirectory(prefix="asset-import-") as tmp:
        verify(Path(tmp), parser.parse_args().godot)
