#!/usr/bin/env python3
"""Starts tests on GitHub and says in a few lines how they went, so that nobody has to read the logs.

  scripts/test-results.py start full-android                what to test, as in Actions, Tests, Run workflow
  scripts/test-results.py start full-one-test apple:ios     one part again
  scripts/test-results.py <run> ...                         passed, failed and why, or still running
  scripts/test-results.py again <run> ...                   runs the failed parts again, only if GitHub's machine was at fault
  scripts/test-results.py pictures <run> <folder>           saves the pictures that are new or changed, to look at them
  scripts/test-results.py seen <run> ...                    after looking: remembers them in scripts/pictures-seen.json (commit it)

The last line is PASSED, FAILED or RUNNING (exit code 0, 1 or 3). Needs GitHub's gh, signed in."""
import base64, json, pathlib, re, subprocess, sys, time

HERE = pathlib.Path(__file__).resolve().parent
# What GitHub writes when its machine broke, never came, or ran out of time. None of these says anything about the app.
MACHINE = {'lost communication': "GitHub lost the machine", 'not acquired by Runner': 'GitHub had no free machine', 'maximum execution time': 'ran out of time',
           'received a shutdown signal': 'GitHub stopped the machine', 'internal error': 'GitHub had a fault'}
WORTH = re.compile(r'error:|FAILED|FAILURES|AUDIT SERIOUS|^A11Y ERROR|Process crashed|AssertionError|Exception:|^\s+at com\.picad|problems (with|in) |: warning: .*\[|^\d+\) |^ERROR ')
# A slow simulator does this. An app that hangs does too, so the second time it counts as a real failure.
STUCK = re.compile(r'Timed out while|kAXError|Failed to (terminate|get matching snapshots?|get screenshot|launch|synthesize event)|Lost connection to the application')
NOISE = re.compile(r'^AUDIT note|^P:|BUILD FAILED|FAILURE: Build failed|There were failing tests|\*\* TEST|^\[command\]|Process completed with exit code|\$\$?(r8|Ex)|lambda|WholeAppTestKt\.phoneTest')


def gh(*args, text=False):
    r = subprocess.run(['gh', 'api', *args], capture_output=True, text=True)
    if r.returncode: sys.exit(f'gh: {r.stderr.strip() or r.stdout.strip()}')
    return r.stdout if text else json.loads(r.stdout or 'null')


def repo():
    url = subprocess.run(['git', '-C', str(HERE), 'remote', 'get-url', 'origin'], capture_output=True, text=True).stdout.strip()
    return 'repos/' + '/'.join(re.split('[/:]', url.removesuffix('.git'))[-2:])


def jobs(run):
    out, page = [], 1
    while True:
        part = gh(f'{repo()}/actions/runs/{run}/jobs?per_page=100&page={page}')['jobs']; out += part; page += 1
        if len(part) < 100: return [j for j in out if j['conclusion'] != 'skipped']


def log(job):
    r = subprocess.run(['gh', 'api', f'{repo()}/actions/jobs/{job["id"]}/logs'], capture_output=True, text=True, errors='replace')
    return [re.sub(r'^\S+Z ', '', l) for l in r.stdout.splitlines()] if not r.returncode else []


def machine(job):
    """Why GitHub's machine was at fault, or nothing."""
    notes = ' '.join(a.get('message') or '' for a in gh(f'{repo()}/check-runs/{job["id"]}/annotations'))
    if found := next((why for sign, why in MACHINE.items() if sign in notes), None): return found
    errors = [l for l in log(job) if re.search(r'\.swift:\d+: error:', l)]
    return 'the simulator stopped answering' if errors and all(STUCK.search(l) for l in errors) else None


def why(lines):
    """The lines that say what failed, each once."""
    found = [l.strip()[:300] for n, l in enumerate(lines) if not NOISE.search(l) and (WORTH.search(l) or any('What went wrong' in b for b in lines[max(0, n - 3):n]))]
    return list(dict.fromkeys(found))[:12] or [l[:300] for l in lines if '##[error]' in l][:3]


def blocks(lines):
    """What show-pictures.py printed."""
    name, text = None, []
    for l in lines:
        if l.startswith('PICTURE-START '): name, text = l.split(' ', 1)[1].rsplit(' ', 1)[0], []
        elif name and l.startswith('P:'): text.append(l[2:])
        elif name and l.startswith('PICTURE-END '): yield name, base64.b64decode(''.join(text)); name = None


def results(runs):
    bad = waiting = 0
    for run in runs:
        info = gh(f'{repo()}/actions/runs/{run}'); print(f'{info["name"]} {run}, {info["head_branch"]} {info["head_sha"][:7]}')
        for j in jobs(run):
            if j['status'] != 'completed': waiting += 1; print(f'  … {j["name"]}: {"running" if j["status"] == "in_progress" else "waiting for a machine"}'); continue
            ok = j['conclusion'] == 'success'; lines = log(j)
            if ok: once = sorted({m[1] for l in lines if (m := re.search(r"Test Case '-\[\S+ (\w+)\]' failed", l))}); print(f'  ✓ {j["name"]}' + (f' (second try: {", ".join(once)})' if once else ''))
            else:
                bad += 1; reason = machine(j) or ('cancelled' if j['conclusion'] == 'cancelled' else None)
                print(f'  ✗ {j["name"]}' + (f': {reason}. Run it again' if reason else ''))
                if not reason or reason == 'ran out of time': print('\n'.join('      ' + l for l in why(lines)))
            for l in lines:
                if l.startswith('PICTURES ') and ' 0 to look at' not in l: print('      ' + l)
    print('FAILED' if bad else 'RUNNING' if waiting else 'PASSED'); return 1 if bad else 3 if waiting else 0


def again(runs):
    for run in runs:
        failed = [j for j in jobs(run) if j['conclusion'] not in ('success', None)]
        real = [j['name'] for j in failed if not machine(j)]
        if not failed: print(f'{run}: nothing failed')
        elif real: print(f'{run}: not started, because these need a look first: {", ".join(real)}')
        elif any(j['run_attempt'] > 1 for j in failed): print(f'{run}: not started, because it was run again before')
        else: gh('-X', 'POST', f'{repo()}/actions/runs/{run}/rerun-failed-jobs', text=True); print(f'{run}: {len(failed)} started again')


def start(platform, test=''):
    branch = subprocess.run(['git', '-C', str(HERE), 'rev-parse', '--abbrev-ref', 'HEAD'], capture_output=True, text=True).stdout.strip()
    runs = lambda: {r['id'] for r in gh(f'{repo()}/actions/workflows/ci.yml/runs?event=workflow_dispatch&per_page=20')['workflow_runs'] if r['head_branch'] == branch}
    before = runs(); gh('-X', 'POST', f'{repo()}/actions/workflows/ci.yml/dispatches', '-f', f'ref={branch}', '-f', f'inputs[platform]={platform}', '-f', f'inputs[test]={test}', text=True)
    for _ in range(15):
        time.sleep(2)
        if new := runs() - before: print(max(new)); return
    sys.exit('Started, but GitHub does not list it yet.')


def pictures(run, folder):
    folder = pathlib.Path(folder); folder.mkdir(parents=True, exist_ok=True)
    for j in jobs(run):
        for name, data in blocks(log(j)): f = folder / f'{re.sub("[^A-Za-z0-9]+", "-", j["name"])}-{name}'; f.write_bytes(data); print(f)


def seen(runs):
    file = HERE / 'pictures-seen.json'; known = json.loads(file.read_text()) if file.exists() else {}
    for run in runs:
        for j in jobs(run):
            for l in log(j):
                if l.startswith('SEEN {'):
                    for group, new in json.loads(l[5:]).items(): known.setdefault(group, {}).update(new); print(f'{group}: {len(new)} remembered')
    file.write_text(json.dumps(known, indent=1, sort_keys=True) + '\n')


if __name__ == '__main__':
    a = sys.argv[1:]
    if not a or a[0] in ('-h', '--help'): print(__doc__); sys.exit(2)
    if a[0].isdigit(): sys.exit(results(a))
    {'start': lambda: start(*a[1:]), 'again': lambda: again(a[1:]), 'pictures': lambda: pictures(*a[1:]), 'seen': lambda: seen(a[1:])}[a[0]]()
