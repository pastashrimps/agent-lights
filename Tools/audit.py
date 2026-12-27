"""Offline checks for the Git index, image metadata and the distribution ZIP."""
import hashlib
import plistlib
import re
import stat
import subprocess
import zipfile
from pathlib import Path

from package import ARCHIVE, BUILD, VERSION

CONTENTS = "plugin/Agent Lights.app/Contents/"
FILES = {
    ".agents/plugins/marketplace.json",
    "INSTALL.md",
    "plugin/.codex-plugin/plugin.json",
    "plugin/assets/icon.png",
    "plugin/plugin.json",
    "plugin/skills/agent-lights/SKILL.md",
    CONTENTS + "Info.plist",
    CONTENTS + "Resources/Light.icns",
    CONTENTS + "_CodeSignature/CodeResources",
    CONTENTS + "MacOS/AgentLights",
}
# Never print the matched value to CI logs.
PRIVATE = {
    "local path": rb"/(?:Users|home|var/folders|private/var/folders)/[\w.-]+/",
    "email": rb"[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}",
    "key material": rb"-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----",
    "access token": rb"(?:github_pat_|gh[pousr]_|sk-(?:proj-)?|xox[baprs]-|AIza|AKIA)[a-zA-Z0-9_-]{16,}",
    "URL credentials": rb"https?://[^/\s:@]+:[^/\s@]+@",
    "session database": rb"SQLite format 3\x00",
}
FORBIDDEN = re.compile(r"(^|/)(\.env.*|\.DS_Store|\.build|.*\.(db|log|sqlite|jsonl|p12|key|pem|zip))($|/)")


def require(valid, reason):
    if not valid:
        raise SystemExit(reason)


def check_png(name, data):
    require(data.startswith(b"\x89PNG\r\n\x1a\n"), f"Invalid PNG in {name}")
    offset = 8
    while offset + 12 <= len(data):
        kind = data[offset + 4:offset + 8]
        require(kind in (b"IHDR", b"IDAT", b"sRGB", b"IEND"), f"Unexpected PNG metadata in {name}")
        offset += 12 + int.from_bytes(data[offset:offset + 4], "big")
        if kind == b"IEND":
            require(offset == len(data), f"Trailing bytes in {name}")
            return
    raise SystemExit(f"Truncated image in {name}")


def inspect(name, data):
    require(not FORBIDDEN.search(name), f"Unexpected file type in {name}")
    if name.endswith(".png"):
        check_png(name, data)
    for kind, pattern in PRIVATE.items():
        require(not re.search(pattern, data), f"Possible {kind} in {name}")


def check_index():
    if not Path(".git").exists():
        print("No Git index in source archive. Checking package only.")
        return
    listing = subprocess.check_output(["git", "ls-files", "--stage", "-z"])
    files = listing.rstrip(b"\0").split(b"\0")
    for entry in files:
        props, path = entry.split(b"\t", 1)
        mode, oid, _ = props.split()
        name = path.decode()
        require(mode in (b"100644", b"100755"), f"Refusing link or submodule in {name}")
        data = subprocess.check_output(["git", "cat-file", "blob", oid.decode()])
        require(name.endswith(".png") or b"\0" not in data, f"Unexpected binary in {name}")
        inspect(name, data)
    print(f"Checked {len(files)} Git files.")


def check_archive():
    digest = hashlib.sha256(ARCHIVE.read_bytes()).hexdigest()
    require((BUILD / "SHA256SUMS").read_text() == f"{digest}  {ARCHIVE.name}\n", "Checksum mismatch")
    with zipfile.ZipFile(ARCHIVE) as archive:
        expected = {"Agent Lights/" + name for name in FILES}
        require(sorted(archive.namelist()) == sorted(expected), "Unexpected or missing release files")
        for item in archive.infolist():
            name = item.filename
            mode = item.external_attr >> 16
            require(not item.extra and not item.comment and stat.S_ISREG(mode), f"Invalid entry {name}")
            require(bool(mode & 0o111) == name.endswith("/MacOS/AgentLights"), f"Wrong permissions in {name}")
            data = archive.read(item)
            inspect(name, data)
            if name.endswith("Info.plist"):
                info = plistlib.loads(data)
                require(info["CFBundleShortVersionString"] == VERSION, "App and plugin versions differ")
    print(f"Checked {len(FILES)} release files and SHA-256.")


if __name__ == "__main__":
    check_index()
    check_archive()
