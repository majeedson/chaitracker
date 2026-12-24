// Exercise the actual phone layout in Chromium, including forms and long content.
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs/promises';
import {spawn} from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
const root=new URL('../../',import.meta.url);
const html=String.raw`<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/src/styles.css"><style>body{margin:0;padding:14px;min-width:0}main{max-width:900px;margin:auto;min-width:0}</style></head><body><main class="module-view card"><div class="attendance-page attendance-admin"><section class="summary-section"><details class="attendance-records" open><summary>Attendance</summary><div id="attendanceList"></div></details></section></div></main><script id="result" type="application/json"></script><script type="module">
import {attendanceCardHtml,bindAttendanceSession} from '/src/attendanceSessions.js';
import {staffAvatar} from '/src/staffAvatars.js';
const now=Date.parse('2026-12-23T13:25:00+05:30');
const base={id:1,state:'on_duty',required_minutes:600,compensate_duty:true,grace_minutes:15,arrival_late_mins:126,penalty_minutes:0,close_at:'2026-12-23T23:00:00+05:30',sessions:[{id:1,checked_in_at:'2026-12-23T13:06:00+05:30',photo_path:'test.jpg'}]};
const row=(id,name,session,extra={})=>({staff_id:id,staff_name:name,status:'PRESENT',late_mins:0,photo_url:'photo.jpg',session,...extra});
const rows=[
 row(1,'Ahmad Mohammed With A Long Name',base),
 row(2,'Hasan',{...base,id:2,state:'completed',completed_at:'2026-12-23T12:30:00+05:30',worked_minutes:77,break_minutes:0,arrival_late_mins:13,half_day:true,penalty_minutes:223,resumable_checkout:true,sessions:[{id:2,checked_in_at:'2026-12-23T11:13:00+05:30',checked_out_at:'2026-12-23T12:30:00+05:30',checkout_type:'end'}]},{status:'HALF_DAY',late_mins:223}),
 row(3,'Staff on break',{...base,id:3,state:'break',sessions:[{id:3,checked_in_at:'2026-12-23T11:00:00+05:30',checked_out_at:'2026-12-23T12:00:00+05:30',checkout_type:'break'}]}),
 row(4,'Overtime staff',{...base,id:4,state:'completed',worked_minutes:660,eligible_minutes:60,completed_at:'2026-12-23T23:00:00+05:30',auto_completed:true,resumable_checkout:false,sessions:[{id:4,checked_in_at:'2026-12-23T11:00:00+05:30',checked_out_at:'2026-12-23T23:00:00+05:30',checkout_type:'auto'}]}),
 row(5,'Not checked in staff',null,{status:'NOT_CHECKED_IN',photo_url:null}),
 row(6,'Mehboob',{...base,id:6,sessions:[{checked_in_at:'2026-12-23T13:21:55+05:30'}]})
];
const view=document.querySelector('main'),list=document.querySelector('#attendanceList'),states=[];
const check=name=>{
 const width=innerWidth,overflow=[...view.querySelectorAll('*')].filter(e=>e.getClientRects().length&&getComputedStyle(e).display!=='none'&&(e.getBoundingClientRect().right>width+1||e.getBoundingClientRect().left< -1)).map(e=>e.id||e.className||e.tagName);
 states.push({name,width,scrollWidth:document.documentElement.scrollWidth,overflow});
};
try{
 list.innerHTML=rows.map(r=>attendanceCardHtml(r,{now,dateLabel:'23 Dec 2026',shiftLabel:'11:00',punchLabel:r.session?'13:06':'—',avatarHtml:staffAvatar({id:r.staff_id,name:r.staff_name},{checked_in:r.session?.state==='on_duty'},'small'),canCorrect:!r.session,isOwner:true})).join('');
 const cards=[...list.querySelectorAll('.attendance-row')];
 cards.forEach((c,i)=>{if(rows[i].session)bindAttendanceSession(c,rows[i].session,{},()=>{},()=>{});});
 check('collapsed');
 if(cards[0].querySelector('.attendance-badge').textContent!=='On duty')throw Error('Wrong attendance state');
 if(!cards[0].querySelector('.attendance-meta').textContent.includes('Duty start 13:06')||cards[0].querySelector('[data-duty-expected]'))throw Error('Flexible duty start or unexpected checkout forecast');
 if(cards[5].querySelector('[data-duty-late]').hidden||!cards[5].querySelector('[data-duty-late]').textContent.includes('22 min'))throw Error('Projected late badge missing');
 if(!cards[0].querySelector('.duty-session-details').hidden)throw Error('Details should be initially hidden');
 cards[0].querySelector('.duty-details-toggle').click();check('on-duty');
 cards[1].querySelector('.session-correct-btn').click();check('correction');
 cards[0].querySelector('.session-correct-btn').click();check('active-correction');
 cards[2].querySelector('.session-correct-btn').click();check('break-correction');
 cards[3].querySelector('.duty-details-toggle').click();check('overtime');
 if(!cards[3].querySelector('.attendance-ot-form'))throw Error('Missing OT calculator');
 cards.forEach(c=>{const t=c.querySelector('.duty-details-toggle');if(t?.getAttribute('aria-expanded')==='true')t.click();});
 check('collapsed-again');
 document.querySelector('#result').textContent=JSON.stringify({states});
}catch(e){document.querySelector('#result').textContent=JSON.stringify({error:e.stack});}
</script></body></html>`;
const server=http.createServer(async(req,res)=>{
 try{
  const path=new URL(req.url,'http://localhost').pathname;
  if(path==='/'){res.setHeader('Content-Type','text/html');res.end(html);return;}
  if(!path.startsWith('/src/')){res.writeHead(404);res.end();return;}
  const file=await fs.readFile(new URL('.'+path,root),'utf8');
  res.setHeader('Content-Type',path.endsWith('.css')?'text/css':'text/javascript');res.end(file);
 }catch{res.writeHead(404);res.end();}
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const chromeProfile=await fs.mkdtemp(path.join(os.tmpdir(),'summary-chrome-'));
const chrome=spawn(process.env.CHROME_BIN||'google-chrome',['--disable-dev-shm-usage','--headless','--no-sandbox','--disable-gpu','--no-first-run','--remote-debugging-port=0','--user-data-dir='+chromeProfile]);
let socket;
try{
 const endpoint=await new Promise((resolve,reject)=>{
  const timer=setTimeout(()=>reject(Error('Chromium did not start: '+stderr)),20000);let stderr='';
  chrome.on('error',e=>{clearTimeout(timer);reject(e);});
  chrome.stderr.on('data',chunk=>{stderr+=chunk.toString();const endpoint=stderr.match(/DevTools listening on (ws:\/\/[^\s]+)/)?.[1];if(endpoint){clearTimeout(timer);resolve(endpoint);}});
 });
 socket=new WebSocket(endpoint);await new Promise((resolve,reject)=>{socket.addEventListener('open',resolve,{once:true});socket.addEventListener('error',reject,{once:true});});
 let seq=0;const pending=new Map();
 socket.addEventListener('message',event=>{const m=JSON.parse(event.data);if(!m.id)return;const p=pending.get(m.id);if(!p)return;pending.delete(m.id);m.error?p.reject(Error(JSON.stringify(m.error))):p.resolve(m.result);});
 const cdp=(method,params={},sessionId)=>new Promise((resolve,reject)=>{const id=++seq;pending.set(id,{resolve,reject});socket.send(JSON.stringify({id,method,params,...(sessionId?{sessionId}:{})}));});
 for(const width of [320,360,390,768]){
  const {targetId}=await cdp('Target.createTarget',{url:'about:blank'});
  const {sessionId}=await cdp('Target.attachToTarget',{targetId,flatten:true});
  await cdp('Emulation.setDeviceMetricsOverride',{width,height:1000,deviceScaleFactor:1,mobile:true},sessionId);
  await cdp('Page.navigate',{url:'http://127.0.0.1:'+server.address().port+'/?width='+width},sessionId);
  let raw='';
  for(let i=0;i<200&&!raw;i++){
   await new Promise(r=>setTimeout(r,50));
   const result=await cdp('Runtime.evaluate',{expression:"document.querySelector('#result')?.textContent||''",returnByValue:true},sessionId);raw=result.result?.value||'';
  }
  assert.ok(raw,'Browser fixture completed');const result=JSON.parse(raw);assert.ok(!result.error,result.error);assert.equal(result.states.length,7);
  for(const state of result.states){assert.equal(state.width,width);assert.ok(state.scrollWidth<=state.width+1,JSON.stringify(state));assert.deepEqual(state.overflow,[],JSON.stringify(state));}
  if(width===390&&process.env.ATTENDANCE_SCREENSHOT){
   const shot=await cdp('Page.captureScreenshot',{format:'png'},sessionId);
   await fs.writeFile(process.env.ATTENDANCE_SCREENSHOT,Buffer.from(shot.data,'base64'));
  }
  console.log('Attendance: '+result.states.length+' layout states fit '+width+'px');
  await cdp('Target.closeTarget',{targetId});
 }
}finally{
 socket?.close();chrome.kill();server.close();
 // Chrome may still be releasing profile files.
 await new Promise(resolve=>chrome.exitCode!==null?resolve():chrome.once('exit',resolve));
 await fs.rm(chromeProfile,{recursive:true,force:true,maxRetries:3,retryDelay:100});
}
