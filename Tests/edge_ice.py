"""Exercise the installed Edge with a loopback page and a local STUN sink.
No personal profile or external WebRTC server is used. Report only counters.
"""
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
import sys, socket, threading, subprocess, tempfile, pathlib, json, os, time
binary='/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge'
policy="disable_non_proxied_udp"
def test(mode):
    sock=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
    sock.bind(('127.0.0.1',0));sock.settimeout(.3)
    datagrams=[];counts=[];event=threading.Event()
    def monitor():
        while not event.is_set():
            try:
                data,_=sock.recvfrom(4096)
                if data[:2]==b'\x00\x01' and data[4:8]==b'\x21\x12\xa4\x42':datagrams.append(True)
            except socket.timeout:pass
            except OSError:return
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            body=b"""<!doctype html><title>Local ICE test</title><script>
            setTimeout(()=>{let total=0, host=0, raw=0, done=false;
            let pc=new RTCPeerConnection({iceServers:[{urls:'stun:127.0.0.1:PORT'}]});
            pc.onicecandidate=e=>{if(e.candidate){total++;if(e.candidate.type==='host'){host++;if(!String(e.candidate.address).endsWith('.local'))raw++}}};
            pc.createDataChannel('privacy');
            pc.createOffer().then(o=>pc.setLocalDescription(o)).then(()=>{
             setTimeout(()=>{pc.close();fetch('/counts',{method:'POST',body:JSON.stringify([total,host,raw])})},3000)
            });
            },1700)</script>""".replace(b'PORT',str(sock.getsockname()[1]).encode())
            self.send_response(200);self.send_header("Content-Type","text/html");self.end_headers();self.wfile.write(body)
        def do_POST(self):
            counts.extend(json.loads(self.rfile.read(int(self.headers['Content-Length']))))
            self.send_response(204);self.end_headers();event.set()
        def log_message(self,*args): pass
    srv=ThreadingHTTPServer(('127.0.0.1',0),Handler)
    for task in [srv.serve_forever,monitor]:threading.Thread(target=task,daemon=True).start()
    with tempfile.TemporaryDirectory() as tmp:
        args=[binary,'--user-data-dir='+tmp,'--headless','--disable-sync','--no-default-browser-check','--no-first-run','--disable-background-networking','--disable-component-update','--proxy-server=http://127.0.0.1:1','--proxy-bypass-list=jieflow.test','--host-resolver-rules=MAP jieflow.test 127.0.0.1']
        if '--desktop' in sys.argv:args.remove('--headless')
        if mode:
            args+=['--disable-quic','--load-extension='+str(pathlib.Path('EdgePrivacy').resolve())]
        args+=['http://jieflow.test:'+str(srv.server_port)+'/']
        p=subprocess.Popen(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        try:
            if not event.wait(16):raise RuntimeError('Edge failed to complete test')
        finally:
            event.set();srv.shutdown();sock.close()
            p.terminate()
            try:p.wait(timeout=4)
            except subprocess.TimeoutExpired:p.kill();p.wait()


        print('Protected' if mode else 'Default','STUN packets:',len(datagrams),'total, host, numerical host:',counts,flush=True)
    return len(datagrams),counts
a,b=test(False)
c,d=test(True)
assert a>0 and c==0 and d[2]==0, 'No verified difference'
