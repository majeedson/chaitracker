const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export const attendanceClock=t=>t?new Date(t).toLocaleTimeString('en-IN',{hour:'2-digit',minute:'2-digit',hour12:true,timeZone:'Asia/Kolkata'}):'—';
const localTime=t=>t?new Date(Date.parse(t)+19800000).toISOString().slice(0,16):'';
export const duration=m=>m==null?'—':Math.floor(m/60)+'h '+m%60+'m';
export function attendanceSessionHtml(r,isOwner){
 const paid=r.overtime,eligible=Number(r.eligible_minutes||0);
 return `<details class="duty-session-details"><summary><strong>${({on_duty:'On duty',break:'On break',completed:r.auto_completed?'Auto checked out':'Completed'})[r.state]}</strong>${r.duty_type==='catering'?' · Catering duty':''}${r.completed_at?' · '+duration(r.worked_minutes):''}</summary>
 <div class="duty-session-content">
 <div class="duty-session-totals"><span>Required <strong>${duration(r.required_minutes)}</strong></span><span>Worked <strong>${duration(r.worked_minutes)}</strong></span><span>Break <strong>${duration(r.break_minutes)}</strong></span><span>Penalty <strong>${duration(r.penalty_minutes)}</strong></span></div>
 ${(r.sessions||[]).map((s,i)=>`<div class="duty-session-line"><span>${attendanceClock(s.checked_in_at)} → ${attendanceClock(s.checked_out_at)}${s.checkout_type==='auto'?' · auto':''}</span><button type="button" class="text-action" data-session-photo="${i}">Selfie</button></div>${isOwner&&r.completed_at&&!paid?`<details><summary>Correct session</summary><form class="session-correction" data-session="${i}"><label>Check-in<input name="start" type="datetime-local" value="${localTime(s.checked_in_at)}" required></label><label>Checkout<input name="end" type="datetime-local" value="${localTime(s.checked_out_at)}" required></label><label><input name="half" type="checkbox" ${r.half_day?'checked':''}> Half day</label><label>Reason<input name="reason" required minlength="3"></label><button type="submit" class="secondary">Save correction</button><p role="status"></p></form></details>`:''}`).join('')}
 ${paid?`<p class="notice">OT paid: ₹${Number(paid.amount).toFixed(2)} · ${duration(paid.approved_minutes)} · ${esc(paid.mode)}</p>`:isOwner&&r.completed_at?`<form class="attendance-ot-form"><h4>Overtime calculator</h4><p>Eligible: ${duration(eligible)}</p>${eligible>0?`<div class="form-grid"><label>Approved minutes<input name="minutes" type="number" min="1" max="${eligible}" step="1" value="${eligible}" required></label><label>Hourly rate ₹<input name="rate" type="number" min="0.01" max="100000" step="0.01" placeholder="Enter rate" required></label><label>Payment method<select name="mode"><option>Cash</option><option>UPI</option></select></label></div><strong data-ot-total>₹0.00</strong><button type="submit" class="primary">Record OT paid</button><p role="status"></p>`:'<p class="section-help">No eligible overtime.</p>'}</form>`:''}</div></details>`;
}
export function bindAttendanceSession(el,r,supabase,openPhoto,refresh){
 el.querySelectorAll('[data-session-photo]').forEach(b=>b.onclick=()=>openPhoto(r.sessions[Number(b.dataset.sessionPhoto)].photo_path));
 el.querySelectorAll('.session-correction').forEach(f=>f.onsubmit=async e=>{
 e.preventDefault();const session=r.sessions[Number(f.dataset.session)],b=f.querySelector('button'),msg=f.querySelector('[role=status]');b.disabled=true;
 const {error}=await supabase.rpc('correct_duty_session',{p_attendance_id:r.id,p_session_id:session.id,p_in:f.elements.start.value+':00+05:30',p_out:f.elements.end.value+':00+05:30',p_half:f.elements.half.checked,p_reason:f.elements.reason.value});
 if(error){msg.textContent=error.message;b.disabled=false;return;}await refresh();
 });
 const form=el.querySelector('.attendance-ot-form');if(!form?.elements.minutes)return;
 const recalc=()=>{form.querySelector('[data-ot-total]').textContent='₹'+(Number(form.elements.minutes.value)*Number(form.elements.rate.value)/60).toFixed(2);};
 form.oninput=recalc;recalc();
 form.onsubmit=async e=>{e.preventDefault();if(!form.reportValidity()||!confirm('Confirm this overtime amount has actually been paid?'))return;
 const b=form.querySelector('button'),msg=form.querySelector('[role=status]');b.disabled=true;
 const {error}=await supabase.rpc('pay_attendance_overtime',{p_attendance_id:r.id,p_minutes:Number(form.elements.minutes.value),p_hourly_rate:Number(form.elements.rate.value),p_mode:form.elements.mode.value});
 if(error){msg.textContent=error.message;b.disabled=false;return;}await refresh();
 };
}
