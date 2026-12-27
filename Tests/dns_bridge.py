"""Exercise the generated DNS bridge with an isolated, non-forwarding SOCKS listener."""
import json,pathlib,tempfile,subprocess,socketserver,socket,threading,time,concurrent.futures
seen=[]
class Down(socketserver.StreamRequestHandler):
    def handle(self):
        self.request.settimeout(4)
        head=self.rfile.read(2)
        if len(head)!=2 or head[0]!=5:return
        self.rfile.read(head[1])
        self.wfile.write(b'\x05\x00')
        req=self.rfile.read(4)
        if len(req)!=4:return
        kind=req[3]
        if kind==1:host=socket.inet_ntoa(self.rfile.read(4))
        elif kind==3:host=self.rfile.read(self.rfile.read(1)[0]).decode()
        else:return
        seen.append((host,int.from_bytes(self.rfile.read(2),'big')))
        self.wfile.write(b'\x05\x05\x00\x01'+b'\0'*6)
def query(kind,proto):
    return subprocess.run(['/usr/bin/dig','+short','+tries=1','+time=3',proto,'@127.0.0.1','-p',str(port),'example.com',kind],capture_output=True,timeout=6).stdout
with tempfile.TemporaryDirectory() as d,socketserver.ThreadingTCPServer(('127.0.0.1',0),Down) as s:
    threading.Thread(target=s.serve_forever,daemon=True).start()
    conf=json.loads(pathlib.Path('.build/tun.json').read_bytes())
    conf['tun']['enable']=False
    with socket.socket() as sk:
        sk.bind(('127.0.0.1',0));port=sk.getsockname()[1]
    conf['dns']['listen']='127.0.0.1:'+str(port)
    conf['proxies'][0]['port']=s.server_address[1]
    pathlib.Path(d,'config.yaml').write_text(json.dumps(conf))
    proc=subprocess.Popen(['JieFlow.app/Contents/Helpers/mihomo','-d',d],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:
        for _ in range(35):
            time.sleep(.1)
            if query('A','+notcp').startswith(b'198.18.'):break
        else:raise RuntimeError('missing local UDP reply')
        assert query('A','+tcp').startswith(b'198.18.')
        txt=query('TXT','+notcp')
        print('Fake DNS UDP+TCP verified, encrypted destinations reached SOCKS:',len(set(seen)),'TXT denied:',b'"' not in txt)
        assert seen and set(seen)<={('1.1.1.1',443),('8.8.8.8',443)} and b'"' not in txt
    finally:
        proc.terminate();proc.wait(timeout=5);s.shutdown()
