"""Simple checks on the configuration of the apps, AppArmor and the iPhone profile."""
import json
import pathlib
import plistlib
import re

import yaml

root = pathlib.Path(__file__).resolve().parent.parent
server = root / "usb_print_server"
announcer = root / "airprint_announcer"
manifest = json.loads((root / ".release-please-manifest.json").read_text(encoding="utf8"))
# Home Assistant needs this file to accept the repository, and reads every config.* as an app.
repository = yaml.safe_load((root / "repository.yaml").read_text(encoding="utf8"))
found = {p for p in root.glob("**/config.*") if ".git" not in p.parts}
assert found == {server / "config.yaml", announcer / "config.yaml"}

FORBIDDEN = {"privileged", "full_access", "docker_api", "homeassistant_api", "hassio_api",
             "host_network", "host_pid", "host_dbus", "usb", "map"}
ALLOWED = {server: {"usb"}, announcer: {"host_network"}}

for app, allowed in ALLOWED.items():
    text = (app / "config.yaml").read_text(encoding="utf8")
    config = yaml.safe_load(text)
    assert config["slug"] == app.name
    assert repository["name"] and repository["url"] == config["url"]
    for option in FORBIDDEN - allowed:
        assert not config.get(option), f"{app.name}: {option} must not be enabled"
    # release-please changes the version on the marked line.
    assert re.search(r'^version: "[\d.]+" # x-release-please-version$', text, re.M)
    assert manifest["."] == config["version"], "versions are set by release pull requests"

    assert set(config["options"]) == set(config["schema"])
    for language in ("en", "fr"):
        texts = yaml.safe_load((app / "translations" / f"{language}.yaml").read_text(encoding="utf8"))
        assert set(texts["configuration"]) == set(config["schema"]), f"{app.name}: {language}"

    profiles = re.findall(r"^profile ([^ ]+)", (app / "apparmor.txt").read_text(encoding="utf8"), re.M)
    assert profiles == [config["slug"]]

config = yaml.safe_load((server / "config.yaml").read_text(encoding="utf8"))
pattern = re.fullmatch(r"match\((.*)\)", config["schema"]["allowed_networks"][0])[1]
assert all(re.match(pattern, n) for n in config["options"]["allowed_networks"])
for line in (server / "drivers" / "packages.tsv").read_text(encoding="utf8").splitlines():
    if not line.startswith("#"):
        state, package, note = line.split("\t")
        assert state in ("add", "skip") and package and note, line

phone_profiles = list((root / "phone").glob("*.mobileconfig"))
assert phone_profiles
for profile in phone_profiles:
    plistlib.loads(profile.read_bytes())

for file in root.rglob("*"):
    if file.is_file() and ".git" not in file.parts:
        assert b"\r\n" not in file.read_bytes(), f"Windows line endings: {file}"

print("Configuration is valid")
