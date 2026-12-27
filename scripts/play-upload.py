#!/usr/bin/env python3
"""Uploads a signed Android bundle to Google Play's internal testing track. Used by the Google Play testing workflow.

It signs in without a stored key: GitHub vouches for the run, and Google swaps that for a pass that lasts 10 minutes.
Google Play changes only at the last step (commit), so a failure before it leaves everything as it was.

Needs, from the "play-testing" environment (see MAINTENANCE.md):
  PLAY_IDENTITY_PROVIDER  projects/NUMBER/locations/global/workloadIdentityPools/POOL/providers/PROVIDER
  PLAY_SERVICE_ACCOUNT    the email address of the Google service account

From the Release workflow: BUILD_NUMBER (if internal testing already has it, there is nothing to do) and DRY_RUN ("true"
signs in and looks, but sends nothing).
"""
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

PACKAGE = "com.picad.securecardwallet"
INTERNAL = ("qa", "internal")   # Google's documentation says "qa"; some tools use "internal". Never add another track here.
PLAY = "https://androidpublisher.googleapis.com"
APP = f"/androidpublisher/v3/applications/{PACKAGE}"


def call(method, url, token=None, body=None, content_type="application/json"):
    data = json.dumps(body).encode() if isinstance(body, dict) else body
    headers = {"Content-Type": content_type}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=300) as response:
            return json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        text = error.read().decode(errors="replace")
        sys.exit(f"{urllib.parse.urlsplit(url).netloc} answered {error.code}. The upload wasn't finished.\n{text}")


def setting(name):
    value = os.environ.get(name, "").strip()
    if not value:
        sys.exit(f"{name} is empty. Add it to this workflow's environment on GitHub (see MAINTENANCE.md).")
    return value


def sign_in():
    provider, account = setting("PLAY_IDENTITY_PROVIDER"), setting("PLAY_SERVICE_ACCOUNT")
    audience = urllib.parse.quote(f"https://iam.googleapis.com/{provider}", safe="")
    github = call("GET", f"{os.environ['ACTIONS_ID_TOKEN_REQUEST_URL']}&audience={audience}",
                  os.environ["ACTIONS_ID_TOKEN_REQUEST_TOKEN"])
    google = call("POST", "https://sts.googleapis.com/v1/token", body={
        "audience": f"//iam.googleapis.com/{provider}",
        "grantType": "urn:ietf:params:oauth:grant-type:token-exchange",
        "requestedTokenType": "urn:ietf:params:oauth:token-type:access_token",
        "scope": "https://www.googleapis.com/auth/cloud-platform",
        "subjectTokenType": "urn:ietf:params:oauth:token-type:jwt",
        "subjectToken": github["value"],
    })
    play = call("POST", f"https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/{account}:generateAccessToken",
                google["access_token"], {"scope": ["https://www.googleapis.com/auth/androidpublisher"], "lifetime": "600s"})
    return play["accessToken"]


def done(message):
    print(message)
    if path := os.environ.get("GITHUB_OUTPUT"):
        with open(path, "a", encoding="utf-8") as file:
            file.write("uploaded=true\n")


def main(bundle):
    with open(bundle, "rb") as file:
        content = file.read()
    token = sign_in()
    edit = f"{APP}/edits/{call('POST', f'{PLAY}{APP}/edits', token, {})['id']}"

    tracks = call("GET", f"{PLAY}{edit}/tracks", token).get("tracks", [])
    in_use = {track["track"]: [int(code) for release in track.get("releases", []) for code in release.get("versionCodes", [])]
              for track in tracks}
    highest = max((code for codes in in_use.values() for code in codes), default=0)
    print(f"Highest version code on any track now: {highest}")
    internal = next((track["track"] for track in tracks if track["track"] in INTERNAL), None)
    if not internal:
        sys.exit("Google Play lists no internal testing track. Nothing was changed.")
    # Every release run has its own build number, so the same number is the same build, sent by an earlier try.
    wanted = int(os.environ.get("BUILD_NUMBER") or 0)
    if wanted in in_use[internal]:
        return done(f"Internal testing already has build {wanted}.")
    if wanted and wanted <= highest:
        sys.exit(f"This build is {wanted}, which isn't higher than {highest}. Nothing was changed.")
    if os.environ.get("DRY_RUN") == "true":
        call("DELETE", f"{PLAY}{edit}", token)
        return print("Dry run: signed in to Google Play. Nothing was uploaded.")

    code = call("POST", f"{PLAY}/upload{edit}/bundles?uploadType=media", token, content, "application/octet-stream")["versionCode"]
    if code <= highest:
        sys.exit(f"This build is {code}, which isn't higher than {highest}. Nothing was changed.")

    call("PUT", f"{PLAY}{edit}/tracks/{internal}", token,
         {"track": internal, "releases": [{"versionCodes": [str(code)], "status": "completed"}]})
    # Without ERROR_IF_IN_REVIEW, Google would cancel a store review that is under way and send its changes again.
    call("POST", f"{PLAY}{edit}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW", token, b"")
    done(f"Build {code} is on internal testing.")


if __name__ == "__main__":
    main(sys.argv[1])
