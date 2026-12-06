import hashlib
import json
import re
from pathlib import Path
from urllib.parse import urlsplit
from xml.etree import ElementTree
from zipfile import ZipFile


root = Path(__file__).resolve().parents[1]
sparkle = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
version_re = re.compile(r"\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?", re.ASCII)
artifacts = {}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def add(path, version):
    size = (root / path.lstrip("/")).stat().st_size
    require(size > 0, f"Empty release artifact: {path}")
    artifacts[path] = {"version": version, "bytes": size}
    return size


for item in ElementTree.parse(root / "appcast.xml").findall("./channel/item"):
    enclosure = item.find("enclosure")
    version = item.findtext(sparkle + "shortVersionString", "")
    require(len(version) <= 40 and version_re.fullmatch(version), f"Invalid appcast version: {version}")
    url = urlsplit(enclosure.attrib["url"])
    require(url.geturl() == f"https://psfr.jeremybosma.nl/download/PSFR-{version}.zip", f"Unexpected appcast URL: {url.geturl()}")
    require(url.path not in artifacts, f"Duplicate appcast artifact: {url.path}")
    size = add(url.path, version)
    require(str(size) == enclosure.attrib["length"] and enclosure.get(sparkle + "edSignature"), f"Appcast signature or length mismatch: {url.path}")

latest = json.loads((root / "version.json").read_text())["version"]
release_path = f"/download/PSFR-{latest}.zip"
require(release_path in artifacts, "version.json does not match a release in appcast.xml")
alias = "/download/PSFR.zip"
source = "/download/psfr-source.zip"
add(alias, latest)
add(source, latest)


def sha256(path):
    digest = hashlib.sha256()
    with (root / path.lstrip("/")).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.digest()


require(sha256(alias) == sha256(release_path), "PSFR.zip does not match the versioned release ZIP")
with ZipFile(root / source.lstrip("/")) as archive:
    names = archive.namelist()
    require(names and all(name.startswith(f"psfr-{latest}/") for name in names), "Source ZIP does not match version.json")

print(json.dumps(artifacts, separators=(",", ":")))
