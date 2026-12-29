#!/usr/bin/env python3
"""Pinned, read-only 10-second Portal CPU/GPU/RSS/thermal sampler.

Usage: python3 energy-369-motorola-sample.py LABEL SECONDS OUTPUT.jsonl
Only reads the Motorola serial; aborts if the secure keyguard appears. CPU
percent uses 100% = one CPU core and includes every process with app UID.
"""
import json
import re
import subprocess
import sys
import time
from datetime import datetime

ADB = '/Applications/MacDroid.app/Contents/Resources/adb'
SERIAL = 'ZY22BFXN4N'
UID = '10246'
PACKAGE = 'io.portal.xfc'
CLK_TCK = 100  # Android arm64 kernel USER_HZ; verify if available.
PROBE = r'''echo __UPTIME__; cat /proc/uptime; echo __DEVICE__; cat /proc/stat | head -1; echo __PS__; ps -A -o UID,PID,PPID,RSS,NAME; echo __GPU__; cat /sys/class/kgsl/kgsl-3d0/gpubusy 2>&1; echo __BATTERY__; dumpsys battery | grep -E 'temperature:|USB powered:|status:'; echo __POWER__; dumpsys power | grep -E 'mWakefulness='; echo __DISPLAY__; dumpsys display | grep -E 'mScreenState='; echo __TRUST__; dumpsys trust | grep 'deviceLocked='; echo __FOCUS__; dumpsys window | grep mCurrentFocus='''


def adb_shell(command, timeout=25):
    p = subprocess.run([ADB, '-s', SERIAL, 'shell', command], capture_output=True,
                       text=True, timeout=timeout)
    if p.returncode:
        raise RuntimeError(f'adb rc={p.returncode}: {p.stderr.strip()}')
    return p.stdout


def probe():
    raw = adb_shell(PROBE)
    chunks = re.split(r'^__(\w+)__\s*$', raw, flags=re.M)
    sections = dict(zip(chunks[1::2], chunks[2::2]))
    if not {'UPTIME', 'DEVICE', 'PS', 'GPU', 'BATTERY', 'POWER', 'DISPLAY', 'TRUST', 'FOCUS'} <= sections.keys():
        raise RuntimeError('missing probe section: ' + repr(raw[-1000:]))
    proc_lines = sections['PS'].strip().splitlines()[1:]
    processes = []
    for line in proc_lines:
        fields = line.strip().split(None, 4)
        if len(fields) != 5 or fields[0] != UID:
            continue
        _, pid, ppid, rss, name = fields
        stat = adb_shell(f'cat /proc/{pid}/stat 2>/dev/null', timeout=10).strip()
        if not stat or ') ' not in stat:
            continue
        after = stat.rsplit(') ', 1)[1].split()
        processes.append({'pid': int(pid), 'ppid': int(ppid), 'rss_kib': int(rss),
                          'name': name, 'cpu_ticks': int(after[11]) + int(after[12]),
                          'start_ticks': int(after[19])})
    busy = sections['GPU'].strip().split()
    gpu = [int(x) for x in busy[:2]] if len(busy) >= 2 and all(x.isdigit() for x in busy[:2]) else None
    bat = sections['BATTERY']
    temp = re.search(r'temperature:\s*(\d+)', bat)
    device = sections['DEVICE'].strip().splitlines()[0].split()
    if device[0] != 'cpu':
        raise RuntimeError('invalid /proc/stat aggregate: ' + repr(device))
    device_ticks = list(map(int, device[1:]))
    wake = re.search(r'mWakefulness=(\w+)', sections['POWER'])
    screen = re.search(r'mScreenState=(\w+)', sections['DISPLAY'])
    lock = re.search(r'deviceLocked=(\d+)', sections['TRUST'])
    focus = re.findall(r'mCurrentFocus=([^\n]*)', sections['FOCUS'])
    return {'timestamp': datetime.now().astimezone().isoformat(timespec='milliseconds'),
            'host_monotonic': time.monotonic(), 'device_uptime_s': float(sections['UPTIME'].split()[0]),
            'device_ticks': device_ticks, 'processes': processes, 'rss_mib': sum(p['rss_kib'] for p in processes) / 1024,
            'gpu_busy_total': gpu, 'battery_c': int(temp.group(1))/10 if temp else None,
            'usb_powered': 'USB powered: true' in bat, 'wakefulness': wake.group(1) if wake else None,
            'display': screen.group(1) if screen else None, 'device_locked': int(lock.group(1)) if lock else None,
            'focus': focus[-1].strip() if focus else None}


def main():
    if len(sys.argv) != 4:
        raise SystemExit('usage: script LABEL SECONDS OUTPUT.jsonl')
    label, duration, path = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    if duration < 0 or duration > 600:
        raise SystemExit('invalid duration')
    start = time.monotonic()
    count = duration // 10 + 1
    previous = None
    with open(path, 'x', encoding='utf8') as output:
        for i in range(count):
            until = start + i * 10
            if until > time.monotonic():
                time.sleep(until - time.monotonic())
            record = probe()
            record['window'] = label
            record['index'] = i
            if previous:
                elapsed = record['device_uptime_s'] - previous['device_uptime_s']
                old = {(p['pid'], p['start_ticks']): p for p in previous['processes']}
                percents = {}
                for p in record['processes']:
                    earlier = old.get((p['pid'], p['start_ticks']))
                    if earlier and elapsed > 0:
                        percents[p['name']] = percents.get(p['name'], 0) + 100 * (p['cpu_ticks'] - earlier['cpu_ticks']) / (CLK_TCK * elapsed)
                record['cpu_pct_by_name'] = percents
                record['cpu_pct_total'] = sum(percents.values())
                d = [a-b for a,b in zip(record['device_ticks'], previous['device_ticks'])]
                # /proc/stat fields: user nice system idle iowait irq softirq steal guest guest_nice
                record['device_busy_pct'] = 100 * (sum(d) - d[3] - d[4] - (d[8] if len(d)>8 else 0) - (d[9] if len(d)>9 else 0)) / (sum(d) - sum(d[8:10]) if len(d)>9 else sum(d)) if sum(d)>0 else None
            output.write(json.dumps(record, ensure_ascii=False) + '\n')
            output.flush()
            print(f"{label} {i}/{count-1} {record['timestamp']} locked={record['device_locked']} cpu={record.get('cpu_pct_total')} gpu={record['gpu_busy_total']}", flush=True)
            if record['device_locked'] != 0:
                print('STOP: device locked or lock state unknown', file=sys.stderr, flush=True)
                break
            previous = record


if __name__ == '__main__':
    main()