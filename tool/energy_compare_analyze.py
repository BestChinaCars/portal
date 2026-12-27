#!/usr/bin/env python3
"""Summarize aligned 332 telemetry windows; exclude missing/replaced PIDs."""
import json
from pathlib import Path
import re
import statistics
import sys

ROOT = Path('/Users/saved/.hermes/cache/scratch')

def section(text, marker):
    start = '__' + marker + '__'
    if start not in text:
        return ''
    return text.split(start, 1)[1].split('__', 1)[0].strip()

def proc_stat(line):
    m = re.match(r'^(\d+) \(.*\) (.*)$', line)
    if not m:
        return None
    a = m.group(2).split()
    return int(m.group(1)), int(a[11]) + int(a[12]), int(a[19])

def device_cpu(s):
    a = section(s, 'CPU').splitlines()
    return [int(x) for x in a[0].split()[1:]] if a and a[0].startswith('cpu ') else None

def observations(path):
    rows = [json.loads(x) for x in path.read_text().splitlines()]
    parsed = []
    for r in rows:
        text = r.get('stdout', '')
        ps = {}
        for line in section(text, 'PS').splitlines()[1:]:
            a = line.split()
            if len(a) >= 3 and a[0].isdigit() and (a[-1] == r['package'] or a[-1].startswith(r['package'] + ':')):
                ps[int(a[0])] = (int(a[1]), a[-1])
        stats = {}
        for line in section(text, 'PROC').splitlines():
            item = proc_stat(line)
            if item and item[0] in ps:
                stats[item[0]] = (item[1], item[2])
        gpu = section(text, 'GPU').splitlines()
        g = None
        if gpu and re.fullmatch(r'\d+\s+\d+', gpu[0]):
            busy, total = map(int, gpu[0].split())
            if total > 0:
                g = busy / total * 100
        battery = section(text, 'BATTERY')
        m = re.search(r'temperature: (\d+)', battery)
        frequency = section(text, 'FREQ').splitlines()
        clk = section(text, 'GPUCLK').splitlines()
        parsed.append(dict(index=r['index'], time=r['host_time'], elapsed=r['elapsed_s'], exit=r.get('exit'),
                           pids=stats, ps=ps, cpu=device_cpu(text), gpu=g, gpu_raw=gpu[0] if gpu else '',
                           frequency=frequency[0] if frequency else '', gpuclk=clk[0] if clk else '',
                           temp=int(m.group(1))/10 if m else None,
                           screen=section(text, 'SCREEN').splitlines(), focus=section(text, 'FOCUS').splitlines(),
                           lock=section(text, 'LOCK').splitlines()))
    return parsed

def summary(values):
    if not values:
        return None
    v = sorted(values)
    return dict(n=len(v), min=round(v[0], 2), median=round(statistics.median(v), 2), max=round(v[-1], 2),
                p95=round(v[min(len(v)-1, int((len(v)-1)*.95))], 2))

def analyze(path):
    rows = observations(path)
    intervals = []
    for a,b in zip(rows, rows[1:]):
        dt = b['elapsed'] - a['elapsed']
        if dt <= 0 or dt > 30 or not a['pids'] or set(a['pids']) != set(b['pids']):
            continue
        if any(a['pids'][pid][1] != b['pids'][pid][1] for pid in a['pids']):
            continue
        ticks = sum(b['pids'][pid][0] - a['pids'][pid][0] for pid in a['pids'])
        if ticks < 0 or not a['cpu'] or not b['cpu']:
            continue
        delta = [y-x for x,y in zip(a['cpu'], b['cpu'])]
        total = sum(delta[:8]); idle = delta[3] + delta[4]
        intervals.append(dict(end=b['time'], app=100*ticks/100/dt,
                              busy=100*(total-idle)/total if total>0 else None))
    gpu = [r['gpu'] for r in rows if r['gpu'] is not None]
    temps = [r['temp'] for r in rows if r['temp'] is not None]
    rss = [sum(v[0] for v in r['ps'].values()) / 1024 for r in rows if r['ps']]
    return dict(file=str(path), observations=len(rows), interval_count=len(intervals),
                span_s=round(rows[-1]['elapsed']-rows[0]['elapsed'],1) if rows else 0,
                app_cpu=summary([x['app'] for x in intervals]), device_busy=summary([x['busy'] for x in intervals if x['busy'] is not None]),
                gpu_busy=summary(gpu), gpu_censored=len(rows)-len(gpu), rss_mib=summary(rss), temp_c=summary(temps),
                cpu_tails=sorted(intervals, key=lambda x:x['app'], reverse=True)[:3],
                freq_unique=sorted(set(r['frequency'] for r in rows)), clk_unique=sorted(set(r['gpuclk'] for r in rows)),
                screens=sorted(set(str(r['screen']) for r in rows)),
                locks=sorted(set(str(r['lock']) for r in rows)),
                focus=sorted(set(str(r['focus']) for r in rows)),
                process_names=sorted(set(v[1] for r in rows for v in r['ps'].values())),
                exit_codes=sorted(set(str(r['exit']) for r in rows)))

if __name__ == '__main__':
    for arg in sys.argv[1:]:
        print(json.dumps(analyze(Path(arg)), ensure_ascii=False, indent=2))