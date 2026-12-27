#!/usr/bin/env python3
"""Pinned-client Android CPU/GPU telemetry; no device settings changed."""
import argparse
import json
import re
from pathlib import Path
import subprocess
import time
from datetime import datetime

ADB = '/Applications/MacDroid.app/Contents/Resources/adb'
OUT = Path('/Users/saved/.hermes/cache/scratch')
SHELL = '''
echo __PS__; ps -A -o PID,RSS,NAME
echo __CPU__; sed -n '1p' /proc/stat
echo __GPU__; cat /sys/class/kgsl/kgsl-3d0/gpubusy 2>&1
echo __FREQ__; cat /sys/class/kgsl/kgsl-3d0/devfreq/cur_freq 2>&1
echo __GPUCLK__; cat /sys/class/kgsl/kgsl-3d0/gpuclk 2>&1
echo __BATTERY__; dumpsys battery | grep -E '^  (level:|temperature:|status:|USB powered:)'
echo __SCREEN__; dumpsys power | grep -m1 'mWakefulness='
echo __FOCUS__; dumpsys window | grep -m1 'mCurrentFocus='
echo __LOCK__; dumpsys window | grep -m1 'mDreamingLockscreen='
echo __PROC__; for p in $(pidof __PACKAGE__); do cat /proc/$p/stat 2>/dev/null; done
'''

def sample(serial, package):
    if not re.fullmatch(r'[A-Za-z0-9_.]+', package):
        raise ValueError('invalid package')
    p = subprocess.run([ADB, '-s', serial, 'shell', SHELL.replace('__PACKAGE__', package)], capture_output=True, text=True, timeout=25)
    return {'stdout': p.stdout, 'stderr': p.stderr, 'exit': p.returncode}

def main():
    a = argparse.ArgumentParser()
    a.add_argument('serial')
    a.add_argument('package')
    a.add_argument('stage')
    a.add_argument('seconds', type=int)
    args = a.parse_args()
    path = OUT / f'lane-energy-332-{args.serial}-{args.package}-{args.stage}.jsonl'
    start = time.monotonic()
    count = args.seconds // 10 + 1
    with path.open('w') as stream:
        for i in range(count):
            target = start + i * 10
            if target > time.monotonic():
                time.sleep(target - time.monotonic())
            stamp = datetime.now().astimezone().isoformat(timespec='seconds')
            try:
                result = sample(args.serial, args.package)
            except Exception as e:
                result = {'error': str(e)}
            record = {'serial': args.serial, 'package': args.package, 'stage': args.stage, 'index': i,
                      'host_time': stamp, 'elapsed_s': round(time.monotonic() - start, 2), **result}
            stream.write(json.dumps(record) + '\n')
            stream.flush()
            if i in (0, count - 1):
                print(f'{args.serial} {args.package} {args.stage} {i}/{count-1} {stamp} {result.get("error", "ok")}', flush=True)
    print('SAVED', path, flush=True)

if __name__ == '__main__':
    main()