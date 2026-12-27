"""Fetch the upstream arm64 release and check the published digest before use."""
import concurrent.futures, hashlib, gzip, pathlib, subprocess, sys
from pathlib import Path
base=Path(__file__).resolve().parents[1]/".build"
base.mkdir(exist_ok=True)
url="https://github.com/MetaCubeX/mihomo/releases/download/v1.19.36/mihomo-darwin-arm64-v1.19.36.gz"
digest="49ef7ee8877093f645c1c3b233af7846411591fca2c02c95e9626ae558536acb"
size=22903729
chunk=512*1024
curl=["/usr/bin/curl","-fsSL","--proto","=https","--connect-timeout","12","--retry","1"]
def fetch(start):
    end=min(size,start+chunk)
    out=base/f"partial-{start}"
    prev=base/f"core.part{start}"
    if prev.exists() and not out.exists():
        out.write_bytes(prev.read_bytes())
    if not out.exists():
        out.touch()
    cursor=start+out.stat().st_size
    for _ in range(20):
        if cursor==end:
            print(f"Verified length at {start}",flush=True)
            return out
        last=min(cursor+131072,end)-1
        step=subprocess.run(curl[:4]+["--connect-timeout","8","--max-time","24","--range",f"{cursor}-{last}","--max-filesize","131072",target],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL)
        if 0<len(step.stdout)<=last-cursor+1:
            with out.open("ab") as f: f.write(step.stdout)
            cursor+=len(step.stdout)
    raise RuntimeError(f"Could not fetch range {start}")
if __name__=="__main__":
    if len(sys.argv)>1:
        data=Path(sys.argv[1]).read_bytes()
    else:
        target=subprocess.check_output(curl+["-I","-o","/dev/null","--max-time","30","-w","%{url_effective}",url]).decode()
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            data=b"".join(p.read_bytes() for p in pool.map(fetch,range(0,size,chunk)))
    if hashlib.sha256(data).hexdigest()!=digest:
        raise RuntimeError("Checksum mismatch")
    exe=base/"mihomo"
    binary=gzip.decompress(data)
    if hashlib.sha256(binary).hexdigest()!="ab7097e9c93227b6f60db8640b3a5057d87e6120ccaaced8f3a4f2381569618d":
        raise RuntimeError("Unpacked binary checksum mismatch")
    exe.write_bytes(binary)
    exe.chmod(0o755)
    subprocess.run([str(exe),"-v"],check=True)
