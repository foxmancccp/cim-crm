"""Runs in GitHub Actions: fills the CIM Online support agent's knowledge base (lecture passages) a few lectures per request
until nothing is left. Auth is GitHub's OIDC token (audience cim-tx), the same as the transcripts runner; no secret stored."""
import json, os, time, urllib.error, urllib.request

SITE = os.environ.get('KB_SITE', 'https://www.cim.ac/online/api')

def token():
    u = os.environ['ACTIONS_ID_TOKEN_REQUEST_URL'] + '&audience=cim-tx'
    rq = urllib.request.Request(u, headers={'Authorization': 'Bearer ' + os.environ['ACTIONS_ID_TOKEN_REQUEST_TOKEN']})
    return json.load(urllib.request.urlopen(rq, timeout=30))['value']

def step():
    rq = urllib.request.Request(SITE + '/tx/kb', data=b'{}', method='POST',
                                headers={'Authorization': 'Bearer ' + token(), 'content-type': 'application/json', 'user-agent': 'cim-kb'})
    return json.load(urllib.request.urlopen(rq, timeout=60))

if __name__ == '__main__':
    done = 0
    for i in range(int(os.environ.get('KB_STEPS', '120'))):
        try:
            r = step()
        except urllib.error.HTTPError as e:
            print('step failed:', e)
            if e.code in (401, 404): break   # endpoint not deployed yet / not authorised: stop, try again next hour
            time.sleep(10); continue
        except Exception as e:
            print('step failed:', e); time.sleep(10); continue
        done += r.get('indexed', 0)
        print(f"step {i + 1}: indexed {r.get('indexed')} · left {r.get('left')}", flush=True)
        if not r.get('left') or not r.get('indexed'):
            break
        time.sleep(2)
    print('total indexed this run:', done)
