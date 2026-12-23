import test from 'node:test';
import assert from 'node:assert/strict';
import {JSDOM} from 'jsdom';
import {attendanceCardPresentation,attendanceCardHtml,attendanceSessionTotals,bindAttendanceSession} from '../src/attendanceSessions.js';
const now=Date.parse('2026-12-23T13:15:00+05:30');
const base={id:1,state:'on_duty',required_minutes:600,compensate_duty:true,grace_minutes:15,arrival_late_mins:126,penalty_minutes:0,close_at:'2026-12-23T23:00:00+05:30',sessions:[{id:1,checked_in_at:'2026-12-23T13:06:00+05:30',photo_path:'test.jpg'}]};
const row=(session=base,extra={})=>({staff_name:'Test Employee',status:'PRESENT',late_mins:0,photo_url:'photo.jpg',session,...extra});
test('flexible arrival, actual work and penalty are distinct; grace includes minute 15',()=>{
 const p=attendanceCardPresentation(row(),now);
 assert.equal(p.label,'On duty');assert.equal(p.arrival,'Arrived 2h 6m late');assert.equal(p.outcome,'');
 assert.deepEqual(p.totals,{required:600,worked:9,break:0,remaining:591});
 assert.equal(attendanceCardPresentation(row({...base,arrival_late_mins:15}),now).arrival,'Arrived on time');
 assert.equal(attendanceCardPresentation(row({...base,arrival_late_mins:16}),now).arrival,'Arrived 16m late');
 const fixed=attendanceCardPresentation(row({...base,compensate_duty:false,required_minutes:720,arrival_late_mins:30},{status:'LATE',late_mins:30}),now);
 assert.equal(fixed.label,'On duty');assert.equal(fixed.outcome,'30m arrival penalty');
});
test('completed or provisional checkout uses recorded half-day, penalty, duty and OT, never labels shortfall as arrival lateness',()=>{
 const finished={...base,state:'completed',completed_at:'2026-12-23T12:30:00+05:30',arrival_late_mins:13,worked_minutes:77,break_minutes:0,half_day:true,penalty_minutes:223,resumable_checkout:true};
 const p=attendanceCardPresentation(row(finished,{status:'HALF_DAY',late_mins:223}),now);
 assert.equal(p.label,'Checked out');assert.equal(p.arrival,'Arrived on time');assert.equal(p.outcome,'Half-day · 3h 43m penalty');assert.equal(p.provisional,true);assert.equal(p.totals.remaining,523);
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
