#!/usr/bin/env python3
"""notify.py [file]: post a message to the user's Discord channel through a webhook.

The user works with the build host asynchronously: every request for a Duet boot, a test, an answer or any
other action goes out this way. The message comes from the file, or stdin. It's split at line boundaries
into Discord's 2,000-character limit, and mentions are disabled (no accidental @everyone).

The webhook URL is a secret (anyone with it can post to the channel), so it never goes in the repo:
$GBOS_WEBHOOK, or else ~/.config/gbos-duet/discord-webhook (mode 600).
"""
import json, os, sys, time, urllib.error, urllib.request

LIMIT = 1900  # under Discord's 2,000, leaving room for a "(1/3)" tag


def webhook():
    url = os.environ.get('GBOS_WEBHOOK', '').strip()
    if not url:
        path = os.path.expanduser('~/.config/gbos-duet/discord-webhook')
        url = open(path).read().strip() if os.path.exists(path) else ''
    if not url.startswith('https://discord.com/api/webhooks/'):
        sys.exit('notify: no webhook URL ($GBOS_WEBHOOK or ~/.config/gbos-duet/discord-webhook)')
    return url


def chunks(text):
    out, cur = [], ''
    for line in text.splitlines(keepends=True):
        while len(line) > LIMIT:  # a single overlong line: hard split
            if cur:
                out.append(cur); cur = ''
            out.append(line[:LIMIT]); line = line[LIMIT:]
        if len(cur) + len(line) > LIMIT:
            out.append(cur); cur = ''
        cur += line
    if cur.strip():
        out.append(cur)
    return out


def post(url, content):
    body = json.dumps({'content': content, 'allowed_mentions': {'parse': []}}).encode()
    req = urllib.request.Request(url, data=body, headers={
        'Content-Type': 'application/json', 'User-Agent': 'gbos-duet-notify/1.0'})
    for _ in range(5):
        try:
            urllib.request.urlopen(req, timeout=30).read()
            return
        except urllib.error.HTTPError as e:
            if e.code != 429:
                sys.exit(f'notify: HTTP {e.code}: {e.read()[:200]!r}')
            time.sleep(float(json.loads(e.read() or b'{}').get('retry_after', 2)))
    sys.exit('notify: still rate-limited after 5 tries')


def main():
    text = open(sys.argv[1]).read() if len(sys.argv) > 1 else sys.stdin.read()
    parts = chunks(text)
    if not parts:
        sys.exit('notify: empty message')
    url = webhook()
    for i, part in enumerate(parts):
        tag = f'({i + 1}/{len(parts)})\n' if len(parts) > 1 else ''
        post(url, tag + part)
        time.sleep(0.5)
    print(f'notify: sent {len(parts)} message(s)')


if __name__ == '__main__':
    main()
