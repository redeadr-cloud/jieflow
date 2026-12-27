"""Local-only SOCKS domain forwarding, Edge DNS transaction and failure tests."""
import socket, socketserver, subprocess, tempfile, pathlib, threading, json, time, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
binary='/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge'
seen=[]
done=threading.Event()
class Socks(socketserver.StreamRequestHandler):
    def handle(self):
        self.request.settimeout(6)
        hi=self.rfile.read(2)
        if len(hi)!=2 or hi[0]!=5:return
        self.rfile.read(hi[1]);self.wfile.write(b'\x05\x00')
        header=self.rfile.read(4)
        if header!=b'\x05\x01\x00\x03':return
        domain=self.rfile.read(self.rfile.read(1)[0]).decode()
        port=self.rfile.read(2)
        if domain not in ['first.jieflow.test','second.jieflow.test']:return
        seen.append(domain)
        if domain.startswith('second.'): return
        self.wfile.write(b'\x05\x00\x00\x01\x7f\x00\x00\x01'+port)
        if not self.rfile.readline().startswith(b'GET '):return
        self.wfile.write(b'HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK')
class Page(BaseHTTPRequestHandler):
    def log_message(self,*args):pass
    def do_GET(self):
        self.send_response(200);self.send_header('Content-Type','text/html');self.end_headers()
        self.wfile.write(b"""<title>JieFlow DNS test</title><script>
        async function run(){
          let ok=false,blocked=false;
          try{ok=(await (await fetch('http://first.jieflow.test/check')).text())==='OK'}catch(e){}
          try{await fetch('http://second.jieflow.test/check')}catch(e){blocked=true}
          await fetch('/result',{method:'POST',body:JSON.stringify([ok,blocked])});
        }
        setTimeout(run,1200)</script>""")
    def do_POST(self):
        self.server.out=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.send_response(204);self.end_headers();done.set()
s=socketserver.ThreadingTCPServer(('127.0.0.1',0),Socks);s.daemon_threads=True
web=ThreadingHTTPServer(('127.0.0.1',0),Page)
for srv in [s,web]:threading.Thread(target=srv.serve_forever,daemon=True).start()
with tempfile.TemporaryDirectory() as tmp:
    log=pathlib.Path(tmp)/'testlog.json'
    args=[binary,'--user-data-dir='+tmp,'--no-first-run','--no-default-browser-check','--disable-sync','--disable-component-update','--disable-background-networking','--log-net-log='+str(log),'--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1','--proxy-server=socks5://127.0.0.1:'+str(s.server_address[1]),'--disable-quic','--load-extension='+str(pathlib.Path('EdgePrivacy').resolve()),'http://127.0.0.1:'+str(web.server_port)]
    if '--desktop' not in sys.argv:args.insert(1,'--headless')
    p=subprocess.Popen(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:assert done.wait(17),'test timed out'
    finally:
        p.terminate();p.wait(timeout=6);web.shutdown();s.shutdown()
    info=json.loads(log.read_bytes())
    types=info['constants']['logEventTypes']
    dns={v for k,v in types.items() if k.startswith('DNS_TRANSACTION') or k.startswith('HOST_RESOLVER_SYSTEM_TASK')}
    local=sum(1 for e in info['events'] if e['type'] in dns and 'jieflow.test' in str(e.get('params',{})))
    print("SOCKS received both test domain names:",len(set(seen))==2,"Edge DNS events naming test domains:",local,"proxy OK / failure blocked:",web.out)
    assert len(set(seen))==2 and local==0 and web.out==[True,True]
