"""Checks firestore.rules against the Firestore emulator. Never touches the live project.

Run (needs Node and Java):
  cd firebase && npx firebase-tools emulators:exec --only firestore --project demo-scw "python3 rules_test.py"
"""
import base64, hashlib, json, os, sys, time, urllib.error, urllib.request

HOST = os.environ.get('FIRESTORE_EMULATOR_HOST')
if not HOST:
    sys.exit('Start this through the emulator (see the top of this file).')
PROJECT = os.environ.get('GCLOUD_PROJECT', 'demo-scw')
DOCS = f'http://{HOST}/v1/projects/{PROJECT}/databases/(default)/documents'
PUB = base64.b64encode(b'\x04' + bytes(64)).decode()
now = int(time.time() * 1000)


def token(uid, email, confirmed):
    """An unsigned token, which only the emulator accepts."""
    part = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b'=').decode()
    t = int(time.time())
    return part({'alg': 'none', 'typ': 'JWT'}) + '.' + part({
        'iss': f'https://securetoken.google.com/{PROJECT}', 'aud': PROJECT, 'iat': t, 'exp': t + 3600, 'auth_time': t,
        'sub': uid, 'user_id': uid, 'email': email, 'email_verified': confirmed, 'firebase': {'identities': {}, 'sign_in_provider': 'password'}}) + '.'


def call(method, path, body=None, tok=None):
    headers = {'Content-Type': 'application/json'}
    if tok:
        headers['Authorization'] = 'Bearer ' + tok
    req = urllib.request.Request(DOCS + path, data=json.dumps(body).encode() if body is not None else None, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req) as r:
            return 200, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b'{}')


def fields(d):
    return {'fields': {k: {'integerValue': str(v)} if isinstance(v, int) else {'stringValue': v} for k, v in d.items()}}


def email_hash(e):
    return hashlib.sha256(e.lower().encode()).hexdigest()


def share(**changes):
    d = {'from': 'alice', 'fromEmail': 'alice@example.com', 'to': 'bob', 'toEmail': 'bob@example.com', 'mode': 'once', 'kind': 'note',
         'epk': PUB, 'salt': 'c2FsdA==', 'box': 'Ym94', 'createdAt': now, 'expiresAt': now + 86_400_000}
    d.update(changes)
    return fields({k: v for k, v in d.items() if v is not None})


failed = 0


def check(name, want, got):
    global failed
    ok = got == want
    failed += not ok
    print(('ok    ' if ok else 'FAIL  ') + name + ('' if ok else f' (wanted {want}, got {got})'))


alice = token('alice', 'alice@example.com', True)
alice_caps = token('alice', 'Alice@Example.com', True)
bob = token('bob', 'bob@example.com', True)
squatter = token('mallory', 'bob@example.com', False)   # signed up with Bob's email, never confirmed it
eve = token('eve', 'eve@example.com', True)
entry = lambda uid, **more: fields({'uid': uid, 'pub': PUB, 'updatedAt': now, **more})
bob_dir = '/directory/' + email_hash('bob@example.com')

# Directory
check('unconfirmed email cannot publish', 403, call('PATCH', bob_dir, entry('mallory'), squatter)[0])
check('confirmed owner can publish', 200, call('PATCH', bob_dir, entry('bob'), bob)[0])
check('confirmed owner can update', 200, call('PATCH', bob_dir, entry('bob'), bob)[0])
check('unconfirmed email cannot replace an entry', 403, call('PATCH', bob_dir, entry('mallory'), squatter)[0])
check('cannot publish under another email', 403, call('PATCH', bob_dir, entry('eve'), eve)[0])
check('cannot publish for another uid', 403, call('PATCH', bob_dir, entry('eve'), bob)[0])
check('no extra directory fields', 403, call('PATCH', bob_dir, entry('bob', note='x'), bob)[0])
check('key must have the right size', 403, call('PATCH', bob_dir, fields({'uid': 'bob', 'pub': 'AAAA', 'updatedAt': now}), bob)[0])
check('email case does not matter', 200, call('PATCH', '/directory/' + email_hash('alice@example.com'), entry('alice'), alice_caps)[0])
check('signed-in user can look up', 200, call('GET', bob_dir, tok=alice)[0])
check('signed-out user cannot look up', 403, call('GET', bob_dir)[0])
check('nobody can list the directory', 403, call('GET', '/directory', tok=alice)[0])
check('cannot delete another entry', 403, call('DELETE', bob_dir, tok=eve)[0])

# Shares
check('confirmed sender can share', 200, call('POST', '/shares', share(), alice)[0])
check('sender email case does not matter', 200, call('POST', '/shares', share(), alice_caps)[0])
check('unconfirmed sender cannot share', 403, call('POST', '/shares', share(**{'from': 'mallory', 'fromEmail': 'bob@example.com'}), squatter)[0])
check('cannot fake the sender email', 403, call('POST', '/shares', share(fromEmail='bank@example.com'), alice)[0])
check('sender email is required', 403, call('POST', '/shares', share(fromEmail=None), alice)[0])
check('cannot fake the sender uid', 403, call('POST', '/shares', share(**{'from': 'bob'}), alice)[0])
check('unknown kind is refused', 403, call('POST', '/shares', share(kind='other'), alice)[0])
check('unknown mode is refused', 403, call('POST', '/shares', share(mode='forever'), alice)[0])
check('no extra share fields', 403, call('POST', '/shares', share(note='hello'), alice)[0])
check('oversized box is refused', 403, call('POST', '/shares', share(box='a' * 40000), alice)[0])
code, doc = call('POST', '/shares', share(), alice)
path = '/shares/' + doc['name'].rsplit('/', 1)[1]
check('recipient can read', 200, call('GET', path, tok=bob)[0])
check('others cannot read', 403, call('GET', path, tok=eve)[0])
check('nobody can edit a share', 403, call('PATCH', path, share(), alice)[0])
query = lambda uid: {'structuredQuery': {'from': [{'collectionId': 'shares'}], 'where': {'fieldFilter': {'field': {'fieldPath': 'to'}, 'op': 'EQUAL', 'value': {'stringValue': uid}}}}}
code, rows = call('POST', ':runQuery', query('bob'), bob)
check('recipient sees their inbox', 3, len([r for r in rows if 'document' in r]))
check('others cannot query that inbox', 403, call('POST', ':runQuery', query('bob'), eve)[0])
check('others cannot delete', 403, call('DELETE', path, tok=eve)[0])
check('recipient can delete', 200, call('DELETE', path, tok=bob)[0])

# Keys and vaults
check('owner can write keys', 200, call('PATCH', '/keys/alice', fields({'pub': PUB}), alice)[0])
check('others cannot read keys', 403, call('GET', '/keys/alice', tok=eve)[0])
unconfirmed = token('uma', 'uma@example.com', False)
check('sync works before the email is confirmed', 200, call('PATCH', '/vaults/uma/items/1', fields({'box': 'Ym94'}), unconfirmed)[0])
check('others cannot read a vault', 403, call('GET', '/vaults/uma/items/1', tok=eve)[0])
check('others cannot write a vault', 403, call('PATCH', '/vaults/uma/items/2', fields({'box': 'Ym94'}), eve)[0])

print('All passed.' if not failed else f'{failed} failed.')
sys.exit(bool(failed))
