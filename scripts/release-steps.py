#!/usr/bin/env python3
"""Decides what a release run does, and keeps the record of releases as tags. Used by the Release and Stores workflows.

  release-steps.py plan   what to build and upload for VERSION, leaving out what testers already have
  release-steps.py number keeps BUILD_NUMBER of VERSION for this commit, just before its first upload
  release-steps.py mark   tags what reached testers and which full tests passed (never moves a tag). With FULL_TEST=true
                          it also starts the full test of what just reached testers
  release-steps.py check  is everything done that has to be done before the stores? If so, tags it as ready
  release-steps.py send   which builds the owner's yes would release, for the store step
  release-steps.py live   tags a ready version as released, once people can get it
  release-steps.py test   tests the rules above, without a network

People see 1.2.0 (1), then 1.2.0 (2), and 1.3.0 starts at (1) again. A commit has the same number on every platform.
Google Play also needs a number that never goes down, not even for a new version. Only the store sees that one.

The tags, for example for 1.2.0:
  build-1.2.0-1                  this commit is 1.2.0 (1). No other commit can get that number
  test-apple-1.2.0-1             1.2.0 (1) went to our own testers (Windows: the signed copy was made)
  test-android-1.2.0-38000       the same for Android, with Google Play's number
  full-test-android-<commit>     the full test passed for this commit
  ready-android-1.2.0-38000      this build passed everything in RELEASE-CHECKS.md that comes before the owner's yes
  android-1.2.0                  released. The next security review starts here

It can't upload or publish anything. All values come in as environment variables, never as text inside a command.
"""
import datetime
import json
import os
import re
import subprocess
import sys

PLATFORMS = ("android", "apple", "windows")
FULL = {"android": ("screens", "android"), "apple": ("apple",), "windows": ("screens",)}   # parts of full-test.yml
START = datetime.datetime(2026, 12, 1, tzinfo=datetime.timezone.utc)


def version_code(now=None):
    """Google Play's number: minutes since 1 December 2026, so higher than every earlier one, whichever computer makes it."""
    now = now or datetime.datetime.now(datetime.timezone.utc)
    return int((now - START).total_seconds() // 60)


def numbers(version):
    if not re.fullmatch(r"[1-9]\d{0,2}(\.(0|[1-9]\d{0,2})){2}", version):
        sys.exit(f"'{version}' isn't a version. Use three numbers, for example 1.2.0.")
    return tuple(int(part) for part in version.split("."))


def chosen(platforms):
    if platforms == "all":
        return list(PLATFORMS)
    if platforms not in PLATFORMS:
        sys.exit(f"Unknown platform '{platforms}'.")
    return [platforms]


def last_live(tags, platform):
    """The newest released version of a platform, or None."""
    found = [match[1] for tag in tags if (match := re.fullmatch(rf"{platform}-(\d+\.\d+\.\d+)", tag))]
    return max(found, key=numbers, default=None)


def newest_build(tags, kind, platform, version):
    """(build number, commit) of the newest test- or ready- tag of this version, or None."""
    pattern = rf"{kind}-{platform}-{re.escape(version)}-(\d+)"
    return max(((int(match[1]), sha) for tag, sha in tags.items() if (match := re.fullmatch(pattern, tag))), default=None)


def build_number(tags, version, sha):
    """The number people see: 1 for the first build of a version, then 2, 3. Trying the same commit again keeps its number."""
    found = [(int(match[1]), tagged) for tag, tagged in tags.items()
             if (match := re.fullmatch(rf"(?:build|test-apple|test-windows)-{re.escape(version)}-(\d+)", tag))]
    highest = max((number for number, _ in found), default=0)
    return highest if (highest, sha) in found else highest + 1


def full_tag(platform, sha):
    return f"full-test-{platform}-{sha[:12]}"


def plan(tags, version, platforms, sha, dry_run, on_main):
    """What to build, which parts of the full test to run, and what to tell the person."""
    if not on_main and not dry_run:
        sys.exit("Only main can be released. Start it from main, or as a dry run.")
    build, parts, notes = [], set(), []
    for platform in chosen(platforms):
        live = last_live(tags, platform)
        if live and numbers(version) <= numbers(live):
            sys.exit(f"{platform} {live} is already released, so {version} is too low. Nothing was started.")
        if platform == "apple" and numbers(version) <= (1, 1, 0):
            sys.exit("TestFlight has 1.1.0 with much higher build numbers, so Apple would refuse this. Use a higher version.")
        had = newest_build(tags, "test", platform, version)
        if had and had[1] == sha and not dry_run:
            notes.append(f"{platform}: testers already have this ({version}, build {had[0]}), so it isn't sent again")
        else:
            build.append(platform)
        if full_tag(platform, sha) in tags:
            notes.append(f"{platform}: the full test already passed for this commit")
        elif not dry_run:
            parts.update(FULL[platform])
    return build, sorted(parts), notes


def passed_platforms(platforms, results):
    """The platforms whose every part of the full test passed in this run."""
    return [platform for platform in platforms if all(results.get(part) == "success" for part in FULL[platform])]


def missing(tags, platform, version, scans_passed, review, reviewed):
    """(build, commit, what is still missing) before this version may go to people outside the team."""
    build = newest_build(tags, "test", platform, version)
    if not build:
        return None, None, [f"No build of {version} has reached our testers. Run the Release workflow first."]
    number, sha = build
    problems = []
    live = last_live(tags, platform)
    if live and numbers(version) <= numbers(live):
        problems.append(f"{live} is already released.")
    if not scans_passed(sha):
        problems.append("The security scans haven't passed for this commit.")
    if full_tag(platform, sha) not in tags:
        problems.append("The full test hasn't passed for this commit.")
    if review not in ("Pass", "Pass with notes"):
        problems.append(f"The independent security review says '{review}'. It must say Pass or Pass with notes.")
    if not re.fullmatch(r"[0-9a-f]{7,40}", reviewed) or not sha.startswith(reviewed):
        problems.append(f"The security review must be of the commit in this build, {sha[:12]}.")
    return number, sha, problems


# ---------------------------------------------------------------- GitHub
def gh(*arguments):
    return subprocess.run(["gh", "api", *arguments], capture_output=True, text=True)


def repo():
    return os.environ["GITHUB_REPOSITORY"]


def read_tags():
    """Every tag with its commit, straight from GitHub, so that a run started again sees what the first try tagged."""
    tags = {}
    # The API gives one page at a time. Tags never go away, so read until a page is short.
    for page in range(1, 100):
        answer = gh(f"repos/{repo()}/tags?per_page=100&page={page}")
        if answer.returncode:
            sys.exit(f"Couldn't read the tags. Nothing was started. {answer.stderr.strip()}")
        found = json.loads(answer.stdout)
        tags.update({tag["name"]: tag["commit"]["sha"] for tag in found})
        if len(found) < 100:
            return tags
    sys.exit("Too many tags to read.")


def add_tag(tags, name, sha):
    """True if the tag is new. Stops if it marks another commit."""
    if tags.get(name) == sha:
        say(f"- `{name}` was already there")
        return False
    if name in tags:
        sys.exit(f"{name} already marks another commit. Tags are never moved.")
    answer = gh("-X", "POST", f"repos/{repo()}/git/refs", "-f", f"ref=refs/tags/{name}", "-f", f"sha={sha}")
    if answer.returncode and read_tags().get(name) == sha:   # another job of this run was just before
        say(f"- `{name}` was already there")
        return False
    if answer.returncode:
        sys.exit(f"Couldn't add the tag {name}. Choose 'Re-run failed jobs' to try again. {answer.stderr.strip()}")
    say(f"- Tagged `{name}`")
    return True


def start_full_test(tag, platforms):
    """A run of its own, on the tag. It takes hours, so it mustn't hold up the next build for testers."""
    answer = gh("-X", "POST", f"repos/{repo()}/actions/workflows/release-test.yml/dispatches",
                "-f", f"ref={tag}", "-f", f"inputs[platforms]={platforms}")
    if answer.returncode:
        sys.exit(f"Couldn't start the full test. Run: scripts/release.sh full-test {tag} '{platforms}'. {answer.stderr.strip()}")
    say(f"- Started the full test for: {platforms}")


def scans_passed(sha):
    answer = gh(f"repos/{repo()}/actions/workflows/security.yml/runs?head_sha={sha}&branch=main&per_page=1")
    if answer.returncode:
        sys.exit(f"Couldn't read the security scans. {answer.stderr.strip()}")
    runs = json.loads(answer.stdout)["workflow_runs"]
    return bool(runs) and runs[0]["conclusion"] == "success"


def say(text):
    """To the log, and to the page of the run."""
    print(text)
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a", encoding="utf-8") as file:
            file.write(text + "\n")


def output(**values):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as file:
        for name, value in values.items():
            file.write(f"{name}={value}\n")


# ---------------------------------------------------------------- commands
def run_plan():
    env, tags = os.environ, read_tags()
    version, sha, dry_run = env["VERSION"], env["GITHUB_SHA"], env["DRY_RUN"] == "true"
    numbers(version)
    build, parts, notes = plan(tags, version, env["PLATFORMS"], sha, dry_run, env["GITHUB_REF"] == "refs/heads/main")
    number, code = build_number(tags, version, sha), version_code()
    say(f"## {'Dry run of ' if dry_run else ''}Secure Card Wallet {version} ({number})\n")
    say(f"- Commit: `{sha}`")
    say(f"- Build{'' if dry_run else ' and send to our testers'}: {', '.join(build) or 'nothing'}")
    if not dry_run:
        say(f"- Parts of the full test that haven't passed for this commit: {', '.join(parts) or 'none'}")
    if "android" in build:
        say(f"- Google Play's own number for it: {code}")
    for note in notes:
        say(f"- {note}")
    say("\nNothing is uploaded or tagged." if dry_run else
        "\nThis run can't reach the stores. If a part fails, choose **Re-run failed jobs**: what is done isn't done again.")
    output(build_number=number, version_code=code, build=json.dumps(build), full=json.dumps(parts), dry_run=str(dry_run).lower())


def run_number():
    version, number = os.environ["VERSION"], int(os.environ["BUILD_NUMBER"])
    numbers(version)
    add_tag(read_tags(), f"build-{version}-{number}", os.environ["GITHUB_SHA"])


def run_mark():
    env, tags = os.environ, read_tags()
    sha, platforms = env["GITHUB_SHA"], chosen(env["PLATFORMS"])
    if "FULL_RESULTS" in env:
        passed = passed_platforms(platforms, json.loads(env["FULL_RESULTS"]))
        say(f"## The full test passed for: {', '.join(passed) or 'nothing'}\n")
        for platform in passed:
            add_tag(tags, full_tag(platform, sha), sha)
        return
    version = env["VERSION"]
    numbers(version)

    def tag(platform):
        return f"test-{platform}-{version}-{int(env['VERSION_CODE' if platform == 'android' else 'BUILD_NUMBER'])}"

    say(f"## Done for {version} ({int(env['BUILD_NUMBER'])})\n")
    new = [platform for platform in json.loads(env.get("SENT", "[]"))
           if platform in platforms and add_tag(tags, tag(platform), sha)]
    # Only for new tags, so that a job started again doesn't start the same hours of tests twice.
    if new and env.get("FULL_TEST") == "true":
        start_full_test(tag(new[0]), " ".join(new))
    say("\nNext, before the stores:")
    for platform in platforms:
        start = last_live(tags, platform)
        say(f"- {platform}: the full test, and an independent security review "
            + (f"from `{platform}-{start}` to `{sha[:12]}`" if start else f"of all the code at `{sha[:12]}`")
            + " (docs/SECURITY-REVIEW.md), then the Stores workflow")


def run_check():
    env, tags = os.environ, read_tags()
    version = env["VERSION"]
    numbers(version)
    ready, blocked = [], False
    say(f"## Is {version} ready for the stores?\n")
    for platform in chosen(env["PLATFORMS"]):
        number, sha, problems = missing(tags, platform, version, scans_passed, env["REVIEW"], env["REVIEWED_COMMIT"].strip().lower())
        say(f"- **{platform}**: " + (" ".join(problems) if problems else f"ready, build {number}, commit `{sha[:12]}`"))
        blocked = blocked or bool(problems)
        if not problems:
            ready.append((f"ready-{platform}-{version}-{number}", sha))
    if blocked:
        sys.exit("Not ready. Nothing was tagged.")
    for name, sha in ready:
        add_tag(tags, name, sha)
    say("\nNext: write down the reasons to stop (docs/AFTER-RELEASE.md), then run Stores again with \"Release to everyone\". It waits for the owner's yes.")


def to_send(tags, platforms, version, practice):
    """The builds for the store step: ready ones, or for a practice run the ones that testers have."""
    builds = {}
    for platform in chosen(platforms):
        if platform == "windows":   # there is no store for it yet
            continue
        live = last_live(tags, platform)
        if live and numbers(version) <= numbers(live):
            sys.exit(f"{platform} {live} is already released. Nothing was started.")
        build = newest_build(tags, "test" if practice else "ready", platform, version)
        if not build:
            sys.exit(f"{platform} {version} " + ("isn't with our testers yet." if practice else "hasn't passed the check before the stores.")
                     + " Nothing was started.")
        builds[platform] = build
    if not builds:
        sys.exit("Windows has no store step. Nothing was started.")
    return builds


def run_send():
    env, practice, news = os.environ, os.environ["PRACTICE"] != "false", os.environ["WHATS_NEW"].strip()
    version = env["VERSION"]
    numbers(version)
    if not 1 <= len(news) <= 500:
        sys.exit("Fill in what's new, in at most 500 characters. People read it in the stores.")
    builds = to_send(read_tags(), env["PLATFORMS"], version, practice)
    say(f"## {'Practice: ' if practice else ''}Secure Card Wallet {version} for everyone\n")
    for platform, (number, sha) in builds.items():
        say(f"- {'Google Play' if platform == 'android' else 'App Store'}: build {number}, commit `{sha[:12]}`")
    say("\nA yes to this run changes nothing in the stores.\n" if practice else
        "\n**A yes to this run releases these builds to the public.** Without it, nothing happens.\n")
    output(android=builds.get("android", ("",))[0], apple=builds.get("apple", ("",))[0])


def run_live():
    env, tags = os.environ, read_tags()
    version = env["VERSION"]
    numbers(version)
    found = {platform: newest_build(tags, "ready", platform, version) for platform in chosen(env["PLATFORMS"])}
    for platform, build in found.items():
        if not build:
            sys.exit(f"{platform} {version} never passed the check before the stores. Nothing was tagged.")
    say(f"## {version} is released\n")
    for platform, (_, sha) in found.items():
        add_tag(tags, f"{platform}-{version}", sha)
    say("\nNow the checks at 30 minutes and 24 hours: docs/AFTER-RELEASE.md. "
        "Also put the released commit in OLD_ANDROID, OLD_IOS or OLD_WINDOWS in scripts/full-test.sh.")


def test():
    a, b = "a" * 40, "b" * 40
    released = {"android-1.1.0": a}

    def refused(function, *arguments):
        try:
            function(*arguments)
        except SystemExit:
            return True
        return False

    for wrong in ("1.2", "v1.2.0", "0.1.0", "1.02.0", "1.2.0; ls", "1.2.0\n", ""):
        assert refused(numbers, wrong), wrong
    assert last_live({"android-1.9.0": a, "android-1.10.0": a, "test-android-2.0.0-5": a, "apple-3.0.0": a}, "android") == "1.10.0"
    assert version_code(START + datetime.timedelta(days=1)) == 1440
    assert version_code(datetime.datetime(2100, 1, 1, tzinfo=datetime.timezone.utc)) < 2_100_000_000   # Google Play's limit

    # The number people see starts at 1 for each version. Google Play's numbers and other versions don't count.
    assert build_number({}, "1.2.0", a) == 1
    used = {"build-1.2.0-1": a, "test-android-1.2.0-41000": a, "build-1.2.0-9": a, "test-apple-1.2.0-10": b, "build-1x2.0-50": a}
    assert build_number(used, "1.2.0", b) == 10    # the same commit again keeps its number
    assert build_number(used, "1.2.0", a) == 11    # 9 is its own too, but testers already have a higher one
    assert build_number(used, "1.2.1", a) == build_number(used, "1.3.0", b) == 1
    assert build_number({"test-windows-1.2.0-1": a}, "1.2.0", b) == 2
    assert refused(add_tag, used, "build-1.2.0-1", b)   # a number never moves to another commit
    assert refused(plan, {}, "1.1.0", "apple", b, False, True)

    # A new version builds everything. The same or a lower one than people have is refused, and so is another branch.
    assert plan(released, "1.2.0", "all", b, False, True) == (list(PLATFORMS), ["android", "apple", "screens"], [])
    assert refused(plan, released, "1.1.0", "android", b, False, True)
    assert refused(plan, released, "1.2.0", "all", b, False, False)
    assert plan(released, "1.2.0", "all", b, True, False)[:2] == (list(PLATFORMS), [])
    # Started again: only what is missing. A new commit is built again, with a new number.
    sent = {**released, "test-android-1.2.0-500": b, full_tag("windows", b): b}
    assert plan(sent, "1.2.0", "all", b, False, True)[0] == ["apple", "windows"]
    assert plan(sent, "1.2.0", "android", a, False, True)[0] == ["android"]
    assert plan(sent, "1.2.0", "windows", b, False, True)[1] == []

    assert passed_platforms(PLATFORMS, {"screens": "success", "android": "failure", "apple": "skipped"}) == ["windows"]

    # Before the stores, each missing thing stops it.
    good = {**sent, full_tag("android", b): b}
    yes, no = lambda _: True, lambda _: False
    assert missing(good, "android", "1.2.0", yes, "Pass", "b" * 12) == (500, b, [])
    assert missing(good, "android", "1.2.0", no, "Pass", "b" * 12)[2]
    assert missing(sent, "android", "1.2.0", yes, "Pass", "b" * 12)[2]
    for answer in ("Block", "Not done yet", ""):
        assert missing(good, "android", "1.2.0", yes, answer, "b" * 12)[2]
    for commit in ("a" * 12, "", "bbb"):
        assert missing(good, "android", "1.2.0", yes, "Pass", commit)[2]
    assert missing(good, "apple", "1.2.0", yes, "Pass", "b" * 12)[2]
    # A newer build of the same version needs its own tests and review.
    assert missing({**good, "test-android-1.2.0-501": a}, "android", "1.2.0", yes, "Pass", "b" * 12)[2]

    # The store step takes only ready builds. A practice run takes what testers have.
    assert to_send(good, "android", "1.2.0", True) == {"android": (500, b)}
    assert refused(to_send, good, "android", "1.2.0", False)
    ready = {**good, "ready-android-1.2.0-500": b}
    assert to_send(ready, "android", "1.2.0", False) == {"android": (500, b)}
    assert refused(to_send, ready, "all", "1.2.0", False) and refused(to_send, ready, "windows", "1.2.0", False)
    assert refused(to_send, {**ready, "android-1.2.0": b}, "android", "1.2.0", False)
    print("The release rules work.")


if __name__ == "__main__":
    commands = {"plan": run_plan, "number": run_number, "mark": run_mark, "check": run_check, "send": run_send, "live": run_live, "test": test,
                "version-code": lambda: print(version_code())}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    commands[sys.argv[1]]()
