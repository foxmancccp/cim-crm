#!/usr/bin/env python3
"""Runs in GitHub Actions: takes lecture videos without a transcript from novara.ac and www.cim.ac (Novara first),
extracts mono 16 kHz audio in 10-minute pieces with ffmpeg, and sends each piece to the site it came from, which
transcribes it with Workers AI (Whisper).
Auth is GitHub's OIDC token (audience cim-tx); no secret is stored anywhere."""
import base64, glob, json, os, shutil, subprocess, sys, tempfile, time, urllib.error, urllib.request

SITES = os.environ.get('TX_SITES', 'https://novara.ac/api,https://www.cim.ac/online/api').split(',')
DEADLINE = time.time() + float(os.environ.get('TX_MINUTES', '330')) * 60


def token():
    u = os.environ['ACTIONS_ID_TOKEN_REQUEST_URL'] + '&audience=cim-tx'
    rq = urllib.request.Request(u, headers={'Authorization': 'Bearer ' + os.environ['ACTIONS_ID_TOKEN_REQUEST_TOKEN']})
    return json.load(urllib.request.urlopen(rq, timeout=30))['value']


def api(site, path, body=None, tries=4):
    for k in range(tries):
        try:
            data = None if body is None else json.dumps(body).encode()
            rq = urllib.request.Request(site + path, data=data, method='POST' if body is not None else 'GET',
                                        headers={'Authorization': 'Bearer ' + token(), 'content-type': 'application/json', 'user-agent': 'cim-tx'})
            return json.load(urllib.request.urlopen(rq, timeout=300))
        except urllib.error.HTTPError as e:
            if 400 <= e.code < 500 and e.code != 429:   # not there or not allowed: no point retrying
                print('api', site, path, e.code, flush=True)
                return {'ok': False, 'http': e.code}
            print('api', path, 'try', k, e, flush=True)
            time.sleep(10 * (k + 1))
        except Exception as e:
            print('api', path, 'try', k, e, flush=True)
            time.sleep(10 * (k + 1))
    return {'ok': False}


def one(site, item):
    key, url = item['key'], item.get('url')
    if not url:
        api(site, '/tx/fail', {'key': key, 'error': 'no url'}); return
    d = tempfile.mkdtemp()
    try:
        r = subprocess.run(['ffmpeg', '-nostdin', '-v', 'error', '-reconnect', '1', '-reconnect_streamed', '1', '-i', url, '-vn', '-ac', '1', '-ar', '16000',
                            '-c:a', 'libmp3lame', '-b:a', '32k', '-f', 'segment', '-segment_time', '600', os.path.join(d, 'p%03d.mp3')],
                           capture_output=True, text=True, timeout=3600)
        parts = sorted(glob.glob(os.path.join(d, 'p*.mp3')))
        if not parts:
            api(site, '/tx/fail', {'key': key, 'error': 'ffmpeg: ' + r.stderr[-1500:] + ' | url host: ' + url.split('?')[0][:200]}); return
        for i, f in enumerate(parts):
            b64 = base64.b64encode(open(f, 'rb').read()).decode()
            res = api(site, '/tx/chunk', {'key': key, 'part': i, 'offset': i * 600, 'audio': b64, 'lang': item.get('lang', 'ar')})
            print(key[-50:], 'part', i, res, flush=True)
            if res.get('error') == 'quota':   # Workers AI allowance used up: stop; the claim expires and the video is taken again later
                print('Workers AI quota reached; stopping this run', flush=True)
                sys.exit(0)
            if not res.get('ok'):
                api(site, '/tx/fail', {'key': key, 'error': 'chunk %d: %s' % (i, json.dumps(res)[:1500])}); return
        print('done', key[-50:], api(site, '/tx/done', {'key': key}), flush=True)
    finally:
        shutil.rmtree(d, ignore_errors=True)


if __name__ == '__main__':
    if os.environ.get('TX_RESET') == '1' and os.environ.get('TX_WORKER', '1') == '1':
        for site in SITES:
            print('reset', site, api(site, '/tx/reset', {}), flush=True)
    else:
        time.sleep(45)   # let worker 1 put failed videos back in the queue first
    while time.time() < DEADLINE and SITES:
        got = False
        for site in list(SITES):
            q = api(site, '/tx/queue?n=1')
            items = q.get('items') or []
            if items:
                for it in items:
                    one(site, it)
                got = True
                break
            print('queue empty or unavailable', site, q, flush=True)
            if not q.get('ok'):
                SITES.remove(site)   # no transcript endpoints there (yet): skip that site for the rest of the run
        if not got:
            break
