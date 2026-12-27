import http.server, threading, subprocess, pathlib, sys
from functools import partial
class Fixture(http.server.BaseHTTPRequestHandler):
    def do_CONNECT(self):
        self.send_response(200,"Connection established")
        self.end_headers()
        self.handle_one_request()
        self.close_connection=True
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length","1")
        self.end_headers()
        self.wfile.write(self.server.marker)
    do_HEAD=do_GET
    def log_message(self,*args): pass
ports=[]
for name in (b"A",b"B"):
    server=http.server.ThreadingHTTPServer(("127.0.0.1",0),Fixture)
    server.marker=name
    threading.Thread(target=server.serve_forever,daemon=True).start()
    ports.append(str(server.server_port))
project=pathlib.Path(__file__).resolve().parents[1]
core=pathlib.Path(sys.argv[1]).resolve() if len(sys.argv)>1 else project/"JieFlow.app/Contents/Helpers/JieFlowRunner"
result=subprocess.run([str(project/".build/smoke"),str(core),*ports],timeout=45)
sys.exit(result.returncode)
