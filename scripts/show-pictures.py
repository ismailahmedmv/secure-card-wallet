#!/usr/bin/env python3
"""Compares the pictures in a folder with the ones somebody already looked at (scripts/pictures-seen.json), and prints
only the new and changed ones as text (base64), so they can be read from a log. The pictures only show made-up cards.

  show-pictures.py <folder> [group]   the group is part of the names, or given here for the Android emulators

The same screen is drawn exactly the same on GitHub's machines, so pictures-seen.json only keeps a fingerprint of each
picture, and one changed point is enough to show it again. Only the Android emulators draw letters a little differently
each time, so theirs is the brightness of 24 x 52 areas, compared with some tolerance. scripts/test-results.py seen <run> adds the new ones."""
import base64, hashlib, io, json, pathlib, re, sys

SEEN = pathlib.Path(__file__).resolve().parent / 'pictures-seen.json'
BAR = {'iphone': .075, 'ipad': .03, 'android': .06}   # the clock is always different, so this much of the top doesn't count

# A random colour, password or code, or a reminder's date. They are shown only together with other new pictures. The tests still check their text.
VARIES = re.compile(r'New-|new-bank-card|enerator|Recovery-code|Welcome-back|Offer-a-reminder|^Share$')   # Share: the keyboard may still be on its way


def fingerprint(p, group):
    top = round(p.height * BAR.get(group.split('-')[0], 0))
    if group.startswith('android'): return p.crop((0, top, *p.size)).convert('L').resize((24, 52), 4).tobytes().hex()   # 4: the average
    return hashlib.sha256(f'{p.size}'.encode() + p.crop((0, top, *p.size)).tobytes()).hexdigest()[:16]


def same(a, b):
    if not a or not b or len(a) != len(b): return False
    return a == b if len(a) < 99 else all(abs(x - y) < 4 for x, y in zip(bytes.fromhex(a), bytes.fromhex(b)))


def place(stem, group):
    """The group and the name of a picture. The number is left out, because one new screen moves all that follow. No
    group: the picture of a failure."""
    if group: return group, re.sub(r'^\d+-', '', stem)
    if m := re.fullmatch(r'(iphone|ipad)-(light|dark)-(normal|large)-\d+-(.+)', stem): return f'{m[1]}-{m[2]}', f'{m[3]} {m[4]}'
    if m := re.fullmatch(r'(normal|large|wide)-(.+)', stem): return 'screens', f'{m[1]} {m[2]}'
    return None, stem


def show(name, data):
    print(f'PICTURE-START {name} {len(data)}'); text = base64.b64encode(data).decode()
    for i in range(0, len(text), 4000): print('P:' + text[i:i + 4000])
    print(f'PICTURE-END {name}')


def main(folder, group=None):
    from PIL import Image, ImageDraw
    known = json.loads(SEEN.read_text()) if SEEN.exists() else {}; look, groups = [], {}
    for f in sorted(folder.rglob('*.png')):
        g, name = place(f.stem, group)
        if g: groups.setdefault(g, {})[name] = fingerprint(Image.open(f).convert('RGB'), g)
        if not g or not same(known.get(g, {}).get(name), groups[g][name]): look.append((g, name, f))
    varies = lambda entry: entry[0] and VARIES.search(entry[1]) and entry[1] in known.get(entry[0], {})
    if all(varies(e) for e in look): look = []
    for g, prints in groups.items():
        new = {n: prints[n] for gg, n, _ in look if gg == g}; gone = sorted(set(known.get(g, {})) - set(prints))
        print(f'PICTURES {g}: {len(prints) - len(new)} as before, {len(new)} to look at' + (f', {len(gone)} not taken: {", ".join(gone[:8])}' if gone else ''))
        if new: print(f'SEEN {json.dumps({g: new})}')
    if faults := [n for g, n, _ in look if not g]: print('PICTURES of a failure: ' + ', '.join(faults))
    for n in range(0, len(look), 12):
        sheet = Image.new('RGB', (6 * 280, 2 * 640), 'gray')
        for i, (g, name, f) in enumerate(look[n:n + 12]):
            p = Image.open(f).convert('RGB'); p.thumbnail((270, 610))
            sheet.paste(p, (i % 6 * 280 + 5, i // 6 * 640 + 25)); ImageDraw.Draw(sheet).text((i % 6 * 280 + 5, i // 6 * 640 + 5), name, fill='white')
        out = io.BytesIO(); sheet.save(out, 'JPEG', quality=60); show(f'{group or look[n][0] or "failure"}-{n // 12}.jpg', out.getvalue())


if __name__ == '__main__':
    if not sys.argv[1]: sys.exit()   # nothing failed, so there is no folder with pictures of it
    main(pathlib.Path(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else None)
