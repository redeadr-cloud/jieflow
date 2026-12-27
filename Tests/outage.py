"""Check the actual route and HTTPS transfer results after the disposable proxy exits."""
import os,subprocess,sys,concurrent.futures
def run(cmd):
    return subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=7)
def test(url):
    p=run(['/usr/bin/curl','-qsSf','--noproxy','*','--proxy','','--connect-timeout','3','--max-time','4',url])
    return len(p.stdout)>0
def txt():
    p=run(['/usr/bin/dig','+tries=1','+time=3','+short','whoami.ds.akahelp.net','TXT'])
    return b'"ns"' in p.stdout
route=run(['/sbin/route','-n','get','192.0.2.1']).stdout
tunnel=('interface: '+sys.argv[1]).encode() in route
with concurrent.futures.ThreadPoolExecutor(4) as q:
    dns=q.submit(txt)
    load=list(q.map(test,['https://www.cloudflare.com/cdn-cgi/trace','https://checkip.amazonaws.com/','https://api.ipify.org/']))
    answered=dns.result()
    print('outage: route retained',tunnel,'HTTPS successes',sum(load),'TXT answered',answered,flush=True)
    sys.exit(0 if tunnel and not any(load) and not answered else 1)
