import stat
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile


def check(name, mode, expected):
    actual = stat.S_IMODE(mode)
    if actual != expected:
        raise SystemExit(f"{name}: expected {expected:04o}, found {actual:04o}")


app = Path(sys.argv[2])
with ZipFile(sys.argv[1]) as archive:
    for entry in archive.infolist():
        mode = entry.external_attr >> 16
        check(f"ZIP: {entry.filename}", mode, 0o755 if mode & 0o111 else 0o644)
    for path in [app, *app.rglob("*")]:
        if path.is_symlink():
            continue
        name = path.relative_to(app.parent).as_posix()
        if path.is_dir():
            name += "/"
            expected = 0o755
        else:
            kind = subprocess.check_output(["file", "-b", path], text=True)
            expected = 0o755 if "Mach-O" in kind else 0o644
        check(name, path.stat().st_mode, expected)
        check(f"ZIP: {name}", archive.getinfo(name).external_attr >> 16, expected)
