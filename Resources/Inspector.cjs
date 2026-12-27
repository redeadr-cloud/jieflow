// Explicit, one-origin development proxy. Never installs a trust anchor.
'use strict';
const http=require('node:http'), https=require('node:https'), tls=require('node:tls');
const fs=require('node:fs'), path=require('node:path'), cp=require('node:child_process');
const readline=require('node:readline'), net=require('node:net'), crypto=require('node:crypto');
const input=readline.createInterface({input:process.stdin});
const root=process.cwd(), worker=process.argv[2];
const emit=value=>process.stdout.write(JSON.stringify(value)+'\n');
const cap=1024*1024;
let options,host,port,origin,ssl,proxy,demo,listener,rules,active=0;
const safeHeaders=new Set(['accept','accept-language','content-type','content-length','content-encoding','cache-control','user-agent','server','date','x-jieflow']);
function visible(headers) {
  return Object.fromEntries(Object.entries(headers).filter(([k])=>safeHeaders.has(k.toLowerCase())).map(([k,v])=>[k,String(v).slice(0,512)]));
}
function mask(text) {
  return text.replace(/("(?:[^"]*?(?:pass(?:word)?|token|secret|cookie|api.?key|authorization|session)[^"]*)"\s*:\s*)("[^"]*"|[^,}\n]+)/gi,'$1"•••"')
      .replace(/(bearer\s+)[^\s,"]+/gi,'$1•••').slice(0,8192);
}
function cert(name, keyname) {
  const key=keyname+'.key', pem=keyname+'.pem';
  const cfg='[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=ext\n[dn]\nCN='+name.slice(0,64)+'\n[ext]\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName='+(net.isIPv4(name)?'IP:':'DNS:')+name+'\n';
  fs.writeFileSync(keyname+'.cnf',cfg,{mode:0o600});
  const invoke=(...a)=>cp.execFileSync('/usr/bin/openssl',a,{stdio:'ignore',timeout:8000});
  const caKey=keyname+'-issuer.key';
  const caConf=cfg.slice(0,cfg.indexOf('[dn]'))+'[dn]\nCN=JieFlow Temporary Debug '+crypto.randomUUID()+'\n[ext]\nbasicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n';
  fs.writeFileSync(keyname+'-ca.cnf',caConf,{mode:0o600});
  invoke('req','-x509','-newkey','rsa:2048','-nodes','-days','1','-sha256','-config',keyname+'-ca.cnf','-keyout',caKey,'-out',pem);
  invoke('req','-new','-newkey','rsa:2048','-nodes','-sha256','-config',keyname+'.cnf','-keyout',key,'-out',keyname+'.csr');
  invoke('x509','-req','-in',keyname+'.csr','-CA',pem,'-CAkey',caKey,'-set_serial','0x'+crypto.randomBytes(16).toString('hex'),'-days','1','-sha256','-extfile',keyname+'.cnf','-extensions','ext','-out',keyname+'.crt');
  const pair={key:fs.readFileSync(key),cert:fs.readFileSync(keyname+'.crt'),issuer:fs.readFileSync(pem)};
  for(const f of [caKey,key,keyname+'-ca.cnf',keyname+'.cnf',keyname+'.csr',keyname+'.crt'])fs.unlinkSync(f);
  return pair;
}
function clean(headers){
  const out={...headers};
  for(const k of ['connection','keep-alive','proxy-authenticate','proxy-authorization','proxy-connection','te','trailer','transfer-encoding','upgrade','content-length','expect']) delete out[k];
  return out;
}
function modify(headers,changes){
  if(!changes || typeof changes!=='object')return;
  for(const [k,v] of Object.entries(changes)){
    const key=k.toLowerCase();
    if(!['accept','accept-language','content-type','cache-control','user-agent'].includes(key) && !/^x-(?!api-key|auth|token)[a-z0-9-]+$/.test(key))continue;
    if(v===null)delete headers[key];
    else if(typeof v==='string' && !/[\r\n]/.test(v))headers[key]=v;
  }
}
function run(source,event,request,response){
  if(!source.trim())return {};
  // Only a plain data snapshot enters the isolated JSCore worker.
  const result=cp.spawnSync(worker,[],{input:JSON.stringify({source,event,request,response}),encoding:'utf8',timeout:1800,killSignal:'SIGKILL',maxBuffer:2*cap,env:{PATH:'/usr/bin:/bin'}});
  if(result.status!==0)throw Error('script');
  const value=JSON.parse(result.stdout);
  if(!value || typeof value!=='object')throw Error('script');
  return value;
}
async function read(stream){
  const chunks=[];let size=0;
  for await(const part of stream){
    size+=part.length;if(size>cap)throw Error('limit');
    chunks.push(part);
  }
  return Buffer.concat(chunks);
}
function view(data,headers){
  if(!data.length)return '';
  if(headers['content-encoding'] && headers['content-encoding']!=='identity')return null;
  if(!/^(text\/|application\/(?:[\w.-]+\+)?(?:json|xml|javascript))/i.test(headers['content-type']||''))return null;
  return data.toString('utf8');
}
function rewrite(url){
  if(!rules.length)return {url};
  return run(
    'const rules='+JSON.stringify(rules)+';for(const [p,r] of rules){const rx=new RegExp(p);if(rx.test($request.url)){ $done(r==="REJECT"?{reject:true}:{url:$request.url.replace(rx,r)});return;}}', 'rewrite',{url});
}
function validateURL(value) {
  const u=new URL(value,origin);
  if(u.origin!==origin || u.username || u.password || u.hash)throw Error('scope');
  return u;
}
function listen(server,p){
  return new Promise((resolve,reject)=>{server.once('error',reject);server.listen(p,'127.0.0.1',()=>resolve(server.address().port))});
}
function upstream(u,method,headers,data){
  return new Promise((resolve,reject)=>{
    const args={hostname:demo?'127.0.0.1':host,port,path:u.pathname+u.search,method,headers,agent:false,timeout:15000};
    if(demo){args.ca=demo.cert;args.servername=host}
    const out=(ssl?https:http).request(args,resolve);
    out.on('timeout',()=>out.destroy(Error('timeout')));out.on('error',reject);out.end(data);
  });
}
async function exchange(req,res){
  const start=Date.now();
  const record={kind:'flow',id:crypto.randomUUID(),method:req.method,url:origin,status:0,details:'',duration:0};
  const end=(status,headers,data)=>{
    res.writeHead(status,{...headers,connection:'close','content-length':data.length});res.end(data);record.status=status;
  };
  if(active>=12){res.writeHead(503);res.end();return}
  active++;
  try{
    const isTLS=!!req.socket.encrypted;
    const original=validateURL(req.url);
    if(isTLS!==ssl || !req.headers.host || validateURL((ssl?'https':'http')+'://'+req.headers.host).origin!==origin)throw Error('scope');
    if(!['GET','POST','HEAD','PUT','PATCH','DELETE','OPTIONS'].includes(req.method))throw Error('scope');
    record.url=origin+original.pathname;
    const h=clean(req.headers);
    h.host=original.host;h['accept-encoding']='identity';
    let body=await read(req);
    const rw=rewrite(original.href);
    if(rw.reject){record.details="规则拒绝";end(403,{},Buffer.from('Blocked by JieFlow'));return}
    let url=validateURL(rw.url||original.href);
    let method=req.method;
    const protectedData=!!(h.authorization||h.cookie||h['x-api-key']||h['x-auth-token']);
    const before={method,url:url.href,headers:visible(h),body:protectedData?null:view(body,h)};
    const reqEdit=run(options.request,'request',before);
    if(reqEdit.reject){record.details="脚本拒绝";end(403,{},Buffer.from('Blocked by script'));return}
    if(reqEdit.url)url=validateURL(reqEdit.url);
    if(['GET','POST','HEAD','PUT','PATCH','DELETE','OPTIONS'].includes(reqEdit.method))method=reqEdit.method;
    if(before.body!==null && typeof reqEdit.body==='string')body=Buffer.from(reqEdit.body);
    if(body.length>cap)throw Error('limit');
    modify(h,reqEdit.headers);
    if(body.length || ['POST','PUT','PATCH'].includes(method))h['content-length']=body.length;
    const request={url:url.href,method,headers:visible(h),body:protectedData?null:view(body,h)};
    const reply=await upstream(url,method,h,body);
    const rh=clean(reply.headers);
    let payload=await read(reply);
    let status=reply.statusCode;
    const response={status,headers:visible(rh),body:protectedData || rh['set-cookie'] ? null:view(payload,rh)};
    const edit=run(options.response,'response',request,response);
    if(typeof edit.body==='string' && response.body!==null){
      payload=Buffer.from(edit.body);delete rh.etag;delete rh['content-md5'];delete rh['last-modified'];
    }
    if(payload.length>cap)throw Error('limit');
    if(Number.isInteger(edit.status)&&edit.status>=200&&edit.status<=599)status=edit.status;
    modify(rh,edit.headers);
    if([204,304].includes(status)||method==='HEAD')payload=Buffer.alloc(0);
    const section=(name,headers,txt)=>name+'\n'+Object.entries(headers).map(([k,v])=>k+': '+v).join('\n')+'\n\n'+(txt===null?'[敏感、压缩或二进制正文已隐藏]':mask(txt));
    const result=response.body===null?null:view(payload,rh);
    record.details=section(method+' '+url.pathname,request.headers,request.body)+'\n\n'+section('HTTP '+status,visible(rh),result);
    if(result!==response.body)record.details+='\n\n改写前的响应\n'+mask(response.body||'');
    end(status,rh,payload);
  } catch(e){
    const reason={script:'脚本执行失败或超时',scope:'请求超出本次授权的目标范围',limit:'正文超过 1 MiB',timeout:'上游请求超时'}[e.message]||'上游连接或证书校验失败';
    record.details=reason;
    if(!res.headersSent&&!res.destroyed)end(e.message==='scope'?403:502,{},Buffer.from(reason));
  }finally{active--;record.duration=Date.now()-start;emit(record)}
}
async function start(o){
  options=o;ssl=o.demo||o.https;
  host=o.demo?'jieflow.test':o.host.toLowerCase();
  if(!/^[a-z0-9.-]{1,253}$/.test(host)||host.includes('..')||host.startsWith('.')||host.endsWith('.'))throw Error('host');
  port=o.demo?443:o.port;
  if(!Number.isInteger(port)||port<1||port>65535||port===o.localPort)throw Error('host');
  const target=new URL((ssl?'https':'http')+'://'+host+':'+port);
  if(target.hostname!==host)throw Error('host');
  origin=target.origin;
  rules=o.rewrite.split(/\r?\n/).map(x=>x.trim()).filter(x=>x&&!x.startsWith('#')).map(x=>{
    const fields=x.split(/\s+/);if(fields.length!==2)throw Error('rewrite');
    try{new RegExp(fields[0])}catch{throw Error('rewrite')}return fields;
  });
  if(o.demo){
    const pair=cert(host,'demo');
    demo=https.createServer(pair,async(req,res)=>{
      res.setHeader('content-type','application/json; charset=utf-8');
      res.end(JSON.stringify({path:req.url,method:req.method,flag:req.headers['x-jieflow']||'none',result:'original'}));
    });
    demo.cert=pair.issuer;
    port=await listen(demo,0);
  }
  const pair=ssl?cert(host,'JieFlow'):null;
  if(ssl)listener=https.createServer({...pair,ALPNProtocols:['http/1.1']},exchange);
  proxy=http.createServer(exchange);
  proxy.on('connect',(req,socket,head)=>{
    socket.on('error',()=>{});
    if(!ssl||req.url.toLowerCase()!==host+':'+(target.port||443)){
      socket.end('HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n');return;
    }
    socket.write('HTTP/1.1 200 Connection Established\r\n\r\n');
    if(head.length)socket.unshift(head);
    listener.emit('connection',socket);
  });
  await listen(proxy,o.localPort);
  emit({kind:'ready',origin,port:o.localPort,ssl});
}
function probe(){
  if(!demo)return;
  const req=http.request({hostname:'127.0.0.1',port:options.localPort,method:'CONNECT',path:host+':443',agent:false});
  req.on('connect',(res,socket)=>{
    const s=tls.connect({socket,servername:host,ca:fs.readFileSync('JieFlow.pem')},()=>{
      s.write('GET /v1/hello HTTP/1.1\r\nHost: '+host+'\r\nConnection: close\r\n\r\n');
    });
    s.on('error',()=>emit({kind:'error',error:'probe'}));s.resume();
  });
  req.on('error',()=>emit({kind:'error',error:'probe'}));req.end();
}
input.on('line',async text=>{
  try{
    const obj=JSON.parse(text);
    if(!options)await start(obj);
    else if(obj.probe)probe();
  }catch(e){emit({kind:'error',error:e.code==='EADDRINUSE'?'port':e.message==='rewrite'?'rewrite':'init'});process.exitCode=1;input.close()}
});
input.on('close',()=>process.exit());
