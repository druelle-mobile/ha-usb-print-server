"""Simple checks on config.yaml, the translations, AppArmor and the iPhone profile."""
import json
import pathlib
import plistlib
import re

import yaml

root = pathlib.Path(__file__).resolve().parent.parent
app = root / "usb_print_server"
config = yaml.safe_load((app / "config.yaml").read_text(encoding="utf8"))

assert config["slug"] == app.name
assert set(config["options"]) == set(config["schema"])
for forbidden in ("privileged", "full_access", "docker_api", "homeassistant_api",
                  "hassio_api", "host_network", "host_pid", "host_dbus"):
    assert not config.get(forbidden), f"{forbidden} must not be enabled"

pattern = re.fullmatch(r"match\((.*)\)", config["schema"]["allowed_networks"][0])[1]
assert all(re.match(pattern, n) for n in config["options"]["allowed_networks"])

for language in (app / "translations").glob("*.yaml"):
    texts = yaml.safe_load(language.read_text(encoding="utf8"))
    assert set(texts["configuration"]) == set(config["schema"]), language.name

profiles = re.findall(r"^profile ([^ ]+)", (app / "apparmor.txt").read_text(encoding="utf8"), re.M)
assert profiles == [config["slug"]]

phone_profiles = list((root / "phone").glob("*.mobileconfig"))
assert phone_profiles
for profile in phone_profiles:
    plistlib.loads(profile.read_bytes())

for line in (app / "drivers" / "packages.tsv").read_text(encoding="utf8").splitlines():
    if not line.startswith("#"):
        state, package, note = line.split("\t")
        assert state in ("add", "skip") and package and note, line

# release-please changes the version on the marked line of config.yaml.
manifest = json.loads((root / ".release-please-manifest.json").read_text(encoding="utf8"))
assert manifest["."] in ("0.0.0", config["version"]), "the version of config.yaml is set by release pull requests"
assert re.search(r'^version: "[\d.]+" # x-release-please-version$', (app / "config.yaml").read_text(encoding="utf8"), re.M)

# Home Assistant needs this file to accept the repository, and reads every config.* as an app.
repository = yaml.safe_load((root / "repository.yaml").read_text(encoding="utf8"))
assert repository["name"] and repository["url"] == config["url"]
assert [p for p in root.glob("**/config.*") if ".git" not in p.parts] == [app / "config.yaml"]

for file in root.rglob("*"):
    if file.is_file() and ".git" not in file.parts:
        assert b"\r\n" not in file.read_bytes(), f"Windows line endings: {file}"

print("Configuration is valid")
