# throwaway: repeat the controller source test and record the stacks of a stalled run
import collections, glob, os, subprocess, threading, time
exe = os.path.abspath('build/p/opennow-controllersources-tests')
env = dict(os.environ, QT_QPA_PLATFORM='offscreen')
results, lock, traces = [], threading.Lock(), []
def loop(end):
    while time.time() < end:
        s = time.time()
        p = subprocess.Popen([exe, '-o', '-,txt'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
        try:
            out, _ = p.communicate(timeout=18); r = 'ok' if p.returncode == 0 else 'fail'
        except subprocess.TimeoutExpired:
            t = subprocess.run(['sample', str(p.pid), '2', '-mayDie'], capture_output=True, text=True).stdout
            try: out, _ = p.communicate(timeout=60); r = 'slow'
            except subprocess.TimeoutExpired: p.kill(); out, _ = p.communicate(); r = 'HANG'
            traces.append(t)
        with lock: results.append((r, round(time.time() - s, 1), out))
for workers, seconds in ((1, 60), (4, 100), (8, 60)):
    results.clear(); end = time.time() + seconds
    ts = [threading.Thread(target=loop, args=(end,)) for _ in range(workers)]
    [t.start() for t in ts]; [t.join() for t in ts]
    print(workers, 'at once:', dict(collections.Counter(r[0] for r in results)), sorted(r[1] for r in results), flush=True)
    for r in [r for r in results if r[0] != 'ok'][:2]: print(r[0], r[1], r[2][-1500:], flush=True)
for t in traces[:3]: print('=== TRACE\n' + t[:14000], flush=True)
