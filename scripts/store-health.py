#!/usr/bin/env python3
"""Weekly store health report for Secure Card Wallet.

Reads, with the store APIs and keys already on the Mac:
  - App Store Connect: TestFlight tester feedback (comments and crash notes),
    App Store reviews, and Xcode Organizer diagnostics (hangs, launches, disk writes)
    for the latest builds.
  - Google Play: store reviews (last 7 days), and Android vitals crash and ANR
    rates plus the top error issues (Play Developer Reporting API).

Writes one Markdown file per run to $SCW_HEALTH_DIR (default: the "health" folder
next to the repo, in the shared Drive folder) so any Claude session in the project
can read it. Tester emails and reviewer names are left out of the report.

Setup (once):  python3 -m pip install --user pyjwt cryptography google-auth
Keys (never committed):
  ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8 and ~/.appstoreconnect/key_info.env
  Play service-account JSON at $PLAY_KEY (default ~/Downloads/TheClaude/keys/play-publisher.json)
Run:  python3 scripts/store-health.py            (or let launchd run it weekly, see RELEASE-CHECKS.md)
"""
import datetime as dt
import glob
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

BUNDLE = "com.picad.securecardwallet"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.environ.get("SCW_HEALTH_DIR", os.path.join(os.path.dirname(ROOT), "health"))
PLAY_KEY = os.path.expanduser(os.environ.get("PLAY_KEY", "~/Downloads/TheClaude/keys/play-publisher.json"))
ASC_DIR = os.path.expanduser("~/.appstoreconnect")
DAYS = int(os.environ.get("SCW_HEALTH_DAYS", "7"))

lines: list[str] = []
out = lines.append


def http(method, url, token, body=None):
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body is not None else None)
    req.add_header("Authorization", f"Bearer {token}")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def clean(text, limit=400):
    """One line, no emails, capped. Store text is written by users; keep it plain."""
    t = re.sub(r"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}", "[email]", str(text or ""), flags=re.I)
    t = " ".join(t.split())
    return t[:limit] + ("…" if len(t) > limit else "")


def since_days(iso):
    try:
        d = dt.datetime.fromisoformat(iso.replace("Z", "+00:00"))
        return (dt.datetime.now(dt.timezone.utc) - d).days
    except Exception:
        return 0


# ---------------------------------------------------------------- App Store Connect
def asc_token():
    import jwt  # PyJWT

    env = {}
    for line in open(os.path.join(ASC_DIR, "key_info.env")):
        if "=" in line:
            k, v = line.strip().removeprefix("export ").split("=", 1)
            env[k.strip()] = v.strip().strip('"').strip("'")
    key_id = next((v for k, v in env.items() if "KEY_ID" in k.upper()), None)
    issuer = next((v for k, v in env.items() if "ISSUER" in k.upper()), None)
    key_file = glob.glob(os.path.join(ASC_DIR, "private_keys", f"AuthKey_{key_id}.p8"))[0]
    now = int(time.time())
    return jwt.encode({"iss": issuer, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
                      open(key_file).read(), algorithm="ES256", headers={"kid": key_id})


def app_store():
    out("## Apple (App Store Connect)\n")
    t = asc_token()
    base = "https://api.appstoreconnect.apple.com/v1"
    app = http("GET", f"{base}/apps?filter[bundleId]={BUNDLE}", t)["data"][0]["id"]

    out("### TestFlight feedback\n")
    found = False
    for kind, label in (("betaFeedbackCrashSubmissions", "crash"), ("betaFeedbackScreenshotSubmissions", "comment")):
        try:
            for f in http("GET", f"{base}/apps/{app}/{kind}?limit=50&sort=-createdDate", t).get("data", []):
                a = f["attributes"]
                if since_days(a.get("createdDate", "")) > DAYS:
                    continue
                found = True
                out(f"- {a.get('createdDate', '')[:10]} {label}, build {a.get('buildBundleId') or ''} "
                    f"{a.get('deviceModel', '')} iOS {a.get('osVersion', '')}: {clean(a.get('comment'))}")
        except Exception as e:  # endpoint missing or no access
            out(f"- (couldn't read {label} feedback: {e})")
    if not found:
        out("- none")

    out("\n### App Store reviews\n")
    reviews = http("GET", f"{base}/apps/{app}/customerReviews?sort=-createdDate&limit=50", t).get("data", [])
    recent = [r["attributes"] for r in reviews if since_days(r["attributes"].get("createdDate", "")) <= DAYS]
    for a in recent:
        out(f"- {a.get('createdDate', '')[:10]} {'★' * int(a.get('rating', 0))} {a.get('territory', '')}: "
            f"{clean(a.get('title'))} — {clean(a.get('body'))}")
    if not recent:
        out("- none")

    out("\n### Xcode Organizer diagnostics (latest builds)\n")
    builds = http("GET", f"{base}/builds?filter[app]={app}&sort=-uploadedDate&limit=3", t).get("data", [])
    any_sig = False
    for b in builds:
        v = b["attributes"].get("version")
        try:
            sigs = http("GET", f"{base}/builds/{b['id']}/diagnosticSignatures?limit=10", t).get("data", [])
        except Exception as e:
            out(f"- build {v}: couldn't read ({e})")
            continue
        for s in sigs:
            a = s["attributes"]
            any_sig = True
            out(f"- build {v} {a.get('diagnosticType')}: weight {a.get('weight')}, {clean(a.get('signature'), 200)}")
    if not any_sig:
        out("- none reported")


# ---------------------------------------------------------------- Google Play
def play_token(scope):
    from google.oauth2 import service_account
    from google.auth.transport.requests import Request

    c = service_account.Credentials.from_service_account_file(PLAY_KEY, scopes=[scope])
    c.refresh(Request())
    return c.token


def play():
    out("\n## Google Play\n")
    out("### Play reviews (last 7 days; Google's API only keeps a week)\n")
    t = play_token("https://www.googleapis.com/auth/androidpublisher")
    revs = http("GET", f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{BUNDLE}/reviews?maxResults=50", t)
    items = revs.get("reviews", [])
    for r in items:
        c = r["comments"][0]["userComment"]
        out(f"- {'★' * int(c.get('starRating', 0))} {c.get('reviewerLanguage', '')} "
            f"v{c.get('appVersionName', '?')} {c.get('device', '')}: {clean(c.get('text'))}")
    if not items:
        out("- none")

    out("\n### Android vitals\n")
    t = play_token("https://www.googleapis.com/auth/playdeveloperreporting")
    rep = f"https://playdeveloperreporting.googleapis.com/v1beta1/apps/{BUNDLE}"
    end = dt.date.today() - dt.timedelta(days=2)  # vitals lag about two days
    start = end - dt.timedelta(days=DAYS)
    day = lambda d: {"year": d.year, "month": d.month, "day": d.day, "timeZone": {"id": "America/Los_Angeles"}}
    for metric_set, metric in (("crashRateMetricSet", "crashRate"), ("anrRateMetricSet", "anrRate")):
        try:
            body = {"timelineSpec": {"aggregationPeriod": "DAILY", "startTime": day(start), "endTime": day(end)},
                    "metrics": [metric, "distinctUsers"]}
            rows = http("POST", f"{rep}/{metric_set}:query", t, body).get("rows", [])
            vals = [float(m["decimalValue"]["value"]) for r in rows for m in r.get("metrics", [])
                    if m.get("metric") == metric and "decimalValue" in m]
            avg = sum(vals) / len(vals) if vals else 0.0
            bad = 0.0109 if metric == "crashRate" else 0.0047  # Play's "bad behavior" thresholds
            flag = "  ⚠ above Play's bad-behavior threshold" if avg > bad else ""
            out(f"- {metric}: {avg:.3%} average over {len(vals)} days{flag}")
        except Exception as e:
            out(f"- {metric}: couldn't read ({e})")
    try:
        q = urllib.parse.urlencode({"pageSize": 10, "orderBy": "errorReportCount desc"})
        issues = http("GET", f"{rep}/errorIssues:search?{q}", t).get("errorIssues", [])
        for i in issues:
            out(f"- {i.get('type', '')} x{i.get('errorReportCount', '?')}: {clean(i.get('cause'), 200)} "
                f"at {clean(i.get('location'), 200)}")
        if not issues:
            out("- no error issues")
    except Exception as e:
        out(f"- error issues: couldn't read ({e})")


def main():
    today = dt.date.today().isoformat()
    out(f"# Secure Card Wallet store health, {today} (last {DAYS} days)\n")
    out("Crash details with stack traces are in Sentry. This report covers what only the stores see.\n")
    for part in (app_store, play):
        try:
            part()
        except Exception as e:
            out(f"\n(couldn't read {part.__name__}: {e})")
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, f"{today}.md")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(path)


if __name__ == "__main__":
    sys.exit(main())
