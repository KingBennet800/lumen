"""Helpers for the GitHub Actions build (see .github/workflows/ios.yml).

  python3 tools/ci.py pick-simulator          -> udid=... and name=... for $GITHUB_OUTPUT
  python3 tools/ci.py screenshots TEMP OUT    -> copies screenshots out of the .xcresult bundles
  python3 tools/ci.py summary BUNDLE          -> prints passed / failed / skipped tests
  python3 tools/ci.py source VERSION IPA      -> prints a SideStore / AltStore source
"""
import datetime
import json
import os
import pathlib
import shutil
import subprocess
import sys

REPO = os.environ.get("GITHUB_REPOSITORY", "KingBennet800/lumen")


def pick_simulator():
    data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
    sdk = [int(x) for x in subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True).split(".")[:2]]

    def version(runtime):
        return [int(x) for x in runtime.rsplit("iOS-", 1)[1].split("-")][:2]

    runtimes = sorted((r for r in data["devices"] if "iOS-" in r and data["devices"][r] and version(r) <= sdk), key=version)
    devices = data["devices"][runtimes[-1]]
    for prefix in ["iPad Pro 13", "iPad Air 13", "iPad Pro", "iPad Air", "iPad"]:
        for d in devices:
            if d["name"].startswith(prefix):
                print(f"udid={d['udid']}")
                print(f"name={d['name']} ({runtimes[-1].rsplit('.', 1)[-1]})")
                return
    raise SystemExit("no iPad simulator found")


def screenshots(temp, out):
    out = pathlib.Path(out)
    out.mkdir(parents=True, exist_ok=True)
    for bundle in sorted(pathlib.Path(temp).glob("*.xcresult")):
        dest = pathlib.Path(temp) / f"attachments-{bundle.stem}"
        result = subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(bundle), "--output-path", str(dest)])
        manifest = dest / "manifest.json"
        if result.returncode != 0 or not manifest.exists():
            continue
        for test in json.loads(manifest.read_text()):
            for item in test.get("attachments", []):
                name = item.get("suggestedHumanReadableName") or item["exportedFileName"]
                name = "".join(c if c.isalnum() or c in "._- " else "_" for c in name)
                if not name.lower().endswith((".png", ".jpg", ".jpeg", ".txt")):
                    name += pathlib.Path(item["exportedFileName"]).suffix
                shutil.copyfile(dest / item["exportedFileName"], out / name)
    print("\n".join(sorted(p.name for p in out.iterdir())))


def summary(bundle):
    raw = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle], capture_output=True, text=True)
    if raw.returncode != 0:
        print(raw.stderr)
        return
    data = json.loads(raw.stdout)

    def walk(nodes, depth=0):
        for node in nodes:
            kind = node.get("nodeType", "")
            if kind == "Test Case":
                print(f"  {node.get('result', '?'):8} {node.get('name')}")
                for child in node.get("children", []):
                    if child.get("nodeType") in ("Failure Message", "Skip Message"):
                        print(f"           ↳ {child.get('name')}")
            walk(node.get("children", []), depth + 1)

    walk(data.get("testNodes", []))


def source(version, ipa):
    size = pathlib.Path(ipa).stat().st_size
    base = f"https://github.com/{REPO}/releases/download/latest"
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(json.dumps({
        "name": "Lumen",
        "identifier": "io.github.kingbennet800.lumen.source",
        "sourceURL": f"{base}/source.json",
        "subtitle": "A Liquid Glass video app for iPad",
        "iconURL": f"https://raw.githubusercontent.com/{REPO}/main/Lumen/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
        "tintColor": "#FF3D6B",
        "apps": [{
            "name": "Lumen",
            "bundleIdentifier": "io.github.kingbennet800.lumen",
            "developerName": REPO.split("/")[0],
            "subtitle": "Ad-free YouTube for iPad, in Liquid Glass",
            "localizedDescription": "A YouTube client built for iPad with Liquid Glass: native 4K playback, no ads, SponsorBlock, background play, Picture in Picture and Google sign-in.",
            "iconURL": f"https://raw.githubusercontent.com/{REPO}/main/Lumen/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
            "tintColor": "#FF3D6B",
            "category": "entertainment",
            "versions": [{
                "version": version,
                "buildVersion": version.rsplit(".", 1)[-1],
                "date": now,
                "localizedDescription": f"Build {version}",
                "downloadURL": f"{base}/Lumen.ipa",
                "size": size,
                "minOSVersion": "26.0",
            }],
            "appPermissions": {"entitlements": [], "privacy": {}},
        }],
        "news": [],
    }, indent=2))


if __name__ == "__main__":
    command, *args = sys.argv[1:]
    {"pick-simulator": pick_simulator, "screenshots": screenshots, "summary": summary, "source": source}[command](*args)
