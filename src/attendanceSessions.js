const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export const attendanceClock=t=>t?new Date(t).toLocaleTimeString('en-IN',{hour:'2-digit',minute:'2-digit',hour12:true,timeZone:'Asia/Kolkata'}):'—';
const localTime=t=>t?new Date(Date.parse(t)+19800000).toISOString().slice(0,16):'';
export const duration=m=>m==null?'—':Math.floor(m/60)+'h '+m%60+'m';
const minutesLabel=m=>m<60?m+'m':duration(m);
const safeMins=v=>Math.max(0,Math.floor(Number(v)||0));
const timestamp=t=>t?Date.parse(t):NaN;
const legacyLabel=r=>r.status==='LATE'?('Late · '+r.late_mins+' min'):r.status==='HALF_DAY'?(Number(r.late_mins)>0?'Half-day · '+r.late_mins+' min late':'Half-day'):({PRESENT:'On time',LEAVE:'Leave',HALF_DAY_LEAVE:'Half-day leave',ABSENT:'Absent',WEEKLY_OFF:'Weekly off',UPCOMING:'Upcoming',NOT_CHECKED_IN:'Not checked in',NEEDS_REVIEW:'Needs review'})[r.status]||r.status;
const legacyClass=x=>({PRESENT:'ok',LATE:'warn',HALF_DAY:'warn',HALF_DAY_LEAVE:'info',LEAVE:'info',ABSENT:'bad',WEEKLY_OFF:'neutral',UPCOMING:'neutral',NOT_CHECKED_IN:'neutral',NEEDS_REVIEW:'bad'})[x]||'neutral';
function activeDutySnapshot(r,now){
 const close=timestamp(r.close_at),asOf=Math.min(now,Number.isFinite(close)?close:now);
 const sessions=(r.sessions||[]).map(s=>({start:timestamp(s.checked_in_at),end:s.checked_out_at?timestamp(s.checked_out_at):asOf})).filter(s=>Number.isFinite(s.start)&&Number.isFinite(s.end)&&s.start<=asOf).sort((a,b)=>a.start-b.start);
 let workedMs=0,breakMs=0,lastEnd=null;
 for(const session of sessions){
  const end=Math.max(session.start,Math.min(session.end,asOf));
  if(lastEnd!==null)breakMs+=Math.max(0,session.start-lastEnd);
  workedMs+=Math.max(0,end-Math.max(session.start,lastEnd??session.start));
  lastEnd=Math.max(lastEnd??end,end);
 }
 if(lastEnd!==null&&r.state==='break')breakMs+=Math.max(0,asOf-lastEnd);
 return {workedMs,breakMs,asOf};
}
export function attendanceSessionTotals(r,now=Date.now()){
 const required=safeMins(r.required_minutes);
 if(r.completed_at)return {required,worked:safeMins(r.worked_minutes),break:safeMins(r.break_minutes),remaining:Math.max(0,required-safeMins(r.worked_minutes))};
 const {workedMs,breakMs}=activeDutySnapshot(r,now);
 const worked=Math.floor(workedMs/60000),breakMinutes=Math.floor(breakMs/60000);
 return {required,worked,break:breakMinutes,remaining:Math.max(0,required-worked)};
}
const firstCheckIn=r=>(r.sessions||[]).map(s=>timestamp(s.checked_in_at)).filter(Number.isFinite).sort((a,b)=>a-b)[0];
const indianDate=t=>new Date(t+19800000).toISOString().slice(0,10);
const indianClock=t=>new Date(t+19800000).toISOString().slice(11,16);
export function flexibleDutyPlan(r,now=Date.now()){
 if(r.compensate_duty!==true||r.completed_at)return null;
 const start=firstCheckIn(r),close=timestamp(r.close_at),required=safeMins(r.required_minutes),grace=safeMins(r.grace_minutes??15);
 if(!Number.isFinite(start)||!Number.isFinite(close)||!required)return null;
 const {workedMs,breakMs,asOf}=activeDutySnapshot(r,now);
 if(start>asOf)return null;
 // Projection only: no further breaks (or immediate return if currently on break).
 // Use the same whole-minute convention as the completed duty calculation.
 const target=start+required*60000+breakMs;
 const expected=Math.min(close,Math.ceil(target/60000)*60000);
 const possible=Math.floor((workedMs+Math.max(0,close-asOf))/60000);
 const shortfall=Math.max(0,required-possible);
 const fulfilled=Math.floor(workedMs/60000)>=required;
 const finishLabel=indianClock(expected)+(indianDate(expected)!==indianDate(start)?' (+1 day)':'');
 const forecast=fulfilled?'Required duty reached':shortfall===0?'Full duty achievable':shortfall<=grace?'Within grace · '+minutesLabel(shortfall)+' short':'Projected shortfall · '+minutesLabel(shortfall);
 return {start,expected,finishLabel,shortfall,fulfilled,forecast,warning:shortfall>grace,lateBadge:shortfall>grace?'Late · '+shortfall+' min est.':''};
}
export function attendanceCardPresentation(row,now=Date.now()){
 const r=row.session;
 if(!r)return {label:legacyLabel(row),tone:legacyClass(row.status),arrival:'',outcome:'',outcomeTone:'neutral',provisional:false};
 const complete=!!r.completed_at,grace=safeMins(r.grace_minutes??15),arrivalLate=safeMins(r.arrival_late_mins);
 const settled=!!r.overtime||r.resumable_checkout===false,close=timestamp(r.close_at);
 const provisional=complete&&!r.auto_completed&&!settled&&Number.isFinite(close)&&now<close;
 const flexible=r.compensate_duty===true;
 const arrival=flexible?'':arrivalLate>grace?'Arrived '+minutesLabel(arrivalLate)+' late':'Arrived on time';
 const plan=flexibleDutyPlan(r,now);
 let label=complete?(provisional?'Checked out':r.auto_completed?'Auto checked out':'Completed'):r.state==='break'?'On break':'On duty';
 let tone=complete?(provisional?'warn':'neutral'):r.state==='break'?'warn':'ok';
 let outcome='',outcomeTone='neutral';
 const totals=attendanceSessionTotals(r,now),penalty=safeMins(row.late_mins??r.penalty_minutes),half=row.status==='HALF_DAY'||!!r.half_day;
 if(row.status==='NEEDS_REVIEW'){outcome='Needs review';outcomeTone='bad';}
 else if(complete){
  const fullShort=Math.max(0,totals.required-totals.worked),parts=[];
  if(half){parts.push('Half-day');outcomeTone='warn';}
  else if(penalty>0){parts.push(fullShort>grace?'Duty shortfall':'Late penalty');outcomeTone='warn';}
  else {parts.push('Full duty');outcomeTone='ok';}
  if(penalty>0)parts.push(minutesLabel(penalty)+' penalty');
  if(safeMins(r.eligible_minutes)>0)parts.push('OT '+minutesLabel(safeMins(r.eligible_minutes)));
  outcome=parts.join(' · ');
 }else if(r.compensate_duty===false&&penalty>0){
  outcome=(half?'Half-day · ':'')+minutesLabel(penalty)+' arrival penalty';outcomeTone='warn';
 }
 return {label,tone,arrival,outcome,outcomeTone,provisional,totals,flexible,plan};
}
export function attendanceCardHtml(row,{avatarHtml='',dateLabel='',shiftLabel='',punchLabel='—',canCorrect=false,isOwner=false,now=Date.now()}={}){
 const r=row.session,p=attendanceCardPresentation(row,now),panelId=r?'attendance-session-'+String(r.id):'';
 const start=p.flexible?firstCheckIn(r):NaN,dutyStart=Number.isFinite(start)?indianClock(start):punchLabel;
 return `<article class="attendance-row ${row.status==='NEEDS_REVIEW'?'attention':''}">
 <div class="attendance-main">${avatarHtml}<div><div class="attendance-name">${esc(row.staff_name)}</div><div class="attendance-meta">${esc(dateLabel)} · ${p.flexible?'Duty start '+esc(dutyStart):'Shift '+esc(shiftLabel)}</div></div></div>
 <div class="attendance-result">${p.flexible?'':`<div class="attendance-time">${esc(punchLabel)}</div>`}<span class="attendance-badge ${p.tone}">${esc(p.label)}</span>${p.plan?`<div class="attendance-projection" data-duty-late ${p.plan.warning?'':'hidden'}><span class="attendance-badge warn">${esc(p.plan.lateBadge)}</span></div>`:''}</div>
 <div class="attendance-card-footer"><div class="attendance-card-context">${p.arrival?`<span>${esc(p.arrival)}</span>`:''}${r?.duty_type==='catering'?'<span>Catering duty</span>':''}${r?.completed_at?`<span>Worked ${duration(p.totals.worked)}</span>`:''}${p.outcome?`<span class="attendance-outcome ${p.outcomeTone}">${esc(p.outcome)}${p.provisional?' · Provisional':''}</span>`:''}</div>
 <div class="attendance-actions">${row.photo_url?'<button type="button" class="text-action photo-btn">View photo</button>':''}${r&&isOwner?'<button type="button" class="text-action session-correct-btn">Correct</button>':canCorrect?'<button type="button" class="text-action correct-btn">Correct</button>':''}${r?`<button type="button" class="text-action duty-details-toggle" aria-expanded="false" aria-controls="${esc(panelId)}">Details <span aria-hidden="true">⌄</span></button>`:''}</div></div>
 ${r?attendanceSessionHtml(r,isOwner,{now,panelId,calendarPenalty:row.late_mins,provisional:p.provisional,scheduledShift:shiftLabel}):''}</article>`;
}
function attendanceCorrectionForm(r,scheduledShift,now){
 const locked=r.correction_lock|| (r.overtime?'Overtime already paid':'');
 if(locked)return `<div class="duty-correction-locked notice">Attendance locked · ${esc(locked)}</div>`;
 if(!(r.sessions||[]).length)return '<p class="notice">No session timeline available.</p>';
 const state=r.completed_at?'completed':r.state==='break'?'break':'on_duty',closed=now>=timestamp(r.close_at);
 return `<details class="duty-correction-panel"><summary>Correct attendance</summary><form class="session-correction">
 <label>Duty state<select name="state"><option value="on_duty" ${state==='on_duty'?'selected':''} ${closed?'disabled':''}>On duty</option><option value="break" ${state==='break'?'selected':''} ${closed?'disabled':''}>On break</option><option value="completed" ${state==='completed'?'selected':''}>Checked out</option></select></label>
 <label>Roster shift<input name="shift" type="time" value="${esc(String(r.shift_start||scheduledShift||'').slice(0,5))}" required></label>
 ${r.sessions.map((s,i)=>`<fieldset class="duty-edit-session"><legend>Session ${i+1}</legend><label>Check-in<input name="start_${i}" type="datetime-local" value="${localTime(s.checked_in_at)}" required></label><label data-edit-end="${i}" ${i===r.sessions.length-1&&state==='on_duty'?'hidden':''}>Checkout<input name="end_${i}" type="datetime-local" value="${localTime(s.checked_out_at)}" ${i===r.sessions.length-1&&state==='on_duty'?'disabled':'required'}></label></fieldset>`).join('')}
 <label class="duty-half-check"><input name="half" type="checkbox" ${r.manual_half_day?'checked':''}> Manual half-day</label>
 <label>Reason<input name="reason" required minlength="3" placeholder="Reason for correction"></label>
 <button type="submit" class="secondary">Save correction</button><p role="status"></p>
 </form></details>`;
}
export function attendanceSessionHtml(r,isOwner,{now=Date.now(),panelId='attendance-session-'+String(r.id),calendarPenalty=r.penalty_minutes,provisional=false,scheduledShift=''}={}){
 const paid=r.overtime,eligible=Number(r.eligible_minutes||0);
 const totals=attendanceSessionTotals(r,now),complete=!!r.completed_at,penalty=safeMins(calendarPenalty);
 return `<div class="duty-session-details" id="${esc(panelId)}" hidden>
 <div class="duty-session-content">
 ${r.compensate_duty===true&&isOwner&&scheduledShift?`<div class="duty-penalty-summary">Roster reference: ${esc(scheduledShift)}</div>`:''}
 <div class="duty-session-totals"><span>Required <strong>${duration(totals.required)}</strong></span><span>${complete?'Worked':'Worked so far'} <strong data-session-worked>${duration(totals.worked)}</strong></span><span>Break <strong data-session-break>${duration(totals.break)}</strong></span><span>${complete?'Full-duty shortfall':'Remaining duty'} <strong data-session-remaining>${duration(totals.remaining)}</strong></span></div>
 <div class="duty-progress" role="progressbar" aria-label="Duty completed" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${totals.required?Math.min(100,Math.floor(totals.worked*100/totals.required)):0}"><span style="width:${totals.required?Math.min(100,totals.worked*100/totals.required):0}%"></span></div>
 <div class="duty-penalty-summary">${complete?`<span>${provisional?'Provisional penalty':'Penalty'}: <strong>${duration(penalty)}</strong></span>`:r.compensate_duty===false?`<span>Arrival penalty: <strong>${duration(penalty)}</strong></span>`:'<span>Final penalty calculated at checkout.</span>'}</div>

 ${(r.sessions||[]).map((s,i)=>`<div class="duty-session-line"><span>${attendanceClock(s.checked_in_at)} → ${s.checked_out_at?attendanceClock(s.checked_out_at):'On duty'}${s.checkout_type==='auto'?' · auto':s.checkout_type==='break'?' · break':s.checkout_type==='end'?' · checkout':''}</span><button type="button" class="text-action" data-session-photo="${i}">Selfie</button></div>`).join('')}
 ${isOwner?attendanceCorrectionForm(r,scheduledShift,now):''}
 ${paid?`<p class="notice">OT paid: ₹${Number(paid.amount).toFixed(2)} · ${duration(paid.approved_minutes)} · ${esc(paid.mode)}</p>`:isOwner&&r.completed_at?`<form class="attendance-ot-form"><h4>Overtime calculator</h4><p>Eligible: ${duration(eligible)}</p>${eligible>0?`<div class="form-grid"><label>Approved minutes<input name="minutes" type="number" min="1" max="${eligible}" step="1" value="${eligible}" required></label><label>Hourly rate ₹<input name="rate" type="number" min="0.01" max="100000" step="0.01" placeholder="Enter rate" required></label><label>Payment method<select name="mode"><option>Cash</option><option>UPI</option></select></label></div><strong data-ot-total>₹0.00</strong><button type="submit" class="primary">Record OT paid</button><p role="status"></p>`:'<p class="section-help">No eligible overtime.</p>'}</form>`:''}</div></div>`;
}
// Update the estimate from the loaded timeline without changing stored attendance.
export function refreshAttendanceProjection(el,r,now=Date.now()){
 const plan=flexibleDutyPlan(r,now),late=el.querySelector('[data-duty-late]');
 if(!plan||!late)return;
 late.hidden=!plan.warning;late.firstElementChild.textContent=plan.lateBadge;
}
export function bindAttendanceSession(el,r,supabase,openPhoto,refresh){
 const toggle=el.querySelector('.duty-details-toggle'),panel=el.querySelector('.duty-session-details');
 if(toggle&&panel)toggle.onclick=()=>{
  const open=panel.hidden;panel.hidden=!open;toggle.setAttribute('aria-expanded',String(open));
  if(open){
   const t=attendanceSessionTotals(r);
   for(const [key,value] of [['worked',t.worked],['break',t.break],['remaining',t.remaining]]){const item=panel.querySelector('[data-session-'+key+']');if(item)item.textContent=duration(value);}
   refreshAttendanceProjection(el,r);
   const progress=panel.querySelector('.duty-progress'),percent=t.required?Math.min(100,t.worked*100/t.required):0;
   if(progress){progress.setAttribute('aria-valuenow',String(Math.floor(percent)));progress.firstElementChild.style.width=percent+'%';}
  }
 };
 el.querySelectorAll('[data-session-photo]').forEach(b=>b.onclick=()=>openPhoto(r.sessions[Number(b.dataset.sessionPhoto)].photo_path));
 const edit=el.querySelector('.session-correct-btn'),editPanel=el.querySelector('.duty-correction-panel'),editForm=el.querySelector('.session-correction');
 if(edit)edit.onclick=()=>{if(panel?.hidden)toggle?.click();if(editPanel){editPanel.open=true;editPanel.scrollIntoView?.({block:'nearest',behavior:'smooth'});}};
 if(editForm){
  const last=r.sessions.length-1,lastField=editForm.elements['end_'+last],lastLabel=editForm.querySelector('[data-edit-end="'+last+'"]');
  const syncState=()=>{
   const onDuty=editForm.elements.state.value==='on_duty';
   lastField.disabled=onDuty;lastField.required=!onDuty;lastLabel.hidden=onDuty;
   if(!onDuty&&!lastField.value)lastField.value=localTime(new Date(Math.min(Date.now(),timestamp(r.close_at)||Date.now())).toISOString());
  };
  editForm.elements.state.onchange=syncState;syncState();
  const editedTime=(field,original)=>field.value===localTime(original)?original:field.value?field.value+':00+05:30':null;
  editForm.onsubmit=async e=>{
   e.preventDefault();if(!editForm.reportValidity())return;
   const b=editForm.querySelector('button'),msg=editForm.querySelector('[role=status]'),state=editForm.elements.state.value;b.disabled=true;msg.textContent='Saving…';
   const sessions=r.sessions.map((session,i)=>({id:session.id,checked_in_at:editedTime(editForm.elements['start_'+i],session.checked_in_at),checked_out_at:i===last&&state==='on_duty'?null:editedTime(editForm.elements['end_'+i],session.checked_out_at)}));
   try{
    const {error}=await supabase.rpc('correct_attendance_timeline',{p_attendance_id:r.id,p_sessions:sessions,p_state:state,p_shift_start:editForm.elements.shift.value===String(r.shift_start||'').slice(0,5)?r.shift_start:editForm.elements.shift.value+':00',p_half:editForm.elements.half.checked,p_reason:editForm.elements.reason.value,p_expected_version:r.correction_version});
    if(error)throw error;await refresh();
   }catch(error){msg.textContent=error.message||'Could not save correction. Refresh and try again.';b.disabled=false;}
  };
 }
 const form=el.querySelector('.attendance-ot-form');if(!form?.elements.minutes)return;
 const recalc=()=>{form.querySelector('[data-ot-total]').textContent='₹'+(Number(form.elements.minutes.value)*Number(form.elements.rate.value)/60).toFixed(2);};
 form.oninput=recalc;recalc();
 form.onsubmit=async e=>{e.preventDefault();if(!form.reportValidity()||!confirm('Confirm this overtime amount has actually been paid?'))return;
 const b=form.querySelector('button'),msg=form.querySelector('[role=status]');b.disabled=true;
 const {error}=await supabase.rpc('pay_attendance_overtime',{p_attendance_id:r.id,p_minutes:Number(form.elements.minutes.value),p_hourly_rate:Number(form.elements.rate.value),p_mode:form.elements.mode.value});
 if(error){msg.textContent=error.message;b.disabled=false;return;}await refresh();
 };
}
