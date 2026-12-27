"""Stage only the app and plugin inputs in a fresh directory, then sign and archive."""
import hashlib
import json
import plistlib
import re
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path

BUILD = Path(".build")
PACKAGING = Path("Packaging")
PLUGIN = PACKAGING / "plugin"
MANIFEST = json.loads((PLUGIN / "plugin.json").read_text())
VERSION = MANIFEST["version"]
if not re.fullmatch(r"\d+\.\d+\.\d+", VERSION):
    raise ValueError("Expected a three-part version in plugin.json")
ARCHIVE = BUILD / f"Agent-Lights-{VERSION}-macOS-arm64.zip"


def run(*args):
    subprocess.run(args, check=True)


def build_app(plugin, temp):
    contents = plugin / "Agent Lights.app/Contents"
    executable = contents / "MacOS/AgentLights"
    executable.parent.mkdir(parents=True)
    (contents / "Resources").mkdir()
    info = plistlib.loads((PACKAGING / "Info.plist").read_bytes())
    info["CFBundleShortVersionString"] = VERSION
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))

    swift = ["swiftc", "-swift-version", "5", "-module-cache-path", BUILD / "Modules"]
    icons = temp / "Icons"
    icons.mkdir()
    run(*swift, "Tools/ReleasePNG.swift", "Tools/MakeIcon.swift", "-o", temp / "make-icon")
    run(temp / "make-icon", icons)
    (plugin / "assets").mkdir()
    shutil.copyfile(icons / "icon_128x128.png", plugin / "assets/icon.png")
    shutil.copyfile(temp / "Light.icns", contents / "Resources/Light.icns")

    sources = sorted(Path("Sources/AgentLights").glob("*/*.swift"))
    run(*swift, "-target", "arm64-apple-macos14.0", "-Osize", "-whole-module-optimization",
        "-file-prefix-map", f"{Path.cwd()}=.", "-Xlinker", "-dead_strip",
        *sources, "-o", executable)
    run("strip", "-x", executable)
    run("codesign", "--force", "--sign", "-", contents.parent)
    run("codesign", "--verify", "--strict", contents.parent)


def stage(root, temp):
    plugin = root / "plugin"
    for source, target in [
        (PACKAGING / "marketplace.json", root / ".agents/plugins/marketplace.json"),
        (PACKAGING / "INSTALL.md", root / "INSTALL.md"),
        (PLUGIN / "plugin.json", plugin / "plugin.json"),
        (PLUGIN / "skills/agent-lights/SKILL.md", plugin / "skills/agent-lights/SKILL.md"),
    ]:
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)

    # Older Codex versions use a compatibility manifest. Derive it from the canonical one.
    legacy = {key: MANIFEST[key] for key in ("name", "version", "description")}
    legacy.update(skills="./skills/", interface=MANIFEST["extensions"]["com.openai"]["interface"])
    overlay = plugin / ".codex-plugin/plugin.json"
    overlay.parent.mkdir()
    overlay.write_text(json.dumps(legacy, indent=2) + "\n")
    build_app(plugin, temp)


def package():
    BUILD.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        temp = Path(folder)
        root = temp / "Agent Lights"
        stage(root, temp)
        with zipfile.ZipFile(temp / ARCHIVE.name, "w") as archive:
            for path in sorted(root.rglob("*")):
                if path.is_file():
                    entry = zipfile.ZipInfo(path.relative_to(temp).as_posix())
                    entry.external_attr = (0o100755 if path.name == "AgentLights" else 0o100644) << 16
                    archive.writestr(entry, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
        (temp / ARCHIVE.name).replace(ARCHIVE)
    digest = hashlib.sha256(ARCHIVE.read_bytes()).hexdigest()
    (BUILD / "SHA256SUMS").write_text(f"{digest}  {ARCHIVE.name}\n")
    print(ARCHIVE)


if __name__ == "__main__":
    package()
