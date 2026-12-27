#!/usr/bin/env python3
"""Looks for known security holes in the libraries that ship inside the apps.

Asks Gradle (Android, Windows) and Swift (iPhone, iPad, Mac) for the exact versions the release apps use, including the
libraries that other libraries bring in, then asks the free OSV database (osv.dev, no account or key) about each one.
Build tools and test libraries are left out, because they aren't in the apps.

Holes listed in library-scan-baseline.txt are known and don't fail the scan. Anything else does, and so does any
version or answer that can't be read, so that a broken scan never looks like a clean one.

Run:  scripts/check.sh libraries   (needs JDK 17 and 21, the Android SDK and Swift)
      python3 scripts/library-scan.py test   (checks the parsing; needs nothing)
"""
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
BASELINE = ROOT / "scripts" / "library-scan-baseline.txt"
API = "https://api.osv.dev/v1/querybatch"
# Old versions with a published hole. If the database doesn't report them, the scan isn't working.
KNOWN_BAD = [("Maven", "org.json:json", "20230227"), ("SwiftURL", "github.com/apple/swift-nio-http2", "1.19.1")]


def run(*command, cwd):
    result = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE)
    if result.returncode:
        sys.exit(f"{' '.join(command)} failed:\n{result.stdout[-3000:]}")
    return result.stdout


def parse_gradle(text):
    """Reads the output of `gradle dependencies`: "+--- group:name:asked -> used (*)"."""
    found = set()
    for line in text.splitlines():
        entry = re.match(r"[| ]*[+\\]--- (.+)", line)
        if not entry or entry[1].startswith("project "):
            continue
        entry = entry[1]
        if entry.endswith(" FAILED"):
            sys.exit(f"Gradle couldn't find {entry}")
        if entry.endswith(" (c)"):   # a version rule, not a library
            continue
        asked, _, used = re.sub(r" \([*n]\)$", "", entry).partition(" -> ")
        parts = asked.split(":")
        if used.count(":") == 2:   # replaced by another library
            parts = used.split(":")
        elif used:
            parts = [*parts[:2], used]
        if len(parts) != 3 or not re.fullmatch(r"[\w.+-]+", parts[2]):
            sys.exit(f"Can't read this Gradle line: {line}")
        found.add(("Maven", f"{parts[0]}:{parts[1]}", parts[2]))
    return found


def gradle(folder, task, configuration):
    return parse_gradle(run("./gradlew", "--no-daemon", "-q", "--console=plain", task, "--configuration", configuration, cwd=ROOT / folder))


def parse_packages(text):
    """The Swift packages in project.yml: name -> (url, version)."""
    section = re.search(r"^packages:\n((?:[ #].*\n|\n)+)", text, re.M)
    names = re.findall(r"^  (\w+):", section[1], re.M) if section else []
    found = dict((n, (u, v)) for n, u, v in re.findall(
        r"^  (\w+):\n(?:    #.*\n)*    url: (\S+)\n(?:    #.*\n)*    exactVersion: ([\d.]+)$", section[1] if section else "", re.M))
    if not names or set(names) != set(found):
        sys.exit("Can't read the packages in iOS/project.yml. Each needs a url, then an exactVersion.")
    return found


def swift_name(url):
    return re.sub(r"^https://|\.git$", "", url).lower()


def swift():
    packages = parse_packages((ROOT / "iOS" / "project.yml").read_text())
    found = {("SwiftURL", swift_name(url), version) for url, version in packages.values()}
    saved = ROOT / "iOS" / "Package.resolved"
    if saved.exists():
        resolved = saved.read_text()
    else:
        with tempfile.TemporaryDirectory() as folder:
            (pathlib.Path(folder) / "Sources" / "Scan").mkdir(parents=True)
            (pathlib.Path(folder) / "Sources" / "Scan" / "Scan.swift").touch()
            # Sentry brings in no other packages, and Swift would download about 1 GB of it just to look.
            looked_up = {name: package for name, package in packages.items() if name != "Sentry"}
            urls = ",\n".join(f'.package(url: "{url}", exact: "{version}")' for url, version in looked_up.values())
            # The product has the same name as the package. Naming it makes Swift look up what it needs in turn.
            uses = ",\n".join(f'.product(name: "{name}", package: "{url.rsplit("/", 1)[1]}")' for name, (url, _) in looked_up.items())
            (pathlib.Path(folder) / "Package.swift").write_text(
                "// swift-tools-version:5.9\nimport PackageDescription\n"
                f'let package = Package(name: "Scan", dependencies: [{urls}], targets: [.target(name: "Scan", dependencies: [{uses}])])\n')
            run("swift", "package", "resolve", cwd=folder)
            resolved = (pathlib.Path(folder) / "Package.resolved").read_text()
    for pin in json.loads(resolved)["pins"]:
        if "version" not in pin["state"]:
            sys.exit(f"{pin['location']} has no version number, so it can't be looked up.")
        found.add(("SwiftURL", swift_name(pin["location"]), pin["state"]["version"]))
    return found


def ask(queries):
    request = urllib.request.Request(API, data=json.dumps({"queries": queries}).encode(), headers={"Content-Type": "application/json"})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                results = json.load(response)["results"]
            if len(results) != len(queries):
                sys.exit("The OSV database gave an incomplete answer.")
            return results
        except (urllib.error.URLError, TimeoutError) as error:
            if attempt == 3:
                sys.exit(f"Couldn't reach the OSV database: {error}")
            time.sleep(5 * 2 ** attempt)


def holes(libraries):
    """Every known hole as (library, id)."""
    found = set()
    queries = [{"package": {"ecosystem": e, "name": n}, "version": v} for e, n, v in libraries]
    waiting = [(library, query) for library, query in zip(libraries, queries)]
    while waiting:
        batch, waiting = waiting[:500], waiting[500:]
        for (library, query), result in zip(batch, ask([q for _, q in batch])):
            found.update((library, hole["id"]) for hole in result.get("vulns", []))
            if result.get("next_page_token"):
                waiting.append((library, {**query, "page_token": result["next_page_token"]}))
    return found


def parse_baseline(text):
    """Lines of "library id reason"."""
    known = set()
    for line in text.splitlines():
        if line.strip() and not line.startswith("#"):
            parts = line.split(None, 2)
            if len(parts) < 3:
                sys.exit(f"This baseline line needs a library, an id and a reason: {line}")
            known.add((parts[0], parts[1]))
    return known


def main():
    apps = {
        "Android": gradle("Android", ":app:dependencies", "releaseRuntimeClasspath"),
        "Windows": gradle("Windows", "dependencies", "runtimeClasspath"),
        "iPhone, iPad and Mac": swift(),
    }
    for app, found in apps.items():
        print(f"{app}: {len(found)} libraries")
        if not found:
            sys.exit(f"Found no libraries for {app}, so the scan isn't working.")
    libraries = sorted(set().union(*apps.values()))

    if {library for library, _ in holes(KNOWN_BAD)} != set(KNOWN_BAD):
        sys.exit("The OSV database didn't report a hole that is known to exist, so the scan isn't working.")

    found = holes(libraries)
    known = parse_baseline(BASELINE.read_text())
    new = sorted((library, hole) for library, hole in found if (library[1], hole) not in known)
    for name, hole in sorted(known - {(library[1], hole) for library, hole in found}):
        print(f"No longer found, so its baseline line can go: {name} {hole}")
    print(f"Known holes: {len(found)}, of which in the baseline: {len(found) - len(new)}")
    for (_, name, version), hole in new:
        used_by = ", ".join(app for app, used in apps.items() if any(u[1:] == (name, version) for u in used))
        print(f"NEW: {name} {version} ({used_by}): https://osv.dev/vulnerability/{hole}")
    if new:
        sys.exit('What to do: RELEASE-CHECKS.md, "When a scan fails".')


def test():
    assert parse_gradle("""
releaseRuntimeClasspath - Runtime classpath of 'release'.
+--- androidx.activity:activity-compose:1.10.1
|    +--- androidx.core:core:1.0.0 -> 1.16.0 (*)
|    \\--- a.b:strict:{strictly 1.2} -> 1.2 (c)
+--- androidx.compose:compose-bom:2025.06.00
|    \\--- old:name:1.0 -> new:name:2.0
+--- androidx.compose.ui:ui -> 1.8.2
+--- project :shared
\\--- x.y:z:3.0-beta+1 (*)
""") == {("Maven", n, v) for n, v in [("androidx.activity:activity-compose", "1.10.1"), ("androidx.core:core", "1.16.0"),
                                      ("androidx.compose:compose-bom", "2025.06.00"), ("new:name", "2.0"),
                                      ("androidx.compose.ui:ui", "1.8.2"), ("x.y:z", "3.0-beta+1")]}
    for broken in ("+--- a:b:1.0 FAILED", "+--- a:b:[1,2)"):
        try:
            parse_gradle(broken)
        except SystemExit:
            continue
        raise AssertionError(broken)
    assert set(parse_packages((ROOT / "iOS" / "project.yml").read_text())) == {"GoogleSignIn", "Sentry"}
    assert swift_name("https://github.com/Google/GoogleSignIn-iOS.git") == "github.com/google/googlesignin-ios"
    assert parse_baseline("# note\n\na:b GHSA-1 not used\n") == {("a:b", "GHSA-1")}
    parse_baseline(BASELINE.read_text())
    print("Library scan parsing works.")


if __name__ == "__main__":
    test() if sys.argv[1:] == ["test"] else main()
