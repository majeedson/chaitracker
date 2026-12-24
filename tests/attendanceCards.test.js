import test from 'node:test';
import assert from 'node:assert/strict';
import {JSDOM} from 'jsdom';
import {attendanceCardPresentation,attendanceCardHtml,attendanceSessionTotals,bindAttendanceSession,flexibleDutyPlan,refreshAttendanceProjection} from '../src/attendanceSessions.js';
const now=Date.parse('2026-12-23T13:15:00+05:30');
const base={id:1,state:'on_duty',required_minutes:600,compensate_duty:true,grace_minutes:15,arrival_late_mins:126,penalty_minutes:0,close_at:'2026-12-23T23:00:00+05:30',sessions:[{id:1,checked_in_at:'2026-12-23T13:06:00+05:30',photo_path:'test.jpg'}]};
const row=(session=base,extra={})=>({staff_name:'Test Employee',status:'PRESENT',late_mins:0,photo_url:'photo.jpg',session,...extra});
test('flexible arrival, actual work and penalty are distinct; grace includes minute 15',()=>{
 const p=attendanceCardPresentation(row(),now);
 assert.equal(p.label,'On duty');assert.equal(p.arrival,'');assert.equal(p.outcome,'');assert.equal(p.plan.finishLabel,'23:00');assert.equal(p.plan.shortfall,6);assert.equal(p.plan.warning,false);
 assert.deepEqual(p.totals,{required:600,worked:9,break:0,remaining:591});
 assert.equal(attendanceCardPresentation(row({...base,compensate_duty:false,arrival_late_mins:15}),now).arrival,'Arrived on time');
 assert.equal(attendanceCardPresentation(row({...base,compensate_duty:false,arrival_late_mins:16}),now).arrival,'Arrived 16m late');
 const fixed=attendanceCardPresentation(row({...base,compensate_duty:false,required_minutes:720,arrival_late_mins:30},{status:'LATE',late_mins:30}),now);
 assert.equal(fixed.label,'On duty');assert.equal(fixed.outcome,'30m arrival penalty');
});
test('completed or provisional checkout uses recorded half-day, penalty, duty and OT, never labels shortfall as arrival lateness',()=>{
 const finished={...base,state:'completed',completed_at:'2026-12-23T12:30:00+05:30',arrival_late_mins:13,worked_minutes:77,break_minutes:0,half_day:true,penalty_minutes:223,resumable_checkout:true};
 const p=attendanceCardPresentation(row(finished,{status:'HALF_DAY',late_mins:223}),now);
 assert.equal(p.label,'Checked out');assert.equal(p.arrival,'');assert.equal(p.outcome,'Half-day · 3h 43m penalty');assert.equal(p.provisional,true);assert.equal(p.totals.remaining,523);
 assert.equal(attendanceCardPresentation(row({...finished,resumable_checkout:false}),now).provisional,false);
 assert.equal(attendanceCardPresentation(row(finished),Date.parse(base.close_at)).provisional,false);
 const full=attendanceCardPresentation(row({...finished,half_day:false,worked_minutes:585,penalty_minutes:0,resumable_checkout:false}),now);
 assert.equal(full.outcome,'Full duty');
 assert.equal(attendanceCardPresentation(row({...finished,half_day:false,worked_minutes:660,eligible_minutes:60,resumable_checkout:false}),now).outcome,'Full duty · OT 1h 0m');
 assert.equal(attendanceCardPresentation(row({...finished,half_day:false,worked_minutes:570,penalty_minutes:30},{status:'LATE',late_mins:30}),now).outcome,'Duty shortfall · 30m penalty');
});
test('live break/work calculations handle multiple sessions and cap at closing, including Planet midnight',()=>{
 const r={...base,arrival_late_mins:0,sessions:[
  {checked_in_at:'2026-12-23T11:00:00+05:30',checked_out_at:'2026-12-23T13:00:00+05:30'},
  {checked_in_at:'2026-12-23T14:00:00+05:30'}]};
 assert.deepEqual(attendanceSessionTotals(r,Date.parse('2026-12-23T16:00:00+05:30')),{required:600,worked:240,break:60,remaining:360});
 const onBreak={...r,state:'break',sessions:r.sessions.slice(0,1)};
 assert.deepEqual(attendanceSessionTotals(onBreak,Date.parse('2026-12-23T13:30:00+05:30')),{required:600,worked:120,break:30,remaining:480});
 const planet={...base,close_at:'2026-12-24T02:00:00+05:30',sessions:[{checked_in_at:'2026-12-23T16:00:00+05:30'}]};
 assert.equal(attendanceSessionTotals(planet,Date.parse('2026-12-24T03:00:00+05:30')).worked,600);
});
test('details expand inside only the selected card; preserve selfies, legacy corrections and OT calculator',()=>{
 const completed={...base,id:2,state:'completed',completed_at:'2026-12-23T23:00:00+05:30',worked_minutes:660,eligible_minutes:60,sessions:[{...base.sessions[0],checked_out_at:'2026-12-23T23:00:00+05:30'}]};
 const rows=[row(),row(completed),row(null,{status:'NOT_CHECKED_IN',photo_url:null})];
 const dom=new JSDOM('<main>'+rows.map(r=>attendanceCardHtml(r,{now,isOwner:true,canCorrect:!r.session})).join('')+'</main>');
 const cards=[...dom.window.document.querySelectorAll('.attendance-row')],photos=[];
 [base,completed].forEach((r,i)=>bindAttendanceSession(cards[i],r,{},p=>photos.push(p),()=>{}));
 const toggle=cards[0].querySelector('.duty-details-toggle'),panel=cards[0].querySelector('.duty-session-details');
 assert.equal(panel.hidden,true);toggle.click();assert.equal(panel.hidden,false);assert.equal(toggle.getAttribute('aria-expanded'),'true');
 assert.equal(cards[1].querySelector('.duty-session-details').hidden,true);
 cards[0].querySelector('[data-session-photo]').click();assert.deepEqual(photos,['test.jpg']);toggle.click();assert.equal(panel.hidden,true);
 assert.ok(cards[1].querySelector('.attendance-ot-form'));assert.ok(cards[1].querySelector('.session-correction'));
 assert.ok(cards[2].querySelector('.correct-btn'));assert.equal(cards[2].querySelector('.duty-details-toggle'),null);
 assert.equal(cards[0].querySelector('.attendance-badge').textContent,'On duty');
 assert.ok(!cards[0].querySelector('.duty-session-details>summary'),'No duplicated duty banner');
});

test('flexible first check-in drives expected checkout; actual roster and fixed shifts remain separate',()=>{
 const make=(start,extras={})=>({...base,sessions:[{checked_in_at:'2026-12-23T'+start+':00+05:30'}],...extras});
 const at=t=>Date.parse('2026-12-23T'+t+':00+05:30');
 for(const [start,expected] of [['10:00','20:00'],['11:00','21:00'],['12:00','22:00'],['13:00','23:00']]){
  const plan=flexibleDutyPlan(make(start),at(start));assert.equal(plan.finishLabel,expected);assert.equal(plan.shortfall,0);
 }
 assert.equal(flexibleDutyPlan(make('13:15'),at('13:15')).warning,false);
 assert.equal(flexibleDutyPlan(make('13:16'),at('13:16')).warning,true);
 const r=make('10:00',{sessions:[{checked_in_at:'2026-12-23T10:00:00+05:30',checked_out_at:'2026-12-23T14:00:00+05:30'},{checked_in_at:'2026-12-23T17:00:00+05:30'}]});
 assert.equal(flexibleDutyPlan(r,at('17:00')).finishLabel,'23:00');
 assert.equal(flexibleDutyPlan({...r,state:'break',sessions:r.sessions.slice(0,1)},at('17:16')).shortfall,16);
 const planet=make('16:00',{close_at:'2026-12-24T02:00:00+05:30'});
 assert.equal(flexibleDutyPlan(planet,at('16:00')).finishLabel,'02:00 (+1 day)');
 assert.equal(flexibleDutyPlan({...planet,compensate_duty:false},at('16:00')),null);
 assert.equal(flexibleDutyPlan({...planet,completed_at:'2026-12-24T02:00:00+05:30'},at('16:00')),null);
 const early=make('07:00',{duty_type:'catering'});
 const doc=new JSDOM(attendanceCardHtml(row(early),{now:at('07:00'),shiftLabel:'11:00',punchLabel:'07:00',isOwner:true})).window.document;
 assert.match(doc.querySelector('.attendance-meta').textContent,/Duty start 07:00/);
 assert.match(doc.querySelector('.attendance-card-context').textContent,/Catering duty/);
 assert.match(doc.querySelector('.duty-session-details').textContent,/Roster reference: 11:00/);
 const fixedDoc=new JSDOM(attendanceCardHtml(row({...base,compensate_duty:false}),{now,shiftLabel:'11:00',punchLabel:'13:06'})).window.document;
 assert.match(fixedDoc.querySelector('.attendance-meta').textContent,/Shift 11:00/);
 assert.match(fixedDoc.querySelector('.attendance-card-context').textContent,/Arrived 2h 6m late/);
 assert.equal(fixedDoc.querySelector('[data-duty-expected]'),null);
});

test('flexible late warning is separate from duty state and appears as soon as compensation is impossible',()=>{
 const at=t=>Date.parse('2026-12-23T'+t+'+05:30');
 const late={...base,sessions:[{checked_in_at:'2026-12-23T13:21:55+05:30'}]};
 const doc=new JSDOM(attendanceCardHtml(row(late),{now:at('13:30:00'),shiftLabel:'11:00',punchLabel:'13:21'})).window.document;
 const card=doc.querySelector('.attendance-row');
 assert.match(card.querySelector('.attendance-meta').textContent,/Duty start 13:21/);
 assert.equal(card.querySelector('.attendance-badge').textContent,'On duty');
 assert.equal(card.querySelector('[data-duty-late]').hidden,false);
 assert.equal(card.querySelector('[data-duty-late]').textContent,'Late · 22 min est.');
 assert.equal(card.querySelector('[data-duty-forecast]'),null);
 assert.equal(card.querySelector('[data-duty-expected]'),null);
 const onBreak={...base,state:'break',sessions:[{checked_in_at:'2026-12-23T11:00:00+05:30',checked_out_at:'2026-12-23T13:00:00+05:30'}]};
 const breakCard=new JSDOM(attendanceCardHtml(row(onBreak),{now:at('15:15:00')})).window.document.querySelector('.attendance-row');
 assert.equal(breakCard.querySelector('[data-duty-late]').hidden,true);
 refreshAttendanceProjection(breakCard,onBreak,at('15:16:00'));
 assert.equal(breakCard.querySelector('[data-duty-late]').hidden,false);
 assert.equal(breakCard.querySelector('[data-duty-late]').textContent,'Late · 16 min est.');
 assert.equal(breakCard.querySelector('.attendance-badge').textContent,'On break');
});

test('admin correction is directly available for active, break and completed duty; non-admin cannot edit',async()=>{
 const first={id:9,checked_in_at:'2026-12-23T11:00:43.123456+05:30',photo_path:'first.jpg'};
 const records=[
  {...base,id:9,shift_start:'11:00:00',correction_version:'version9',sessions:[first]},
  {...base,id:10,state:'break',shift_start:'11:00:00',sessions:[{...first,checked_out_at:'2026-12-23T12:00:00+05:30'}]},
  {...base,id:11,state:'completed',completed_at:'2026-12-23T12:00:00+05:30',half_day:true,manual_half_day:false,shift_start:'11:00:00',sessions:[{...first,checked_out_at:'2026-12-23T12:00:00+05:30'}]}
 ];
 for(const r of records){
  const d=new JSDOM(attendanceCardHtml(row(r),{now,isOwner:true,shiftLabel:'11:00'})).window.document;
  const c=d.querySelector('.attendance-row'),calls=[];
  bindAttendanceSession(c,r,{rpc:async(name,params)=>{calls.push({name,params});return {error:null};}},()=>{},async()=>{});
  c.querySelector('.session-correct-btn').click();
  assert.equal(c.querySelector('.duty-session-details').hidden,false);
  assert.equal(c.querySelector('.duty-correction-panel').open,true);
  const f=c.querySelector('.session-correction');
  assert.equal(f.elements.state.value,r.state);assert.equal(f.elements.half.checked,false);
  if(r.state==='on_duty'){
   assert.equal(f.elements.end_0.disabled,true);
   f.elements.reason.value='Correct mistake';
   await f.onsubmit({preventDefault(){}});
   assert.equal(calls[0].name,'correct_attendance_timeline');
   assert.equal(calls[0].params.p_expected_version,'version9');
   assert.equal(calls[0].params.p_sessions[0].checked_in_at,first.checked_in_at);
   assert.equal(calls[0].params.p_sessions[0].checked_out_at,null);
  }else{
   f.elements.state.value='on_duty';f.elements.state.onchange();assert.equal(f.elements.end_0.disabled,true);
  }
  const staffDoc=new JSDOM(attendanceCardHtml(row(r),{now,isOwner:false})).window.document;
  assert.equal(staffDoc.querySelector('.session-correct-btn'),null);assert.equal(staffDoc.querySelector('.session-correction'),null);
 }
 const locked=new JSDOM(attendanceCardHtml(row({...records[2],correction_lock:'Payroll finalized or paid'}),{now,isOwner:true})).window.document;
 assert.match(locked.querySelector('.duty-correction-locked').textContent,/Payroll finalized or paid/);
 assert.equal(locked.querySelector('.session-correction'),null);
});
