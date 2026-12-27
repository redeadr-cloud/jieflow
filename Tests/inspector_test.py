import tempfile, pathlib, subprocess, json, os, ssl, socket, http.client, shutil, select, sys, http.server, threading
base=pathlib.Path(__file__).resolve().parents[1]
bundle=base/('.build/JieFlow.app/Contents' if '--staged' in sys.argv else 'JieFlow.app/Contents')
packed='--app' in sys.argv
args=[bundle/'Helpers/node',bundle/'Resources/Inspector.cjs',bundle/'Helpers/Script'] if packed else [shutil.which("node"),base/'Resources/Inspector.cjs',base/'.build/Script']
def port():
    with socket.socket() as s:
        s.bind(('127.0.0.1',0))
        return s.getsockname()[1]
def send(data):
    p.stdin.write(json.dumps(data)+'\n');p.stdin.flush()
def read():
    assert select.select([p.stdout],[],[],12)[0], "No reply"
    line=p.stdout.readline()
    assert line,"Worker exited"
    return json.loads(line)
def visit(uri, trust=True):
    ctx=ssl.create_default_context(cafile=str(pathlib.Path(tmp)/'JieFlow.pem')) if trust else ssl.create_default_context()
    conn=http.client.HTTPSConnection('127.0.0.1',local,context=ctx,timeout=5)
    conn.set_tunnel('jieflow.test',443)
    conn.request('GET',uri,headers={'Host':'jieflow.test'})
    r=conn.getresponse()
    data=r.read()
    conn.close()
    return r.status,data
with tempfile.TemporaryDirectory() as tmp:
    local=port()
    with subprocess.Popen(args,cwd=tmp,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as p:
        send(dict(host='jieflow.test',demo=True,https=True,port=443,localPort=local,
                 request='$done({headers:{"X-JieFlow":"ok"}});',
                 response='$done({body:$response.body.replace("original","changed")});',
                 rewrite='/v1/ /v2/\n/denied REJECT\n/outside https://other.invalid/'))
        assert read()['kind']=='ready'
        try: visit('/test',False)
        except ssl.SSLCertVerificationError: pass
        else: raise AssertionError('Certificate should not be globally trusted')
        status,body=visit('/v1/hello')
        print(status,body)
        assert status==200 and json.loads(body)=={'path':'/v2/hello','method':'GET','flag':'ok','result':'changed'}
        record=read()
        assert 'original' in record['details'] and 'changed' in record['details']
        assert visit('/denied')[0]==403
        assert read()['status']==403
        assert visit('/outside')[0]==403
        assert read()['status']==403
        send({'probe':True})
        assert read()['status']==200
        print('PASS isolated TLS, untrusted by default, rewrite, scope, reject, JS, built-in probe')
    class Test(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200);self.send_header('Content-Type','application/json');self.end_headers()
            self.wfile.write(b'{"token":"test-secret"}')
        def log_message(self,*args):pass
    server=http.server.HTTPServer(('127.0.0.1',0),Test)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    with subprocess.Popen(args,cwd=tmp,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as p:
        send(dict(host='127.0.0.1',demo=False,https=False,port=server.server_port,localPort=local,request='',response='',rewrite=''))
        assert read()['kind']=='ready'
        conn=http.client.HTTPConnection('127.0.0.1',local,timeout=4)
        conn.request('GET','http://127.0.0.1:%s/path?query=hidden'%server.server_port)
        assert conn.getresponse().status==200
        record=read();assert 'test-secret' not in str(record) and 'hidden' not in str(record)
        print('PASS custom HTTP endpoint, masked query and JSON field')
