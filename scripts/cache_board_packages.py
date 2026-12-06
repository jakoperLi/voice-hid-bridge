"""Cache pinned official board packages with resumable, SHA-256 verified downloads.

Run after arduino core update-index. This does not flash a device.
"""
import concurrent.futures as futures
import argparse
import hashlib
import json
import subprocess
import time
from pathlib import Path

root = Path(__file__).resolve().parents[1] / '.tools'
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--china-mirror', action='store_true', help='Use Espressif official dl.espressif.cn mirror; keep original checksums')
options = parser.parse_args()
packages = []
for path in (root / 'arduino').glob('package*_index.json'):
    packages.extend(json.loads(path.read_text())['packages'])
esp = next(p for p in packages if p['name'] == 'esp32')
platform = next(p for p in esp['platforms'] if p['version'] == '3.3.2')
assets = [platform]
for dep in platform['toolsDependencies']:
    package = next(p for p in packages if p['name'] == dep['packager'])
    tool = next(t for t in package['tools'] if t['name'] == dep['name'] and t['version'] == dep['version'])
    hosts = ['arm64-apple-darwin', 'aarch64-apple-darwin', 'x86_64-apple-darwin', 'i386-apple-darwin', 'i386-apple-darwin11', 'all']
    asset = next((s for host in hosts for s in tool['systems'] if s['host'] == host), None)
    if asset is None:
        raise ValueError((dep, [s['host'] for s in tool['systems']]))
    assets.append(asset)

if options.china_mirror:
    for asset in assets:
        if asset['url'].startswith('https://github.com/espressif/'):
            asset['url'] = asset['url'].replace('https://github.com/espressif/',
                                              'https://dl.espressif.cn/github_assets/espressif/', 1)

cache = root/'downloads'/'packages'
cache.mkdir(parents=True, exist_ok=True)
chunks = root/'range-parts'
chunks.mkdir(exist_ok=True)
def valid(asset, path):
    if not path.exists() or path.stat().st_size != int(asset['size']):
        return False
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024*1024), b''):
            digest.update(block)
    return digest.hexdigest() == asset['checksum'].split(':')[1]
def fetch_part(asset, start, end, path):
    if path.exists() and path.stat().st_size == end-start+1:
        return
    have = path.stat().st_size if path.exists() else 0
    if have > end-start+1:
        path.unlink(); have = 0
    while have < end-start+1:
        begin = start+have
        stop = min(begin+1024*1024-1,end)
        temp = path.with_name(path.name+'.resuming')
        for attempt in range(6):
            result = subprocess.run(['curl','--silent','--show-error','--fail','--location','--max-time','60',
                         '--range',f'{begin}-{stop}',asset['url'],'-o',str(temp)])
            if result.returncode == 0 and temp.stat().st_size == stop-begin+1:
                break
            time.sleep(min(attempt+1,5))
        else:
            raise ValueError(f'Could not resume {path.name}')
        with path.open('ab') as output:
            output.write(temp.read_bytes())
        temp.unlink()
        have += stop-begin+1
    if path.stat().st_size != end-start+1:
        raise ValueError(f'Invalid range length: {path.name}')

tasks = []
size = 8*1024*1024
assets.sort(key=lambda a: ('riscv' in a['archiveFileName'] or 'gdb' in a['archiveFileName'], int(a['size'])))
with futures.ThreadPoolExecutor(max_workers=12) as pool:
    for a in assets:
        dest = cache/a['archiveFileName']
        if valid(a,dest):
            print('CACHE',dest.name,flush=True)
            continue
        parts = []
        for start in range(0,int(a['size']),size):
            end = min(start+size,int(a['size']))-1
            part = chunks/(dest.name+f'.{start}')
            parts.append(part)
            tasks.append(pool.submit(fetch_part,a,start,end,part))
        a['_parts'] = parts
    errors = []
    for i, future in enumerate(futures.as_completed(tasks),1):
        try:
            future.result()
        except Exception as error:
            errors.append(str(error))
        if i % 10 == 0 or i == len(tasks):
            print(f'CHUNKS {i}/{len(tasks)} errors={len(errors)}',flush=True)
    if errors:
        raise RuntimeError(errors)
for a in assets:
    if '_parts' not in a:
        continue
    dest = cache/a['archiveFileName']
    temp = dest.with_name(dest.name+'.assembling')
    with temp.open('wb') as output:
        for part in a['_parts']:
            with part.open('rb') as source:
                while data := source.read(1024*1024):
                    output.write(data)
    if not valid(a,temp):
        raise ValueError(f'Checksum mismatch: {dest.name}')
    temp.replace(dest)
    print('VERIFIED',dest.name,flush=True)
    for part in a['_parts']:
        part.unlink()
