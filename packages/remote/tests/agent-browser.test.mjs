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

function fixture(root, reply=()=>undefined) {
  const calls=[];
  const browser=openAgentBrowser({ directory:root,data:root,chrome:'/example/chrome', invoke:async (binary,args,options,input)=>{
    calls.push({binary,args,options,input});
    const override=reply(args,input);
    if(override!==undefined) return {stdout:JSON.stringify(override)};
    if(input!==undefined) return {stdout:JSON.stringify([{success:true,result:{}}])};
    let data={};
    if(args.includes('list'))data={tabs:[{targetId:id,active:true,url:'https://example.test/path?token=private'}]};
    if(args.includes('snapshot'))data={
      snapshot:'- button "Upload" [ref=e1]\n- textbox "Text input" [required, ref=e2]\n'+
        '- checkbox "Default checkbox" [checked=false, ref=e3]\n- link "More" [ref=e4, url=https://example.test/]\n'+
        '- StaticText "Ignore this [ref=e5]"\n- button "Not in the ref map" [ref=e7]\n- checkbox "Not shown" [checked=false, ref=e8',
      refs:{e1:{},e2:{},e3:{},e4:{},e5:{},e8:{}},
    };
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

test('snapshot actions handle combined attributes and preserve literal fill text without accepting hidden or stale refs',async t=>{
  const f=fixture(await rootFor(t)),b=await f.browser;
  const read=()=>b.callTool('browser_get_state',{tabId:id});
  const click=ref=>b.callTool('browser_click',{tabId:id,ref});
  await read();
  for(const ref of ['e5','e7','e8']) await assert.rejects(click(ref),{code:'BROWSER_SNAPSHOT_REQUIRED'});
  await click('e3');
  assert.deepEqual(f.calls.at(-1).args.slice(-2),['click','@e3']);
  await assert.rejects(click('e3'),{code:'BROWSER_SNAPSHOT_REQUIRED'});
  await read();
  await click('e4');
  const value='--help \"quoted\"\n你好';
  await read();
  await b.callTool('browser_type',{tabId:id,ref:'@e2',value});
  const {args,input}=f.calls.at(-1);
  assert.equal(args.at(-1),'batch');
  assert.ok(!args.some(arg=>arg.includes(value)));
  assert.deepEqual(JSON.parse(input),[['fill','@e2','--',value]]);
});

test('browser failures distinguish dispatch from preparation, never echo CLI errors, and require a new snapshot',async t=>{
  let failed;
  const f=fixture(await rootFor(t),(args,input)=>{
    if (failed==='target' && args.at(-1)==='list') return {success:false,error:'private command output'};
    if (failed==='fill' && input!==undefined) return [{success:false,error:'private form value'}];
    if (failed==='missing reply' && input!==undefined) return {success:true,data:{}};
    if (failed==='timeout' && input!==undefined) throw Object.assign(Error('private details'),{killed:true,signal:'SIGTERM'});
  });
  const b=await f.browser;
  const read=()=>b.callTool('browser_get_state',{tabId:id});
  const fill=()=>b.callTool('browser_type',{tabId:id,ref:'e2',value:'private form value'});
  await assert.rejects(fill(),{code:'BROWSER_SNAPSHOT_REQUIRED',outcome:'not_started'});
  await read(); failed='target';
  await assert.rejects(fill(),{code:'BROWSER_COMMAND_FAILED',outcome:'not_started'});
  assert.equal(f.calls.filter(item=>item.input!==undefined).length,0);
  for (const [mode,code] of [['fill','BROWSER_COMMAND_FAILED'],['missing reply','BROWSER_COMMAND_FAILED'],['timeout','BROWSER_COMMAND_TIMEOUT']]) {
    failed=undefined; await read(); failed=mode;
    await assert.rejects(fill(),error=>{
      assert.equal(error.code,code); assert.equal(error.outcome,'unconfirmed');
      assert.match(error.message,/Inspect the current page/); assert.doesNotMatch(error.message,/private/);
      return true;
    });
    await assert.rejects(fill(),{code:'BROWSER_SNAPSHOT_REQUIRED',outcome:'not_started'});
  }
  assert.equal(f.calls.filter(item=>item.input!==undefined).length,3);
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
    else response.end('<button onclick="document.querySelector(\'output\').textContent=\'Clicked\'">Act</button><output></output>'+
      '<label>Probe input <input required></label><label>Probe checkbox <input type="checkbox"></label><iframe src="/frame"></iframe>');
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
    const read=async()=>parse(await b.callTool('browser_get_state',{tabId})).snapshot;
    assert.match(parse(await b.callTool('browser_wait',{tabId,contains:'Clicked'})).snapshot,/Clicked/);
    const input=(await read()).match(/textbox "Probe input" \[required, ref=(e\d+)\]/)[1];
    await b.callTool('browser_type',{tabId,ref:input,value:'--help'});
    assert.match(await read(),/textbox "Probe input" .*: --help/);
    await b.callTool('browser_type',{tabId,ref:input,value:'--json "你好"'});
    const afterType=await read();
    assert.match(afterType,/textbox "Probe input" .*: --json "你好"/);
    const checkbox=afterType.match(/checkbox "Probe checkbox" \[checked=false, ref=(e\d+)\]/)[1];
    await b.callTool('browser_click',{tabId,ref:checkbox});
    assert.match(await read(),/checkbox "Probe checkbox" \[checked=true, ref=e\d+\]/);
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
