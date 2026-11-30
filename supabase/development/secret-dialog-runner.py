"""Local hidden input only. Secret stays in this process environment, never disk."""
import os
import json
from pathlib import Path
import runpy
import sys
import time
import tkinter
from tkinter import simpledialog

ROOT = Path(__file__).resolve().parents[2]
DEV_ID = 'byxpuzwamddaemzdquwu'
signal = ROOT / '.cache/youth-campus-dev/start-approved-integration.signal'
if signal.exists():
    raise SystemExit('STOP: stale start signal exists')
window = tkinter.Tk()
window.withdraw()
window.attributes('-topmost', True)
key = simpledialog.askstring(
    'youth-campus-dev — byxpuzwamddaemzdquwu',
    'DEV server secret (sb_secret_...)를 입력하세요.\n입력은 숨겨지며 파일/로그/채팅에 저장하지 않습니다.\nProduction key는 입력하지 마세요.',
    show='*', parent=window)
window.destroy()
if not key:
    raise SystemExit('STOP: local secret input cancelled')
os.environ['YOUTH_CAMPUS_DEV_SECRET_KEY'] = key
key = None
print('Local DEV secret received in process memory; waiting for prepared test runner.', flush=True)
status = ROOT / '.cache/youth-campus-dev/secret-input-status.json'
def report(state):
    status.write_text(json.dumps({'projectId':DEV_ID,'state':state})+'\n',encoding='utf-8')
report('ready-in-memory')
try:
    # Bounded, explicitly signalled retries. No secret survives process exit.
    deadline = time.monotonic() + 600
    for attempt in range(3):
        while not signal.exists():
            if time.monotonic() > deadline:
                raise SystemExit('STOP: integration start timed out; credential discarded')
            time.sleep(0.25)
        signal.unlink()
        sys.argv = ['dev-tools.py', '--project-id', DEV_ID, 'integration', '--allow-dev-writes', '--browser', '--cleanup-transient']
        try:
            runpy.run_path(str(ROOT / 'supabase/development/dev-tools.py'), run_name='__main__')
            break
        except SystemExit as outcome:
            if outcome.code in (None,0):
                break
            report('waiting-for-reviewed-retry')
finally:
    os.environ.pop('YOUTH_CAMPUS_DEV_SECRET_KEY', None)
    report('credential-discarded')
