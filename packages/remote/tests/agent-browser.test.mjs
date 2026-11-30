import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {once} from 'node:events';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {openAgentBrowser} from '../src/agent-browser.mjs';

const parse = response => JSON.parse(response.content[0].text);
const rootFor = async t => {
  const root=await fs.mkdtemp(path.join(os.tmpdir(),'agentgo-browser-'));
  t.after(()=>fs.rm(root,{recursive:true,force:true}));
  return root;
};
const id = 'A'.repeat(32);

function fixture(root) {
  const calls=[];
  const browser=openAgentBrowser({ directory:root,data:root,chrome:'/example/chrome', invoke:async (binary,args,options)=>{
    calls.push({binary,args,options});
    let data={};
    if(args.includes('list'))data={tabs:[{targetId:id,active:true,url:'https://example.test/path?token=private'}]};
    if(args.includes('snapshot'))data={snapshot:'- button "Upload" [ref=e1]'};
    if(args.includes('eval'))data={result:'https://example.test'};
    if(args.includes('upload'))data={uploaded:1};
    return {stdout:JSON.stringify({success:true,data})};
  }});
  return {browser,calls};
}

test('browser tools are bounded, explicitly scoped, and cannot run arbitrary code or disclose URL query tokens',async t=>{
  const f=fixture(await rootFor(t)),b=await f.browser;
  const tools=await b.listTools();
  assert.ok(!tools.some(x=>/eval|run|cookie|session/i.test(x.name)));
  await assert.rejects(b.callTool('browser_navigate',{url:'file:///etc/passwd'}),/absolute HTTP|HTTP\(S\)/);
  await assert.rejects(b.callTool('browser_click',{tabId:id,ref:'e1'}),/fresh snapshot/);
  await assert.rejects(b.callTool('browser_click',{tabId:'elsewhere',ref:'e1'}));
  await assert.rejects(b.callTool('browser_get_state',{tabId:'B'.repeat(32)}),/no longer open/);
  assert.equal(parse(await b.callTool('browser_list_tabs')).tabs[0].url,'https://example.test/path');
  await b.callTool('browser_get_state',{tabId:id});
  await b.callTool('browser_click',{tabId:id,ref:'e1'});
  await assert.rejects(b.callTool('browser_click',{tabId:id,ref:'e1'}),/fresh snapshot/);
  const e=f.calls.at(-1).options.env;
  assert.equal(e.AGENTGO_BROWSER_NO_SANDBOX,'0');assert.equal(e.CI,undefined);assert.equal(e.OPENAI_API_KEY,undefined);
});

test('upload only attaches explicitly named private files to the exact origin, including within an iframe',async t=>{
  const root=await rootFor(t),f=fixture(root),b=await f.browser;
  const {directory}=parse(await b.callTool('browser_upload_directory'));
  const local=path.join(directory,'release.app'); await fs.writeFile(local,'dummy');
  await fs.symlink(local,path.join(directory,'symlink.app'));
  await fs.link(local,path.join(directory,'hardlink.app'));
  const parameters={tabId:id,frame:'iframe',origin:'https://example.test',input:'input[type=file]'};
  for(const file of ['../release.app','/release.app','symlink.app','hardlink.app','release.app'])
    await assert.rejects(b.callTool('browser_upload',{...parameters,files:[file]}),/regular file|basename/);
  await fs.unlink(path.join(directory,'hardlink.app'));
  await assert.rejects(b.callTool('browser_upload',{...parameters,origin:'https://other.test',files:['release.app']}),/expected origin/);
  assert.deepEqual(parse(await b.callTool('browser_upload',{...parameters,files:['release.app']})),{attached:1,tabId:id,checkPage:true});
  const attach=f.calls.filter(c=>c.args.includes('upload'));
  assert.equal(attach.length,1);assert.deepEqual(attach[0].args.slice(-4),['upload','--',parameters.input,local]);
});

test('Chrome launch guard rejects automatic unsandboxed startup without an explicit setting',async t=>{
  const root=await rootFor(t);
  await openAgentBrowser({directory:root,data:root,chrome:'/usr/bin/true'});
  const run=promisify(execFile), launch=path.join(root,'launch-chrome');
  const env={AGENTGO_CHROME_REAL:'/usr/bin/true',AGENTGO_BROWSER_NO_SANDBOX:'0'};
  await run(launch,['--headless'],{env});
  await assert.rejects(run(launch,['--headless','--no-sandbox'],{env}),error=>error.code===126);
  await run(launch,['--headless','--no-sandbox'],{env:{...env,AGENTGO_BROWSER_NO_SANDBOX:'1'}});
});

test('real agent-browser: independent profiles, tab selection, iframe upload, screenshot, and restart',{
  skip:!process.env.AGENTGO_TEST_BROWSER_PLUGIN||!process.env.AGENTGO_TEST_CHROME,timeout:70000,
},async t=>{
  const root=await rootFor(t);
  let receivedBytes=0;
  const fixtureBytes=185*1024*1024;
  const server=http.createServer((request,response)=>{
    if(request.method==='POST'){
      request.on('data',chunk=>{receivedBytes+=chunk.length;});
      request.on('end',()=>{response.end('ok');});return;
    }
    response.setHeader('Content-Type','text/html');
    if(request.url==='/cookie'){
      response.setHeader('Set-Cookie','browser-fixture=authorized; Path=/; Max-Age=600');
      response.end('<p>Profile initialized</p>');return;
    }
    if(request.url==='/cookie-state'){
      response.end(request.headers.cookie?.includes('browser-fixture=authorized')?'<p>Persisted cookie</p>':'<p>No saved cookie</p>');return;
    }
    if(request.url==='/frame')response.end('<button onclick="document.body.append(\'Frame clicked\')">Frame action</button>'+
      '<input id="upload" type="file" onchange="fetch(\'/receive\',{method:\'POST\',body:this.files[0]}).then(()=>{document.body.append(\'File received\')})">');
    else response.end('<button onclick="document.querySelector(\'output\').textContent=\'Clicked\'">Act</button><output></output><iframe src="/frame"></iframe>');
  }).listen(0,'127.0.0.1');
  await once(server,'listening'); t.after(()=>{server.closeAllConnections();server.close();});
  const origin=`http://127.0.0.1:${server.address().port}`;
  const options={directory:process.env.AGENTGO_TEST_BROWSER_PLUGIN,chrome:process.env.AGENTGO_TEST_CHROME,
    noSandbox:process.env.AGENTGO_TEST_NO_SANDBOX==='1'};
  let b=await openAgentBrowser({...options,data:path.join(root,'first')});
  const other=await openAgentBrowser({...options,data:path.join(root,'second')});
  try{
    const {tabId}=parse(await b.callTool('browser_navigate',{url:origin}));
    assert.match(tabId,/^[a-fA-F0-9]{32}$/);
    assert.ok(!(parse(await other.callTool('browser_list_tabs')).tabs).some(tab=>tab.tabId===tabId));
    const page=parse(await b.callTool('browser_get_state',{tabId}));
    const ref=page.snapshot.match(/button "Act" \[ref=(e\d+)\]/)[1];
    await b.callTool('browser_click',{tabId,ref});
    assert.match(parse(await b.callTool('browser_wait',{tabId,contains:'Clicked'})).snapshot,/Clicked/);
    const inFrame=parse(await b.callTool('browser_get_state',{tabId,frame:'iframe'})).snapshot;
    const frameRef=inFrame.match(/button "Frame action" \[ref=(e\d+)\]/)[1];
    await b.callTool('browser_click',{tabId,ref:frameRef});
    await b.callTool('browser_wait',{tabId,frame:'iframe',contains:'Frame clicked'});
    const {directory}=parse(await b.callTool('browser_upload_directory'));
    const file=await fs.open(path.join(directory,'release.app'),'w');
    try{await file.truncate(fixtureBytes);}finally{await file.close();}
    assert.equal(parse(await b.callTool('browser_upload',{tabId,frame:'iframe',input:'#upload',origin,files:['release.app']})).attached,1);
    assert.match(parse(await b.callTool('browser_wait',{tabId,frame:'iframe',contains:'File received'})).snapshot,/File received/);
    assert.equal(receivedBytes,fixtureBytes);
    assert.equal((await b.callTool('browser_screenshot',{tabId})).content[0].mimeType,'image/jpeg');
    await b.callTool('browser_navigate',{tabId,url:origin+'/cookie'});
    const otherId=parse(await other.callTool('browser_navigate',{url:origin+'/cookie-state'})).tabId;
    await other.callTool('browser_wait',{tabId:otherId,contains:'No saved cookie'});
    await b.close(); b=await openAgentBrowser({...options,data:path.join(root,'first')});
    const reopened=parse(await b.callTool('browser_navigate',{url:origin+'/cookie-state'})).tabId;
    await b.callTool('browser_wait',{tabId:reopened,contains:'Persisted cookie'});
  }finally{await Promise.allSettled([b.close(),other.close()]);}
});
