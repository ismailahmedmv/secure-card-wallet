#!/usr/bin/env python3
"""Releases a build that testers already have to everyone. Used only by the Stores workflow, after the owner's yes.

  store-release.py            releases ANDROID_BUILD on Google Play and APPLE_BUILD on the App Store (an empty one is skipped)
  store-release.py test       tests the steps against stand-ins for both stores

It starts only if GitHub says that the repository's owner approved this very run. It never sends a new file: Google moves
the tested build from internal testing to everyone, and Apple gets the tested TestFlight build for review and releases it
once it is approved. A build that is already on its way is left alone, so it is safe to start again.
With PRACTICE=true it signs in to both stores and checks everything it can, but changes nothing.

Needs, from the "store-release" environment (see MAINTENANCE.md): PLAY_IDENTITY_PROVIDER, PLAY_SERVICE_ACCOUNT,
ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8. Also VERSION and WHATS_NEW.
"""
import base64
import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

# The Google sign-in is the same as for test uploads. Python doesn't look in this folder by itself (-I).
_spec = importlib.util.spec_from_file_location("play_upload", pathlib.Path(__file__).with_name("play-upload.py"))
play = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(play)

APPLE = "https://api.appstoreconnect.apple.com"
CAN_CHANGE = {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
WAS_LIVE = {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION"}


def owner_said_yes(approvals, owner):
    """True if the owner approved this run for the store-release environment. Without the required reviewer set in GitHub's
    settings there is no approval, and nothing is released."""
    return any(approval["state"] == "approved" and approval["user"]["login"] == owner
               and any(environment["name"] == "store-release" for environment in approval["environments"])
               for approval in approvals)


# ---------------------------------------------------------------- Google Play
def google(build, version, news, practice):
    call, token = play.call, play.sign_in()
    edit = f"{play.APP}/edits/{call('POST', f'{play.PLAY}{play.APP}/edits', token, {})['id']}"
    tracks = {track["track"]: [int(code) for release in track.get("releases", []) for code in release.get("versionCodes", [])]
              for track in call("GET", f"{play.PLAY}{edit}/tracks", token).get("tracks", [])}
    live = max(tracks.get("production", []), default=0)
    if build in tracks.get("production", []):
        return f"Google Play already has build {build} in production."
    if build < live:
        sys.exit(f"Google Play already has a newer build in production ({live}). Nothing was changed.")
    if not any(build in tracks.get(name, []) for name in play.INTERNAL):
        sys.exit(f"Build {build} isn't on internal testing, so it isn't the build that was tested. Nothing was changed.")
    language = call("GET", f"{play.PLAY}{edit}/details", token)["defaultLanguage"]
    call("PUT", f"{play.PLAY}{edit}/tracks/production", token, {"track": "production", "releases": [
        {"versionCodes": [str(build)], "status": "completed", "releaseNotes": [{"language": language, "text": news}]}]})
    if practice:
        # Google checks the whole change, and then it is thrown away.
        call("POST", f"{play.PLAY}{edit}:validate", token, b"")
        call("DELETE", f"{play.PLAY}{edit}", token)
        return f"Practice: Google Play would accept build {build} for everyone. Nothing was changed."
    # Without ERROR_IF_IN_REVIEW, Google would cancel a store review that is under way.
    call("POST", f"{play.PLAY}{edit}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW", token, b"")
    return f"Google Play has build {build} for everyone. It shows in the store after Google's review."


# ---------------------------------------------------------------- App Store
def signature(der):
    """The two 32-byte numbers that Apple wants, out of the form that openssl gives."""
    numbers, at = b"", 2
    for _ in range(2):
        length = der[at + 1]
        numbers += der[at + 2:at + 2 + length].lstrip(b"\0").rjust(32, b"\0")
        at += 2 + length
    return numbers


def apple_pass():
    """A pass for the App Store Connect API that lasts 15 minutes."""
    def part(data):
        return base64.urlsafe_b64encode(data).rstrip(b"=")

    now = int(time.time())
    text = b".".join(part(json.dumps(piece).encode()) for piece in (
        {"alg": "ES256", "kid": play.setting("ASC_KEY_ID"), "typ": "JWT"},
        {"iss": play.setting("ASC_ISSUER_ID"), "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}))
    with tempfile.TemporaryDirectory() as folder:   # only this user can open it
        key = pathlib.Path(folder, "key.p8")
        key.write_text(play.setting("ASC_KEY_P8") + "\n")
        signed = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(key)], input=text, capture_output=True)
    if signed.returncode:
        sys.exit("Couldn't sign with the Apple key. Check ASC_KEY_P8.")
    return (text + b"." + part(signature(signed.stdout))).decode()


def apple_call(token, method, path, body=None):
    answer = play.call(method, f"{APPLE}{path}", token, body)
    return answer.get("data")


def link(kind, identifier):
    return {"data": {"type": kind, "id": identifier}}


def apple(build, version, news, practice, call=None):
    if call is None:
        token = apple_pass()
        call = lambda *arguments: apple_call(token, *arguments)

    def change(kind, identifier, **attributes):
        call("PATCH", f"/v1/{kind}/{identifier}", {"data": {"type": kind, "id": identifier, "attributes": attributes}})

    def create(kind, relationships, **attributes):
        return call("POST", f"/v1/{kind}", {"data": {"type": kind, "attributes": attributes, "relationships": relationships}})

    app = call("GET", f"/v1/apps?filter[bundleId]={play.PACKAGE}")[0]["id"]
    builds = call("GET", f"/v1/builds?filter[app]={app}&filter[version]={build}&filter[preReleaseVersion.version]={version}")
    if not builds:
        sys.exit(f"TestFlight has no build {build} of {version}. Nothing was changed.")
    if builds[0]["attributes"]["processingState"] != "VALID":
        sys.exit(f"Apple hasn't finished processing build {build}, or refused it. Nothing was changed.")

    versions = call("GET", f"/v1/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=50")
    state = {item["id"]: item["attributes"]["appVersionState"] for item in versions}
    this = next((item["id"] for item in versions if item["attributes"]["versionString"] == version), None)
    if this and state[this] not in CAN_CHANGE:
        return f"The App Store already has {version} ({state[this].lower().replace('_', ' ')})."
    target = this or next((item for item in state if state[item] in CAN_CHANGE), None)
    under_way = [item for item in state if state[item] not in CAN_CHANGE | WAS_LIVE]
    if under_way:
        sys.exit("Another version is on its way to the App Store. Wait until it is out. Nothing was changed.")

    submissions = call("GET", f"/v1/reviewSubmissions?filter[app]={app}&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW,UNRESOLVED_ISSUES")
    if any(item["attributes"]["state"] == "UNRESOLVED_ISSUES" for item in submissions):
        sys.exit("App Review still has an open question about the last submission. Answer it in App Store Connect first. Nothing was changed.")
    if practice:
        return f"Practice: build {build} is ready for App Review as {version}. Nothing was changed."

    if target:
        change("appStoreVersions", target, versionString=version, releaseType="AFTER_APPROVAL")
    else:
        target = create("appStoreVersions", {"app": link("apps", app)}, platform="IOS", versionString=version, releaseType="AFTER_APPROVAL")["id"]
    call("PATCH", f"/v1/appStoreVersions/{target}/relationships/build", link("builds", builds[0]["id"]))
    if WAS_LIVE & set(state.values()):   # Apple doesn't take "What's New" for an app's first version
        for item in call("GET", f"/v1/appStoreVersions/{target}/appStoreVersionLocalizations"):
            change("appStoreVersionLocalizations", item["id"], whatsNew=news)

    submission = submissions[0]["id"] if submissions else create("reviewSubmissions", {"app": link("apps", app)}, platform="IOS")["id"]
    items = call("GET", f"/v1/reviewSubmissions/{submission}/items?include=appStoreVersion")
    inside = [((item.get("relationships", {}).get("appStoreVersion") or {}).get("data") or {}).get("id") for item in items]
    if any(item != target for item in inside):
        sys.exit("The open submission in App Store Connect holds something else. Remove it there first. Nothing was submitted.")
    if not inside:
        create("reviewSubmissionItems", {"reviewSubmission": link("reviewSubmissions", submission), "appStoreVersion": link("appStoreVersions", target)})
    change("reviewSubmissions", submission, submitted=True)
    return f"App Review has build {build} as {version}. Apple releases it to everyone when it is approved."


# ---------------------------------------------------------------- run
def main():
    owner, run = os.environ["GITHUB_REPOSITORY_OWNER"], f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
    answer = subprocess.run(["gh", "api", f"{run}/approvals"], capture_output=True, text=True)
    if answer.returncode or not owner_said_yes(json.loads(answer.stdout), owner):
        sys.exit("The owner hasn't approved this run, so nothing was released. The store-release environment must have the "
                 "owner as required reviewer (see MAINTENANCE.md).")
    version, news = os.environ["VERSION"], os.environ["WHATS_NEW"].strip()
    practice = os.environ["PRACTICE"] != "false"
    failed = False
    for release, build in ((google, os.environ["ANDROID_BUILD"]), (apple, os.environ["APPLE_BUILD"])):
        if not build:
            continue
        try:   # one store's trouble doesn't hold up the other
            message = release(int(build), version, news, practice)
        except SystemExit as problem:
            failed, message = True, f"**Not done:** {problem}"
        print(message)
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as file:
            file.write(f"- {message}\n")
    sys.exit(failed)


def test():
    def stopped(function, *arguments, **named):
        try:
            function(*arguments, **named)
        except SystemExit as problem:
            return str(problem)
        return ""

    yes = {"state": "approved", "user": {"login": "owner"}, "environments": [{"name": "store-release"}]}
    assert owner_said_yes([yes], "owner")
    for no in ([], [{**yes, "state": "rejected"}], [{**yes, "user": {"login": "x"}}], [{**yes, "environments": [{"name": "testflight"}]}]):
        assert not owner_said_yes(no, "owner")

    # Google
    play.sign_in = lambda: "pass"

    def google_run(build, production, internal, practice=False):
        calls = []

        def call(method, url, token=None, body=None, content_type=None):
            calls.append((method, url.split("/")[-1].split("?")[0], body))
            if url.endswith("/tracks"):
                return {"tracks": [{"track": "production", "releases": [{"versionCodes": [str(production)]}]},
                                   {"track": "qa", "releases": [{"versionCodes": [str(internal)]}]}]}
            return {"id": "1", "defaultLanguage": "en-US"}
        play.call = call
        problem = stopped(google, build, "1.2.0", "News", practice)
        return problem, calls

    problem, calls = google_run(500, 3, 500)
    assert not problem and calls[-1][:2] == ("POST", "1:commit") and calls[-2][2]["releases"][0]["versionCodes"] == ["500"]
    problem, calls = google_run(500, 3, 500, practice=True)
    assert not problem and [name for _, name, _ in calls][-2:] == ["1:validate", "1"] and calls[-1][0] == "DELETE"
    assert not any(name == "1:commit" for _, name, _ in calls)
    for build, production, internal in ((500, 3, 499), (500, 600, 500)):
        problem, calls = google_run(build, production, internal)
        assert "Nothing was changed" in problem and all(method != "PUT" for method, _, _ in calls)
    problem, calls = google_run(500, 500, 500)
    assert not problem and len(calls) == 2

    # Apple
    def apple_run(versions, submissions=(), items=(), practice=False, processing="VALID"):
        calls = []

        def call(method, path, body=None):
            calls.append((method, path.split("?")[0], body))
            if method != "GET":
                return {"id": "new"}
            if path.startswith("/v1/apps?"):
                return [{"id": "app"}]
            if path.startswith("/v1/builds"):
                return [{"id": "build", "attributes": {"processingState": processing}}]
            if "/appStoreVersions?" in path:
                return [{"id": name, "attributes": {"versionString": name, "appVersionState": state}} for name, state in versions.items()]
            if path.startswith("/v1/reviewSubmissions?"):
                return [{"id": "open", "attributes": {"state": state}} for state in submissions]
            if "/items" in path:
                return [{"relationships": {"appStoreVersion": {"data": {"id": item}}}} for item in items]
            return [{"id": "english"}]
        problem = stopped(apple, 500, "1.2.0", "News", practice, call=call)
        return problem, [(method, path) for method, path, _ in calls if method != "GET"]

    whole = [("POST", "/v1/appStoreVersions"), ("PATCH", "/v1/appStoreVersions/new/relationships/build"),
             ("PATCH", "/v1/appStoreVersionLocalizations/english"), ("POST", "/v1/reviewSubmissions"),
             ("POST", "/v1/reviewSubmissionItems"), ("PATCH", "/v1/reviewSubmissions/new")]
    assert apple_run({"1.1.0": "READY_FOR_DISTRIBUTION"}) == ("", whole)
    # Started again after the last step failed: nothing twice.
    assert apple_run({"1.1.0": "READY_FOR_DISTRIBUTION", "1.2.0": "READY_FOR_REVIEW"}, ["READY_FOR_REVIEW"], ["1.2.0"])[1] == [
        ("PATCH", "/v1/appStoreVersions/1.2.0"), ("PATCH", "/v1/appStoreVersions/1.2.0/relationships/build"),
        ("PATCH", "/v1/appStoreVersionLocalizations/english"), ("PATCH", "/v1/reviewSubmissions/open")]
    assert apple_run({"1.2.0": "WAITING_FOR_REVIEW"}) == ("", [])
    first = apple_run({"1.0": "PREPARE_FOR_SUBMISSION"})
    assert not first[0] and not any("Localizations" in path for _, path in first[1])
    for versions, more in (({"1.0": "REJECTED"}, {"submissions": ["UNRESOLVED_ISSUES"]}), ({"1.1.5": "IN_REVIEW"}, {}),
                           ({}, {"processing": "PROCESSING"})):
        problem, changes = apple_run(versions, **more)
        assert "Nothing was changed" in problem and changes == []
    assert apple_run({"1.1.0": "READY_FOR_DISTRIBUTION"}, practice=True) == ("", [])
    assert "Nothing was submitted" in apple_run({"1.2.0": "REJECTED"}, ["READY_FOR_REVIEW"], ["other"])[0]

    # Apple's pass, checked with openssl like Apple would check it
    def ssl(*arguments, **named):
        return subprocess.run(["openssl", *arguments], capture_output=True, check=True, **named).stdout

    with tempfile.TemporaryDirectory() as folder:
        key = pathlib.Path(folder, "key")
        key.write_bytes(ssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256"))
        public = pathlib.Path(folder, "public")
        public.write_bytes(ssl("pkey", "-in", str(key), "-pubout"))
        os.environ.update(ASC_KEY_ID="ID", ASC_ISSUER_ID="ISSUER", ASC_KEY_P8=key.read_text())
        for _ in range(40):   # short numbers come up now and then
            text, _, raw = apple_pass().rpartition(".")
            both = base64.urlsafe_b64decode(raw + "==")
            assert len(both) == 64
            der = b""
            for number in (both[:32], both[32:]):
                number = number.lstrip(b"\0")
                number = b"\0" + number if number[0] > 127 else number
                der += bytes([2, len(number)]) + number
            check = pathlib.Path(folder, "signature")
            check.write_bytes(bytes([48, len(der)]) + der)
            ssl("dgst", "-sha256", "-verify", str(public), "-signature", str(check), input=text.encode())
    print("The store steps work.")


if __name__ == "__main__":
    test() if sys.argv[1:] == ["test"] else main()
