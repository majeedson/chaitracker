import {attendanceSessionHtml,bindAttendanceSession,attendanceClock} from './attendanceSessions.js';
import { mountAdminOutletDrafts } from './adminOutletDrafts.js';
import { renderCigarettes } from './cigarettes.js';
import { bindItemAdder } from './vendorCatalogue.js';
import { renderVendorPurchases } from './vendorPurchases.js';
import { renderVendorCredits } from './vendorCredits.js';
import { prepareAttendancePhoto,attendancePhotoError } from './attendancePhoto.js';
import { renderBusinessDashboard } from './businessDashboard.js';
import { loadStaffAvatars,staffAvatar,bindAvatarImages,refreshStaffAvatarElements,editProfilePhoto } from './staffAvatars.js';
import { renderExtraTime } from './extraTime.js';
import { APP_DOMAINS,OUTLET_DOMAINS,roleModuleAccess,effectiveModuleAccess,hasModuleAccess } from './moduleAccess.js';
import { PAID_DAYS_OFF,SALARY_DAY_DIVISOR,salaryStartForMonth,salaryPeriodEnd,latePenaltyFromHours,holidayDutyDays,balanceAttendance,payrollAbsenceDeduction,salaryPayDate,nextSalaryStart,payrollPeriodDefaults } from './payrollRules.js';

import { loadSalaryTransfers } from './payrollData.js';
import { onboardingDetailsHtml,bindProfileDocuments,renderMyProfile,deleteUserDialog } from './employeeProfiles.js';

const APP_BUILD = 157;
const modules = [
  ['dashboard', 'Dashboard'],
  ['credits', 'Credits'],
  ['attendance', 'Attendance'],
  ['salary', 'Salary'],
  ['cigarettes', 'Cigarettes'],
  ['stock', 'Stock'],
  ['orders', 'Orders'],
  ['purchase', 'Purchases'],
  ['extra-time', 'Transfers'],
  ['summary', 'Daily Summary'],
  ['delta', 'Delta'],
  ['people', 'People'],
  ['my-profile', 'My profile'],
  ['outlet-modules','Café modules']
];

function shiftIsoDate(iso, days) {
  const d=new Date(String(iso)+'T12:00:00Z');d.setUTCDate(d.getUTCDate()+days);return d.toISOString().slice(0,10);
}
function escapeHtml(value = '') {
  return String(value).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
}

function monthOptions(selected, count=24, latest=selected) {
  const [year,month]=String(latest).split('-').map(Number);
  return Array.from({length:count},(_,index)=>{
    const date=new Date(Date.UTC(year,month-1-index,1));
    const value=date.toISOString().slice(0,7);
    const label=date.toLocaleDateString('en-IN',{month:'long',year:'numeric',timeZone:'UTC'});
    return `<option value="${value}" ${value===selected?'selected':''}>${escapeHtml(label)}</option>`;
  }).join('');
}

function icon(name, size=20) {
  const paths={
    home:'<path d="M3 11.5 12 4l9 7.5"/><path d="M5.5 10v10h13V10"/><path d="M9 20v-6h6v6"/>',
    attendance:'<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    cigarettes:'<rect x="3" y="10" width="18" height="6" rx="1"/><path d="M16 10v6M5 7V4M8 7V3"/>',
    stock:'<path d="m4 7 8-4 8 4-8 4-8-4Z"/><path d="m4 7v10l8 4 8-4V7"/><path d="M12 11v10"/>',
    purchase:'<path d="M6 7h15l-2 8H8L6 3H3"/><circle cx="9" cy="19" r="1"/><circle cx="18" cy="19" r="1"/>',
    'extra-time':'<path d="M13 2 5 14h6l-1 8 9-13h-6z"/>',
    orders:'<path d="M6 3h12v18H6z"/><path d="M9 8h6M9 12h6M9 16h4"/>',
    summary:'<path d="M4 19V9M10 19V5M16 19v-7M22 19H2"/>',
    delta:'<path d="m7 7 5-4 5 4M12 3v8"/><path d="m17 17-5 4-5-4M12 21v-8"/>',
    salary:'<rect x="3" y="6" width="18" height="12" rx="2"/><circle cx="12" cy="12" r="3"/><path d="M7 9H5v6h2M17 9h2v6h-2"/>',
    credits:'<path d="M3 7h18v13H3zM3 7V4h15v3"/><path d="M14 11h7v5h-7zM6 11h4M6 16h4"/>',
    dashboard:'<path d="M4 13a8 8 0 1 1 16 0"/><path d="m12 13 4-4"/><path d="M5 18h14"/>',
    people:'<circle cx="9" cy="8" r="3"/><path d="M3 20c0-4 2-7 6-7s6 3 6 7"/><circle cx="17" cy="9" r="2"/><path d="M16 14c3 0 5 2 5 5"/>',
    user:'<circle cx="12" cy="8" r="4"/><path d="M4 21c0-5 3-8 8-8s8 3 8 8"/>',
    heart:'<path d="M20.8 5.8c-2-2-5.2-2-7.2 0L12 7.4l-1.6-1.6a5.1 5.1 0 0 0-7.2 7.2L12 21l8.8-8a5.1 5.1 0 0 0 0-7.2Z"/>',
    id:'<rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="8" cy="11" r="2"/><path d="M5.5 16c.7-2 4.3-2 5 0M13 10h5M13 14h5"/>',
    camera:'<path d="M4 8h4l2-3h4l2 3h4v11H4z"/><circle cx="12" cy="13" r="3"/>',
    check:'<circle cx="12" cy="12" r="9"/><path d="m8 12 3 3 5-6"/>',
    menu:'<path d="M4 7h16M4 12h16M4 17h16"/>',
    close:'<path d="m6 6 12 12M18 6 6 18"/>',
    logout:'<path d="M10 5H5v14h5M14 8l4 4-4 4M18 12H9"/>',
    lock:'<rect x="5" y="10" width="14" height="11" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/>',
    reload:'<path d="M20 7v5h-5"/><path d="M20 12a8 8 0 1 0-2.3 5.7M20 12l-3-5"/>',
    'my-profile':'<circle cx="12" cy="8" r="4"/><path d="M4 21c0-5 3-8 8-8s8 3 8 8"/>'
  };
  return `<svg class="ui-icon" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${paths[name]||paths.home}</svg>`;
}

function applyTheme(outlet) {
  const themes={
    teapot:{color:'#CB202D',rgb:'203,32,45'},
    'chai-cafe':{color:'#D99000',rgb:'217,144,0'},
    'planet-cafe':{color:'#C45100',rgb:'196,81,0'},
    clove:{color:'#2563EB',rgb:'37,99,235'},
    'chai-company':{color:'#6B7A32',rgb:'107,122,50'}
  };
  const key=outlet?.theme_key==='clover'?'clove':outlet?.theme_key;
  const t=themes[key]||{color:outlet?.theme_color||'#CB202D',rgb:'203,32,45'};
  const color=outlet?.theme_color||t.color;
  document.documentElement.style.setProperty('--accent',color);
  document.documentElement.style.setProperty('--accent-rgb',t.rgb);
  document.documentElement.style.setProperty('--accent-soft','rgba('+t.rgb+',.10)');
  document.documentElement.style.setProperty('--accent-faint','rgba('+t.rgb+',.045)');
  document.documentElement.dataset.theme=key||'teapot';
}

export async function renderApp(root, supabase) {
  const { data: sessionData } = await supabase.auth.getSession();
  const authSession = sessionData?.session;

  if (!authSession) {
    await renderLogin(root, supabase);
    return;
  }

  const { data: authUser } = await supabase.auth.getUser();
  const authId = authUser?.user?.id;
  const { data: profile } = await supabase
    .from('users')
    .select('id,name,role,outlet_id,staff_id,permissions,can_switch_outlet,active,access_class,is_super_user,outlets(name,theme_key,theme_color)')
    .eq('auth_user_id', authId)
    .maybeSingle();

  if (!profile?.active) {
    await supabase.auth.signOut();
    await renderLogin(root, supabase);
    return;
  }

  if(profile.access_class==='ADMIN'){
    const {data:scope,error:scopeError}=await supabase.rpc('get_my_admin_outlet_scope');
    if(scopeError||!Array.isArray(scope?.outlet_ids)){
      root.innerHTML='<div class="card"><h2>Unable to check café access</h2><p class="form-error">Please reconnect and retry.</p><button id="retryScope" class="primary">Retry</button></div>';
      root.querySelector('#retryScope').onclick=()=>renderApp(root,supabase);return;
    }
    profile.admin_scope=scope;
  }
  const {data:moduleOutlets,error:moduleError}=await supabase.from('outlets').select('id,name,enabled_modules').order('id');
  if(moduleError){root.innerHTML='<div class="card"><h2>Unable to load café modules</h2><button id="retryModules" class="primary">Retry</button></div>';root.querySelector('#retryModules').onclick=()=>renderApp(root,supabase);return;}
  profile.module_outlets=profile.access_class==='ADMIN'?allowedAdminOutlets(profile,moduleOutlets):(moduleOutlets||[]).filter(o=>Number(o.id)===Number(profile.outlet_id));
  applyTheme(profile.outlets);
  renderWorkspace(root, supabase, profile);
}

async function renderLogin(root, supabase) {
  const [{ data: outlets }, { data: directory, error }] = await Promise.all([
    supabase.from('outlets').select('id,name,theme_key,theme_color').order('id'),
    supabase.from('login_directory').select('id,name,role,outlet_id,outlet_name,can_switch_outlet,auth_enrolled,pin_set,theme_key,theme_color,onboarding_status,access_class,is_super_user,staff_id,pin_reset_pending').eq('active',true).order('name')
  ]);
  const reloadButton=`<button id="reloadPage" type="button" class="login-reload" aria-label="Reload page" title="Reload page">${icon('reload',22)}</button>`;
  const bindReload=()=>{root.querySelector('#reloadPage').onclick=()=>window.location.reload();};
  if (error) { root.innerHTML=`<main class="login-shell"><section class="login-card">${reloadButton}<h1>CafeTracker</h1><p>Login setup unavailable.</p></section></main>`;bindReload();return; }

  root.innerHTML=`
    <main class="login-shell">
      <section class="login-card">
        ${reloadButton}
        <div class="login-art" aria-hidden="true"><img src="/chaitracker/login-art.svg" alt=""></div>
        <div class="brand-lockup"><div class="brand-mark"><img src="/chaitracker/icons/favicon.svg?v=157" alt="" width="44" height="44"></div><div><div class="login-brand">CafeTracker</div><div class="login-subtitle">Your café. Your day. · Build ${APP_BUILD}</div></div></div>
        <div id="login-picker">
          <div class="login-mode-tabs"><button type="button" class="active" data-login-mode="staff">Staff</button><button type="button" data-login-mode="admin">Admin</button></div>
          <div class="login-step" id="login-cafe-step"><label>Café</label><select id="outlet-select"><option value="">Select your café</option>${(outlets||[]).map(o=>`<option value="${o.id}">${escapeHtml(o.name)}</option>`).join('')}</select></div>
          <div class="login-step"><label>Your name</label><select id="name-select" disabled><option value="">Select your café first</option></select></div>
          <div id="pin-login-area"><div class="login-step"><label>PIN</label><div class="input-with-icon">${icon('lock',19)}<input id="pin" inputmode="numeric" autocomplete="current-password" maxlength="8" type="password" placeholder="Enter PIN" disabled></div></div><button id="login-btn" type="button" class="primary full" disabled>Sign in <span>→</span></button></div>
          <div id="onboarding-start" hidden>
            <div class="onboard-invite"><div class="feature-icon">${icon('user',22)}</div><div><strong>Welcome to CafeTracker</strong><span>Complete your profile and create your private PIN.</span></div></div>
            <button id="start-onboarding" type="button" class="primary full">Complete setup <span>→</span></button>
          </div>
          <p id="login-error" class="login-status" hidden></p>
        </div>
        <div id="onboarding-shell" hidden></div>
      </section>
    </main>`;

  bindReload();
  const outletSelect=root.querySelector('#outlet-select'),nameSelect=root.querySelector('#name-select'),pin=root.querySelector('#pin'),loginBtn=root.querySelector('#login-btn');
  const loginArea=root.querySelector('#pin-login-area'),onboardingStart=root.querySelector('#onboarding-start'),picker=root.querySelector('#login-picker'),onboardingShell=root.querySelector('#onboarding-shell'),errorBox=root.querySelector('#login-error'),cafeStep=root.querySelector('#login-cafe-step');
  let selectedPerson=null,loginMode='staff';
  const resetLoginState=()=>{selectedPerson=null;pin.value='';pin.disabled=true;loginBtn.disabled=true;loginArea.hidden=false;onboardingStart.hidden=true;errorBox.hidden=true;};
  const renderLoginMode=()=>{
    resetLoginState();
    const isAdmin=loginMode==='admin';cafeStep.hidden=isAdmin;
    if(isAdmin){outletSelect.value='';applyTheme(null);const admins=(directory||[]).filter(u=>u.access_class==='ADMIN');nameSelect.disabled=false;nameSelect.innerHTML='<option value="">Select your name</option>'+admins.map(u=>`<option value="${u.id}">${escapeHtml(u.name)}</option>`).join('');}
    else{nameSelect.disabled=true;nameSelect.innerHTML='<option value="">Select your café first</option>';}
  };
  root.querySelectorAll('[data-login-mode]').forEach(btn=>btn.onclick=()=>{loginMode=btn.dataset.loginMode;root.querySelectorAll('[data-login-mode]').forEach(b=>b.classList.toggle('active',b===btn));renderLoginMode();});

  outletSelect.onchange=()=>{
    const outlet=(outlets||[]).find(o=>Number(o.id)===Number(outletSelect.value)); applyTheme(outlet);
    selectedPerson=null; const people=(directory||[]).filter(u=>u.access_class!=='ADMIN'&&Number(u.outlet_id)===Number(outletSelect.value));
    nameSelect.disabled=!outletSelect.value;
    const duplicateNames=new Map();people.forEach(u=>{const k=(u.name||'').trim().toLowerCase();duplicateNames.set(k,(duplicateNames.get(k)||0)+1);});
    nameSelect.innerHTML=outletSelect.value?'<option value="">Select your name</option>'+people.map(u=>{const duplicate=(duplicateNames.get((u.name||'').trim().toLowerCase())||0)>1;const label=duplicate&&u.staff_id?`${u.name} · Staff ID ${u.staff_id}`:u.name;return `<option value="${u.id}">${escapeHtml(label)}</option>`;}).join(''):'<option value="">Select your café first</option>';
    pin.value='';pin.disabled=true;loginBtn.disabled=true;loginArea.hidden=false;onboardingStart.hidden=true;errorBox.hidden=true;
  };

  nameSelect.onchange=()=>{
    selectedPerson=(directory||[]).find(u=>u.id===nameSelect.value)||null;
    if(selectedPerson)applyTheme(selectedPerson);
    const isAdminAccount=selectedPerson?.access_class==='ADMIN';
    const needsOnboarding=!!selectedPerson&&!selectedPerson.pin_set&&!isAdminAccount;
    const pinOnly=needsOnboarding&&selectedPerson.onboarding_status==='complete';
    onboardingStart.querySelector('strong').textContent=pinOnly?'Reset your PIN':'Welcome to CafeTracker';
    onboardingStart.querySelector('span').textContent=pinOnly?'Enter your temporary PIN and choose a new private PIN.':'Complete your profile and create your private PIN.';
    root.querySelector('#start-onboarding').innerHTML=pinOnly?'Create new PIN <span>→</span>':'Complete setup <span>→</span>';
    loginArea.hidden=needsOnboarding; onboardingStart.hidden=!needsOnboarding;
    pin.disabled=!selectedPerson||needsOnboarding; loginBtn.disabled=!selectedPerson||needsOnboarding; errorBox.hidden=true;
    if(selectedPerson&&!needsOnboarding)pin.focus();
  };

  pin.oninput=()=>{pin.value=pin.value.replace(/\D/g,'').slice(0,8);};
  const submitLogin=async()=>{
    const enteredPin=pin.value.replace(/\D/g,'').slice(0,8);
    if(enteredPin.length<4){errorBox.textContent='Enter at least 4 digits.';errorBox.hidden=false;return;}
    errorBox.textContent='Signing you in…';errorBox.hidden=false;loginBtn.disabled=true;
    try{
      const response=await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/chaitracker-login`,{method:'POST',headers:{'Content-Type':'application/json',apikey:import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY},body:JSON.stringify({user_id:selectedPerson.id,pin:enteredPin})});
      const payload=await response.json();if(!response.ok||!payload.session)throw new Error(payload.error||'Sign-in failed.');
      const {error:sessionError}=await supabase.auth.setSession({access_token:payload.session.access_token,refresh_token:payload.session.refresh_token});if(sessionError)throw sessionError;
      await renderApp(root,supabase);
    }catch(err){errorBox.textContent=err.message||'Unable to sign in.';errorBox.hidden=false;loginBtn.disabled=false;}
  };
  loginBtn.onclick=submitLogin;pin.onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();submitLogin();}};

  root.querySelector('#start-onboarding').onclick=()=>renderOnboarding();

  function renderOnboarding(){
    picker.hidden=true;onboardingShell.hidden=false;
    const pinOnly=selectedPerson.onboarding_status==='complete';
    const requiresTempPin=!!selectedPerson.pin_reset_pending;
    const steps=[
      {key:'personal',label:'About you',icon:'user'},
      {key:'emergency',label:'Emergency',icon:'heart'},
      {key:'identity',label:'Identity',icon:'id'},
      {key:'photo',label:'Photo',icon:'camera'},
      {key:'review',label:'Review',icon:'check'},
      {key:'pin',label:'PIN',icon:'lock'}
    ];
    let step=pinOnly?5:0; const state={};
    const draw=()=>{
      const progress=Math.round((step/(steps.length-1))*100);
      let body='';
      if(step===0)body=`<div class="onboard-title"><div class="feature-icon">${icon('user',22)}</div><div><span class="eyebrow">About you</span><h2>Personal details</h2></div></div><div class="form-stack"><label>Display name<input value="${escapeHtml(selectedPerson.name)}" disabled><small>Set by your employer</small></label><label>Full name as shown on your ID<input id="ob-full" value="${escapeHtml(state.full_legal_name||'')}" placeholder="Your full legal name"></label><div class="two-col"><label>Date of birth<input id="ob-dob" type="date" value="${escapeHtml(state.date_of_birth||'')}"></label><label>Nationality<input id="ob-nationality" value="${escapeHtml(state.nationality||'')}" placeholder="Nationality"></label></div><label>Father's name<input id="ob-father" value="${escapeHtml(state.father_name||'')}" placeholder="Father's full name"></label><label>Mobile number<input id="ob-mobile" inputmode="tel" value="${escapeHtml(state.mobile_phone||'')}" placeholder="Phone number"></label><label>Home address<textarea id="ob-address" rows="3" placeholder="Permanent/home address">${escapeHtml(state.home_address||'')}</textarea></label></div>`;
      if(step===1)body=`<div class="onboard-title"><div class="feature-icon">${icon('heart',22)}</div><div><span class="eyebrow">Emergency contact</span><h2>Who should we contact?</h2></div></div><div class="form-stack"><label>Contact name<input id="ob-ec-name" value="${escapeHtml(state.emergency_contact_name||'')}" placeholder="Full name"></label><label>Relationship<input id="ob-ec-rel" value="${escapeHtml(state.emergency_contact_relation||'')}" placeholder="e.g. Parent, spouse, sibling"></label><label>Phone number<input id="ob-ec-phone" inputmode="tel" value="${escapeHtml(state.emergency_contact_phone||'')}" placeholder="Emergency phone number"></label></div>`;
      if(step===2)body=`<div class="onboard-title"><div class="feature-icon">${icon('id',22)}</div><div><span class="eyebrow">Identity</span><h2>Verify your ID</h2></div></div><div class="form-stack"><label>Document type<select id="ob-id-type"><option value="">Choose document</option><option ${state.identity_type==='Aadhaar'?'selected':''}>Aadhaar</option><option ${state.identity_type==='Passport'?'selected':''}>Passport</option><option ${state.identity_type==='Other'?'selected':''}>Other</option></select></label><label>Document number<input id="ob-id-number" value="${escapeHtml(state.identity_number||'')}" placeholder="ID document number"></label><label class="upload-card">${icon('id',26)}<strong>Upload identity document</strong><span>JPG, PNG or PDF · max 6 MB</span><input id="ob-id-file" type="file" accept="image/jpeg,image/png,application/pdf"></label><div id="id-file-name" class="file-name">${state.identity_document?.name?escapeHtml(state.identity_document.name):''}</div></div>`;
      if(step===3)body=`<div class="onboard-title"><div class="feature-icon">${icon('camera',22)}</div><div><span class="eyebrow">Profile photo</span><h2>Add a clear photo</h2></div></div><label class="upload-card photo-upload">${icon('camera',30)}<strong>Take or upload photo</strong><span>Clear front-facing photo · max 5 MB</span><input id="ob-photo" type="file" accept="image/jpeg,image/png,image/webp" capture="user"></label><div id="photo-file-name" class="file-name">${state.profile_photo?.name?escapeHtml(state.profile_photo.name):''}</div>`;
      if(step===4)body=`<div class="onboard-title"><div class="feature-icon">${icon('check',22)}</div><div><span class="eyebrow">Almost done</span><h2>Review your details</h2></div></div><div class="review-list"><div><span>Employee</span><strong>${escapeHtml(selectedPerson.name)}</strong></div><div><span>Full legal name</span><strong>${escapeHtml(state.full_legal_name||'—')}</strong></div><div><span>Nationality</span><strong>${escapeHtml(state.nationality||'—')}</strong></div><div><span>Emergency contact</span><strong>${escapeHtml(state.emergency_contact_name||'—')} · ${escapeHtml(state.emergency_contact_relation||'')}</strong></div><div><span>Identity</span><strong>${escapeHtml(state.identity_type||'—')} · on file</strong></div></div><label class="confirm-row"><input id="ob-confirm" type="checkbox"> I confirm these details are correct.</label>`;
      if(step===5)body=`<div class="onboard-hero"><div class="feature-icon large">${icon('lock',28)}</div><span class="eyebrow">Secure your account</span><h2>Create your private PIN</h2><p>Use 4–8 digits. Your employer does not need to know this PIN.</p>${requiresTempPin?'<label>Temporary PIN<input id="ob-temp-pin" type="password" inputmode="numeric" maxlength="4" autocomplete="current-password" placeholder="Temporary PIN from admin"></label>':''}<label>New PIN<input id="ob-pin" type="password" inputmode="numeric" maxlength="8" placeholder="4–8 digits"></label><label>Confirm PIN<input id="ob-pin2" type="password" inputmode="numeric" maxlength="8" placeholder="Repeat PIN"></label></div>`;
      onboardingShell.innerHTML=`<div class="onboard-progress"><div><button id="ob-close" class="icon-button" aria-label="Back to login">←</button><span>${pinOnly?'PIN reset':`${step+1} of ${steps.length}`}</span></div><div class="progress-track"><i style="width:${progress}%"></i></div></div><div class="onboard-body">${body}<p id="ob-error" class="form-error" hidden></p></div><div class="onboard-actions">${step>0&&!pinOnly?'<button id="ob-back" class="secondary">Back</button>':''}<button id="ob-next" class="primary">${step===steps.length-1?'Finish & create PIN':'Continue'} <span>→</span></button></div>`;
      onboardingShell.querySelector('#ob-close').onclick=()=>{onboardingShell.hidden=true;picker.hidden=false;};
      if(step>0&&!pinOnly)onboardingShell.querySelector('#ob-back').onclick=()=>{saveStep();step--;draw();};
      const idf=onboardingShell.querySelector('#ob-id-file');if(idf)idf.onchange=()=>{state.identity_document=idf.files[0];onboardingShell.querySelector('#id-file-name').textContent=state.identity_document?.name||'';};
      const pf=onboardingShell.querySelector('#ob-photo');if(pf)pf.onchange=()=>{state.profile_photo=pf.files[0];onboardingShell.querySelector('#photo-file-name').textContent=state.profile_photo?.name||'';};
      onboardingShell.querySelector('#ob-next').onclick=async()=>{if(!validateStep())return;saveStep();if(step<steps.length-1){step++;draw();}else await submitOnboarding();};
    };
    const saveStep=()=>{
      const get=id=>onboardingShell.querySelector(id)?.value?.trim();
      if(step===0)Object.assign(state,{full_legal_name:get('#ob-full'),date_of_birth:get('#ob-dob'),nationality:get('#ob-nationality'),father_name:get('#ob-father'),mobile_phone:get('#ob-mobile'),home_address:get('#ob-address')});
      if(step===1)Object.assign(state,{emergency_contact_name:get('#ob-ec-name'),emergency_contact_relation:get('#ob-ec-rel'),emergency_contact_phone:get('#ob-ec-phone')});
      if(step===2)Object.assign(state,{identity_type:get('#ob-id-type'),identity_number:get('#ob-id-number')});
    };
    const validateStep=()=>{
      const err=onboardingShell.querySelector('#ob-error');let msg='';
      if(step===0&&['#ob-full','#ob-dob','#ob-nationality','#ob-father','#ob-mobile','#ob-address'].some(id=>!onboardingShell.querySelector(id).value.trim()))msg='Please complete all personal details.';
      if(step===1&&['#ob-ec-name','#ob-ec-rel','#ob-ec-phone'].some(id=>!onboardingShell.querySelector(id).value.trim()))msg='Please complete the emergency contact details.';
      if(step===2&&(!onboardingShell.querySelector('#ob-id-type').value||!onboardingShell.querySelector('#ob-id-number').value.trim()||!state.identity_document))msg='Choose an ID type, enter its number and upload the document.';
      if(step===3&&!state.profile_photo)msg='Please add a profile photo.';
      if(step===4&&!onboardingShell.querySelector('#ob-confirm').checked)msg='Please confirm that your details are correct.';
      if(step===5){const a=onboardingShell.querySelector('#ob-pin').value.trim(),b=onboardingShell.querySelector('#ob-pin2').value.trim();if(requiresTempPin&&!/^[0-9]{4}$/.test(onboardingShell.querySelector('#ob-temp-pin').value.trim()))msg='Enter your temporary 4-digit PIN.';else if(requiresTempPin&&a===onboardingShell.querySelector('#ob-temp-pin').value.trim())msg='Choose a new PIN different from the temporary PIN.';else if(!/^[0-9]{4,8}$/.test(a))msg='Choose a 4–8 digit PIN.';else if(a!==b)msg='The PINs do not match.';}
      if(msg){err.textContent=msg;err.hidden=false;return false;}return true;
    };
    const submitOnboarding=async()=>{
      const btn=onboardingShell.querySelector('#ob-next'),err=onboardingShell.querySelector('#ob-error');btn.disabled=true;btn.textContent='Creating your account…';
      try{
        const fd=new FormData();Object.entries(state).forEach(([k,v])=>{if(v instanceof File)fd.append(k==='identity_document'?'identity_document':'profile_photo',v);else if(v!=null)fd.append(k,String(v));});
        if(pinOnly)fd.append('action','reset_pin');
        if(requiresTempPin)fd.append('setup_code',onboardingShell.querySelector('#ob-temp-pin').value.trim());
        fd.append('user_id',selectedPerson.id);fd.append('new_pin',onboardingShell.querySelector('#ob-pin').value);
        const response=await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/chaitracker-onboarding`,{method:'POST',headers:{apikey:import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY},body:fd});
        const payload=await response.json();if(!response.ok||!payload.success)throw new Error(payload.error||'Onboarding failed.');
        if(payload.session){await supabase.auth.setSession({access_token:payload.session.access_token,refresh_token:payload.session.refresh_token});await renderApp(root,supabase);return;}
        onboardingShell.innerHTML='<div class="onboard-success">'+icon('check',34)+'<h2>You’re all set</h2><p>Your CafeTracker profile is ready. Sign in with your new PIN.</p><button id="return-login" class="primary full">Back to sign in</button></div>';
        onboardingShell.querySelector('#return-login').onclick=()=>renderLogin(root,supabase);
      }catch(e){err.textContent=e.message||'Unable to complete onboarding.';err.hidden=false;btn.disabled=false;btn.innerHTML='Finish & create PIN <span>→</span>';}
    };
    draw();
  }
}
function allowedAdminOutlets(profile,outlets) {
  if(profile.access_class!=='ADMIN'||!profile.admin_scope?.restricted)return outlets||[];
  const ids=new Set(profile.admin_scope.outlet_ids.map(Number));return (outlets||[]).filter(o=>ids.has(Number(o.id)));
}
function canSelectAdminOutlet(profile,outletId) {
  return profile.access_class!=='ADMIN'||!profile.admin_scope?.restricted||profile.admin_scope.outlet_ids.map(Number).includes(Number(outletId));
}
function renderWorkspace(root, supabase, profile) {
  const outletContextKey='cafetracker.adminOutlet';
  if(profile.access_class==='ADMIN'){const saved=localStorage.getItem(outletContextKey);profile.context_outlet_id=saved&&saved!=='all'&&canSelectAdminOutlet(profile,saved)?Number(saved):(profile.module_outlets?.length===1?Number(profile.module_outlets[0].id):null);}
  const isAdmin = profile.access_class === 'ADMIN';
  const visibleModules = modules.filter(([id]) => id==='outlet-modules'?profile.is_super_user:hasModuleAccess(profile,id));
  const landing = visibleModules.find(([id])=>id===(isAdmin?'dashboard':'attendance'))?.[0]||'attendance';

  root.innerHTML = `
    <div class="app-shell">
      <header class="topbar app-topbar">
        <div class="topbar-leading">
          <button id="drawer-open" class="nav-icon-button" aria-label="Open app menu">${icon('menu',22)}</button>
          <button id="brand-home" class="brand-button" aria-label="Go to landing page">
            <span class="brand">CafeTracker</span>
            <span class="subtitle">${escapeHtml(profile.name)} · ${isAdmin?'Admin':escapeHtml(profile.role)} · B${APP_BUILD}</span>
          </button>
        </div>
        <div class="topbar-actions">
          ${isAdmin?'<select id="global-outlet" class="outlet-badge global-outlet"><option value="all">All cafés</option></select>':`<span class="outlet-badge">${escapeHtml(profile.outlets?.name||'Assigned outlet')}</span>`}
          ${profile.staff_id?`<button id="myProfilePicture" class="avatar-edit-button" type="button" aria-label="Edit my profile picture">${staffAvatar(profile,null,'small')}</button>`:''}
          <button id="logout" class="nav-icon-button" aria-label="Logout">${icon('logout',20)}</button>
        </div>
      </header>
      ${isAdmin?'<div class="mobile-outlet-context"><span>Café</span><select id="mobile-global-outlet" aria-label="Select café"><option value="all">All cafés</option></select></div>':''}
      <div id="drawer-scrim" class="drawer-scrim" hidden></div>
      <aside id="app-drawer" class="app-drawer" aria-hidden="true">
        <div class="drawer-head"><div><div class="drawer-brand">CafeTracker</div><div class="drawer-caption">${isAdmin?'Administration':'Your workspace'}</div></div><button id="drawer-close" class="nav-icon-button" aria-label="Close menu">${icon('close',22)}</button></div>
        <nav class="drawer-nav">${modules.map(([id,label])=>`<button class="drawer-item" data-module="${id}" ${(id==='outlet-modules'?profile.is_super_user:hasModuleAccess(profile,id))?'':'hidden'}><span class="drawer-item-icon">${icon(id,21)}</span><span>${label}</span><span class="drawer-chevron">›</span></button>`).join('')}</nav>
        <div class="drawer-footer"><span class="outlet-dot"></span><div><strong>${escapeHtml(profile.outlets?.name || (isAdmin?'All cafés':'CafeTracker'))}</strong><small>${escapeHtml(profile.name)}</small></div></div>
      </aside>
      <main class="content app-content"><section id="module-view" class="card module-view"></section></main>
    </div>`;

  const drawer=root.querySelector('#app-drawer'),scrim=root.querySelector('#drawer-scrim'),view=root.querySelector('#module-view');
  let currentModule=landing;
  if(isAdmin){const desktopSel=root.querySelector('#global-outlet'),mobileSel=root.querySelector('#mobile-global-outlet');supabase.from('outlets').select('id,name,theme_key,theme_color').order('id').then(({data})=>{data=allowedAdminOutlets(profile,data);for(const sel of [desktopSel,mobileSel]){(data||[]).forEach(o=>sel.insertAdjacentHTML('beforeend',`<option value="${o.id}">${escapeHtml(o.name)}</option>`));sel.value=profile.context_outlet_id?String(profile.context_outlet_id):'all';}if(profile.context_outlet_id){const o=(data||[]).find(x=>Number(x.id)===profile.context_outlet_id);if(o)applyTheme(o);}const change=sel=>{localStorage.setItem(outletContextKey,sel.value);profile.context_outlet_id=sel.value==='all'?null:Number(sel.value);desktopSel.value=sel.value;mobileSel.value=sel.value;const o=(data||[]).find(x=>Number(x.id)===profile.context_outlet_id);applyTheme(o||null);openModule(hasModuleAccess(profile,currentModule)||currentModule==='outlet-modules'?currentModule:'attendance');};desktopSel.onchange=()=>change(desktopSel);mobileSel.onchange=()=>change(mobileSel);});}
  const openDrawer=()=>{drawer.classList.add('open');drawer.setAttribute('aria-hidden','false');scrim.hidden=false;requestAnimationFrame(()=>scrim.classList.add('show'));};
  const closeDrawer=()=>{drawer.classList.remove('open');drawer.setAttribute('aria-hidden','true');scrim.classList.remove('show');setTimeout(()=>{scrim.hidden=true;},180);};
  const openModule=async (module,options={})=>{
    const {data:current,error}=await supabase.from('users').select('permissions,active,role,access_class,outlet_id,staff_id').eq('id',profile.id).maybeSingle();
    if(error){view.innerHTML='<p class="form-error">Unable to check access. Please try again.</p>';return;}
    if(!current?.active){await supabase.auth.signOut();await renderApp(root,supabase);return;}
    Object.assign(profile,current);
    if(profile.access_class==='ADMIN'){
      const {data:scope,error:scopeError}=await supabase.rpc('get_my_admin_outlet_scope');
      if(scopeError||!Array.isArray(scope?.outlet_ids)){view.innerHTML='<p class="form-error">Unable to check café access. Retry.</p>';return;}
      if(JSON.stringify(scope)!==JSON.stringify(profile.admin_scope)){
        profile.admin_scope=scope;
        renderWorkspace(root,supabase,profile);return;
      }
      if(profile.context_outlet_id&&!canSelectAdminOutlet(profile,profile.context_outlet_id)){
        localStorage.removeItem(outletContextKey);renderWorkspace(root,supabase,profile);return;
      }
    }
    const {data:moduleOutlets,error:moduleError}=await supabase.from('outlets').select('id,name,enabled_modules').order('id');
    if(moduleError){view.innerHTML='<p class="form-error">Unable to check café modules. Retry.</p>';return;}
    profile.module_outlets=isAdmin?allowedAdminOutlets(profile,moduleOutlets):(moduleOutlets||[]).filter(o=>Number(o.id)===Number(profile.outlet_id));
    root.querySelectorAll('.drawer-item').forEach(b=>b.hidden=!(b.dataset.module==='outlet-modules'?profile.is_super_user:hasModuleAccess(profile,b.dataset.module)));
    if(!module||!(module==='outlet-modules'?profile.is_super_user:hasModuleAccess(profile,module))){closeDrawer();view.innerHTML='<h2>No access</h2><p class="section-help">Ask an administrator to enable this module in your Access tab.</p>';return;}
    let checkinNotice=false;
    if(profile.access_class!=='ADMIN'&&!['attendance','my-profile'].includes(module)){
      const {data,error}=await supabase.rpc('get_photo_checkin_status');
      if(error||!data?.checked_in){module='attendance';checkinNotice=true;}
    }
    currentModule=module;
    root.querySelectorAll('.drawer-item').forEach(b=>b.classList.toggle('active',b.dataset.module===module));
    closeDrawer();window.scrollTo({top:0,behavior:'instant'});await loadModule(view,supabase,profile,module,options);if(checkinNotice)view.insertAdjacentHTML('afterbegin','<p class="notice" role="status">Take your photo and check in for the current café day to open other modules. Leave and My profile remain available.</p>');if(profile.staff_id)refreshStaffAvatarElements(supabase,[Number(profile.staff_id)]).catch(console.warn);view.scrollIntoView({block:'start',behavior:'instant'});
  };
  root.addEventListener('app:navigate',event=>{const outletId=Number(event.detail.outletId);if(isAdmin&&outletId&&!canSelectAdminOutlet(profile,outletId))return;if(isAdmin&&outletId){profile.context_outlet_id=outletId;localStorage.setItem(outletContextKey,String(outletId));for(const select of root.querySelectorAll('#global-outlet,#mobile-global-outlet'))select.value=String(outletId);}openModule(event.detail.module,{staffId:event.detail.staffId});});
  root.querySelector('#drawer-open').onclick=openDrawer;root.querySelector('#drawer-close').onclick=closeDrawer;scrim.onclick=closeDrawer;
  root.querySelector('#brand-home').onclick=()=>openModule(hasModuleAccess(profile,'dashboard')?'dashboard':'attendance');
  root.querySelector('#myProfilePicture')?.addEventListener('click',async()=>{try{await editProfilePhoto(supabase,profile);}catch(error){alert(error.message);}});
  root.querySelector('#logout').addEventListener('click',async()=>{await supabase.auth.signOut();await renderApp(root,supabase);});
  root.querySelectorAll('.drawer-item').forEach(button=>button.addEventListener('click',()=>openModule(button.dataset.module)));
  document.onkeydown=e=>{if(e.key==='Escape')closeDrawer();};
  openModule(landing);
}
async function loadModule(view, supabase, profile, module, options={}) {
  if(!(module==='outlet-modules'?profile.is_super_user:hasModuleAccess(profile,module))){view.innerHTML='<h2>Access unavailable</h2>';return;}
  view._businessDashboardRequest=null;
  view._cigaretteRequest=null;
  view._creditsRequest=null;view._creditsClosingRequest=null;
  view.innerHTML = '<div class="loading">Loading…</div>';
  if(['dashboard','credits','salary','people','summary','my-profile','orders','purchase','cigarettes','attendance','outlet-modules'].includes(module)){const {data,error}=await supabase.rpc('get_app_release');if(error||Number(data?.schema_build||0)<APP_BUILD){view.innerHTML='<h2>Update required</h2><p class="section-help">The database update is not ready yet. Please try again shortly.</p>';return;}}

  if(module==='outlet-modules'){await renderOutletModules(view,supabase,profile);return;}
  if (module === 'cigarettes') { await renderCigarettes(view,supabase,profile); return; }
  if (module === 'credits') { await renderVendorCredits(view, supabase, profile); return; }
  if (module === 'dashboard') { await renderDashboard(view, supabase, profile); return; }
  if (module === 'attendance') { await renderAttendance(view, supabase, profile,options.staffId); return; }
  if (module === 'summary') { await renderDailySummary(view, supabase, profile); return; }
  if (module === 'salary') { await renderSalary(view, supabase, profile,'salary',options.staffId); return; }
  if (module === 'orders') { await renderPurchases(view, supabase, profile, 'orders'); return; }
  if (module === 'purchase') { await renderPurchases(view, supabase, profile, 'purchase'); return; }
  if (module === 'extra-time') { await renderExtraTime(view, supabase, profile, {escapeHtml,icon}); return; }
  if (module === 'stock') { await renderStock(view, supabase, profile); return; }
  if (module === 'delta') { await renderDelta(view, supabase, profile); return; }
  if (module === 'people') { await renderPeople(view, supabase, profile); return; }
  if (module === 'my-profile') { await renderMyProfile(view, supabase, profile); return; }

  const labels = {
    stock: ['Stock', 'Inventory workflow is the next operations module.'],
    purchase: ['Purchases', 'Purchase entry will connect to vendors, items and business dates.'],
    summary: ['Daily Summary', 'Sales, expenses, vendor payments and cash closing will live here.'],
    delta: ['Delta', 'Owner stock delta review will compare business days.'],
    salary: ['Salary', 'Payroll will use attendance, leave and approved adjustments.'],
    dashboard: ['Dashboard', 'The owner dashboard will aggregate operational performance.']
  };

  const [title, copy] = labels[module] || ['CafeTracker','Module unavailable.'];
  view.innerHTML = `
    <span class="eyebrow">CafeTracker</span>
    <h2>${title}</h2>
    <p class="muted">${copy}</p>
    <div class="coming-soon">Module foundation connected</div>
  `;
}

async function renderOutletModules(view,supabase,profile){
  if(!profile.is_super_user)return;
  const {data,error}=await supabase.from('outlets').select('id,name,enabled_modules').order('id');
  if(error){view.textContent=error.message;return;}
  view.innerHTML=`<h2>Café modules</h2><p class="section-help">Attendance, People and Salary stay available. Enable operational modules whenever a café is ready.</p>${data.map(o=>`<form class="summary-section outlet-module-form" data-outlet="${o.id}"><h3>${escapeHtml(o.name)}</h3><div class="form-grid">${OUTLET_DOMAINS.map(([id,label])=>`<label class="onboard-confirm"><input type="checkbox" name="${id}" ${o.enabled_modules?.[id]!==false?'checked':''}> ${escapeHtml(label)}</label>`).join('')}</div><button class="primary" type="submit">Save modules</button><p role="status"></p></form>`).join('')}`;
  view.querySelectorAll('form').forEach(form=>form.onsubmit=async e=>{
    e.preventDefault();const button=form.querySelector('button'),msg=form.querySelector('[role=status]');button.disabled=true;
    const settings=Object.fromEntries(OUTLET_DOMAINS.map(([id])=>[id,form.elements[id].checked]));
    const {error}=await supabase.rpc('set_outlet_modules',{p_outlet_id:Number(form.dataset.outlet),p_modules:settings});
    msg.textContent=error?error.message:'Saved';button.disabled=false;
    if(!error){const outlet=profile.module_outlets.find(o=>Number(o.id)===Number(form.dataset.outlet));if(outlet)outlet.enabled_modules=settings;}
  });
}

async function renderDashboard(view, supabase, profile) {
  return renderBusinessDashboard(view,supabase,profile);
}

async function renderDailySummary(view, supabase, profile, opts={}) {
  if(profile.access_class==='ADMIN'&&!profile.context_outlet_id){view.innerHTML='<span class="eyebrow">Café required</span><h2>Select a café</h2><p class="section-help">Choose a café from the top bar to use this operational screen.</p>';return;}
  const isOwner=profile.access_class==='ADMIN';
  const canManageSummary=hasModuleAccess(profile,'summary');
  if(!canManageSummary){view.innerHTML='<span class="eyebrow">Daily Summary</span><h2>Manager access required</h2><p class="section-help">Daily Summary is available to Managers and Admins only.</p>';return;}
  let outletId=Number(profile.outlet_id||1);
  let outlets=[];
  if(isOwner){const {data}=await supabase.from('outlets').select('id,name,theme_key,theme_color').order('id');outlets=allowedAdminOutlets(profile,data);outletId=Number(profile.context_outlet_id||profile.outlet_id||outlets[0]?.id||1);}
  const {data:businessDay,error:businessDayError}=await supabase.rpc('get_effective_business_day',{p_outlet_id:outletId,p_timestamp:new Date().toISOString()});
  if(businessDayError||!businessDay){view.innerHTML='<span class="eyebrow">Daily Summary</span><h2>Business day unavailable</h2><p class="form-error">'+escapeHtml(businessDayError?.message||'Could not determine the café business day.')+'</p>';return;}
  const todayBusinessDate=String(businessDay);
  const earliestEditable=isOwner?'':shiftIsoDate(todayBusinessDate,-7);
  const requestedDate=/^\d{4}-\d{2}-\d{2}$/.test(String(opts.date||''))?String(opts.date):todayBusinessDate;
  const businessDate=requestedDate>todayBusinessDate?todayBusinessDate:(earliestEditable&&requestedDate<earliestEditable?earliestEditable:requestedDate);
  const isPastDay=businessDate<todayBusinessDate;
  const rerender=()=>renderDailySummary(view,supabase,profile,{date:businessDate});
  const [{data:vendors},{data:staff},{data:existing},{data:previous},{data:outlet},{data:stocktake},{data:advances,error:advanceError},{data:cigSummary,error:cigSummaryError}]=await Promise.all([
    supabase.from('vendors').select('id,name').order('name'),
    supabase.rpc('get_staff_roster',{p_outlet_id:outletId}),
    supabase.from('daily_summaries').select('*').eq('outlet_id',outletId).eq('business_date',businessDate).maybeSingle(),
    supabase.from('daily_summaries').select('business_date,physical_cash').eq('outlet_id',outletId).lt('business_date',businessDate).order('business_date',{ascending:false}).limit(1).maybeSingle(),
    supabase.from('outlets').select('name,swiggy_payout_rate,zomato_payout_rate,theme_key,theme_color').eq('id',outletId).maybeSingle(),
    supabase.from('stocktakes').select('id,status').eq('outlet_id',outletId).eq('business_date',businessDate).eq('stocktake_type','DAILY').eq('status','SUBMITTED').limit(1).maybeSingle(),
    supabase.rpc('get_summary_advances',{p_outlet_id:outletId,p_business_date:businessDate}),
    supabase.rpc('get_cigarette_summary',{p_outlet_id:outletId,p_date:businessDate})
  ]);
  const {data:nextSummary}=isPastDay?await supabase.from('daily_summaries').select('business_date,opening_cash_system').eq('outlet_id',outletId).gt('business_date',businessDate).order('business_date',{ascending:true}).limit(1).maybeSingle():{data:null};
  if(advanceError){view.innerHTML='<h2>Daily Summary unavailable</h2><p class="form-error">'+escapeHtml(advanceError.message||'Could not reconcile advance payouts. Please retry.')+'</p>';return;}
  const {data:paidOt,error:otError}=await supabase.rpc('get_summary_overtime',{p_outlet_id:outletId,p_business_date:businessDate});
  if(otError){view.innerHTML='<h2>Daily Summary unavailable</h2><p class="form-error">'+escapeHtml(otError.message)+'</p>';return;}
  const cashOt=(paidOt||[]).filter(t=>t.mode==='Cash').reduce((sum,t)=>sum+Number(t.amount),0);
  const paidAdvances=(advances||[]).filter(a=>a.status==='PAID'&&a.business_date===businessDate);
  const pendingAdvances=(advances||[]).filter(a=>a.status==='APPROVED');
  const advanceName=id=>(staff||[]).find(s=>Number(s.id)===Number(id))?.name||'Staff #'+id;
  const cashAdvances=paidAdvances.filter(a=>a.mode==='Cash').reduce((sum,a)=>sum+Number(a.amount),0);
  applyTheme(outlet);
  const swRate=Number(outlet?.swiggy_payout_rate??.5),zoRate=Number(outlet?.zomato_payout_rate??.5);
  const systemOpening=Number(previous?.physical_cash??existing?.opening_cash_system??0);
  const actualOpening=Number(existing?.opening_cash_actual??systemOpening);
  const money=n=>'₹'+Number(n||0).toLocaleString('en-IN',{maximumFractionDigits:2});
  const statusText=existing?.is_closed?('Closed · '+businessDate):existing?('Editing · '+businessDate):('New summary · '+businessDate);
  const ordersDone=(()=>{try{return localStorage.getItem('cafetracker-orders-finished:'+outletId+':'+businessDate)==='1';}catch{return false;}})();

  view.innerHTML=`
    <div class="summary-page">
      <div class="summary-title-row">
        <div><span class="eyebrow">Daily closing</span><h2>Daily Summary</h2><p>${escapeHtml(outlet?.name||'')} · ${businessDate}</p></div>
        <span class="summary-state">${escapeHtml(statusText)}</span>
      </div>
      <div class="summary-date-row">
        <label class="summary-label">Business day<input id="summaryDate" type="date" value="${businessDate}" max="${todayBusinessDate}" ${earliestEditable?`min="${earliestEditable}"`:''}></label>
        ${isPastDay?'<button id="summaryToday" class="summary-add" type="button">Back to today</button>':''}
      </div>
      ${isPastDay?`<div class="notice warning">Editing a past day (${escapeHtml(businessDate)}).${isOwner?'':' Managers can edit the last 7 days.'}</div>`:''}
      ${nextSummary&&!existing?.is_closed?`<p id="nextDayOpening" class="section-help" data-next-date="${escapeHtml(nextSummary.business_date)}" data-next-opening="${Number(nextSummary.opening_cash_system||0)}"></p>`:''}
      <div class="close-status-strip">
        <span class="${cigSummary?.closed?'done':'pending'}">Cigarettes <b>${cigSummary?.closed?'✓':'○'}</b></span><span id="closeSalesStatus">Sales <b>○</b></span><span id="closeExpenseStatus">Expenses <b>○</b></span><span class="${stocktake?'done':'pending'}">Stock <b>${stocktake?'✓':'○'}</b></span><span class="${ordersDone?'done':'pending'}">Orders <b>${ordersDone?'✓':'○'}</b></span>
      </div>

      <section class="summary-section">
        <div class="summary-section-title"><span></span><h3>Opening cash</h3></div>
        <div class="summary-two">
          <label class="summary-label">From previous closing<input value="${systemOpening}" disabled></label>
          <label class="summary-label">Actual opening ₹<input id="sOpen" type="number" inputmode="decimal" value="${actualOpening}"></label>
        </div>
        <div id="openingVariance" class="summary-inline-status"></div>
      </section>

      <section class="summary-section">
        <div class="summary-section-title"><span></span><h3>Sales</h3></div>
        <p class="hint">Cigarette POS sales: ${cigSummaryError?'unavailable':cigSummary?.sales?money([...cigSummary.sales,...(cigSummary.pack_sales||[])].reduce((n,x)=>n+Number(x.amount),0))+' · included in total sales':'not recorded'}</p>
        <div class="summary-two">
          <label class="summary-label">Cash ₹<input id="sCash" type="number" inputmode="decimal" value="${existing?.cash_sale??0}"></label>
          <label class="summary-label">UPI ₹<input id="sUpi" type="number" inputmode="decimal" value="${existing?.upi_sale??0}"></label>
          <label class="summary-label">Swiggy on app ₹<input id="sSwGross" type="number" inputmode="decimal" value="${existing?.swiggy_gross??0}"></label>
          <label class="summary-label">Swiggy payout ₹ <small>(${Math.round(swRate*100)}%)</small><input id="sSwPay" type="number" inputmode="decimal" value="${existing?.swiggy_payout??0}"></label>
          <label class="summary-label">Zomato on app ₹<input id="sZoGross" type="number" inputmode="decimal" value="${existing?.zomato_gross??0}"></label>
          <label class="summary-label">Zomato payout ₹ <small>(${Math.round(zoRate*100)}%)</small><input id="sZoPay" type="number" inputmode="decimal" value="${existing?.zomato_payout??0}"></label>
        </div>
        <label class="summary-label full-field">Own digital ₹<input id="sOwn" type="number" inputmode="decimal" value="${existing?.own_digital??0}"></label>
        <label class="summary-label full-field">Discount ₹<input id="sDisc" type="number" inputmode="decimal" value="${existing?.discount??0}"></label>
        <div class="summary-total accent"><span>Net sale</span><strong id="netSale">₹0</strong></div>
      </section>

      <section class="summary-section">
        <div class="summary-section-title"><span></span><h3>Expenses</h3></div>
        <div class="entry-head"><span>Category</span><span>Amount</span><span>Mode</span><i></i></div>
        <div id="expenseRows"></div>
        <button id="addExpense" class="summary-add" type="button">＋ Add expense</button>
      </section>

      <section class="summary-section">
        <div class="summary-section-title"><span></span><h3>Vendor payments</h3></div>
        <div class="entry-head"><span>Vendor</span><span>Amount</span><span>Mode</span><i></i></div>
        <div id="vendorRows"></div>
        <button id="addVendor" class="summary-add" type="button">＋ Add vendor payment</button>
      </section>

      <section class="summary-section">
        <div class="summary-section-title"><span></span><h3>Staff payments</h3></div>
        <div id="staffRows"></div>
        <button id="addStaff" class="summary-add" type="button">＋ Add staff payment</button>
        <div class="advance-summary-list"><strong>Daily overtime · recorded separately</strong>
          ${(paidOt||[]).length?paidOt.map(t=>`<div class="salary-line"><span>${escapeHtml(t.staff_name)} · ${escapeHtml(t.mode)}</span><strong>${money(t.amount)}</strong></div>`).join(''):'<p class="section-help">No overtime paid.</p>'}
        </div><div class="advance-summary-list"><strong>Approved advances · recorded separately</strong>
          ${paidAdvances.length?paidAdvances.map(a=>`<div class="salary-line"><span>${escapeHtml(advanceName(a.staff_id))} · Paid ${escapeHtml(a.mode)} · salary repayment</span><strong>${money(a.amount)}</strong></div>`).join(''):'<p class="section-help">No advances paid on this day.</p>'}
          ${pendingAdvances.length?`<p class="section-help">${pendingAdvances.length} approved request(s) awaiting payout. They do not affect cash or salary yet.</p>`:''}
        </div>
      </section>

      <section class="summary-section">
        <div class="summary-section-title"><span></span><h3>Cash counter</h3></div>
        <p class="section-help">Count the drawer. The total becomes physical cash automatically.</p>
        <div class="cash-counter">
          ${[500,200,100,50,20,10].map(d=>`<label><span>₹${d}</span><span class="cash-multiply">×</span><input class="denom-count" data-value="${d}" type="number" min="0" step="1" inputmode="numeric" placeholder="0"><strong class="denom-total">₹0</strong></label>`).join('')}
        </div>
        <div class="summary-total neutral"><span>Counted cash</span><strong id="countedCash">₹0</strong></div>
        <button id="useCountedCash" class="summary-add full" type="button">Use counted total as physical cash</button>
      </section>

      <section class="summary-section">
        <div class="summary-section-title"><span></span><h3>Cash position</h3></div>
        <label class="summary-label full-field">Physical cash in hand ₹<input id="sPhysical" type="number" inputmode="decimal" value="${existing?.physical_cash??0}"></label>
        <div class="cash-position-grid"><div><span>Expected cash</span><strong id="expectedCash">₹0</strong></div><div id="differenceCard"><span>Short / excess</span><strong id="cashDiff">₹0</strong></div></div>
        <div id="cashStatus" class="summary-inline-status"></div>
      </section>

      <div class="summary-actions">
        <button id="saveSummary" class="close-day primary" type="button">Save summary</button>\n        <button id="whatsappSummary" class="summary-add full" type="button">Generate WhatsApp message</button>\n        <div id="whatsappPreview" class="whatsapp-preview" hidden><div class="whatsapp-preview-head"><strong>WhatsApp message</strong><button id="copyWhatsappSummary" type="button" class="summary-add">Copy</button></div><textarea id="whatsappText" readonly></textarea><p id="copyStatus" class="summary-inline-status" hidden></p></div>
      </div>
      <p id="summaryMessage" class="form-error" hidden></p>
      ${existing?.is_closed?'<div class="notice warning">This day is closed and cannot be edited.</div>':''}
    </div>`;



  function n(id){return Number(view.querySelector('#'+id)?.value||0);}
  function calc(){
    const net=n('sCash')+n('sUpi')+n('sSwPay')+n('sZoPay')+n('sOwn')-n('sDisc');
    const cashExpenses=[...view.querySelectorAll('#expenseRows .summary-entry-row')].reduce((sum,r)=>sum+(r.querySelector('.row-mode')?.value==='Cash'?Number(r.querySelector('.e-amt')?.value||0):0),0);
    const cashVendors=[...view.querySelectorAll('#vendorRows .summary-entry-row')].reduce((sum,r)=>sum+(r.querySelector('.row-mode')?.value==='Cash'?Number(r.querySelector('.v-amt')?.value||0):0),0);
    const cashStaff=[...view.querySelectorAll('#staffRows .summary-entry-row')].reduce((sum,r)=>sum+(r.querySelector('.row-mode')?.value==='Cash'?Number(r.querySelector('.p-amt')?.value||0):0),0);
    const expected=n('sOpen')+n('sCash')-cashExpenses-cashVendors-cashStaff-cashAdvances-cashOt;
    const diff=n('sPhysical')-expected,openDiff=n('sOpen')-systemOpening;
    view.querySelector('#netSale').textContent=money(net);view.querySelector('#expectedCash').textContent=money(expected);view.querySelector('#cashDiff').textContent=money(Math.abs(diff));
    const dc=view.querySelector('#differenceCard');dc.classList.toggle('negative',diff<0);dc.classList.toggle('positive',diff>0);
    view.querySelector('#cashStatus').innerHTML=diff===0?'<span class="ok">Cash matches expected</span>':`<span class="${diff<0?'bad':'warn'}">${diff<0?'Short':'Excess'} ${money(Math.abs(diff))}</span>`;
    view.querySelector('#openingVariance').innerHTML=openDiff===0?'<span class="ok">Matches previous closing</span>':`<span class="warn">${openDiff<0?'Opening short':'Opening excess'} ${money(Math.abs(openDiff))}</span>`;
    const salesReady=[n('sCash'),n('sUpi'),n('sSwGross'),n('sZoGross'),n('sOwn'),n('sDisc')].some(v=>v!==0)||!!existing;
    const salesStatus=view.querySelector('#closeSalesStatus');if(salesStatus){salesStatus.className=salesReady?'done':'pending';salesStatus.querySelector('b').textContent=salesReady?'✓':'○';}
    const expenseStatus=view.querySelector('#closeExpenseStatus');if(expenseStatus){expenseStatus.className='done';expenseStatus.querySelector('b').textContent='✓';}

  }

  const addRow=(container,type,data={})=>{
    const row=document.createElement('div');row.className='summary-entry-row '+type;
    const mode=v=>`<select class="row-mode"><option value="Cash" ${v!=='UPI'?'selected':''}>Cash</option><option value="UPI" ${v==='UPI'?'selected':''}>UPI</option></select>`;
    if(type==='expense')row.innerHTML=`<input class="row-name e-cat" placeholder="Category" value="${escapeHtml(data.category||'')}" ${data.fixed?'readonly':''}><input class="row-amount e-amt" type="number" inputmode="decimal" placeholder="₹0" value="${data.amount||''}">${mode(data.mode)}<button class="remove-row" type="button" aria-label="Remove">×</button>`;
    if(type==='vendor')row.innerHTML=`<select class="row-name v-name"><option value="">Select vendor</option>${(vendors||[]).map(v=>`<option value="${escapeHtml(v.name)}" ${v.name===(data.vendor_name||'')?'selected':''}>${escapeHtml(v.name)}</option>`).join('')}</select><input class="row-amount v-amt" type="number" inputmode="decimal" placeholder="₹0" value="${data.amount||''}">${mode(data.mode)}<button class="remove-row" type="button" aria-label="Remove">×</button>`;
    if(type==='staff')row.innerHTML=`<div class="staff-payment-grid"><select class="p-name"><option value="">Select staff</option>${(staff||[]).map(p=>`<option value="${p.id}" ${Number(p.id)===Number(data.staff_id)?'selected':''}>${escapeHtml(p.name)}${staff.filter(x=>x.name.trim().toLowerCase()===p.name.trim().toLowerCase()).length>1?' · Staff ID '+p.id:''}</option>`).join('')}</select><select class="p-type"><option ${data.payout_type==='Salary'?'selected':''}>Salary</option>${data.payout_type==='Advance'?'<option selected>Advance</option>':''}<option ${data.payout_type==='Reimbursement'?'selected':''}>Reimbursement</option><option ${data.payout_type==='Other'?'selected':''}>Other</option></select><input class="p-amt" type="number" inputmode="decimal" placeholder="₹ Amount" value="${data.amount||''}">${mode(data.mode)}</div><button class="remove-row" type="button" aria-label="Remove">×</button>`;
    row.querySelector('.remove-row').onclick=()=>{row.remove();calc();};
    if(type==='staff'&&data.payout_type==='Advance'){row.querySelectorAll('input,select,button').forEach(el=>el.disabled=true);row.title='Legacy advance preserved. Use Advances for new requests and payouts.';}
    row.querySelectorAll('input,select').forEach(el=>el.addEventListener('input',calc));
    container.appendChild(row);
  };

  const [ev,vv,sv]=await Promise.all([
    supabase.from('summary_expenses').select('*').eq('summary_id',existing?.id||'__none__'),
    supabase.from('summary_vendor_payouts').select('*').eq('summary_id',existing?.id||'__none__'),
    supabase.from('summary_staff_payouts').select('*').eq('summary_id',existing?.id||'__none__')
  ]);
  const fixedExpenseCategories=['Pigmy','Petrol','Utility','Maintenance','Other'];
  const savedExpenses=ev.data||[];
  fixedExpenseCategories.forEach(category=>{
    const found=savedExpenses.find(x=>String(x.category||'').toLowerCase()===category.toLowerCase() || (category==='Maintenance'&&String(x.category||'').toLowerCase()==='mainten'));
    addRow(view.querySelector('#expenseRows'),'expense',found?{...found,fixed:true}:{category,amount:0,mode:'Cash',fixed:true});
  });
  savedExpenses.filter(x=>!fixedExpenseCategories.some(category=>String(x.category||'').toLowerCase()===category.toLowerCase() || (category==='Maintenance'&&String(x.category||'').toLowerCase()==='mainten'))).forEach(x=>addRow(view.querySelector('#expenseRows'),'expense',x));
  (vv.data||[]).forEach(x=>addRow(view.querySelector('#vendorRows'),'vendor',x));
  (sv.data||[]).forEach(x=>addRow(view.querySelector('#staffRows'),'staff',x));

  view.querySelectorAll('#sOpen,#sCash,#sUpi,#sSwGross,#sSwPay,#sZoGross,#sZoPay,#sOwn,#sDisc,#sPhysical').forEach(el=>el.addEventListener('input',calc));
  view.querySelector('#sSwGross').addEventListener('input',e=>{view.querySelector('#sSwPay').value=(Number(e.target.value||0)*swRate).toFixed(2);calc();});
  view.querySelector('#sZoGross').addEventListener('input',e=>{view.querySelector('#sZoPay').value=(Number(e.target.value||0)*zoRate).toFixed(2);calc();});
  view.querySelector('#addExpense').textContent='＋ Add other expense';
  view.querySelector('#addExpense').onclick=()=>addRow(view.querySelector('#expenseRows'),'expense');
  view.querySelector('#addVendor').onclick=()=>addRow(view.querySelector('#vendorRows'),'vendor');
  view.querySelector('#addStaff').onclick=()=>addRow(view.querySelector('#staffRows'),'staff');

  let counted=0;
  const calcCounter=()=>{counted=0;view.querySelectorAll('.denom-count').forEach(input=>{const subtotal=Number(input.dataset.value)*Math.max(0,Number(input.value||0));counted+=subtotal;input.closest('label').querySelector('.denom-total').textContent=money(subtotal);});view.querySelector('#countedCash').textContent=money(counted);view.querySelector('#sPhysical').value=counted;calc();};
  view.querySelectorAll('.denom-count').forEach(i=>i.addEventListener('input',calcCounter));
  const useCountedBtn=view.querySelector('#useCountedCash');if(useCountedBtn)useCountedBtn.hidden=true;

  view.querySelector('#summaryDate').onchange=e=>{const value=e.target.value;if(value&&value!==businessDate)renderDailySummary(view,supabase,profile,{date:value});};
  const todayBtn=view.querySelector('#summaryToday');if(todayBtn)todayBtn.onclick=()=>renderDailySummary(view,supabase,profile);
  const nextHint=view.querySelector('#nextDayOpening');
  const updateNextHint=()=>{if(!nextHint)return;const recorded=Number(nextHint.dataset.nextOpening),now=n('sPhysical');nextHint.textContent=recorded===now?'':`Next saved day (${nextHint.dataset.nextDate}) recorded an opening of ${money(recorded)}. After saving, open ${nextHint.dataset.nextDate} and save it again so its opening uses this day's closing (${money(now)}).`;nextHint.hidden=recorded===now;};
  view.querySelector('#sPhysical').addEventListener('input',updateNextHint);updateNextHint();

  const disabled=!!existing?.is_closed;
  let reopenDeadline=null,canReopen=false;
  if(disabled){
    const {data:deadline}=await supabase.rpc('get_daily_summary_reopen_deadline',{p_summary_id:existing.id});
    reopenDeadline=deadline?new Date(deadline):null;
    canReopen=isOwner||(reopenDeadline&&new Date()<reopenDeadline);
    view.querySelectorAll('input,select,button').forEach(el=>el.disabled=true);
    const shareBtn=view.querySelector('#whatsappSummary');if(shareBtn)shareBtn.disabled=false;
    const actionBar=view.querySelector('.summary-actions');
    if(actionBar){
      const b=document.createElement('button');b.id='reopenSummary';b.className='primary';b.type='button';
      b.textContent=canReopen?'Reopen Day':'Admin required to reopen';b.disabled=!canReopen;actionBar.appendChild(b);
      ['#summaryDate','#summaryToday'].forEach(sel=>{const el=view.querySelector(sel);if(el)el.disabled=false;});
      if(canReopen)b.onclick=async()=>{b.disabled=true;const {error}=await supabase.rpc('reopen_daily_summary',{p_summary_id:existing.id,p_user_id:profile.id});if(error){const msg=view.querySelector('#summaryMessage');msg.textContent=error.message;msg.hidden=false;b.disabled=false;return;}await rerender();};
    }
  }
  calc();

  const collect=()=>{
    const expenses=[...view.querySelectorAll('#expenseRows .summary-entry-row')].map(r=>({category:r.querySelector('.e-cat').value.trim(),amount:Number(r.querySelector('.e-amt').value||0),mode:r.querySelector('.row-mode').value})).filter(x=>x.category&&x.amount>0);
    const vendorPayouts=[...view.querySelectorAll('#vendorRows .summary-entry-row')].map(r=>({vendor_name:r.querySelector('.v-name').value,amount:Number(r.querySelector('.v-amt').value||0),mode:r.querySelector('.row-mode').value})).filter(x=>x.vendor_name&&x.amount>0);
    const staffPayouts=[...view.querySelectorAll('#staffRows .summary-entry-row')].map(r=>(()=>{const sel=r.querySelector('.p-name'),staffId=Number(sel.value),person=staff.find(x=>Number(x.id)===staffId);return {staff_id:staffId||null,staff_name:person?.name||'',payout_type:r.querySelector('.p-type').value,amount:Number(r.querySelector('.p-amt').value||0),mode:r.querySelector('.row-mode').value};})()).filter(x=>x.staff_id&&x.staff_name&&x.amount>0);
    return {expenses,vendorPayouts,staffPayouts};
  };
  const save=async()=>{
    const msg=view.querySelector('#summaryMessage'),btn=view.querySelector('#saveSummary');msg.hidden=true;btn.disabled=true;btn.textContent='Saving…';
    try{
      const {expenses,vendorPayouts,staffPayouts}=collect();
      const id=existing?.id||`SUM-${outletId}-${businessDate}`;
      const args={p_summary_id:id,p_outlet_id:outletId,p_business_date:businessDate,p_user_id:profile.id,p_user_name:profile.name,p_role:profile.access_class==='ADMIN'?'Admin':profile.role,p_cash_sale:n('sCash'),p_upi_sale:n('sUpi'),p_swiggy_gross:n('sSwGross'),p_swiggy_payout:n('sSwPay'),p_zomato_gross:n('sZoGross'),p_zomato_payout:n('sZoPay'),p_own_digital:n('sOwn'),p_discount:n('sDisc'),p_opening_cash_system:systemOpening,p_opening_cash_actual:n('sOpen'),p_physical_cash:n('sPhysical'),p_expenses:expenses,p_vendor_payouts:vendorPayouts,p_staff_payouts:staffPayouts};
      const {error}=await supabase.rpc('save_daily_summary',args);if(error)throw error;
      await rerender();view.querySelector('#whatsappSummary')?.click();return true;
    }catch(e){msg.textContent=e.message||'Could not save summary.';msg.hidden=false;return false;}finally{if(btn.isConnected){btn.disabled=false;btn.textContent='Save summary';}}
  };
  const saveWithoutRender=async()=>{try{const {expenses,vendorPayouts,staffPayouts}=collect();const id=existing?.id||`SUM-${outletId}-${businessDate}`;const args={p_summary_id:id,p_outlet_id:outletId,p_business_date:businessDate,p_user_id:profile.id,p_user_name:profile.name,p_role:profile.access_class==='ADMIN'?'Admin':profile.role,p_cash_sale:n('sCash'),p_upi_sale:n('sUpi'),p_swiggy_gross:n('sSwGross'),p_swiggy_payout:n('sSwPay'),p_zomato_gross:n('sZoGross'),p_zomato_payout:n('sZoPay'),p_own_digital:n('sOwn'),p_discount:n('sDisc'),p_opening_cash_system:systemOpening,p_opening_cash_actual:n('sOpen'),p_physical_cash:n('sPhysical'),p_expenses:expenses,p_vendor_payouts:vendorPayouts,p_staff_payouts:staffPayouts};const {error}=await supabase.rpc('save_daily_summary',args);if(error)throw error;return true;}catch(e){const msg=view.querySelector('#summaryMessage');msg.textContent=e.message||'Could not save summary.';msg.hidden=false;return false;}};
  const whatsappSummary=()=>{
    calc();
    const {expenses,vendorPayouts,staffPayouts}=collect();
    const fmt=v=>'₹'+Math.round(Number(v||0)).toLocaleString('en-IN');
    const displayDate=new Date(businessDate+'T12:00:00').toLocaleDateString('en-GB',{day:'2-digit',month:'short',year:'numeric'});
    const expected=Number(view.querySelector('#expectedCash').textContent.replace(/[^0-9.-]/g,'')||0);
    const physical=n('sPhysical'),cashDiff=physical-expected;
    const expenseTotal=expenses.reduce((a,x)=>a+Number(x.amount||0),0);
    const vendorTotal=vendorPayouts.reduce((a,x)=>a+Number(x.amount||0),0);
    const staffTotal=staffPayouts.reduce((a,x)=>a+Number(x.amount||0),0);
    const cashOut=[...expenses,...vendorPayouts,...staffPayouts].filter(x=>x.mode==='Cash').reduce((a,x)=>a+Number(x.amount||0),cashAdvances+cashOt);
    const lines=['*DAILY SUMMARY — '+outlet.name.toUpperCase()+'*',displayDate,'Saved by '+profile.name,'','*SALES*','Cash — '+fmt(n('sCash')),'UPI — '+fmt(n('sUpi'))];
    if(n('sSwGross')||n('sSwPay'))lines.push('Swiggy — '+fmt(n('sSwGross'))+' · Payout '+fmt(n('sSwPay')));
    if(n('sZoGross')||n('sZoPay'))lines.push('Zomato — '+fmt(n('sZoGross'))+' · Payout '+fmt(n('sZoPay')));
    if(n('sOwn'))lines.push('Own Digital — '+fmt(n('sOwn')));
    if(n('sDisc'))lines.push('Discount — '+fmt(n('sDisc')));
    lines.push('','*NET SALE — '+fmt(n('sCash')+n('sUpi')+n('sSwPay')+n('sZoPay')+n('sOwn')-n('sDisc'))+'*','','*EXPENSES*');
    if(expenses.length){lines.push(...expenses.map(x=>x.category+' — '+fmt(x.amount)+' · '+x.mode),'*Total Expenses — '+fmt(expenseTotal)+'*');}else lines.push('None');
    lines.push('','*VENDOR PAYMENTS*');
    if(vendorPayouts.length){lines.push(...vendorPayouts.map(x=>x.vendor_name+' — '+fmt(x.amount)+' · '+x.mode),'*Total Vendor Payments — '+fmt(vendorTotal)+'*');}else lines.push('None');
    if(staffPayouts.length)lines.push('','*STAFF PAYMENTS*',...staffPayouts.map(x=>x.staff_name+' — '+x.payout_type+' · '+fmt(x.amount)+' · '+x.mode),'*Total Staff Payments — '+fmt(staffTotal)+'*');
    if((paidOt||[]).length)lines.push('','*DAILY OVERTIME*',...paidOt.map(x=>x.staff_name+' — '+fmt(x.amount)+' · '+x.mode));
    if(paidAdvances.length)lines.push('','*PAID STAFF ADVANCES*',...paidAdvances.map(x=>advanceName(x.staff_id)+' — '+fmt(x.amount)+' · '+x.mode));
    lines.push('','*CASH POSITION*','Opening Cash — '+fmt(systemOpening),'Cash Sales — '+fmt(n('sCash')),'Cash Out — '+fmt(cashOut),'Expected Cash — '+fmt(expected),'Physical Cash — '+fmt(physical),'',cashDiff<0?'🔴 *SHORT — '+fmt(Math.abs(cashDiff))+'*':cashDiff>0?'🟠 *EXCESS — '+fmt(cashDiff)+'*':'🟢 *MATCHED*','','_CafeTracker · '+displayDate+'_');
    const text=lines.join('\n');
    const preview=view.querySelector('#whatsappPreview'),box=view.querySelector('#whatsappText');
    box.value=text;preview.hidden=false;box.style.height='auto';box.style.height=Math.min(box.scrollHeight,520)+'px';
    preview.scrollIntoView({behavior:'smooth',block:'center'});
  };
  view.querySelector('#whatsappSummary').onclick=whatsappSummary;
  view.querySelector('#copyWhatsappSummary').onclick=async()=>{
    const box=view.querySelector('#whatsappText'),status=view.querySelector('#copyStatus');
    try{
      if(navigator.clipboard&&window.isSecureContext)await navigator.clipboard.writeText(box.value);
      else{box.focus();box.select();document.execCommand('copy');box.setSelectionRange(0,0);}
      status.textContent='Copied to clipboard';status.className='summary-inline-status ok';status.hidden=false;
      setTimeout(()=>{if(status.isConnected)status.hidden=true;},2200);
    }catch(e){status.textContent='Could not copy. Press and hold the message to copy it.';status.className='summary-inline-status bad';status.hidden=false;}
  };
  view.querySelector('#saveSummary').onclick=save;
}

function staffWelcomeMessage(name) {
  return [
    '*Welcome to CafeTracker*',
    '',
    'Hi '+name+', welcome on board! 👋',
    '',
    'Open CafeTracker, select your café and your name, then tap Complete setup.',
    '',
    'Complete your onboarding details, upload the requested documents, and create your own private PIN.',
    '',
    'Welcome to the team!'
  ].join('\n');
}
async function copyStaffWelcomeMessage(name, button) {
  const message=staffWelcomeMessage(name);
  try{await navigator.clipboard.writeText(message);const old=button.textContent;button.textContent='Copied ✓';setTimeout(()=>button.textContent=old,1600);}
  catch{window.prompt('Copy this message:',message);}
}
function openStaffWelcomeWhatsApp(name) {
  window.open('https://wa.me/?text='+encodeURIComponent(staffWelcomeMessage(name)),'_blank','noopener,noreferrer');
}

function accessDomainFields(access,prefix){
  return APP_DOMAINS.map(([id,label,description])=>`<label class="access-domain"><span class="access-domain-icon">${icon(id,20)}</span><span><strong>${escapeHtml(label)}</strong><small>${escapeHtml(description)}</small></span><input type="checkbox" data-access-prefix="${prefix}" data-access-domain="${id}" ${access[id]?'checked':''}></label>`).join('');
}
function readAccessDomains(view,prefix){
  return Object.fromEntries([...view.querySelectorAll(`[data-access-prefix="${prefix}"]`)].map(input=>[input.dataset.accessDomain,input.checked]));
}
async function renderPeople(view, supabase, profile) {
  if (profile.access_class !== 'ADMIN') {
    view.innerHTML = '<span class="eyebrow">People</span><h2>Admin access required</h2>';
    return;
  }

  const loadData = async () => {
    const [{ data: outlets, error: outletError }, { data: staffRows, error: staffError }, { data: adminRows, error: adminError },avatarRows] = await Promise.all([
      supabase.from('outlets').select('id,name').order('id'),
      supabase.from('staff').select('id,name,outlet_id,basic_salary,joining_date,active,employment_status,status_effective_from,status_note,notes,users:users!staff_id(id,role,pin_set_at,permissions,deleted_at,show_on_login)').order('name'),
      supabase.from('users').select('id,name,active,is_super_user,access_class,deleted_at,show_on_login').eq('access_class','ADMIN').order('name'),
      loadStaffAvatars(supabase)
    ]);
    if(outletError)throw outletError;if(staffError)throw staffError;if(adminError)throw adminError;
    return { outlets: allowedAdminOutlets(profile,outlets), staffRows: staffRows || [], adminRows: adminRows || [],avatarRows };
  };

  let outlets,staffRows,adminRows,avatarRows;
  try { ({outlets,staffRows,adminRows,avatarRows}=await loadData()); }
  catch(error){
    view.innerHTML='<span class="eyebrow">People</span><h2>Unable to load People</h2><p class="form-error" role="alert">'+escapeHtml(error.message||'Please check your connection and try again.')+'</p><button type="button" id="retryPeople" class="primary">Try again</button>';
    view.querySelector('#retryPeople').onclick=()=>{view.innerHTML='<div class="loading">Loading…</div>';return renderPeople(view,supabase,profile);};
    return;
  }

  view.innerHTML = `
    <div class="section-heading"><div><span class="eyebrow">People</span><h2>Staff & Users</h2></div><span class="soft-badge" id="staffCount"></span></div>
    <div class="people-tabs three"><button type="button" class="active" data-people-tab="staff">Staff</button><button type="button" data-people-tab="admins">Admins</button><button type="button" data-people-tab="add">Add staff</button></div>
    <div id="peopleAdd" class="subsection" hidden>
      <div class="section-heading"><h3>Add staff member</h3><span class="hint">Employee completes onboarding, then creates a private PIN</span></div>
      <div class="form-grid">
        <label>Display name<input id="staffName" placeholder="Name used in CafeTracker"></label>
        <label>Outlet<select id="staffOutlet">${outlets.map(o => `<option value="${o.id}">${escapeHtml(o.name)}</option>`).join('')}</select></label>
        <label>Role<select id="staffRole"><option>Staff</option><option>Manager</option><option>Ops Manager</option></select></label>
        <label>Joining date<input id="staffJoining" type="date" value="${new Date().toISOString().slice(0,10)}"></label>
        <label>Agreed basic salary<input id="staffSalary" type="number" min="0" step="0.01" placeholder="0.00"></label>
      </div>
      <div class="access-domain-list" id="newStaffAccess">${accessDomainFields(roleModuleAccess('Staff'),'new')}</div>
      <button id="addStaffBtn" class="primary">Add staff member</button><div id="staffFormMsg"></div>
    </div>
    <div id="peopleAdmins" class="subsection" hidden>
      <div class="section-heading"><div><h3>Administrators</h3><span class="hint">Admin accounts are separate from employee records</span></div>${profile.is_super_user?'<button type="button" id="showAddAdmin" class="primary">Add Admin</button>':''}</div>
      ${profile.is_super_user?`<div id="addAdminPanel" class="card admin-add-panel" hidden><div class="section-heading"><h3>Add administrator</h3><button type="button" id="cancelAddAdmin" class="ghost">Cancel</button></div><div class="form-grid"><label>Name<input id="adminName" placeholder="Administrator name"></label><label>Home café<select id="adminOutlet">${outlets.map(o=>`<option value="${o.id}">${escapeHtml(o.name)}</option>`).join('')}</select></label></div><p class="hint">New admins start with access to their chosen home café only. Initial Admin PIN: 123456. The Admin can use it for first sign-in; later PIN changes do not restore this default.</p><div id="adminFormMsg"></div><button type="button" id="addAdminBtn" class="primary">Create Admin</button></div>`:''}
      <div id="adminMessage" class="purchase-message" role="status" hidden></div><div class="admin-list" id="adminList"></div>
    </div>
    <div id="peopleActionMsg" role="status"></div>
    <div id="peopleStaff" class="subsection"><div class="section-heading"><h3>Staff records</h3><span class="hint">Select a person to manage their employment and access</span></div><div id="staffList"></div></div>
  `;

  const deleteAccount=async(userId)=>{
    try{
      const result=await deleteUserDialog(supabase,userId);if(!result)return;
      ({outlets,staffRows,adminRows,avatarRows}=await loadData());renderList();renderAdmins();
      view.querySelector('#peopleActionMsg').innerHTML='<div class="notice">Account deleted. Attendance, payroll, advances and transaction history are retained.'+(result.cleanup_pending?'<p class="form-error">Some personal files could not be deleted. Open Archived and use Finish deletion cleanup.</p>':'')+(result.auth_retained?'<p class="hint">The detached secure identity is retained to protect historical uploads; application login remains disabled.</p>':'')+'</div>';
    }catch(error){view.querySelector('#peopleActionMsg').innerHTML='<p class="form-error">'+escapeHtml(error.message)+'</p>';}
  };

  const bindLoginVisibility=(input,user,message)=>{
    input.checked=user.show_on_login!==false;
    input.onchange=async()=>{
      const previous=user.show_on_login!==false,next=input.checked;input.disabled=true;message.textContent='Saving login visibility…';
      try{const {error}=await supabase.rpc('admin_set_login_visibility',{p_user_id:user.id,p_visible:next});if(error)throw error;user.show_on_login=next;message.textContent='Login visibility saved.';message.className='hint';}
      catch(error){input.checked=previous;message.textContent=error.message||'Unable to save login visibility.';message.className='form-error';}
      finally{input.disabled=false;}
    };
  };
  const renderAdmins=()=>{
    const list=view.querySelector('#adminList');if(!list)return;const message=view.querySelector('#adminMessage');const showAdminMessage=(text,type='error')=>{message.textContent=text;message.className='purchase-message '+(type==='success'?'success':'error');message.hidden=false;if(type==='success')setTimeout(()=>{if(message.isConnected)message.hidden=true;},2200);};
    list.innerHTML=adminRows.map(a=>`<div class="admin-row admin-manage-row"><div class="admin-identity"><strong>${escapeHtml(a.name)}</strong>${a.is_super_user?'<span class="soft-badge">Super User</span>':''}<span class="${a.active?'status-ok':'status-warn'}">${a.deleted_at?'Archived':a.active?'Active':'Inactive'}</span></div>${profile.is_super_user&&!a.is_super_user&&!a.deleted_at?`<div class="admin-controls"><label>New PIN<input type="password" inputmode="numeric" autocomplete="new-password" maxlength="8" class="admin-new-pin" data-id="${a.id}" placeholder="4–8 digits"></label><button type="button" class="secondary admin-pin-update" data-id="${a.id}">Update PIN</button><button type="button" class="ghost admin-active-toggle" data-id="${a.id}" data-active="${a.active}">${a.active?'Deactivate':'Reactivate'}</button></div>`:''}</div>`).join('');
    adminRows.forEach((a,index)=>{if(profile.is_super_user&&!a.is_super_user&&a.id!==profile.id){const btn=document.createElement('button');btn.type='button';btn.className='danger admin-delete-user';btn.textContent=a.deleted_at?'Finish deletion cleanup':'Delete user';btn.onclick=()=>deleteAccount(a.id);list.children[index].append(btn);}});
    adminRows.forEach((a,index)=>{if(!a.deleted_at){const section=document.createElement('div');section.innerHTML='<h4>Access</h4><label class="onboard-confirm"><input type="checkbox" class="admin-login-visible"> Show in login dropdown</label><p class="hint">Saves immediately. Inactive accounts stay hidden.</p><div role="status"></div>';list.children[index].append(section);const input=section.querySelector('input');bindLoginVisibility(input,a,section.querySelector('[role="status"]'));input.disabled=!profile.is_super_user;}});
    if(profile.is_super_user)void mountAdminOutletDrafts({supabase,list,adminRows,outlets}).catch(error=>showAdminMessage(error.message||'Unable to load café access.'));
    list.querySelectorAll('.admin-pin-update').forEach(btn=>btn.onclick=async()=>{const id=btn.dataset.id,input=list.querySelector('.admin-new-pin[data-id="'+id+'"]'),pin=input?.value||'';if(!/^\d{4,8}$/.test(pin))return showAdminMessage('Enter a 4–8 digit numeric PIN.');btn.disabled=true;btn.textContent='Updating…';const {data,error}=await supabase.functions.invoke('chaitracker-admin-pin',{body:{target_user_id:id,new_pin:pin}});if(error||!data?.ok){showAdminMessage(data?.error||error?.message||'Unable to update PIN.');btn.disabled=false;btn.textContent='Update PIN';return;}input.value='';btn.disabled=false;btn.textContent='Updated';showAdminMessage('Admin PIN updated.','success');setTimeout(()=>btn.textContent='Update PIN',1200);});
    list.querySelectorAll('.admin-active-toggle').forEach(btn=>btn.onclick=async()=>{const id=btn.dataset.id,next=btn.dataset.active!=='true';if(!confirm((next?'Reactivate':'Deactivate')+' this Admin account?'))return;btn.disabled=true;const {error}=await supabase.rpc('superuser_set_admin_active',{p_user_id:id,p_active:next});if(error){showAdminMessage(error.message);btn.disabled=false;return;}({outlets,staffRows,adminRows,avatarRows}=await loadData());renderAdmins();});
  };
  renderAdmins();
  view.querySelector('#staffRole').onchange=()=>{const defaults=roleModuleAccess(view.querySelector('#staffRole').value);view.querySelectorAll('[data-access-prefix="new"]').forEach(input=>input.checked=defaults[input.dataset.accessDomain]);};

  let peopleOutlet = profile.access_class==='ADMIN' ? (profile.context_outlet_id?String(profile.context_outlet_id):'all') : (profile.outlet_id ? String(profile.outlet_id) : 'all');
  let peopleStatus = 'ALL';
  let peopleSearch = '';
  let inactiveExpanded = false;

  const staffStatus = s => (Array.isArray(s.users)?s.users[0]:s.users)?.deleted_at?'DELETED':s.employment_status || (s.active ? 'ACTIVE' : 'INACTIVE');
  const statusText = status => ({ACTIVE:'Active',VACATION:'Vacation',LEAVE:'On leave',INACTIVE:'Inactive',LEFT:'Left',DELETED:'Archived'}[status] || status);

  const renderList = () => {
    const outletMap = new Map(outlets.map(o => [Number(o.id), o.name]));
    const outletRows = peopleOutlet === 'all' ? staffRows : staffRows.filter(s => String(s.outlet_id) === peopleOutlet);
    const counts = outletRows.reduce((a,s)=>{const st=staffStatus(s);if(st!=='DELETED')a.ALL++;a[st]=(a[st]||0)+1;return a;},{ALL:0,ACTIVE:0,VACATION:0,LEAVE:0,INACTIVE:0,LEFT:0,DELETED:0});
    const q=peopleSearch.trim().toLowerCase();
    const visible=outletRows.filter(s=>(peopleStatus==='ALL'?staffStatus(s)!=='DELETED':staffStatus(s)===peopleStatus)&&(!q||s.name.toLowerCase().includes(q)));
    const isInactive=s=>['INACTIVE','LEFT'].includes(staffStatus(s))||s.active===false;
    const inactive=peopleStatus==='ALL'?visible.filter(isInactive):[];
    const current=peopleStatus==='ALL'?visible.filter(s=>!isInactive(s)):visible;
    const personRow=s=>{const u=Array.isArray(s.users)?s.users[0]:s.users,st=staffStatus(s);return `<button type="button" class="person-row manage-staff" data-id="${s.id}">${staffAvatar(s,avatarRows.get(Number(s.id)),'small')}<span class="person-main"><strong>${escapeHtml(s.name)}</strong><small>${escapeHtml(u?.role||'Staff')} · ${escapeHtml(outletMap.get(Number(s.outlet_id))||'—')}</small></span><span class="person-status status-${st.toLowerCase()}">${escapeHtml(statusText(st))}</span><span class="person-chevron">›</span></button>`};
    view.querySelector('#staffCount').textContent = `${counts.ACTIVE} active`;
    view.querySelector('#staffList').innerHTML = `
      <div class="people-tools">
        <label class="people-outlet-label">Outlet<select id="peopleOutlet"><option value="all">All cafés</option>${outlets.map(o=>`<option value="${o.id}" ${String(o.id)===peopleOutlet?'selected':''}>${escapeHtml(o.name)}</option>`).join('')}</select></label>
        <label class="people-search"><span>${icon('search',18)}</span><input id="peopleSearch" type="search" placeholder="Search staff by name…" value="${escapeHtml(peopleSearch)}"></label>
      </div>
      <div class="people-filter-row">
        ${[['ALL','All'],['ACTIVE','Active'],['VACATION','Vacation'],['LEAVE','Leave'],['INACTIVE','Inactive'],['LEFT','Left'],['DELETED','Archived']].map(([v,l])=>`<button type="button" class="people-filter ${peopleStatus===v?'active':''}" data-status="${v}">${l} <span>${counts[v]||0}</span></button>`).join('')}
      </div>
      ${current.length?`<div class="people-compact-list">${current.map(personRow).join('')}</div>`:visible.length?'':'<div class="notice">No staff match this view.</div>'}
      ${inactive.length?`<details class="people-inactive" id="inactiveStaff" ${inactiveExpanded||q?'open':''}><summary>Inactive staff <span class="soft-badge">${inactive.length}</span></summary><div class="people-compact-list">${inactive.map(personRow).join('')}</div></details>`:''}
      `;
    const inactiveSection=view.querySelector('#inactiveStaff');if(inactiveSection)inactiveSection.ontoggle=()=>{if(!q)inactiveExpanded=inactiveSection.open;};
    bindAvatarImages(view);
    const outlet=view.querySelector('#peopleOutlet'); if(outlet)outlet.onchange=e=>{peopleOutlet=e.target.value;peopleStatus='ALL';renderList();};
    const search=view.querySelector('#peopleSearch'); if(search){search.oninput=e=>{peopleSearch=e.target.value;const pos=e.target.selectionStart;renderList();const next=view.querySelector('#peopleSearch');next?.focus();try{next?.setSelectionRange(pos,pos)}catch{}};}
    view.querySelectorAll('.people-filter').forEach(btn=>btn.onclick=()=>{peopleStatus=btn.dataset.status;renderList();});
    view.querySelectorAll('.manage-staff').forEach(btn => btn.onclick = () => openEditor(Number(btn.dataset.id)));
  };

  const openStatusEditor=(staffId)=>{
    const s=staffRows.find(x=>Number(x.id)===staffId);if(!s)return;
    const current=s.employment_status||(s.active?'ACTIVE':'INACTIVE');
    view.querySelector('#staffList').innerHTML=`
      <div class="card staff-editor"><div class="section-heading"><div><span class="eyebrow">Employment status</span><h3>${escapeHtml(s.name)}</h3></div><button id="cancelStatus" class="ghost">Cancel</button></div>
      <div class="form-grid"><label>Status<select id="staffEmploymentStatus">${[['ACTIVE','Active'],['VACATION','Vacation'],['LEAVE','On leave'],['INACTIVE','Inactive'],['LEFT','Left employment']].map(([v,l])=>`<option value="${v}" ${v===current?'selected':''}>${l}</option>`).join('')}</select></label><label>Effective from<input id="staffStatusDate" type="date" value="${escapeHtml(s.status_effective_from||new Date().toISOString().slice(0,10))}"></label></div>
      <label>Note<textarea id="staffStatusNote" rows="3" placeholder="Optional note — e.g. annual vacation">${escapeHtml(s.status_note||'')}</textarea></label>
      <div class="notice subtle">Vacation and leave keep the employee account active. Inactive and Left disable login. Left also records the employment end date.</div>
      <div id="staffStatusMsg"></div><div class="action-row"><button id="saveStaffStatus" class="primary">Save status</button></div></div>`;
    view.querySelector('#cancelStatus').onclick=renderList;
    view.querySelector('#saveStaffStatus').onclick=async()=>{
      const btn=view.querySelector('#saveStaffStatus'),msg=view.querySelector('#staffStatusMsg');btn.disabled=true;btn.textContent='Saving…';
      const {error}=await supabase.rpc('owner_set_staff_status',{p_staff_id:staffId,p_status:view.querySelector('#staffEmploymentStatus').value,p_effective_from:view.querySelector('#staffStatusDate').value,p_note:view.querySelector('#staffStatusNote').value.trim()||null});
      if(error){msg.innerHTML='<p class="form-error">'+escapeHtml(error.message)+'</p>';btn.disabled=false;btn.textContent='Save status';return;}
      ({outlets,staffRows,adminRows,avatarRows}=await loadData());renderList();
    };
  };

  const openEditor = async (staffId) => {
    const s=staffRows.find(x=>Number(x.id)===staffId); if(!s)return;
    const u=Array.isArray(s.users)?s.users[0]:s.users;
    if(u?.deleted_at){
      view.querySelector('#staffList').innerHTML=`<div class="card"><button type="button" id="cancelEdit" class="secondary">Back</button><h3>${escapeHtml(s.name)} · Archived</h3>${onboardingDetailsHtml({deleted_at:u.deleted_at})}<p class="section-help">Employment settings are read-only. Administrators can still review attendance and settle salary, transfers and advance/EMI balances.</p><div class="action-row"><button type="button" data-archive-module="attendance" class="secondary">Open Attendance</button><button type="button" data-archive-module="salary" class="secondary">Open Salary / final settlement</button>${profile.is_super_user?'<button type="button" id="deleteUser" class="danger">Finish deletion cleanup</button>':''}</div></div>`;
      view.querySelector('#cancelEdit').onclick=renderList;
      view.querySelectorAll('[data-archive-module]').forEach(btn=>btn.onclick=()=>view.dispatchEvent(new CustomEvent('app:navigate',{bubbles:true,detail:{module:btn.dataset.archiveModule,staffId}})));
      const cleanup=view.querySelector('#deleteUser');if(cleanup)cleanup.onclick=()=>deleteAccount(u.id);return;
    }
    const perms=u?.permissions||{},access=effectiveModuleAccess(u||{role:'Staff'});
    const outletName=outlets.find(o=>Number(o.id)===Number(s.outlet_id))?.name||'—', currentStatus=s.employment_status||(s.active?'ACTIVE':'INACTIVE');
    const {data:statusHistory}=await supabase.rpc('get_staff_status_history',{p_staff_id:staffId});
    const {data:shiftSettings,error:shiftError}=await supabase.rpc('get_staff_shift_settings',{p_staff_id:staffId});
    const {data:documentMeta}=await supabase.rpc('get_employee_document_metadata',{p_staff_id:staffId});
    const {data:onboarding,error:onboardingError}=await supabase.rpc('get_employee_profile_data',{p_staff_id:staffId});
    view.querySelector('#staffList').innerHTML=`
      <div class="staff-profile-shell">
        <div class="staff-profile-head"><button id="cancelEdit" class="profile-back" type="button">‹</button><button id="editStaffPhoto" class="avatar-edit-button" type="button" aria-label="Change profile picture">${staffAvatar(s,avatarRows.get(Number(s.id)),'large')}<span class="avatar-camera">${icon('camera',13)}</span></button><div class="staff-profile-identity"><span class="eyebrow">Employee profile</span><h3>${escapeHtml(s.name)}</h3><p>${escapeHtml(u?.role||'Staff')} · ${escapeHtml(outletName)}</p></div><span class="person-status status-${currentStatus.toLowerCase()}">${escapeHtml(statusText(currentStatus))}</span></div>
        <div class="profile-tabs"><button class="active" data-profile-tab="profile">Profile</button><button data-profile-tab="attendance">Attendance</button><button data-profile-tab="salary">Salary</button><button data-profile-tab="employment">Employment</button><button data-profile-tab="access">Access</button><button data-profile-tab="documents">Documents</button></div>
        <div class="card staff-editor profile-panel" data-profile-panel="profile">
        <div class="section-heading"><div><span class="eyebrow">Profile</span><h3>Employee details</h3></div></div>
        <div class="form-grid">
          <label>Display name<input id="editName" value="${escapeHtml(s.name)}"></label>
          <label>Outlet<select id="editOutlet">${outlets.map(o=>`<option value="${o.id}" ${Number(o.id)===Number(s.outlet_id)?'selected':''}>${escapeHtml(o.name)}</option>`).join('')}</select></label>
          <label>Joining date<input id="editJoining" type="date" value="${escapeHtml(s.joining_date||'')}"></label>
        </div>
        <label>Notes<textarea id="editNotes" rows="3" placeholder="Optional employment notes">${escapeHtml(s.notes||'')}</textarea></label><div id="onboardingDetails">${onboardingError?'<p class="form-error">'+escapeHtml(onboardingError.message)+'</p>':onboardingDetailsHtml(onboarding||{})}</div></div>
        <div class="card staff-editor profile-panel" data-profile-panel="access" hidden><div class="section-heading"><div><span class="eyebrow">Access</span><h3>Access control</h3></div><span id="accessSelectedCount" class="soft-badge"></span></div>
        <div class="form-grid"><label>Role<select id="editRole">${['Staff','Manager','Ops Manager'].map(r=>`<option ${r===(u?.role||'Staff')?'selected':''}>${r}</option>`).join('')}</select></label></div>
        <label class="onboard-confirm"><input type="checkbox" id="editLoginVisible" ${u?.show_on_login!==false?'checked':''} ${u?'':'disabled'}> Show in login dropdown</label><p class="hint">Saves immediately. Hiding a name does not deactivate the account. Inactive accounts stay hidden.</p><div id="loginVisibilityMsg" role="status"></div>
        <div class="access-domain-list" id="editStaffAccess">${accessDomainFields(access,'edit')}</div>
        <button type="button" id="resetRoleAccess" class="secondary">Reset to role defaults</button>
        <div class="access-reset-section"><h4>Account resets</h4><p class="section-help">PIN reset keeps personal details and documents. Profile reset clears all onboarding details, ID information and uploaded files. The staff member then completes a fresh setup. Employment settings, attendance and payment history are retained.</p><div class="action-row"><button type="button" id="resetPin" class="secondary">Reset PIN</button><button type="button" id="resetProfile" class="danger">Reset profile</button></div><div id="resetAccessMsg" role="status"></div></div></div>
        <div class="card staff-editor profile-panel" data-profile-panel="employment" hidden><div class="section-heading"><div><span class="eyebrow">Employment</span><h3>Status</h3></div></div><div class="form-grid"><label>Employment status<select id="editEmploymentStatus">${[['ACTIVE','Active'],['VACATION','Vacation'],['LEAVE','On leave'],['INACTIVE','Inactive'],['LEFT','Left employment']].map(([v,l])=>`<option value="${v}" ${v===(s.employment_status||(s.active?'ACTIVE':'INACTIVE'))?'selected':''}>${l}</option>`).join('')}</select></label><label>Status effective from<input id="editStatusDate" type="date" value="${escapeHtml(s.status_effective_from||'')}"></label></div><label>Status note<textarea id="editStatusNote" rows="2" placeholder="Optional — e.g. annual vacation">${escapeHtml(s.status_note||'')}</textarea></label>
        <div class="employment-history"><h4>Status history</h4>${(Array.isArray(statusHistory)?statusHistory:[]).map(h=>`<div><strong>${escapeHtml(statusText(h.status))}</strong><span>${escapeHtml(h.effective_from||'')}${h.note?' · '+escapeHtml(h.note):''}</span></div>`).join('')||'<p class="section-help">No status history recorded.</p>'}</div></div>
        <div class="card profile-panel" data-profile-panel="attendance" hidden><span class="eyebrow">Attendance</span><h3>Attendance history</h3><p class="section-help">Use the Attendance workspace for the full calendar, corrections and daily status.</p><button type="button" class="secondary profile-open-module" data-module="attendance">Open Attendance</button></div>
        <div class="card profile-panel" data-profile-panel="salary" hidden><span class="eyebrow">Salary</span><h3>Payroll</h3><div class="form-grid"><label>Basic salary ₹<input id="editSalary" type="number" min="0.01" step="0.01" value="${Number(s.basic_salary||0)}"></label></div><button type="button" class="secondary profile-open-module" data-module="salary">Open Salary</button></div>
        <div class="card profile-panel" data-profile-panel="documents" hidden><span class="eyebrow">Documents</span><h3>Employee documents</h3><div class="document-meta"><div><span>Onboarding</span><strong>${escapeHtml(documentMeta?.onboarding_status||'invited')}</strong></div><div><span>Identity type</span><strong>${escapeHtml(documentMeta?.identity_type||'—')}</strong></div><div><span>Identity document</span><strong>${documentMeta?.identity_document_on_file?'On file':'Not uploaded'}</strong></div><div><span>Profile photo</span><strong id="profilePhotoOnFile">${documentMeta?.profile_photo_on_file?'On file':'Not uploaded'}</strong></div></div><p class="section-help">Files remain private. This profile shows document status without exposing identity numbers.</p></div>
        <div id="editMsg"></div><div class="profile-actions"><button id="saveStaff" class="primary">Save changes</button>${profile.is_super_user&&u?.id!==profile.id?'<button type="button" id="deleteUser" class="danger">Delete user</button>':''}</div>
      </div>`;
    view.querySelector('#cancelEdit').onclick=renderList;
    const employment=view.querySelector('[data-profile-panel="employment"]');
    const shiftHistory=Array.isArray(shiftSettings?.history)?shiftSettings.history:[];
    const shiftDate=shiftSettings?.business_date||'';
    employment.insertAdjacentHTML('beforeend',`<div class="employment-history"><h4>Regular shift</h4><p class="section-help">Current shift: ${escapeHtml(shiftSettings?.effective_start||'Unavailable')}. Daily shift overrides take priority. Changes apply from the selected date. Today’s recorded attendance is recalculated; a shift explicitly corrected for one date takes priority. Earlier dates stay unchanged.</p><div class="form-grid"><label>Shift starts at<input id="editShiftStart" type="time" value="${escapeHtml((shiftSettings?.effective_start||'').slice(0,5))}"></label><label>Effective from<input id="editShiftDate" type="date" min="${escapeHtml(shiftDate)}" value="${escapeHtml(shiftDate)}"></label></div><label class="onboard-confirm"><input id="editShiftDefault" type="checkbox"> Use café and role default</label><button type="button" id="saveShift" class="secondary" ${shiftError?'disabled':''}>Save shift</button><p id="shiftMessage" role="status">${shiftError?escapeHtml(shiftError.message):''}</p><h4>Shift history</h4>${shiftHistory.map(h=>`<div><strong>${escapeHtml(h.start_time||'Café and role default')}</strong><span>From ${escapeHtml(h.effective_from)}</span></div>`).join('')||'<p class="section-help">No regular shift changes recorded.</p>'}</div>`);
    view.querySelector('#editShiftDefault').onchange=event=>{view.querySelector('#editShiftStart').disabled=event.target.checked;};
    view.querySelector('#saveShift').onclick=async()=>{
      const button=view.querySelector('#saveShift'),message=view.querySelector('#shiftMessage');
      const start=view.querySelector('#editShiftDefault').checked?null:view.querySelector('#editShiftStart').value;
      const date=view.querySelector('#editShiftDate').value;
      if(start===''||!date){message.textContent='Choose a shift start and effective date.';return;}
      button.disabled=true;
      try{const {error}=await supabase.rpc('admin_save_staff_shift',{p_staff_id:staffId,p_start_time:start,p_effective_from:date});if(error)throw error;message.textContent='Shift saved. Today’s attendance has been recalculated where applicable. Reopen this profile to see the updated shift history.';button.disabled=false;}catch(error){message.textContent=error.message||'Unable to save shift.';button.disabled=false;}
    };
    bindProfileDocuments(view.querySelector('#onboardingDetails'),supabase,onboarding||{});
    if(u)bindLoginVisibility(view.querySelector('#editLoginVisible'),u,view.querySelector('#loginVisibilityMsg'));
    const deleteButton=view.querySelector('#deleteUser');if(deleteButton)deleteButton.onclick=()=>deleteAccount(u.id);
    const updateAccessCount=()=>{view.querySelector('#accessSelectedCount').textContent=Object.values(readAccessDomains(view,'edit')).filter(Boolean).length+' / '+APP_DOMAINS.length+' modules';};
    const resetAccess=()=>{const defaults=roleModuleAccess(view.querySelector('#editRole').value);view.querySelectorAll('[data-access-prefix="edit"]').forEach(input=>input.checked=defaults[input.dataset.accessDomain]);updateAccessCount();};
    view.querySelector('#resetRoleAccess').onclick=resetAccess;view.querySelector('#editRole').onchange=resetAccess;
    view.querySelectorAll('[data-access-prefix="edit"]').forEach(input=>input.onchange=updateAccessCount);updateAccessCount();

    bindAvatarImages(view);
    view.querySelector('#editStaffPhoto').onclick=async()=>{try{if(await editProfilePhoto(supabase,s)){avatarRows=await loadStaffAvatars(supabase);view.querySelector('#profilePhotoOnFile').textContent='On file';}}catch(error){view.querySelector('#editMsg').innerHTML='<p class="form-error">'+escapeHtml(error.message)+'</p>';}};
    view.querySelectorAll('[data-profile-tab]').forEach(tab=>tab.onclick=()=>{view.querySelectorAll('[data-profile-tab]').forEach(x=>x.classList.toggle('active',x===tab));view.querySelectorAll('[data-profile-panel]').forEach(p=>p.hidden=p.dataset.profilePanel!==tab.dataset.profileTab);view.querySelector('#saveStaff').textContent=tab.dataset.profileTab==='employment'?'Save employment status':'Save changes';});
    view.querySelectorAll('.profile-open-module').forEach(btn=>{btn.textContent=btn.dataset.module==='salary'?'Save & open Salary':'Save & open Attendance';btn.onclick=async()=>{if(JSON.stringify(readChanges())!==initialEditor&&!await saveProfile(false))return;view.dispatchEvent(new CustomEvent('app:navigate',{bubbles:true,detail:{module:btn.dataset.module,staffId}}));};});
    const expected={name:s.name,outlet_id:Number(s.outlet_id),basic_salary:Number(s.basic_salary),joining_date:s.joining_date,notes:s.notes??null,role:u?.role||'Staff',permissions:perms,employment_status:s.employment_status,status_effective_from:s.status_effective_from??null,status_note:s.status_note??null};
    const readChanges=()=>({name:view.querySelector('#editName').value.trim(),outlet_id:Number(view.querySelector('#editOutlet').value),role:view.querySelector('#editRole').value,basic_salary:Number(view.querySelector('#editSalary').value||0),joining_date:view.querySelector('#editJoining').value||null,permissions:{...perms,module_access:readAccessDomains(view,'edit')},notes:view.querySelector('#editNotes').value,employment_status:view.querySelector('#editEmploymentStatus').value,status_effective_from:view.querySelector('#editStatusDate').value||null,status_note:view.querySelector('#editStatusNote').value.trim()||null});
    const initialEditor=JSON.stringify(readChanges());
    const saveProfile=async(closeEditor=true)=>{
      const msg=view.querySelector('#editMsg'),btn=view.querySelector('#saveStaff');
      btn.disabled=true;btn.textContent='Saving…';
      try{
        const employmentOnly=!view.querySelector('[data-profile-panel="employment"]').hidden;
        const changes=readChanges();
        const {error}=employmentOnly?await supabase.rpc('owner_set_staff_status',{p_staff_id:staffId,p_status:changes.employment_status,p_effective_from:changes.status_effective_from,p_note:changes.status_note}):await supabase.rpc('owner_save_staff_profile',{p_staff_id:staffId,p_expected:expected,p_changes:changes});
        if(error)throw error;
        ({outlets,staffRows,adminRows,avatarRows}=await loadData());if(closeEditor)renderList();return true;
      }catch(err){msg.innerHTML='<p class="form-error">'+escapeHtml(err.message||'Unable to save changes.')+'</p>';return false;}
      finally{btn.disabled=false;btn.textContent='Save changes';}
    };
    view.querySelector('#saveStaff').onclick=()=>saveProfile();
    let resetting=false;
    const resetAccount=async(type)=>{
      if(resetting)return;
      const full=type==='PROFILE',msg=view.querySelector('#resetAccessMsg');
      const confirmation=full?`Reset ${s.name}'s profile? This clears personal details, emergency contact, ID information and all uploaded profile files, and resets their PIN. They must onboard again. Employment settings, attendance and payment history remain.`:`Reset ${s.name}'s PIN? Temporary PIN 1234 is valid for 24 hours. They must create a new private PIN. Their profile and documents remain.`;
      if(!confirm(confirmation))return;
      resetting=true;const buttons=[view.querySelector('#resetPin'),view.querySelector('#resetProfile'),view.querySelector('#saveStaff')];buttons.forEach(b=>b.disabled=true);
      msg.textContent='Resetting…';
      try{
        const {data,error}=await supabase.functions.invoke('chaitracker-admin-reset',{body:{staff_id:staffId,reset_type:type}});
        if(error){let detail=error.message;try{detail=(await error.context.json()).error||detail;}catch{}throw new Error(detail);}
        if(!data?.success)throw new Error(data?.error||'Reset failed.');
        ({outlets,staffRows,adminRows,avatarRows}=await loadData());
        await openEditor(staffId);
        view.querySelector('[data-profile-tab="access"]').click();
        view.querySelector('#resetAccessMsg').innerHTML='<div class="notice">'+(full?'Profile cleared. The staff member can select their café and name, then complete setup from the beginning.':'PIN reset. Tell the staff member to select their café and name, enter temporary PIN <strong>1234</strong>, then create a new private PIN within 24 hours.')+(data.cleanup_pending?'<p class="form-error">Some uploaded files could not be deleted. Retry Reset profile to finish file cleanup.</p>':'')+'</div>';
      }catch(error){msg.innerHTML='<p class="form-error">'+escapeHtml(error.message||'Unable to reset access.')+'</p>';}
      finally{resetting=false;buttons.forEach(b=>b.disabled=false);}
    };
    view.querySelector('#resetPin').onclick=()=>resetAccount('PIN');
    view.querySelector('#resetProfile').onclick=()=>resetAccount('PROFILE');
  };

  renderList();
  if(profile.is_super_user){
    const panel=view.querySelector('#addAdminPanel'),show=view.querySelector('#showAddAdmin'),cancel=view.querySelector('#cancelAddAdmin'),add=view.querySelector('#addAdminBtn');
    if(show)show.onclick=()=>{panel.hidden=false;show.hidden=true;view.querySelector('#adminName')?.focus();};
    if(cancel)cancel.onclick=()=>{panel.hidden=true;show.hidden=false;view.querySelector('#adminFormMsg').innerHTML='';};
    if(add)add.onclick=async()=>{
      const name=view.querySelector('#adminName').value.trim(),outletId=Number(view.querySelector('#adminOutlet').value),msg=view.querySelector('#adminFormMsg');
      if(!name){msg.innerHTML='<p class="form-error">Admin name is required.</p>';return;}
      add.disabled=true;add.textContent='Creating…';msg.innerHTML='';
      try{
        const {error}=await supabase.rpc('superuser_create_admin',{p_name:name,p_outlet_id:outletId});if(error)throw error;
        ({outlets,staffRows,adminRows,avatarRows}=await loadData());
        renderAdmins();
        view.querySelector('#adminName').value='';panel.hidden=true;show.hidden=false;
        msg.innerHTML='';
      }catch(err){msg.innerHTML='<p class="form-error">'+escapeHtml(err.message||'Unable to create Admin.')+'</p>';}
      finally{add.disabled=false;add.textContent='Create Admin';}
    };
  }
  view.querySelectorAll('[data-people-tab]').forEach(btn=>btn.onclick=()=>{const tab=btn.dataset.peopleTab;view.querySelectorAll('[data-people-tab]').forEach(b=>b.classList.toggle('active',b===btn));view.querySelector('#peopleStaff').hidden=tab!=='staff';view.querySelector('#peopleAdmins').hidden=tab!=='admins';view.querySelector('#peopleAdd').hidden=tab!=='add';if(tab==='staff')renderList();});

  view.querySelector('#addStaffBtn').onclick=async()=>{
    const btn=view.querySelector('#addStaffBtn'),msg=view.querySelector('#staffFormMsg');
    const name=view.querySelector('#staffName').value.trim(),outletId=Number(view.querySelector('#staffOutlet').value),role=view.querySelector('#staffRole').value,joining=view.querySelector('#staffJoining').value,salary=Number(view.querySelector('#staffSalary').value||0);
    const permissions={module_access:readAccessDomains(view,'new')};
    if(!name||!joining||salary<=0){msg.innerHTML='<p class="form-error">Name, joining date and agreed salary are required.</p>';return;}
    btn.disabled=true;btn.textContent='Adding…';msg.innerHTML='';
    try{
      const {data:created,error}=await supabase.rpc('owner_add_staff',{p_name:name,p_outlet_id:outletId,p_role:role,p_basic_salary:salary,p_joining_date:joining,p_permissions:permissions});
      if(error)throw error;
      msg.innerHTML=`<div class="notice setup-share"><strong>Staff member added.</strong><br><span class="hint">They can now select their name, complete onboarding and create their own private PIN.</span><div class="message-preview">${escapeHtml(staffWelcomeMessage(name))}</div><div class="share-actions"><button type="button" id="copyNewWelcome" class="secondary">Copy message</button><button type="button" id="shareNewWhatsApp" class="whatsapp-action">Open WhatsApp</button></div></div>`;
      view.querySelector('#copyNewWelcome').onclick=(e)=>copyStaffWelcomeMessage(name,e.currentTarget);
      view.querySelector('#shareNewWhatsApp').onclick=()=>openStaffWelcomeWhatsApp(name);
      view.querySelector('#staffName').value='';view.querySelector('#staffSalary').value='';
      ({outlets,staffRows,avatarRows}=await loadData());renderList();
    }catch(err){msg.innerHTML='<p class="form-error">'+escapeHtml(err.message||'Unable to add staff.')+'</p>';}
    finally{btn.disabled=false;btn.textContent='Add staff member';}
  };
}

async function renderDelta(view,supabase,profile){
  if(!hasModuleAccess(profile,'delta')){view.innerHTML='<span class="eyebrow">Delta</span><h2>Access unavailable</h2>';return;}
  if(profile.access_class==='ADMIN'&&!profile.context_outlet_id){view.innerHTML='<span class="eyebrow">Café required</span><h2>Select a café</h2><p class="section-help">Choose a café from the top bar to compare stock counts.</p>';return;}
  const outletId=Number(profile.access_class==='ADMIN'?profile.context_outlet_id:profile.outlet_id);let{data,error}=await supabase.from('inventory_entries').select('business_date,item_id,count_now,unit,created_at').eq('outlet_id',outletId).order('business_date',{ascending:false}).order('created_at',{ascending:false}).limit(2000);
  if(error){view.innerHTML='<span class="eyebrow">Delta</span><h2>Unavailable</h2><p class="form-error">'+escapeHtml(error.message)+'</p>';return;}
  const {data:cigaretteIds,error:cigaretteIdsError}=await supabase.rpc('get_cigarette_item_ids',{p_outlet_id:outletId});
  if(cigaretteIdsError){view.innerHTML='<p class="form-error">'+escapeHtml(cigaretteIdsError.message)+'</p>';return;}
  data=(data||[]).filter(x=>!(cigaretteIds||[]).includes(x.item_id));
  const dates=[...new Set((data||[]).map(x=>x.business_date))].slice(0,2);if(dates.length<2){view.innerHTML='<span class="eyebrow">Stock review</span><h2>Delta</h2><div class="notice">Two stock dates are needed before a delta can be calculated.</div>';return;}
  const latestFor=d=>{const m=new Map();(data||[]).filter(x=>x.business_date===d).forEach(x=>{if(!m.has(x.item_id))m.set(x.item_id,x);});return m;},a=latestFor(dates[0]),b=latestFor(dates[1]);const ids=[...new Set([...a.keys(),...b.keys()])];const{data:items}=await supabase.from('items').select('id,name').in('id',ids);const names=new Map((items||[]).map(x=>[x.id,x.name]));const rows=ids.map(id=>({id,name:names.get(id)||id,now:Number(a.get(id)?.count_now||0),before:Number(b.get(id)?.count_now||0),unit:a.get(id)?.unit||b.get(id)?.unit||''})).map(x=>({...x,delta:x.now-x.before})).sort((x,y)=>Math.abs(y.delta)-Math.abs(x.delta));
  view.innerHTML=`<div class="section-heading"><div><span class="eyebrow">Stock review</span><h2>Delta</h2><p>${escapeHtml(dates[1])} → ${escapeHtml(dates[0])}</p></div><span class="soft-badge">${rows.filter(x=>x.delta!==0).length} changed</span></div><div class="table-wrap"><table><thead><tr><th>Item</th><th>Previous</th><th>Current</th><th>Delta</th></tr></thead><tbody>${rows.map(x=>`<tr><td>${escapeHtml(x.name)}</td><td>${x.before} ${escapeHtml(x.unit)}</td><td>${x.now} ${escapeHtml(x.unit)}</td><td>${x.delta>0?'+':''}${x.delta}</td></tr>`).join('')}</tbody></table></div>`;
}

async function renderStock(view,supabase,profile){
  if(profile.access_class==='ADMIN'&&!profile.context_outlet_id){view.innerHTML='<span class="eyebrow">Café required</span><h2>Select a café</h2><p class="section-help">Choose a café from the top bar to manage stock.</p>';return;}
  const outletId=Number(profile.access_class==='ADMIN'?profile.context_outlet_id:profile.outlet_id);
  const {data:businessDate,error:dateError}=await supabase.rpc('get_effective_business_day',{p_outlet_id:outletId,p_timestamp:new Date().toISOString()});
  if(dateError||!businessDate){view.innerHTML='<span class="eyebrow">Stock</span><h2>Stock unavailable</h2><p class="form-error">'+escapeHtml(dateError?.message||'Could not determine business day.')+'</p>';return;}
  const monthStart=String(businessDate).slice(0,7)+'-01';
  const [{data:outlet},{data:dailyItems,error:itemError},{data:monthlyItems,error:monthlyError},{data:existingTake},{data:monthlyTake},{data:recentPurchases}]=await Promise.all([
    supabase.from('outlets').select('name,theme_key,theme_color').eq('id',outletId).maybeSingle(),
    supabase.rpc('get_tonights_stock',{p_outlet_id:outletId,p_business_date:businessDate}),
    supabase.rpc('get_monthly_stock',{p_outlet_id:outletId,p_business_date:businessDate}),
    supabase.from('stocktakes').select('id,status,submitted_at').eq('outlet_id',outletId).eq('business_date',businessDate).eq('stocktake_type','DAILY').eq('status','SUBMITTED').order('submitted_at',{ascending:false}).limit(1).maybeSingle(),
    supabase.from('stocktakes').select('id,status,submitted_at,business_date').eq('outlet_id',outletId).eq('stocktake_type','MONTHLY').eq('status','SUBMITTED').gte('business_date',monthStart).lte('business_date',businessDate).order('submitted_at',{ascending:false}).limit(1).maybeSingle(),
    supabase.rpc('get_stock_purchase_quantities',{p_outlet_id:outletId,p_business_date:businessDate})
  ]);
  if(itemError||monthlyError){view.innerHTML='<span class="eyebrow">Stock</span><h2>Stock unavailable</h2><p class="form-error">'+escapeHtml((itemError||monthlyError).message)+'</p>';return;}
  applyTheme(outlet);
  const stockMode=profile._stockMode==='monthly'?'monthly':'daily';const due=(stockMode==='monthly'?(monthlyItems||[]):(dailyItems||[]).filter(x=>x.count_cycle!=='MONTHLY')).filter(x=>!x.pieces_per_pack),controlled=due.filter(x=>x.count_cycle==='CONTROLLED'),ordinary=due.filter(x=>x.count_cycle!=='CONTROLLED');
  const purchaseByItem=new Map();(recentPurchases||[]).forEach(p=>{if(!purchaseByItem.has(String(p.item_id)))purchaseByItem.set(String(p.item_id),p);});
  const recentLabel=x=>{const p=purchaseByItem.get(String(x.item_id));if(!p)return'';const days=Math.round((new Date(String(businessDate)+'T12:00:00')-new Date(String(p.business_date)+'T12:00:00'))/86400000);if(days<0||days>7)return'';return days===0?'Purchased today':days===1?'Purchased yesterday':'Purchased '+days+'d ago';};
  const cycleLabel=x=>({DAILY:'Daily',WEEKLY:'Weekly',MONTHLY:'Monthly',CONTROLLED:'Controlled'})[x]||x;
  const ordinaryGroups=new Map();ordinary.forEach(x=>{const k=x.category_name||'Other';if(!ordinaryGroups.has(k))ordinaryGroups.set(k,[]);ordinaryGroups.get(k).push(x);});
  const renderOrdinaryGroup=(category,list)=>`<details class="stock-category"><summary><span><strong>${escapeHtml(category)}</strong><small>${list.length} ${stockMode==='monthly'?'items':'due'}</small></span><span class="category-progress" data-category="${escapeHtml(category)}">0/${list.length}</span></summary><div class="stock-category-body">${list.map(x=>{const rec=recentLabel(x);return `<label class="stock-count-row ordinary-stock" data-id="${x.item_id}" data-unit="${escapeHtml(x.stock_unit||'')}" data-category="${escapeHtml(category)}"><span><strong>${escapeHtml(x.item_name)}</strong><small>${cycleLabel(x.count_cycle)} · Last ${Number(x.last_count||0)} ${escapeHtml(x.stock_unit||'')}${rec?' · <b class="recent-purchase">'+escapeHtml(rec)+'</b>':''}</small></span><span class="stock-qty-unit"><input class="stock-count" type="number" min="0" step="0.01" inputmode="decimal" placeholder="—"><select class="stock-unit-select" aria-label="Unit"></select></span></label>`;}).join('')}</div></details>`;
  view.innerHTML=`
    <div class="summary-page night-stock">
      <div id="tonightStockPane">
      <div class="stock-cycle-toggle"><button type="button" data-stock-cycle="daily" class="${stockMode==='daily'?'active':''}">Daily</button><button type="button" data-stock-cycle="monthly" class="${stockMode==='monthly'?'active':''}">Monthly${monthlyTake?' ✓':' •'}</button></div>${!monthlyTake&&Number(String(businessDate).slice(8,10))>=28&&(profile.access_class==='ADMIN'||['Manager','Ops Manager'].includes(profile.role))?'<div id="monthlyStockNotice" class="stock-monthly-notice"><strong>Monthly stock pending</strong><span>This month’s full stocktake has not been completed.</span></div>':''}<div class="summary-title-row"><div><span class="eyebrow" id="stockModeLabel">${stockMode==='monthly'?'Monthly stock':'Tonight\'s stock'}</span><h2>${escapeHtml(outlet?.name||'Stock')}</h2><p>${escapeHtml(String(businessDate))} · <strong id="stockOverallProgress">0/${due.length} counted</strong></p></div><span class="summary-state">${stockMode==='monthly'?(monthlyTake?'Saved':'Open'):(existingTake?'Saved':'Open')}</span></div>
      <div id="stockMessage" class="purchase-message" hidden></div>
      ${!due.length?'<div class="all-caught-up">'+icon('check',24)+'<div><strong>Nothing to count tonight</strong><span>No items are due on this count cycle.</span></div></div>':''}
      ${controlled.length?`<details class="stock-category cigarette-category"><summary><span><strong>Cigarettes</strong><small id="cigStatusText">Check required</small></span><span id="cigProgress" class="category-progress">${controlled.length} brands</span></summary><div class="stock-category-body compact-cigarettes">${controlled.map(x=>`<div class="controlled-stock compact-cig-row" data-id="${x.item_id}" data-unit="Pc" data-pack="${Number(x.pieces_per_pack||10)}"><div class="compact-cig-info"><strong>${escapeHtml(x.item_name)}</strong><small>${Number(x.pieces_per_pack||10)}/pack · Last ${Number(x.last_count||0)}</small></div><div class="compact-cig-entry"><label><span>Packs</span><input class="pack-count cig-simple-input" type="text" inputmode="numeric" pattern="[0-9]*" maxlength="2"></label><label><span>Loose</span><input class="loose-count cig-simple-input" type="text" inputmode="numeric" pattern="[0-9]*" maxlength="2"></label><strong class="controlled-total">—</strong></div></div>`).join('')}</div><button id="confirmCigarettes" class="secondary cigarette-confirm" type="button">✓ Cigarettes checked</button></details>`:''}
      ${ordinary.length?`<section class="stock-ordinary"><div class="stock-search-wrap"><label class="people-search stock-search"><span>${icon('search',18)}</span><input id="stockSearch" type="search" placeholder="Search items…"></label></div>${[...ordinaryGroups].map(([k,v])=>renderOrdinaryGroup(k,v)).join('')}</section>`:''}
      ${due.length?'<div class="summary-actions"><button id="saveTonightStock" class="primary" type="button">'+(stockMode==='monthly'?'Save monthly stock':'Save tonight\'s stock')+'</button></div>':''}
      </div>
    </div>`;
  let draftKey='cafetracker-stock-draft:'+outletId+':'+businessDate+':'+stockMode;let cigarettesConfirmed=false;
  const unitOptions=unit=>{const u=String(unit||'').trim(),l=u.toLowerCase();if(['g','kg'].includes(l))return['g','kg'];if(['ml','l'].includes(l))return['ml','L'];return [u||'Pc'];};view.querySelectorAll('.ordinary-stock').forEach(r=>{const s=r.querySelector('.stock-unit-select'),opts=unitOptions(r.dataset.unit);s.innerHTML=opts.map(u=>'<option value="'+escapeHtml(u)+'">'+escapeHtml(u)+'</option>').join('');const pref=localStorage.getItem('cafetracker-stock-unit:'+outletId+':'+r.dataset.id);if(pref&&opts.includes(pref))s.value=pref;else s.value=opts.find(u=>u.toLowerCase()===String(r.dataset.unit).toLowerCase())||opts[0];s.onchange=()=>{try{localStorage.setItem('cafetracker-stock-unit:'+outletId+':'+r.dataset.id,s.value);}catch{}};});
  const saveDraft=()=>{const d={ordinary:{},controlled:{}};view.querySelectorAll('.ordinary-stock').forEach(r=>d.ordinary[r.dataset.id]={v:r.querySelector('.stock-count').value,u:r.querySelector('.stock-unit-select').value});view.querySelectorAll('.controlled-stock').forEach(r=>d.controlled[r.dataset.id]={p:r.querySelector('.pack-count').value,l:r.querySelector('.loose-count').value});try{localStorage.setItem(draftKey,JSON.stringify(d));}catch{}};
  const restoreDraft=()=>{if((stockMode==='daily'&&existingTake)||(stockMode==='monthly'&&monthlyTake))return;try{const d=JSON.parse(localStorage.getItem(draftKey)||'null');if(!d)return;view.querySelectorAll('.ordinary-stock').forEach(r=>{if(d.ordinary?.[r.dataset.id]!==undefined){const x=d.ordinary[r.dataset.id];r.querySelector('.stock-count').value=typeof x==='object'?x.v:x;if(typeof x==='object'&&x.u)r.querySelector('.stock-unit-select').value=x.u;}});
  view.querySelectorAll('.controlled-stock').forEach(r=>{const x=d.controlled?.[r.dataset.id];if(x){r.querySelector('.pack-count').value=x.p??'';r.querySelector('.loose-count').value=x.l??'';}});}catch{}};
  const show=(m,t='error')=>{const b=view.querySelector('#stockMessage');b.textContent=m;b.className='purchase-message '+(t==='success'?'success':'error');b.hidden=false;b.scrollIntoView({behavior:'smooth',block:'center'});};
  const prefillCigarettes=()=>view.querySelectorAll('.controlled-stock').forEach(r=>{const x=due.find(i=>String(i.item_id)===String(r.dataset.id));const total=Math.max(0,Number(x?.last_count||0)),pack=Math.max(1,Number(r.dataset.pack||10));r.querySelector('.pack-count').value=Math.floor(total/pack);r.querySelector('.loose-count').value=Math.round(total%pack);});
  const updateProgress=()=>{
    const cig=[...view.querySelectorAll('.controlled-stock')],cigDone=cigarettesConfirmed?cig.length:0;
    const cp=view.querySelector('#cigProgress');if(cp)cp.textContent=cigarettesConfirmed?cig.length+'/'+cig.length+' ✓':cig.length+' brands';const cs=view.querySelector('#cigStatusText');if(cs)cs.textContent=cigarettesConfirmed?'Checked':'Check required';
    view.querySelectorAll('.stock-category:not(.cigarette-category)').forEach(g=>{const rows=[...g.querySelectorAll('.ordinary-stock')],done=rows.filter(r=>r.querySelector('.stock-count').value!=='').length,p=g.querySelector('.category-progress');if(p)p.textContent=done+'/'+rows.length+(rows.length&&done===rows.length?' ✓':'');if(rows.length&&done===rows.length)g.open=false;});const totalDone=cigDone+[...view.querySelectorAll('.ordinary-stock')].filter(r=>r.querySelector('.stock-count').value!=='').length,op=view.querySelector('#stockOverallProgress');if(op)op.textContent=totalDone+'/'+due.length+' counted';const sb=view.querySelector('#saveTonightStock');if(sb)sb.classList.toggle('stock-ready',due.length>0&&totalDone===due.length);saveDraft();
  };
  prefillCigarettes();
  view.querySelectorAll('.controlled-stock').forEach(r=>{const update=()=>{const a=r.querySelector('.pack-count'),l=r.querySelector('.loose-count'),complete=a.value!==''&&l.value!=='';r.querySelector('.controlled-total').textContent=complete?(Number(a.value)*Number(r.dataset.pack)+Number(l.value)):'—';updateProgress();};r.querySelectorAll('input').forEach(i=>i.oninput=()=>{i.value=i.value.replace(/\D/g,'').slice(0,2);cigarettesConfirmed=false;update();});});
  const confirmCig=view.querySelector('#confirmCigarettes');if(confirmCig)confirmCig.onclick=()=>{cigarettesConfirmed=true;confirmCig.textContent='Checked ✓';confirmCig.classList.add('stock-ready');updateProgress();const g=view.querySelector('.cigarette-category');if(g)g.open=false;};view.querySelectorAll('.ordinary-stock .stock-count').forEach(i=>i.oninput=updateProgress);updateProgress();
  view.querySelectorAll('[data-stock-cycle]').forEach(btn=>btn.onclick=()=>{const mode=btn.dataset.stockCycle;if(mode===stockMode)return;renderStock(view,supabase,{...profile,_stockMode:mode});});
  const search=view.querySelector('#stockSearch');if(search)search.oninput=e=>{const q=e.target.value.trim().toLowerCase();view.querySelectorAll('.ordinary-stock').forEach(r=>r.hidden=!!q&&!r.querySelector('strong').textContent.toLowerCase().includes(q));view.querySelectorAll('.stock-category:not(.cigarette-category)').forEach(g=>{const visible=[...g.querySelectorAll('.ordinary-stock')].some(r=>!r.hidden);g.hidden=!visible;if(q&&visible)g.open=true;});};
  const save=view.querySelector('#saveTonightStock');if(save)save.onclick=async()=>{
    const entries=[];let missing=0;
    view.querySelectorAll('.ordinary-stock').forEach(r=>{const i=r.querySelector('.stock-count');if(i.value===''){missing++;return;}const s=r.querySelector('.stock-unit-select'),entered=s.value,base=r.dataset.unit;let qty=Number(i.value);const a=entered.toLowerCase(),b=String(base).toLowerCase();if(a==='kg'&&b==='g')qty*=1000;else if(a==='g'&&b==='kg')qty/=1000;else if(a==='l'&&b==='ml')qty*=1000;else if(a==='ml'&&b==='l')qty/=1000;entries.push({item_id:r.dataset.id,count_now:qty,unit:base});});
    view.querySelectorAll('.controlled-stock').forEach(r=>{const p=r.querySelector('.pack-count'),l=r.querySelector('.loose-count');if(p.value===''||l.value===''){missing++;return;}entries.push({item_id:r.dataset.id,count_now:Number(p.value)*Number(r.dataset.pack)+Number(l.value),unit:'Pc'});});
    if(controlled.length&&!cigarettesConfirmed)return show('Review the cigarette count and tap “Cigarettes checked” first.');if(missing)return show('Complete all '+due.length+' due items. Enter 0 when the physical count is zero.');
    save.disabled=true;save.textContent='Saving…';
    const {error}=await supabase.rpc(stockMode==='monthly'?'save_monthly_stocktake':'save_tonights_stocktake',{p_outlet_id:outletId,p_business_date:businessDate,p_user_id:profile.id,p_entries:entries});
    if(error){show(error.message);save.disabled=false;save.textContent=stockMode==='monthly'?'Save monthly stock':"Save tonight's stock";return;}
    try{localStorage.removeItem(draftKey);}catch{}show(stockMode==='monthly'?'Monthly stock saved.':'Tonight’s stock saved.','success');save.textContent='Saved ✓';
  };


}
async function renderPurchases(view, supabase, profile, workspace='purchase') {
  const ordersOnly=workspace==='orders';
  if(profile.access_class==='ADMIN'&&!profile.context_outlet_id){view.innerHTML='<span class="eyebrow">Café required</span><h2>Select a café</h2><p class="section-help">Choose a café from the top bar to use this operational screen.</p>';return;}
  const isOwner = profile.access_class === 'ADMIN';
  const { data: categories } = await supabase.from('categories').select('id,name').order('name');
  const { data: items } = await supabase.from('items').select('id,name,category_id,unit,pack_size,vendor_id').eq('active', true).order('name');
  const { data: rawOutlets } = isOwner ? await supabase.from('outlets').select('id,name').order('id') : { data: [] };const outlets=allowedAdminOutlets(profile,rawOutlets);
  let outletId = (isOwner&&profile.context_outlet_id) || profile.outlet_id || outlets?.[0]?.id;
  const outletName = isOwner ? (outlets||[]).find(o=>Number(o.id)===Number(outletId))?.name : profile.outlets?.name;
  const { data: bizDate, error: dateError } = await supabase.rpc('get_effective_business_day', {
    p_outlet_id: outletId,
    p_timestamp: new Date().toISOString()
  });
  if (dateError) {
    view.innerHTML = '<span class="eyebrow">'+(ordersOnly?'Orders':'Purchases')+'</span><h2>Unavailable</h2><p class="form-error">' + escapeHtml(dateError.message) + '</p>';
    return;
  }

  const businessDate = bizDate;
  const {data:catalogue,error:catalogueError}=await supabase.rpc('get_vendor_catalogue',{p_outlet_id:outletId,p_module:workspace});
  if(catalogueError){view.innerHTML='<p class="form-error">'+escapeHtml(catalogueError.message)+'</p>';return;}
  if(!ordersOnly){await renderVendorPurchases(view,supabase,profile,{outletId,businessDate,catalogue});return;}
  view.innerHTML = `
    <div class="section-heading">
      <div><span class="eyebrow">Operations</span><h2>${ordersOnly?'Orders':'Purchases'}</h2></div>
      <span class="soft-badge">${escapeHtml(String(businessDate))}</span>
    </div>


    <section id="purchaseOrderWorkspace" ${ordersOnly?'':'hidden'}>
      <div class="section-heading compact-heading"><div><span class="eyebrow">Stock intelligence</span><h3>To order</h3></div></div>
      <div id="orderQuickSummary" class="order-quick-summary">Loading suggestions…</div>
      <div id="orderSaveMessage" class="purchase-message" hidden></div>
      <div id="tomorrowOrderRows"></div>
      <div class="summary-actions"><button id="finishOrders" class="primary" type="button">Mark Orders Done ✓</button></div>
      <p class="hint">This marks today's checklist on this device. Saving a draft does not send it to the vendor.</p>
      <div id="stockUndoToast" class="stock-undo-toast" hidden><span>Item removed</span><button type="button">Undo</button></div>
      ${isOwner?'<section class="summary-section"><div class="summary-section-title"><span></span><h3>Recent drafts</h3></div><div id="recentOrderDrafts">Loading…</div></section>':''}
    </section>
  `;

  const loadRecentDrafts=async()=>{
    if(!isOwner)return;
    const target=view.querySelector('#recentOrderDrafts');
    const {data,error}=await supabase.from('purchase_orders')
      .select('id,business_date,vendor_id,status,created_at,vendors(name),purchase_order_items(item_id,order_qty,items(name,unit))')
      .eq('outlet_id',outletId).order('created_at',{ascending:false}).limit(20);
    if(!target)return;
    if(error){target.innerHTML='<p class="form-error">'+escapeHtml(error.message)+'</p>';return;}
    target.innerHTML=(data||[]).length?(data||[]).map(order=>`<details class="order-category-group"><summary><span><strong>${escapeHtml(order.vendors?.name||'Vendor')} · ${escapeHtml(order.id)}</strong><small>${escapeHtml(order.business_date)} · ${escapeHtml(order.status)}</small></span></summary><div class="order-category-body">${(order.purchase_order_items||[]).map(line=>{const gram=String(line.items?.unit||'').toLowerCase()==='g';const qty=gram?Number(line.order_qty)/1000:line.order_qty;return `<div>${escapeHtml(line.items?.name||line.item_id)} — ${escapeHtml(qty)} ${gram?'kg':escapeHtml(line.items?.unit||'')}</div>`;}).join('')||'No items'}</div></details>`).join(''):'<div class="notice">No saved drafts yet.</div>';
  };
  const loadOrders=async()=>{
    const [{data,error},{data:outletItems,error:outletItemsError}]=await Promise.all([
      supabase.rpc('get_tomorrows_order',{p_outlet_id:outletId,p_business_date:businessDate}),
      isOwner?supabase.from('outlet_items').select('item_id,preferred_vendor_id').eq('outlet_id',outletId).eq('active',true):Promise.resolve({data:[]})
    ]);
    if(error||outletItemsError){view.querySelector('#orderQuickSummary').textContent=error?.message||outletItemsError.message;return;}
    const catalog=data||[],itemMap=new Map((items||[]).map(item=>[String(item.id),item]));
    const vendorIds=new Map((outletItems||[]).map(item=>[String(item.item_id),Number(item.preferred_vendor_id||itemMap.get(String(item.item_id))?.vendor_id||0)]));
    const stockUnits=new Map(catalog.map(item=>[String(item.item_id),String(item.order_unit||'').trim().toLowerCase()]));
    const purchaseIds=new Set(catalogue.items.map(i=>String(i.item_id)));
    const rows=(data||[]).filter(x=>purchaseIds.has(String(x.item_id))&&!['VENDOR_MANAGED','CONTROLLED'].includes(x.order_strategy)).map(x=>{const gram=String(x.order_unit||'').trim().toLowerCase()==='g';return gram?{...x,current_stock:Number(x.current_stock||0)/1000,suggested_qty:Math.ceil(Number(x.suggested_qty||0)/1000),order_unit:'kg'}:x;});
    const manualIds=new Set();
    const section=view.querySelector('#purchaseOrderWorkspace'),box=view.querySelector('#tomorrowOrderRows');if(!section||!box)return;
    let groupMode='vendor';
    const state=new Map(rows.map(x=>[String(x.item_id),{checked:Number(x.suggested_qty||0)>0,qty:Number(x.suggested_qty||0)>0?Number(x.suggested_qty):'',removed:false}]));
    const copiedGroups=new Set(),savedGroups=new Map();let undoTimer=null,lastRemoved=null;
    const updateOrderSummary=()=>{const active=rows.filter(x=>!state.get(String(x.item_id))?.removed&&state.get(String(x.item_id))?.checked&&Number(state.get(String(x.item_id))?.qty||0)>0);const vendors=new Set(active.map(x=>x.vendor_name||'Unassigned'));const el=view.querySelector('#orderQuickSummary');if(el)el.textContent=active.length+' selected · '+vendors.size+' vendor'+(vendors.size===1?'':'s');};
    box.insertAdjacentHTML('beforebegin','<div class="order-group-toggle"><button type="button" data-mode="vendor" class="active">Vendor</button><button type="button" data-mode="category">Category</button></div>');
    const renderGroups=()=>{
      box.querySelectorAll('.order-suggestion-row').forEach(r=>{const prev=state.get(String(r.dataset.id))||{};state.set(String(r.dataset.id),{...prev,checked:r.querySelector('.order-include').checked,qty:r.querySelector('.order-qty').value});});
      const expanded=new Set([...box.querySelectorAll('.order-category-group[open]')].map(g=>g.dataset.category));
      const groups=new Map(groupMode==='vendor'?catalogue.vendors.map(v=>[v.name,[]]):[]);rows.filter(x=>!state.get(String(x.item_id))?.removed).forEach(x=>{const k=groupMode==='vendor'?(x.vendor_name||'Unassigned'):(x.category_name||'Other');if(!groups.has(k))groups.set(k,[]);groups.get(k).push(x);});
box.innerHTML=[...groups].map(([name,list])=>`<details class="order-category-group" data-category="${escapeHtml(name)}" ${expanded.has(name)?'open':''}><summary><span><strong>${escapeHtml(name)}</strong><small>${list.filter(x=>state.get(String(x.item_id))?.checked&&Number(state.get(String(x.item_id))?.qty||0)>0).length} selected</small></span><button type="button" class="order-add-item" aria-label="Add item">+</button></summary><div class="order-category-body"><label class="order-select-all"><input type="checkbox" class="order-select-all-check" ${list.length&&list.every(x=>state.get(String(x.item_id))?.checked)?'checked':''}><span>Select all</span></label>${list.map(x=>{const st=state.get(String(x.item_id))||{checked:false,qty:''};return `<div class="order-suggestion-row" data-id="${x.item_id}" data-vendor="${escapeHtml(x.vendor_name||'Unassigned')}" data-name="${escapeHtml(x.item_name)}" data-unit="${escapeHtml(x.order_unit||'')}"><input class="order-include" type="checkbox" ${st.checked?'checked':''}><span><strong>${escapeHtml(x.item_name)}</strong><small>${manualIds.has(String(x.item_id))?'Added manually':'Stock '+Number(x.current_stock||0)}</small></span><input class="order-qty" type="number" min="0" step="0.01" value="${st.qty}" placeholder="0"><em>${escapeHtml(x.order_unit||'')}</em><button type="button" class="order-remove-item" aria-label="Remove ${escapeHtml(x.item_name)}" title="Remove">×</button></div>`;}).join('')}<div class="order-category-actions"><button type="button" class="summary-add category-message">${copiedGroups.has(name)?'Message copied ✓':'Generate message'}</button>${groupMode==='vendor'?'<button type="button" class="summary-add order-card-add">＋ Add item</button>':''}${isOwner&&groupMode==='vendor'?'<button type="button" class="summary-add save-vendor-draft">Save draft</button>':''}</div><div class="category-add-panel" hidden></div><div class="category-order-preview" hidden><textarea readonly></textarea><button type="button" class="summary-add copy-category-message">Copy</button></div></div></details>`).join('');
      bindGroups();updateOrderSummary();
    };
    section.dataset.loaded='1';
    const buildMessage=(scope,title)=>{const lines=['*'+title.toUpperCase()+' — '+String(outletName||'CAFE').toUpperCase()+'*',String(businessDate),''];let last='';scope.querySelectorAll('.order-suggestion-row').forEach(r=>{if(!r.querySelector('.order-include').checked)return;const qty=Number(r.querySelector('.order-qty').value||0);if(qty<=0)return;const vendor=r.dataset.vendor;if(vendor!==last){if(last)lines.push('');lines.push('*'+vendor+'*');last=vendor;}lines.push(r.dataset.name+' — '+qty+' '+r.dataset.unit);});if(!last)lines.push('No items selected.');return lines.join('\n');};
    const bindGroups=()=>box.querySelectorAll('.order-category-group').forEach(g=>{
      g.querySelectorAll('.order-remove-item').forEach(btn=>btn.onclick=e=>{e.preventDefault();e.stopPropagation();const row=btn.closest('.order-suggestion-row'),id=String(row.dataset.id),prev=state.get(id)||{};lastRemoved={id,prev};state.set(id,{...prev,checked:false,removed:true});renderGroups();const toast=view.querySelector('#stockUndoToast');if(toast){toast.hidden=false;clearTimeout(undoTimer);undoTimer=setTimeout(()=>toast.hidden=true,5000);}});
      const all=g.querySelector('.order-select-all-check');if(all)all.onchange=()=>{g.querySelectorAll('.order-suggestion-row').forEach(r=>{const ck=r.querySelector('.order-include'),q=r.querySelector('.order-qty');ck.checked=all.checked;const prev=state.get(String(r.dataset.id))||{};state.set(String(r.dataset.id),{...prev,checked:all.checked,qty:q.value,removed:false});});all.nextElementSibling.textContent=all.checked?'Unselect all':'Select all';updateOrderSummary();};
      const openAdder=()=>{
        g.open=true;const panel=g.querySelector('.category-add-panel');panel.hidden=!panel.hidden;
        if(panel.hidden)return;
        const vendor=groupMode==='vendor'?catalogue.vendors.find(v=>v.name===g.dataset.category):null;
        if(!vendor){panel.innerHTML='<p class="section-help">Switch to Vendor to add an item.</p>';return;}
        bindItemAdder(panel,{client:supabase,outletId,module:'orders',vendor,catalogue,onAdded:async item=>{
          const id=String(item.item_id),gram=String(item.order_unit||'').toLowerCase()==='g';
          if(!rows.some(x=>String(x.item_id)===id))rows.push({...item,order_unit:gram?'kg':item.order_unit,current_stock:0,suggested_qty:0,order_strategy:'MANUAL'});
          manualIds.add(id);vendorIds.set(id,Number(item.vendor_id));stockUnits.set(id,String(item.order_unit||'').toLowerCase());
          const prev=state.get(id)||{};state.set(id,{...prev,checked:true,qty:prev.qty||'',removed:false});
          // Capture edits before the card HTML is rebuilt.
          box.querySelectorAll('.order-suggestion-row').forEach(r=>{const st=state.get(String(r.dataset.id))||{};if(String(r.dataset.id)!==id)state.set(String(r.dataset.id),{...st,checked:r.querySelector('.order-include').checked,qty:r.querySelector('.order-qty').value});});
          const current=box.querySelector('.order-suggestion-row[data-id="'+CSS.escape(id)+'"]');if(current)current.querySelector('.order-include').checked=true;
          renderGroups();box.querySelector('.order-suggestion-row[data-id="'+CSS.escape(id)+'"] .order-qty')?.focus();
        }});panel.querySelector('input').focus();
      };
      const add=g.querySelector('.order-add-item');add.onclick=e=>{e.preventDefault();e.stopPropagation();openAdder();};
      const cardAdd=g.querySelector('.order-card-add');if(cardAdd)cardAdd.onclick=openAdder;
      g.querySelectorAll('.order-suggestion-row').forEach(r=>{const q=r.querySelector('.order-qty'),ck=r.querySelector('.order-include');q.oninput=()=>{ck.checked=Number(q.value||0)>0;const prev=state.get(String(r.dataset.id))||{};state.set(String(r.dataset.id),{...prev,qty:q.value,checked:ck.checked,removed:false});updateOrderSummary();};ck.onchange=()=>{const prev=state.get(String(r.dataset.id))||{};state.set(String(r.dataset.id),{...prev,checked:ck.checked,qty:q.value,removed:false});const all=g.querySelector('.order-select-all-check');if(all){const checks=[...g.querySelectorAll('.order-include')];all.checked=checks.length>0&&checks.every(x=>x.checked);all.indeterminate=checks.some(x=>x.checked)&&!all.checked;all.nextElementSibling.textContent=all.checked?'Unselect all':'Select all';}updateOrderSummary();};});
      g.querySelector('.category-message').onclick=()=>{const p=g.querySelector('.category-order-preview'),ta=p.querySelector('textarea');ta.value=buildMessage(g,g.dataset.category+' order');p.hidden=false;ta.style.height='auto';ta.style.height=Math.min(ta.scrollHeight,300)+'px';};
      g.querySelector('.copy-category-message').onclick=async()=>{const ta=g.querySelector('textarea');try{await navigator.clipboard.writeText(ta.value);}catch{ta.select();}copiedGroups.add(g.dataset.category);g.querySelector('.category-message').textContent='Message copied ✓';};
      const draftBtn=g.querySelector('.save-vendor-draft');
      if(draftBtn)draftBtn.onclick=async()=>{
        const selected=[...g.querySelectorAll('.order-suggestion-row')].filter(r=>r.querySelector('.order-include').checked).map(r=>({item_id:String(r.dataset.id),qty:Number(r.querySelector('.order-qty').value)}));
        const notify=(message,type='error')=>{const el=view.querySelector('#orderSaveMessage');el.textContent=message;el.className='purchase-message '+type;el.hidden=false;};
        if(!selected.length||selected.some(line=>!Number.isFinite(line.qty)||line.qty<=0||line.qty>1000000)){notify('Select items and enter positive quantities first.');return;}
        const ids=new Set(selected.map(line=>vendorIds.get(line.item_id)));
        if(ids.size!==1||!Number([...ids][0])){notify('All selected items must belong to one vendor at this café.');return;}
        const signature=JSON.stringify(selected);
        if(savedGroups.get(g.dataset.category)===signature){notify('This draft is already saved.','success');return;}
        const lines=selected.map(line=>({...line,qty:stockUnits.get(line.item_id)==='g'?line.qty*1000:line.qty}));
        draftBtn.disabled=true;draftBtn.textContent='Saving…';
        const {data:poId,error}=await supabase.rpc('create_manual_purchase_order',{p_outlet_id:outletId,p_vendor_id:[...ids][0],p_user_id:profile.id,p_lines:lines});
        if(error){notify(error.message);draftBtn.disabled=false;draftBtn.textContent='Save draft';return;}
        savedGroups.set(g.dataset.category,signature);draftBtn.textContent='Draft saved ✓';
        notify('Draft '+poId+' saved. Copy the message when ready to contact the vendor.','success');
        await loadRecentDrafts();
      };
    });
    section.querySelectorAll('.order-group-toggle button').forEach(btn=>btn.onclick=()=>{section.querySelectorAll('.order-group-toggle button').forEach(b=>b.classList.toggle('active',b===btn));groupMode=btn.dataset.mode;renderGroups();});
    renderGroups();
    const undo=view.querySelector('#stockUndoToast button');if(undo)undo.onclick=()=>{if(!lastRemoved)return;state.set(lastRemoved.id,lastRemoved.prev);lastRemoved=null;view.querySelector('#stockUndoToast').hidden=true;clearTimeout(undoTimer);renderGroups();};
    const finish=view.querySelector('#finishOrders');if(finish)finish.onclick=()=>{try{localStorage.setItem('cafetracker-orders-finished:'+outletId+':'+businessDate,'1');}catch{}finish.textContent='Orders Done ✓';finish.disabled=true;};
  };

  if(ordersOnly){await loadOrders();await loadRecentDrafts();return;}

}

async function renderSalary(view, supabase, profile, initialView='salary',selectedStaffId=null) {
  const isAdmin=profile.access_class==='ADMIN', isManager=['Manager','Ops Manager'].includes(profile.role);
  const {data:userRow}=await supabase.from('users').select('staff_id,outlet_id').eq('id',profile.id).maybeSingle();
  let staff=[];
  if(isAdmin){let q=supabase.from('staff').select('id,name,outlet_id,basic_salary,joining_date,active,employment_status').eq('active',true);if(profile.context_outlet_id)q=q.eq('outlet_id',profile.context_outlet_id);const{data}=await q.order('name');staff=data||[];}
  else {const{data}=await supabase.from('staff').select('id,name,outlet_id,basic_salary,joining_date,active,employment_status').eq('id',userRow?.staff_id||0);staff=data||[];}
  if(isAdmin&&selectedStaffId&&!staff.some(s=>Number(s.id)===Number(selectedStaffId))){const {data:person}=await supabase.from('staff').select('id,name,outlet_id,basic_salary,joining_date,active,employment_status').eq('id',selectedStaffId).maybeSingle();if(person)staff.push(person);}
  if(!staff.length){view.innerHTML='<span class="eyebrow">Salary</span><h2>Salary</h2><p class="section-help">No linked active staff record is available.</p>';return;}
  if(isAdmin){await renderOwnerSalaryProcessor(view,supabase,profile,userRow,staff,selectedStaffId,initialView);return;}
  const nowIST=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const currentStart=salaryStartForMonth(nowIST.slice(0,7),staff[0].joining_date);
  const month=nowIST<currentStart?new Date(Date.UTC(Number(nowIST.slice(0,4)),Number(nowIST.slice(5,7))-2,1)).toISOString().slice(0,7):nowIST.slice(0,7);
  view.innerHTML=`<div class="salary-page">
    <div class="salary-workspace-toggle"><button type="button" data-salary-view="salary">Salary</button><button type="button" data-salary-view="advances">Advances</button></div>
    <div id="salaryPanel">
    <div class="summary-title-row"><div><span class="eyebrow">${isAdmin?'Payroll':'My pay'}</span><h2>Salary</h2><p>Current month · estimated from recorded attendance and payments</p></div><span class="summary-state">Estimated</span></div>
    <section class="summary-section compact salary-filters"><label class="summary-label">Payroll month<select id="salaryMonth">${monthOptions(month,36)}</select></label>${staff.length>1?`<label class="summary-label">Staff<select id="salaryStaff">${staff.map(x=>`<option value="${x.id}">${escapeHtml(x.name)}</option>`).join('')}</select></label>`:''}</section>
    <div id="salaryEstimate"><p class="section-help">Loading salary…</p></div></div>
    <div id="advancesPanel" hidden><div class="summary-title-row"><div><span class="eyebrow">Staff support</span><h2>Advances</h2><p>Request, approve and record payouts separately.</p></div></div><div id="advancePanel"></div></div>
  </div>`;
  const setWorkspace=name=>{
    const advances=name==='advances';
    view.querySelector('#salaryPanel').hidden=advances;view.querySelector('#advancesPanel').hidden=!advances;
    view.querySelectorAll('[data-salary-view]').forEach(button=>button.classList.toggle('active',button.dataset.salaryView===name));
  };
  view.querySelectorAll('[data-salary-view]').forEach(button=>button.onclick=()=>setWorkspace(button.dataset.salaryView));
  setWorkspace(initialView);
  const money=n=>'₹'+Number(n||0).toLocaleString('en-IN',{minimumFractionDigits:2,maximumFractionDigits:2});
  const render=async()=>{
    const chosen=view.querySelector('#salaryMonth')?.value||month;
    const sid=Number(view.querySelector('#salaryStaff')?.value||staff[0].id),person=staff.find(x=>Number(x.id)===sid);
    const start=salaryStartForMonth(chosen,person?.joining_date),monthEnd=salaryPeriodEnd(start,person?.joining_date),end=monthEnd;
    if(nowIST<start){view.querySelector('#salaryEstimate').innerHTML='<p class="section-help">This salary period has not started yet.</p>';return;}
    const [{data:est,error},{data:payrollContext,error:finalError}]=await Promise.all([
      supabase.rpc('get_salary_estimate_v2',{p_staff_id:sid,p_start:start,p_end:end}),
      supabase.rpc('get_salary_payroll_context',{p_staff_id:sid,p_month_start:start})
    ]);
    const final=payrollContext?.current;
    if(error||finalError){view.querySelector('#salaryEstimate').innerHTML='<p class="form-error">'+escapeHtml(error?.message||finalError?.message||'Could not load salary.')+'</p>';return;}
    if(final&&['FINALIZED','PAID'].includes(final.payroll_status)){
      const d=final.payroll_details||{},earnings=Array.isArray(d.extra_earnings)?d.extra_earnings:[],deductions=Array.isArray(d.extra_deductions)?d.extra_deductions:[];
      const late=final.late_penalty_waived?0:Number(final.late_penalty||0);
      const petty=Number(d.advance_deduction??(final.legacy_salary_id||Object.keys(d).length===0?final.petty_advance:0)??0),advanceEmi=Number(d.advance_installment_deduction||0);
      const loanApplies=[final.loan_prev_balance,final.loan_deduct_this_month,final.loan_remaining].some(x=>Number(x||0)>0);
      view.querySelector('#salaryEstimate').innerHTML=`<section class="salary-hero"><span>${escapeHtml(person?.name||'Salary')}</span><strong>${money(final.net_salary)}</strong><small>${escapeHtml(final.payroll_status)} · ${escapeHtml(final.period_start)} – ${escapeHtml(final.period_end)}</small></section><section class="summary-section compact"><div class="summary-section-title"><span></span><h3>Final salary statement</h3></div><div class="salary-breakdown"><div class="salary-line"><span>Basic salary</span><strong>${money(final.basic_salary)}</strong></div><div class="salary-line positive"><span>Holiday pay</span><strong>+${money(final.holiday_pay)}</strong></div><div class="salary-line"><span>Absence deduction · ${Number(final.absent_days||0)} days</span><strong>−${money(final.absent_deduction)}</strong></div>${Number(d.half_day_deduction)?`<div class="salary-line"><span>Half-day deduction · ${Number(d.half_days||0)}</span><strong>−${money(d.half_day_deduction)}</strong></div>`:''}<div class="salary-line"><span>Late penalty${final.late_penalty_waived?' · waived':''}</span><strong>−${money(late)}</strong></div>${petty?`<div class="salary-line"><span>Earlier petty advances</span><strong>−${money(petty)}</strong></div>`:''}${advanceEmi?`<div class="salary-line"><span>Approved advance EMI</span><strong>−${money(advanceEmi)}</strong></div>`:''}${Number(final.loan_deduct_this_month)>0?`<div class="salary-line"><span>Loan deduction</span><strong>−${money(final.loan_deduct_this_month)}</strong></div>`:''}${loanApplies?`<div class="salary-line"><span>Loan balance remaining</span><strong>${money(final.loan_remaining)}</strong></div>`:''}<div class="salary-line positive"><span>OT / other credit</span><strong>+${money(final.ot_credit)}</strong></div>${earnings.map(x=>`<div class="salary-line positive"><span>${escapeHtml(x.label||'Additional earning')}</span><strong>+${money(x.amount)}</strong></div>`).join('')}${deductions.map(x=>`<div class="salary-line"><span>${escapeHtml(x.label||'Additional deduction')}</span><strong>−${money(x.amount)}</strong></div>`).join('')}</div><p class="section-help">Pay date ${escapeHtml(final.pay_date||'—')} · ${final.payment_method?'Paid by '+escapeHtml(final.payment_method):final.payroll_status==='PAID'?'Paid · method not recorded':'Payment not yet recorded'}${final.payment_reference?' · Ref '+escapeHtml(final.payment_reference):''}</p></section>`;
      return;
    }
    const hasOperationalData=Number(est.present_equivalent_days||0)>0||Number(est.absent_days||0)>0||Number(est.leave_days||0)>0||Number(est.half_days||0)>0||Number(est.late_mins||0)>0||Number(est.advance_deduction||0)>0||Number(est.advance_installment_due||0)>0||Number(est.loan_deduction||0)>0;
    if(!hasOperationalData&&!final){
      view.querySelector('#salaryEstimate').innerHTML=`<div class="salary-empty-note">${icon('attendance',21)}<div><strong>Not enough records to estimate salary yet</strong><span>No attendance or staff-payment activity is recorded for this period. CafeTracker will not treat missing records as absences.</span></div></div><section class="salary-hero"><span>${escapeHtml(person?.name||'Salary')}</span><strong>${money(est.basic_salary)}</strong><small>Basic salary · estimate pending attendance data</small></section><div class="salary-meta"><span>Daily rate <strong>${money(est.daily_rate)}</strong></span><span>Hourly rate <strong>${money(est.hourly_rate)}</strong></span><span>Paid off entitlement <strong>3 days/month</strong></span></div>`;return;
    }
    const incomplete=est.data_complete===false||Number(est.unrecorded_days||0)>0;
    view.querySelector('#salaryEstimate').innerHTML=`
      ${incomplete?`<div class="salary-empty-note">${icon('attendance',21)}<div><strong>Estimate incomplete</strong><span>${Number(est.unrecorded_days||0)} day(s) have no attendance record. Missing records are not counted as absences.</span></div></div>`:''}
      <section class="salary-hero"><span>${escapeHtml(person?.name||'Salary')}</span><strong>${money(est.estimated_net)}</strong><small>${incomplete?'Provisional amount from recorded data only':'Estimated current-month payable'}</small></section>
      <div class="salary-breakdown">
        <div class="salary-line"><span>Basic salary</span><strong>${money(est.basic_salary)}</strong></div>
        <div class="salary-line positive"><span>Holiday Duty · ${Number(est.holiday_duty_days||0)} day(s)</span><strong>+${money(est.holiday_duty_allowance)}</strong></div>
        <div class="salary-line"><span>Days off · ${Number(est.absent_days||0)+Number(est.leave_days||0)} day(s)</span><strong>−${money(est.absent_deduction)}</strong></div>
        <div class="salary-line"><span>Half-day · ${Number(est.half_days||0)}</span><strong>−${money(est.half_day_deduction)}</strong></div>
        <div class="salary-line"><span>Late · ${Number(est.deductible_late_hours||0)} chargeable hour(s)</span><strong>−${money(est.late_deduction)}</strong></div>
        <div class="salary-line"><span>Earlier manual advances recorded</span><strong>−${money(est.advance_deduction)}</strong></div>
        <div class="salary-line"><span>Advance installment due${Number(est.advance_installment_due)>Number(est.advance_installment_deduction)?' · limited by net pay':''}</span><strong>−${money(est.advance_installment_deduction)}</strong></div>
        <div class="salary-line"><span>Loan deductions recorded</span><strong>−${money(est.loan_deduction)}</strong></div>
      </div>
      <div class="salary-meta"><span>Daily rate <strong>${money(est.daily_rate)}</strong></span><span>Hourly rate <strong>${money(est.hourly_rate)}</strong></span><span>Advance balance before payroll <strong>${money(est.advance_balance_before_payroll)}</strong></span><span>Paid off entitlement <strong>3 days/month</strong></span></div>

      `;
  };
  view.querySelector('#salaryStaff')?.addEventListener('change',render);view.querySelector('#salaryMonth')?.addEventListener('change',render);await render();await renderAdvancePanel(view,supabase,profile,userRow);
}

async function renderOwnerSalaryProcessor(view,supabase,profile,userRow,staff,selectedStaffId=null,initialView='salary'){
  const money=n=>'₹'+Math.round(Number(n||0)).toLocaleString('en-IN');
  const periodEndFor=(date,joining)=>salaryPeriodEnd(date,joining);
  const payDateAfter=salaryPayDate;
  const payDateFor=(date,joining)=>payDateAfter(periodEndFor(date,joining));
  const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const month=today.slice(0,7);
  view.innerHTML=`<div class="salary-page salary-owner-page">
    <div class="salary-workspace-toggle"><button type="button" data-salary-view="salary">Payroll</button><button type="button" data-salary-view="advances">Advances</button></div>
    <div id="salaryPanel"><div class="summary-title-row"><div><span class="eyebrow">Admin · Owner</span><h2>Salary Processor</h2></div><span class="summary-state">Payroll</span></div>
    <section class="summary-section compact salary-filters"><label class="summary-label">Salary month<select id="salaryMonth">${monthOptions(month,36)}</select></label><label class="summary-label">Staff member<select id="salaryStaff">${staff.map(s=>`<option value="${s.id}">${escapeHtml(s.name)}</option>`).join('')}</select></label></section>
    <div id="salaryProcessor"><p class="section-help">Loading payroll…</p></div></div>
    <div id="advancesPanel" hidden><div class="summary-title-row"><div><span class="eyebrow">Staff support</span><h2>Advances</h2><p>Request, approve and record payouts separately.</p></div></div><div id="advancePanel"></div></div>
  </div>`;
  const setWorkspace=name=>{const a=name==='advances';view.querySelector('#salaryPanel').hidden=a;view.querySelector('#advancesPanel').hidden=!a;view.querySelectorAll('[data-salary-view]').forEach(b=>b.classList.toggle('active',b.dataset.salaryView===name));};
  view.querySelectorAll('[data-salary-view]').forEach(b=>b.onclick=()=>setWorkspace(b.dataset.salaryView));setWorkspace(initialView);
  const monthEl=view.querySelector('#salaryMonth'),staffEl=view.querySelector('#salaryStaff'),panel=view.querySelector('#salaryProcessor');
  if(selectedStaffId)staffEl.value=String(selectedStaffId);
  const num=(form,name)=>Number(form.elements[name]?.value||0);
  let loadSequence=0;
  const load=async(autoSelect=false)=>{
    const request=++loadSequence,sid=Number(staffEl.value),person=staff.find(s=>Number(s.id)===sid);
    let selected=monthEl.value||month;
    if(autoSelect){selected=month;monthEl.value=month;}
    panel.innerHTML='<p class="section-help">Fetching attendance and payroll records…</p>';
    let contextResult=await supabase.rpc('get_salary_payroll_context',{p_staff_id:sid,p_month_start:selected+'-01'});
    if(request!==loadSequence)return;
    if(contextResult.error){panel.innerHTML='<p class="form-error">'+escapeHtml(contextResult.error.message||'Could not load payroll.')+'</p>';return;}
    const nextStart=nextSalaryStart(contextResult.data?.last_paid),nextMonth=nextStart?.slice(0,7);
    if(autoSelect&&!contextResult.data?.current&&nextMonth&&nextMonth!==selected&&[...monthEl.options].some(o=>o.value===nextMonth)){
      selected=nextMonth;monthEl.value=selected;
      contextResult=await supabase.rpc('get_salary_payroll_context',{p_staff_id:sid,p_month_start:selected+'-01'});
      if(request!==loadSequence)return;
      if(contextResult.error){panel.innerHTML='<p class="form-error">'+escapeHtml(contextResult.error.message||'Could not load payroll.')+'</p>';return;}
    }
    const payrollContext=contextResult.data,current=payrollContext?.current,prior=payrollContext?.prior;
    const paidBefore=payrollContext?.paid_before||(prior?.payroll_status==='PAID'?prior:null),lastPaid=payrollContext?.last_paid||paidBefore;
    const defaults=payrollPeriodDefaults(selected,person?.joining_date,paidBefore);
    const startDefault=defaults.start,endDefault=defaults.end,cycleAnchor=defaults.anchor;
    const estimateStart=current?.payroll_details?.period_start||current?.period_start||startDefault;
    const estimateEnd=current?.payroll_details?.period_end||current?.period_end||endDefault;
    const estimateResult=await supabase.rpc('get_salary_estimate_v2',{p_staff_id:sid,p_start:estimateStart,p_end:estimateEnd});
    if(request!==loadSequence)return;
    let estimate=estimateResult.data;
    if(estimateResult.error||!estimate){panel.innerHTML='<p class="form-error">'+escapeHtml(estimateResult.error?.message||'Could not load attendance.')+'</p>';return;}
    const saved=current?.payroll_details||{},legacyRecord=!!current&&(!!current.legacy_salary_id||Object.keys(saved).length===0),
      locked=current?.payroll_status==='PAID'||legacyRecord,
      prev=lastPaid||current||prior,prevRecord=prev?`<section class="summary-section salary-last-record"><div class="summary-section-title"><span></span><h3>${prev.payroll_status==='PAID'?'Last paid payroll':'Last saved payroll'}</h3></div><div class="salary-last-grid"><div><small>Period</small><strong>${escapeHtml(prev.period_start)} → ${escapeHtml(prev.period_end)}</strong></div><div><small>Pay date</small><strong>${escapeHtml(prev.pay_date||'—')}</strong></div><div><small>Basic salary</small><strong>${money(prev.basic_salary)}</strong></div><div><small>Net salary</small><strong class="positive">${money(prev.net_salary)}</strong></div><div><small>Present · absent</small><strong>${Number(prev.present_days||0)} · ${Number(prev.absent_days||0)} days</strong></div><div><small>Late penalty</small><strong>${money(prev.late_penalty)}</strong></div><div><small>Holiday pay</small><strong>${money(prev.holiday_pay)}</strong></div><div><small>Loan remaining</small><strong>${money(prev.loan_remaining)}</strong></div></div><p class="section-help">${escapeHtml(prev.payroll_status||'FINALIZED')}${prev.saved_by_name?' · Saved by '+escapeHtml(prev.saved_by_name):''}</p></section>`:'';
    const sdate=saved.period_start||current?.period_start||startDefault,edate=saved.period_end||current?.period_end||endDefault,
      paydate=saved.pay_date||current?.pay_date||payDateAfter(edate);
    const periodDays=(new Date(edate+'T12:00:00')-new Date(sdate+'T12:00:00'))/86400000+1;
    const paidBasicRaw=paidBefore?.payroll_details?.basic_salary??paidBefore?.basic_salary;
    const paidBasic=paidBasicRaw==null||paidBasicRaw===''?null:Number(paidBasicRaw);
    const validPaidBasic=paidBasic!==null&&Number.isFinite(paidBasic)&&paidBasic>=0;
    const canUsePaidBasic=!locked&&validPaidBasic;
    const basic=Number(saved.basic_salary??current?.basic_salary??(validPaidBasic?paidBasic:null)??estimate.basic_salary??person?.basic_salary??0),
      absent=Number(saved.absent_days??current?.absent_days??(Number(estimate.absent_days||0)+Number(estimate.leave_days||0))),
      halfDays=Number(saved.half_days??estimate.half_days??0),
      present=Number(saved.present_days??current?.present_days??(Number(estimate.present_equivalent_days||0)+halfDays/2)),
      holidayDays=Number(saved.holiday_days??current?.holiday_days??(estimate.data_complete===false?estimate.holiday_duty_days:holidayDutyDays(absent))??0),
      holiday=Number(saved.holiday_pay??current?.holiday_pay??Math.round(holidayDays*basic/SALARY_DAY_DIVISOR)),
      lateMins=Number(saved.late_mins??current?.late_mins??estimate.late_mins??0),
      lateHours=Number(saved.late_hours??current?.late_hours_edited??Number(estimate.deductible_late_hours||0)),
      dayDivisor=SALARY_DAY_DIVISOR,paidOffEntitlement=PAID_DAYS_OFF,
      priorLoan=Number(saved.loan_prev_balance??current?.loan_prev_balance??(current?0:(prior?.loan_remaining??0))),
      loanRemaining=Number(saved.loan_remaining??current?.loan_remaining??Math.max(0,priorLoan-Number(saved.loan_deduct_this_month??current?.loan_deduct_this_month??estimate.loan_deduction??0))),
      baseAbsenceDed=Number(saved.absent_deduction??current?.absent_deduction??payrollAbsenceDeduction(basic,absent,periodDays)),
      halfDayDed=Number(saved.half_day_deduction??(legacyRecord?0:Math.round(halfDays*basic/60))),
      baseLateDed=Number(saved.late_penalty??current?.late_penalty??latePenaltyFromHours(basic,lateHours,Number(estimate.hourly_rate)>0?Number(estimate.daily_rate)/Number(estimate.hourly_rate):12)),
      autoAbsenceDed=saved.absence_deduction_manual===true?'false':'true',
      autoLateDed=saved.late_penalty_manual===true?'false':'true',
      extraEarnings=Array.isArray(saved.extra_earnings)?saved.extra_earnings:[],
      extraDeductions=Array.isArray(saved.extra_deductions)?saved.extra_deductions:[];
    let transferRows=[],transferError='';
    try{transferRows=await loadSalaryTransfers(supabase,sid,sdate,edate);}catch(error){transferError=error.message;}
    if(request!==loadSequence)return;
    const existingTransferIds=new Set((saved.included_transfer_ids||[]).map(String)),savedTransferAmounts=new Map((saved.extra_earnings||[]).filter(x=>x.transfer_id).map(x=>[String(x.transfer_id),Number(x.amount||0)]));
    let transferData=transferRows.map(p=>({id:Number(p.id),salary_record_id:p.salary_record_id,label:`Transfer · ${p.category} · ${new Date(p.extra_time_dispatches.extra_time_requests.requested_at).toLocaleDateString('en-IN')}`,amount:savedTransferAmounts.get(String(p.id))??Number(p.amount||0),include:p.status==='READY'?(saved.included_transfer_ids?existingTransferIds.has(String(p.id)):!legacyRecord&&!current):p.salary_record_id===current?.id&&existingTransferIds.has(String(p.id)),status:p.status}));
    const transferMarkup=()=>transferError?`<p class="form-error">${escapeHtml(transferError)}</p>`:transferData.length?transferData.map(t=>`<div class="transfer-payroll-item"><input type="checkbox" aria-label="Include ${escapeHtml(t.label)}" data-transfer-include="${t.id}" ${t.include?'checked':''} ${locked||t.status!=='READY'?'disabled':''}><span>${escapeHtml(t.label)}${t.status==='PAID'?' · paid':''}</span><input type="number" min="0" step="0.01" aria-label="Transfer amount for ${escapeHtml(t.label)}" data-transfer-amount="${t.id}" value="${t.amount.toFixed(2)}" ${locked||t.status!=='READY'?'disabled':''}></div>`).join(''):'<p class="section-help">No transfers</p>';
    let localEarnings=extraEarnings.filter(x=>!x.transfer_id),localDeductions=extraDeductions;
    const htmlRows=(items,type)=>items.map((x,i)=>`<div class="payroll-adjustment" data-adjustment="${type}" data-index="${i}"><input type="text" aria-label="${type} description" placeholder="Description" value="${escapeHtml(x.label||'')}" ${locked?'disabled':''}><input type="number" min="0" step="0.01" aria-label="${type} amount" placeholder="Amount ₹" value="${Number(x.amount||0)}" ${locked?'disabled':''}><button type="button" class="text-action" aria-label="Remove ${type}" data-remove-adjustment="${type}" data-index="${i}" ${locked?'disabled':''}>×</button></div>`).join('');
    panel.innerHTML=`${prevRecord}
      <form id="payrollForm" class="payroll-form">
        <section class="summary-section payroll-period-section"><div class="summary-section-title"><span></span><h3>Pay period</h3></div>
          <div class="payroll-period-grid"><label class="payroll-start-date">Salary start date<input name="period_start" type="date" value="${escapeHtml(sdate)}" required ${locked?'disabled':''}></label><label>Period days<input name="period_days" type="number" value="${periodDays}" disabled></label><label>Period end<input name="period_end" type="date" value="${escapeHtml(edate)}" required ${locked?'disabled':''}></label><label>Pay date<input name="pay_date" type="date" value="${escapeHtml(paydate)}" required ${locked?'disabled':''}></label></div>
          <div class="payroll-fetch-row"><button id="refreshPayroll" type="button" class="secondary" ${locked?'disabled':''}>↻ Fetch attendance data</button><span id="payrollAttendanceStatus" class="payroll-attendance-status">${Number(estimate.unrecorded_days||0)?Number(estimate.unrecorded_days)+' unrecorded':'Attendance fetched'}</span></div></section>
        <section class="summary-section"><div class="summary-section-title"><span></span><h3>Attendance summary</h3></div><div class="payroll-grid two"><label>Present days<input name="present_days" type="number" min="0" step="0.5" value="${present}" ${locked?'disabled':''}></label><label>Absent / days off<input name="absent_days" type="number" min="0" step="0.5" value="${absent}" ${locked?'disabled':''}></label><label>Half days<input name="half_days" type="number" min="0" step="0.5" value="${halfDays}" ${locked?'disabled':''}></label><label>Recorded late minutes<input name="late_mins" type="number" value="${lateMins}" readonly><small>Edit chargeable hours to override the penalty.</small></label><label>Holiday duty days<input name="holiday_days" data-auto="${saved.holiday_days_manual===true?'false':'true'}" type="number" min="0" step="0.5" value="${holidayDays}" ${locked?'disabled':''}></label><label>Chargeable late hours<input name="late_hours" type="number" min="0" step="0.5" data-auto="${saved.late_hours_manual===true?'false':'true'}" value="${lateHours}" ${locked?'disabled':''}><small>Sum of daily tiers. Edit hours to override.</small></label></div></section>
        <section class="summary-section"><div class="summary-section-title"><span></span><h3>Salary calculation</h3></div><div class="payroll-grid two"><div class="payroll-basic-field"><label>Basic salary ₹<input name="basic_salary" type="number" min="0" step="0.01" value="${basic}" ${locked?'disabled':''}></label>${canUsePaidBasic?`<button type="button" id="useLastPaidBasic" class="text-action payroll-use-paid-basic" ${basic===paidBasic?'hidden':''}>Use last paid basic — ₹${paidBasic.toLocaleString('en-IN',{maximumFractionDigits:2})}</button>`:''}</div><label>Holiday pay ₹<input name="holiday_pay" data-auto="${saved.holiday_pay_manual===true?'false':'true'}" type="number" min="0" step="0.01" value="${holiday}" ${locked?'disabled':''}></label><input name="paid_off_entitlement" type="hidden" value="${paidOffEntitlement}"><input name="day_divisor" type="hidden" value="${dayDivisor}"><label>Absence deduction ₹<input name="absent_deduction" data-auto="${autoAbsenceDed}" type="number" min="0" step="0.01" value="${baseAbsenceDed}" ${locked?'disabled':''}></label><label>Half-day deduction ₹<input name="half_day_deduction" data-auto="${saved.half_day_deduction_manual===true?'false':'true'}" type="number" min="0" step="0.01" value="${halfDayDed}" ${locked?'disabled':''}></label><label>Late penalty ₹<input name="late_penalty" data-auto="${autoLateDed}" type="number" min="0" step="0.01" value="${baseLateDed}" ${locked?'disabled':''}></label><label class="payroll-check"><input name="late_penalty_waived" type="checkbox" ${(saved.late_penalty_waived??current?.late_penalty_waived)?'checked':''} ${locked?'disabled':''}> Waive late penalty</label></div></section>
        <section class="summary-section"><div class="summary-section-title"><span></span><h3>Advances and loan</h3></div><div class="payroll-grid two"><label>Earlier petty advances ₹<input name="advance_deduction" type="number" min="0" step="0.01" value="${Number(saved.advance_deduction??(legacyRecord?current.petty_advance:estimate.advance_deduction)??0)}" ${locked?'disabled':''}></label><label>Approved advance EMI this month ₹<input name="advance_installment_deduction" type="number" min="0" step="0.01" value="${Number(saved.advance_installment_deduction??(legacyRecord?0:estimate.advance_installment_deduction)??0)}" ${locked?'disabled':''}><small>Outstanding balance: ${money(estimate.advance_balance_before_payroll||0)}</small></label><label>Previous loan balance ₹<input name="loan_prev_balance" type="number" min="0" step="0.01" value="${priorLoan}" ${locked?'disabled':''}></label><label>Loan deduction this month ₹<input name="loan_deduct_this_month" type="number" min="0" step="0.01" value="${Number(saved.loan_deduct_this_month??current?.loan_deduct_this_month??estimate.loan_deduction??0)}" ${locked?'disabled':''}></label><label>Loan remaining ₹<input name="loan_remaining" data-auto="${saved.loan_remaining_manual===true?'false':'true'}" type="number" min="0" step="0.01" value="${loanRemaining}" ${locked?'disabled':''}></label><label>Overtime / other credit ₹<input name="ot_credit" type="number" min="0" step="0.01" value="${Number(saved.ot_credit??current?.ot_credit??0)}" ${locked?'disabled':''}></label></div></section>
        <details class="payroll-compact-section" id="transferPayrollSection"><summary><span>Transfer payments</span><span id="transferPayrollTotal">${money(transferData.filter(t=>t.include).reduce((sum,t)=>sum+t.amount,0))}</span><b aria-hidden="true">+</b></summary><div id="transferPayrollRows">${transferMarkup()}</div></details>
        <details class="payroll-compact-section" id="earningPayrollSection"><summary><span>Additional earnings</span><span id="earningPayrollTotal">${money(localEarnings.reduce((sum,x)=>sum+Number(x.amount||0),0))}</span><b aria-hidden="true">+</b></summary><div id="earningRows">${htmlRows(localEarnings,'earning')}</div><button class="secondary" type="button" data-add-adjustment="earning" ${locked?'disabled':''}>+ Add earning</button></details>
        <details class="payroll-compact-section" id="deductionPayrollSection"><summary><span>Additional deductions</span><span id="deductionPayrollTotal">${money(localDeductions.reduce((sum,x)=>sum+Number(x.amount||0),0))}</span><b aria-hidden="true">+</b></summary><div id="deductionRows">${htmlRows(localDeductions,'deduction')}</div><button class="secondary" type="button" data-add-adjustment="deduction" ${locked?'disabled':''}>+ Add deduction</button></details>
        <section class="salary-net-panel"><span>NET SALARY</span><strong id="payrollNet">₹0.00</strong></section>
        <label id="payrollPeriodRevision" class="payroll-revision" hidden><input type="checkbox" name="revise_period"> <span></span></label>
        <div id="payrollMessage" class="purchase-message" hidden></div>
        ${locked?`<p class="section-help">${legacyRecord?'Legacy payroll record preserved as read-only.':'Paid '+(current.payment_method?'by '+escapeHtml(current.payment_method):'')+(current.payment_reference?' · Ref '+escapeHtml(current.payment_reference):'')+(current.paid_at?' · '+escapeHtml(new Date(current.paid_at).toLocaleString('en-IN')):'')+'. This record is locked.'}</p>`:`<div class="payroll-actions">${current?.payroll_status==='FINALIZED'?'':`<button type="button" id="savePayrollDraft" class="secondary">Save draft</button>`}<button type="button" id="finalizePayroll" class="primary">${current?.payroll_status==='FINALIZED'?'Update finalized payroll':'Finalize payroll'}</button></div>${current?.payroll_status==='FINALIZED'?`<section class="summary-section"><div class="summary-section-title"><span></span><h3>Record payment</h3></div><div class="payroll-grid two"><label>Payment method<select name="payment_method"><option>Cash</option><option>UPI</option><option>Bank</option><option>Other</option></select></label><label>Reference<input name="payment_reference" maxlength="120" placeholder="Optional transaction reference"></label></div><button type="button" id="markPayrollPaid" class="primary">Mark as paid</button></section>`:''}`}
        <button type="button" id="generatePayrollSummary" class="secondary">Generate salary summary</button>
      </form>
      ${current?.id?`<section class="summary-section payroll-audit"><div class="summary-section-title"><span></span><h3>Payroll activity</h3></div><div id="payrollAuditRows"><p class="section-help">Loading audit history…</p></div></section>`:''}`;
    const form=panel.querySelector('#payrollForm');
    form.dataset.attendanceBalanced=String(saved.attendance_source?.manual_adjusted===true||estimate.data_complete!==false);
    const revision=panel.querySelector('#payrollPeriodRevision');
    const updateRevision=()=>{
      const start=form.elements.period_start.value,end=form.elements.period_end.value;
      const overlaps=current&&start!==current.period_start&&start<=current.period_end&&end>=current.period_start;
      revision.hidden=!overlaps;
      if(overlaps)revision.querySelector('span').textContent=`Revise existing ${current.payroll_status.toLowerCase()} payroll (${current.period_start} to ${current.period_end}) to these dates. Its history will be retained.`;
      else form.elements.revise_period.checked=false;
      return overlaps;
    };
    const adjustmentValues=type=>[...panel.querySelectorAll(`[data-adjustment="${type}"]`)].map(row=>({label:row.querySelector('input[type="text"]').value.trim(),amount:Number(row.querySelector('input[type="number"]').value||0)})).filter(x=>x.label||x.amount);
    const transfers=()=>transferData.map(t=>{const check=panel.querySelector(`[data-transfer-include="${t.id}"]`),amt=panel.querySelector(`[data-transfer-amount="${t.id}"]`);return {...t,include:!!check?.checked,amount:Number(amt?.value||0)}});
    const recalc=()=>{
      const values=Object.fromEntries(['basic_salary','holiday_pay','absent_deduction','half_day_deduction','late_penalty','advance_deduction','advance_installment_deduction','loan_deduct_this_month','ot_credit'].map(k=>[k,num(form,k)]));
      const late=form.elements.late_penalty_waived.checked?0:values.late_penalty;
      const transferTotal=transfers().filter(t=>t.include).reduce((a,t)=>a+t.amount,0);
      const earnings=adjustmentValues('earning').reduce((a,x)=>a+x.amount,0),deductions=adjustmentValues('deduction').reduce((a,x)=>a+x.amount,0);
      const calculated=values.basic_salary+values.holiday_pay+values.ot_credit+transferTotal+earnings-values.absent_deduction-values.half_day_deduction-late-values.advance_deduction-values.advance_installment_deduction-values.loan_deduct_this_month-deductions;
      const net=locked?Number(current.net_salary):calculated;
      panel.querySelector('#payrollNet').textContent=money(net);panel.querySelector('#payrollNet').classList.toggle('negative',net<0);
      panel.querySelector('#transferPayrollTotal').textContent=money(transferTotal);
      panel.querySelector('#earningPayrollTotal').textContent=money(earnings);
      panel.querySelector('#deductionPayrollTotal').textContent=money(deductions);
      form.dataset.net=String(net);
    };
    const addAdjustment=type=>{const container=panel.querySelector(type==='earning'?'#earningRows':'#deductionRows'),row=document.createElement('div');row.className='payroll-adjustment';row.dataset.adjustment=type;row.innerHTML=`<input type="text" aria-label="${type} description" placeholder="Description"><input type="number" min="0" step="0.01" aria-label="${type} amount" placeholder="Amount ₹"><button type="button" class="text-action" aria-label="Remove ${type}" data-remove-adjustment="${type}">×</button>`;container.append(row);row.querySelector('input').focus();recalc();};
    panel.querySelectorAll('[data-add-adjustment]').forEach(b=>b.onclick=()=>addAdjustment(b.dataset.addAdjustment));
    form.addEventListener('click',e=>{const b=e.target.closest('[data-remove-adjustment]');if(b){b.closest('.payroll-adjustment').remove();recalc();}});
    const updateAutoAbsence=()=>{if(form.elements.absent_deduction.dataset.auto!=='false')form.elements.absent_deduction.value=payrollAbsenceDeduction(num(form,'basic_salary'),num(form,'absent_days'),num(form,'period_days'));};
    const updateAutoHolidayPay=()=>{if(form.elements.holiday_pay.dataset.auto!=='false')form.elements.holiday_pay.value=Math.round(num(form,'holiday_days')*num(form,'basic_salary')/SALARY_DAY_DIVISOR);};
    const updateAutoHoliday=()=>{if(form.elements.holiday_days.dataset.auto!=='false')form.elements.holiday_days.value=holidayDutyDays(num(form,'absent_days'));updateAutoHolidayPay();};
    const updateAutoHalfDay=()=>{if(form.elements.half_day_deduction.dataset.auto!=='false')form.elements.half_day_deduction.value=Math.round(num(form,'half_days')*num(form,'basic_salary')/(SALARY_DAY_DIVISOR*2));};
    const updateAutoLate=()=>{if(form.elements.late_penalty.dataset.auto!=='false')form.elements.late_penalty.value=latePenaltyFromHours(num(form,'basic_salary'),num(form,'late_hours'),Number(estimate.hourly_rate)>0?Number(estimate.daily_rate)/Number(estimate.hourly_rate):12);};
    const useLastPaidBasic=panel.querySelector('#useLastPaidBasic');
    const syncPaidBasicButton=()=>{if(useLastPaidBasic)useLastPaidBasic.hidden=form.elements.basic_salary.value!==''&&Number(form.elements.basic_salary.value)===paidBasic;};
    if(useLastPaidBasic)useLastPaidBasic.onclick=()=>{
      if(locked)return;
      form.elements.basic_salary.value=String(paidBasic);
      form.dataset.manualPayrollEdits='true';
      updateAutoAbsence();updateAutoHolidayPay();updateAutoHalfDay();updateAutoLate();syncPaidBasicButton();recalc();
    };
    const balanceAttendanceFields=changed=>{
      const balanced=balanceAttendance(num(form,'period_days'),changed,num(form,changed));
      form.elements.present_days.value=balanced.present;form.elements.absent_days.value=balanced.absent;
      form.dataset.attendanceBalanced='true';
      updateAutoAbsence();updateAutoHoliday();
    };
    form.addEventListener('input',e=>{
      const el=e.target;
      if(!['period_start','period_end','pay_date'].includes(el.name))form.dataset.manualPayrollEdits='true';
      if(['present_days','absent_days'].includes(el.name))balanceAttendanceFields(el.name);
      if(el.name==='holiday_days'){el.dataset.auto='false';updateAutoHolidayPay();}
      if(el.name==='holiday_pay'||el.name==='half_day_deduction'||el.name==='absent_deduction'||el.name==='late_penalty')el.dataset.auto='false';
      if(el.name==='loan_remaining')el.dataset.auto='false';
      if(el.name==='basic_salary'){updateAutoAbsence();updateAutoHolidayPay();updateAutoHalfDay();updateAutoLate();syncPaidBasicButton();}
      if(el.name==='half_days')updateAutoHalfDay();
      if(el.name==='late_hours'){el.dataset.auto='false';updateAutoLate();}
      if(['loan_prev_balance','loan_deduct_this_month'].includes(el.name)&&form.elements.loan_remaining.dataset.auto!=='false')form.elements.loan_remaining.value=Math.max(0,num(form,'loan_prev_balance')-num(form,'loan_deduct_this_month')).toFixed(2);
      recalc();
    });form.addEventListener('change',()=>{updateRevision();recalc();});
    const updatePeriodDays=()=>{const a=form.elements.period_start.value,b=form.elements.period_end.value;if(a&&b&&b>=a){form.elements.period_days.value=(new Date(b+'T12:00:00')-new Date(a+'T12:00:00'))/86400000+1;if(form.dataset.attendanceBalanced==='true')form.elements.present_days.value=Math.max(0,num(form,'period_days')-num(form,'absent_days'));updateAutoAbsence();updateRevision();recalc();}};
    form.elements.period_start.addEventListener('change',()=>{const start=form.elements.period_start.value;if(start){form.elements.period_end.value=periodEndFor(start,cycleAnchor);form.elements.pay_date.value=payDateFor(start,cycleAnchor);}updatePeriodDays();panel.querySelector('#refreshPayroll')?.click();});form.elements.period_end.addEventListener('change',()=>{updatePeriodDays();if(form.elements.period_end.value)form.elements.pay_date.value=payDateAfter(form.elements.period_end.value);});recalc();
    const payload=()=>{
      const included=transfers().filter(t=>t.include&&(t.status==='READY'||t.salary_record_id===current?.id));
      const extraEarn=adjustmentValues('earning').concat(included.map(t=>({label:t.label,amount:t.amount,transfer_id:t.id})));
      return {period_start:form.elements.period_start.value,period_end:form.elements.period_end.value,pay_date:form.elements.pay_date.value,replace_record_id:updateRevision()&&form.elements.revise_period.checked?current.id:null,calculated_net_salary:Math.round(Number(form.dataset.net||0)),basic_salary:num(form,'basic_salary'),holiday_pay:num(form,'holiday_pay'),holiday_days:num(form,'holiday_days'),holiday_days_manual:form.elements.holiday_days.dataset.auto==='false',holiday_pay_manual:form.elements.holiday_pay.dataset.auto==='false',present_days:num(form,'present_days'),absent_days:num(form,'absent_days'),half_days:num(form,'half_days'),paid_off_entitlement:num(form,'paid_off_entitlement'),day_divisor:num(form,'day_divisor'),absent_deduction:num(form,'absent_deduction'),absence_deduction_manual:form.elements.absent_deduction.dataset.auto==='false',half_day_deduction:num(form,'half_day_deduction'),half_day_deduction_manual:form.elements.half_day_deduction.dataset.auto==='false',late_mins:num(form,'late_mins'),late_hours:num(form,'late_hours'),late_hours_manual:form.elements.late_hours.dataset.auto==='false',late_penalty:num(form,'late_penalty'),late_penalty_manual:form.elements.late_penalty.dataset.auto==='false',late_penalty_waived:form.elements.late_penalty_waived.checked,advance_deduction:num(form,'advance_deduction'),advance_installment_deduction:num(form,'advance_installment_deduction'),ot_credit:num(form,'ot_credit'),loan_prev_balance:num(form,'loan_prev_balance'),loan_deduct_this_month:num(form,'loan_deduct_this_month'),loan_remaining:num(form,'loan_remaining'),loan_remaining_manual:form.elements.loan_remaining.dataset.auto==='false',extra_earnings:extraEarn,extra_deductions:adjustmentValues('deduction'),included_transfer_ids:transfers().filter(t=>t.include&&(t.status==='READY'||t.salary_record_id===current?.id)).map(t=>t.id),attendance_source:{data_complete:estimate.data_complete!==false,unrecorded_days:Number(estimate.unrecorded_days||0),manual_adjusted:form.dataset.attendanceBalanced==='true'}};
    };
    const action=async(which)=>{
      const msg=panel.querySelector('#payrollMessage'),btn=which==='SAVE_DRAFT'?panel.querySelector('#savePayrollDraft'):panel.querySelector('#finalizePayroll');
      if(updateRevision()&&!form.elements.revise_period.checked){msg.textContent=`This period overlaps the saved payroll for ${current.period_start} to ${current.period_end}. Select the revision option above to update that record.`;msg.className='purchase-message error';msg.hidden=false;return;}
      if(which==='FINALIZE'&&Math.abs(num(form,'present_days')+num(form,'absent_days')-num(form,'period_days'))>0.001){msg.textContent='Present plus absent days must equal period days.';msg.className='purchase-message error';msg.hidden=false;return;}
      if(which==='FINALIZE'&&num(form,'half_days')>num(form,'present_days')){msg.textContent='Half days cannot exceed present days.';msg.className='purchase-message error';msg.hidden=false;return;}
      if(which==='FINALIZE'&&Number(form.dataset.net)<0){msg.textContent='Deductions exceed earnings. Adjust the entries before finalizing.';msg.className='purchase-message error';msg.hidden=false;return;}
      if(which==='FINALIZE'&&!confirm(form.elements.revise_period.checked?'Revise the existing payroll dates and finalize this amount?':'Finalize this payroll? Selected advances and Transfer earnings will be posted to this record.'))return;
      btn.disabled=true;btn.textContent=which==='SAVE_DRAFT'?'Saving…':'Finalizing…';msg.hidden=true;
      const{data,error}=await supabase.rpc('save_salary_payroll',{p_staff_id:sid,p_period_start:form.elements.period_start.value,p_period_end:form.elements.period_end.value,p_pay_date:form.elements.pay_date.value,p_details:payload(),p_action:which,p_user_id:profile.id,p_payment_method:null,p_payment_reference:null});
      if(error){msg.textContent=error.message;msg.className='purchase-message error';msg.hidden=false;btn.disabled=false;btn.textContent=which==='SAVE_DRAFT'?'Save draft':current?.payroll_status==='FINALIZED'?'Update finalized payroll':'Finalize payroll';return;}
      msg.textContent=which==='SAVE_DRAFT'?'Draft saved. Entries retained.':'Payroll finalized.';msg.className='purchase-message';msg.hidden=false;if(which==='SAVE_DRAFT'){btn.disabled=false;btn.textContent='Save draft';form.dataset.manualPayrollEdits='false';}else await load();
    };
    panel.querySelector('#savePayrollDraft')?.addEventListener('click',()=>action('SAVE_DRAFT'));
    panel.querySelector('#finalizePayroll')?.addEventListener('click',()=>action('FINALIZE'));
    panel.querySelector('#refreshPayroll')?.addEventListener('click',async()=>{
      const btn=panel.querySelector('#refreshPayroll'),msg=panel.querySelector('#payrollMessage'),periodStart=form.elements.period_start.value,periodEnd=form.elements.period_end.value;
      if(form.dataset.manualPayrollEdits==='true'&&!confirm('Refresh payroll figures? Unsaved manual edits will be replaced.'))return;
      if(!periodStart||!periodEnd||periodEnd<periodStart){msg.textContent='Enter a valid salary period first.';msg.className='purchase-message error';msg.hidden=false;return;}
      btn.disabled=true;btn.textContent='Fetching…';msg.hidden=true;
      const{data:fetched,error:fetchError}=await supabase.rpc('get_salary_estimate_v2',{p_staff_id:sid,p_start:periodStart,p_end:periodEnd});
      if(fetchError){msg.textContent=fetchError.message;msg.className='purchase-message error';msg.hidden=false;btn.disabled=false;btn.textContent='↻ Fetch attendance data';return;}
      estimate=fetched;
      form.dataset.manualPayrollEdits='false';
      const fetchedAbsent=Number(fetched.absent_days||0)+Number(fetched.leave_days||0),fetchedHalf=Number(fetched.half_days||0);
      const complete=fetched.data_complete!==false&&Number(fetched.period_days||0)===num(form,'period_days');
      for(const [field,value] of Object.entries({present_days:Number(fetched.present_equivalent_days||0)+fetchedHalf/2,absent_days:fetchedAbsent,half_days:fetchedHalf,late_mins:fetched.late_mins,holiday_days:complete?holidayDutyDays(fetchedAbsent):fetched.holiday_duty_days,advance_deduction:fetched.advance_deduction,advance_installment_deduction:fetched.advance_installment_deduction,loan_deduct_this_month:fetched.loan_deduction,late_hours:fetched.deductible_late_hours}))if(form.elements[field]&&value!==undefined)form.elements[field].value=value;
      form.dataset.attendanceBalanced=complete?'true':'false';
      for(const field of ['absent_deduction','late_penalty','late_hours','half_day_deduction','holiday_days','holiday_pay'])form.elements[field].dataset.auto='true';
      updateAutoAbsence();updateAutoHolidayPay();updateAutoHalfDay();updateAutoLate();
      panel.querySelector('#payrollAttendanceStatus').textContent=Number(fetched.unrecorded_days||0)?Number(fetched.unrecorded_days)+' unrecorded':'Attendance fetched';
      const checked=new Set(transfers().filter(t=>t.include).map(t=>String(t.id))),oldAmounts=new Map(transfers().map(t=>[String(t.id),t.amount]));
      try{transferRows=await loadSalaryTransfers(supabase,sid,periodStart,periodEnd);transferError='';transferData=transferRows.map(p=>({id:Number(p.id),salary_record_id:p.salary_record_id,label:`Transfer · ${p.category} · ${new Date(p.extra_time_dispatches.extra_time_requests.requested_at).toLocaleDateString('en-IN')}`,amount:oldAmounts.get(String(p.id))??savedTransferAmounts.get(String(p.id))??Number(p.amount||0),include:p.status==='READY'?(oldAmounts.has(String(p.id))?checked.has(String(p.id)):true):p.salary_record_id===current?.id&&existingTransferIds.has(String(p.id)),status:p.status}));}catch(error){transferError=error.message;}
      panel.querySelector('#transferPayrollRows').innerHTML=transferMarkup();
      recalc();msg.textContent='Attendance refreshed.';msg.className='purchase-message';msg.hidden=false;btn.disabled=false;btn.textContent='↻ Fetch attendance data';
    });
    panel.querySelector('#markPayrollPaid')?.addEventListener('click',async()=>{
      const msg=panel.querySelector('#payrollMessage'),method=form.elements.payment_method.value,reference=form.elements.payment_reference.value.trim();
      if(JSON.stringify(payload())!==initialSummary){msg.textContent='Update finalized payroll before recording payment.';msg.className='purchase-message error';msg.hidden=false;return;}
      if(!confirm('Confirm that '+money(current.net_salary)+' was paid to '+person.name+'?'))return;
      const btn=panel.querySelector('#markPayrollPaid');btn.disabled=true;btn.textContent='Recording payment…';
      const{error:err}=await supabase.rpc('save_salary_payroll',{p_staff_id:sid,p_period_start:form.elements.period_start.value,p_period_end:form.elements.period_end.value,p_pay_date:form.elements.pay_date.value,p_details:current.payroll_details||{},p_action:'MARK_PAID',p_user_id:profile.id,p_payment_method:method,p_payment_reference:reference});
      if(err){msg.textContent=err.message;msg.className='purchase-message error';msg.hidden=false;btn.disabled=false;btn.textContent='Mark as paid';return;}await load();
    });
    const initialSummary=JSON.stringify(payload());
    panel.querySelector('#generatePayrollSummary')?.addEventListener('click',async()=>{
      const details=payload(),net=Math.round(Number(form.dataset.net||0));
      const rows=[['Basic salary',details.basic_salary],['Holiday pay',details.holiday_pay],['Absence deduction',-details.absent_deduction],['Half-day deduction',-details.half_day_deduction],['Late penalty',details.late_penalty_waived?0:-details.late_penalty],['Earlier petty advances',-details.advance_deduction],...(Number(details.advance_installment_deduction)>0?[['Approved advance EMI',-details.advance_installment_deduction]]:[]),...(Number(details.loan_deduct_this_month)>0?[['Loan deduction',-details.loan_deduct_this_month]]:[]),...([details.loan_prev_balance,details.loan_deduct_this_month,details.loan_remaining].some(x=>Number(x)>0)?[['Loan balance remaining',details.loan_remaining,'balance']]:[]),['Overtime / other credit',details.ot_credit],...details.extra_earnings.map(x=>[x.label||'Additional earning',Number(x.amount||0)]),...details.extra_deductions.map(x=>[x.label||'Additional deduction',-Number(x.amount||0)])];
      const button=panel.querySelector('#generatePayrollSummary');button.disabled=true;button.textContent='Opening summary…';
      try{const{showPayrollSummary}=await import('./payrollSummary.js');showPayrollSummary({staff:person.name,periodStart:form.elements.period_start.value,periodEnd:form.elements.period_end.value,payDate:form.elements.pay_date.value||'—',status:current&&JSON.stringify(details)===initialSummary&&net===Math.round(Number(current.net_salary||0))?current.payroll_status:'UNSAVED PREVIEW',rows,net});}
      catch(error){const msg=panel.querySelector('#payrollMessage');msg.textContent=error.message||'Could not open the salary summary.';msg.className='purchase-message error';msg.hidden=false;}
      finally{button.disabled=false;button.textContent='Generate salary summary';}
    });
    if(current?.id){const{data:audit}=await supabase.from('salary_payroll_audit').select('action,prior_status,new_status,created_at,actor_user_id,payroll_details').eq('salary_record_id',current.id).order('created_at',{ascending:false}).limit(20);const{data:actors}=audit?.length?await supabase.from('users').select('id,name').in('id',[...new Set(audit.map(a=>a.actor_user_id))]):{data:[]};const actorNames=new Map((actors||[]).map(a=>[a.id,a.name]));const target=panel.querySelector('#payrollAuditRows');if(target)target.innerHTML=audit?.length?audit.map(a=>{const d=a.payroll_details||{};return `<div class="salary-line"><span>${escapeHtml(a.action.replaceAll('_',' '))} · ${escapeHtml(a.prior_status||'new')} → ${escapeHtml(a.new_status)} · ${escapeHtml(actorNames.get(a.actor_user_id)||'Admin')} · ${escapeHtml(d.period_start||'')} – ${escapeHtml(d.period_end||'')} · ${money(d.calculated_net_salary)} · ${new Date(a.created_at).toLocaleString('en-IN')}</span></div>`}).join(''):'<p class="section-help">No audit entries yet.</p>';}
  };
  monthEl.addEventListener('change',()=>load(false));staffEl.addEventListener('change',()=>load(true));await load(true);await renderAdvancePanel(view,supabase,profile,userRow);
}

async function renderAdvancePanel(view,supabase,profile,userRow){
  const panel=view.querySelector('#advancePanel');if(!panel)return;
  const isOwner=profile.access_class==='ADMIN',isManager=['Manager','Ops Manager'].includes(profile.role);
  const outletId=isOwner?profile.context_outlet_id:userRow?.outlet_id||profile.outlet_id;
  let query=supabase.from('staff_advance_requests').select('id,staff_id,outlet_id,amount,installments,note,status,requested_at,decided_at,paid_at,mode,first_period,decision_note').order('requested_at',{ascending:false}).limit(100);
  if(outletId)query=query.eq('outlet_id',outletId);
  else if(!isOwner)query=query.eq('staff_id',userRow?.staff_id||0);
  const {data:requests,error}=await query;
  if(error){panel.innerHTML='<p class="form-error">Could not load advances: '+escapeHtml(error.message)+'</p>';return;}
  let names=new Map();
  if(isOwner){const{data}=await supabase.from('staff').select('id,name').in('id',[...new Set((requests||[]).map(x=>x.staff_id)),0]);names=new Map((data||[]).map(x=>[x.id,x.name]));}
  else if(isManager&&outletId){const{data}=await supabase.rpc('get_staff_roster',{p_outlet_id:outletId});names=new Map((data||[]).map(x=>[x.id,x.name]));}
  const money=n=>'₹'+Number(n||0).toLocaleString('en-IN',{maximumFractionDigits:2});
  const display=(requests||[]).filter(x=>isOwner||isManager||x.staff_id===userRow?.staff_id);
  const action=x=>{
    const own=x.staff_id===userRow?.staff_id;
    if(x.status==='REQUESTED'&&(isOwner||isManager)&&!own){
      if(!isOwner&&Number(x.amount)>500)return '<small>Owner approval required</small>';
      return `<button type="button" data-advance-action="approve" data-id="${x.id}">Approve</button><button type="button" data-advance-action="reject" data-id="${x.id}">Reject</button>`;
    }
    if(x.status==='APPROVED'&&(isOwner||isManager)&&!own)return `<select data-mode="${x.id}"><option>Cash</option><option>UPI</option></select><button type="button" data-advance-action="pay" data-id="${x.id}">Record payout</button>`;
    return '';
  };
  panel.innerHTML=`<section class="summary-section advance-panel"><div class="summary-section-title"><span></span><h3>Staff advances</h3></div>
    ${userRow?.staff_id?`<form id="requestAdvance" class="advance-request-form"><label class="summary-label">Amount ₹<input name="amount" type="number" min="1" step="0.01" required></label><label class="summary-label">Repay over<select name="installments"><option value="1">Next payroll · full amount</option>${Array.from({length:11},(_,i)=>i+2).map(n=>`<option value="${n}">${n} monthly installments</option>`).join('')}</select></label><label class="summary-label advance-note">Reason (optional)<input name="note" maxlength="500"></label><button class="primary" type="submit">Request advance</button></form>`:''}
    <p class="section-help">Manager approves up to ₹500; above ₹500 needs the owner. Approval does not move cash. Repayment starts in the salary period containing the payout and any unpaid installment carries forward.</p>
    <div id="advanceMessage" class="purchase-message" hidden></div>
    ${display.length?display.map(x=>`<div class="advance-item"><div><strong>${escapeHtml(names.get(x.staff_id)||(x.staff_id===userRow?.staff_id?profile.name:'Staff #'+x.staff_id))} · ${money(x.amount)}</strong><span>${escapeHtml(x.status)} · ${x.installments} ${x.installments===1?'payroll':'installments'} · ${escapeHtml(new Date(x.requested_at).toLocaleDateString('en-IN'))}${x.mode?' · '+escapeHtml(x.mode):''}</span>${x.note?`<small>${escapeHtml(x.note)}</small>`:''}</div><div class="advance-actions">${action(x)}</div></div>`).join(''):'<p class="section-help">No advance requests yet.</p>'}
  </section>`;
  const message=(value,bad=false)=>{const el=panel.querySelector('#advanceMessage');el.textContent=value;el.className='purchase-message'+(bad?' error':'');el.hidden=false;};
  const form=panel.querySelector('#requestAdvance');if(form)form.onsubmit=async e=>{e.preventDefault();const button=form.querySelector('button');button.disabled=true;const{error:err}=await supabase.rpc('request_staff_advance',{p_amount:Number(form.elements.amount.value),p_installments:Number(form.elements.installments.value),p_note:form.elements.note.value.trim()});if(err){message(err.message,true);button.disabled=false;}else await renderAdvancePanel(view,supabase,profile,userRow);};
  panel.querySelectorAll('[data-advance-action]').forEach(button=>button.onclick=async()=>{
    const id=button.dataset.id,operation=button.dataset.advanceAction;
    if(operation==='pay'&&!confirm('Confirm the money has actually been handed over? This records today’s payout.'))return;
    button.disabled=true;
    const args=operation==='pay'?{p_id:id,p_mode:panel.querySelector(`[data-mode="${id}"]`).value}:{p_id:id,p_approve:operation==='approve',p_note:''};
    const{error:err}=await supabase.rpc(operation==='pay'?'pay_staff_advance':'decide_staff_advance',args);
    if(err){message(err.message,true);button.disabled=false;}else await renderSalary(view,supabase,profile,'advances');
  });
}

async function renderAttendance(view, supabase, profile,selectedStaffId=null) {
  const history=profile._attendanceHistory||(profile._attendanceHistory={});
  if(profile.access_class==='ADMIN'&&selectedStaffId){const{data:person}=await supabase.from('staff').select('outlet_id').eq('id',selectedStaffId).maybeSingle();if(person)profile={...profile,context_outlet_id:person.outlet_id};}
  if(profile.access_class==='ADMIN'&&!profile.context_outlet_id){view.innerHTML='<span class="eyebrow">Café required</span><h2>Select a café</h2><p class="section-help">Choose a café from the top bar to use this operational screen.</p>';return;}
  const isOwner=profile.access_class==='ADMIN',isManager=['Manager','Ops Manager'].includes(profile.role),isAdmin=isOwner||isManager;
  const [{data:rawOutlets},{data:userRow}]=await Promise.all([
    isOwner?supabase.from('outlets').select('id,name,theme_key,theme_color').order('id'):Promise.resolve({data:[]}),
    supabase.from('users').select('staff_id,outlet_id').eq('id',profile.id).maybeSingle()
  ]);
  const outlets=allowedAdminOutlets(profile,rawOutlets);
  let outletId=Number((profile.access_class==='ADMIN'&&profile.context_outlet_id)||profile.outlet_id||outlets?.[0]?.id||1),staffId=!isAdmin?Number(userRow?.staff_id||0):selectedStaffId;
  const effectiveDate=async id=>{const {data,error}=await supabase.rpc('get_effective_business_day',{p_outlet_id:id,p_timestamp:new Date().toISOString()});if(error||!data)throw new Error(error?.message||'Could not determine the café business day.');return String(data);};
  let todayIST;try{todayIST=await effectiveDate(outletId);}catch(e){view.innerHTML='<span class="eyebrow">Attendance</span><h2>Business day unavailable</h2><p class="form-error">'+escapeHtml(e.message)+'</p>';return;}
  let yesterday=(()=>{const d=new Date(todayIST+'T12:00:00Z');d.setUTCDate(d.getUTCDate()-1);return d.toISOString().slice(0,10);})();
  let monthKey=todayIST.slice(0,7);
  if(!isOwner&&!userRow?.staff_id){view.innerHTML='<span class="eyebrow">Attendance</span><h2>Staff profile not linked</h2><p class="section-help">Ask an owner to link your CafeTracker user to your staff profile.</p>';return;}
  let filter=['today','yesterday','month'].includes(history.range)?history.range:'today',selectedMonth=/^\d{4}-(0[1-9]|1[0-2])$/.test(history.month||'')&&history.month<=monthKey?history.month:monthKey,staffRows=[];
  const attendanceMonthOptions=()=>{const[y,m]=monthKey.split('-').map(Number),[selectedYear,selectedNumber]=selectedMonth.split('-').map(Number);return monthOptions(selectedMonth,Math.max(24,(y-selectedYear)*12+m-selectedNumber+1),monthKey);};
  view.innerHTML=`
    <div class="attendance-page ${isAdmin?'attendance-admin':'attendance-staff'}">
      <div class="attendance-workspace-toggle"><button type="button" class="active" data-att-view="attendance">Attendance</button><button type="button" data-att-view="leave">Leave</button></div>
      <div id="attendancePanel">
      <div class="attendance-home-context"><div><span class="eyebrow">Today</span><strong id="attendanceTodayContext">Loading café day…</strong><small id="attendanceActionContext">Checking attendance status…</small></div></div>
      ${!isOwner?`<section class="attendance-checkin attendance-primary-action"><div><strong id="staffAttendanceStatus">Ready to check in</strong><span id="staffAttendanceHint">Take a photo to mark today’s attendance.</span></div><input id="attendancePhoto" type="file" accept="image/jpeg,image/png" capture="user" hidden><div id="earlyDutyOption" hidden><label>Duty type<select id="earlyDutyType"><option value="regular">Regular duty</option><option value="catering">Catering duty</option></select></label></div><button id="checkinBtn" class="primary" type="button" disabled>Take photo & check in</button><button id="attendanceEndBtn" class="secondary" type="button" hidden>Finish today’s duty</button><p id="checkinMsg" class="summary-inline-status" hidden></p></section>`:''}
      <div class="summary-title-row attendance-heading"><div><span class="eyebrow">${isAdmin?'Workforce':'History'}</span><h2>Attendance</h2><p id="attendanceContext">Today’s attendance</p></div><span class="summary-state" id="attendanceState">Loading…</span></div>

      <section class="attendance-filter-bar"><div class="attendance-tabs"><button data-range="today" class="${filter==='today'?'active':''}">Today</button><button data-range="yesterday" class="${filter==='yesterday'?'active':''}">Yesterday</button><button data-range="month" class="${filter==='month'?'active':''}">Monthly</button></div><div id="monthPickerWrap" class="attendance-month-navigation" ${filter==='month'?'':'hidden'}><button id="attPreviousMonth" class="ghost" type="button" aria-label="Previous month">‹</button><label class="summary-label attendance-month"><span>Month</span><select id="attMonth">${attendanceMonthOptions()}</select></label><button id="attNextMonth" class="ghost" type="button" aria-label="Next month" ${selectedMonth===monthKey?'disabled':''}>›</button></div></section>
      ${isAdmin?`<section class="summary-section compact"><div class="summary-section-title"><span></span><h3>Filter by staff</h3></div><label class="summary-label">Staff<select id="attStaff"><option value="">All staff</option></select></label></section>`:''}

      <div id="attendanceMessage" class="purchase-message" hidden></div>
      <div id="attendanceCorrection" class="attendance-correction" hidden>
        <div class="attendance-correction-card"><div class="section-heading"><div><span class="eyebrow">Correction</span><h3>Correct attendance</h3></div><button id="cancelCorrection" class="ghost" type="button">Cancel</button></div>
        <p id="correctionPerson" class="section-help"></p>
        <div class="form-grid"><label>Shift starts at<input id="correctionShift" type="time" ${isOwner?'':'disabled'}></label><label>Arrival time<input id="correctionTime" type="time"></label></div>
        <label>Attendance<select id="correctionStatus" ${isOwner?'':'disabled'}><option value="Present">Present · calculate lateness</option><option value="HalfDay">Half-day</option><option value="Absent">Absent</option><option value="Leave">Leave</option></select></label>
        <p class="section-help">This correction applies to this date. Lateness is calculated from the shift and arrival time. The original photo is retained.</p>
        <div id="correctionHistory" class="section-help"></div>
        <label>Reason<textarea id="correctionReason" rows="3" placeholder="Why is this correction needed?"></textarea></label>
        <button id="saveCorrection" class="primary" type="button">Save correction</button></div>
      </div>
      <div id="attendanceStats"></div>
      <details id="attendanceRecordsDisclosure" class="attendance-disclosure attendance-records" open><summary><span id="attendanceListTitle">Attendance</span><span class="disclosure-chevron">›</span></summary><div class="attendance-disclosure-body" id="attendanceList"><p class="section-help">Loading attendance…</p></div></details>
      </div>
      <div id="leavePanel" hidden>
        <div class="summary-title-row attendance-heading"><div><span class="eyebrow">Time off</span><h2>Leave</h2></div></div>
        ${userRow?.staff_id?`<section class="summary-section compact leave-request-card"><div class="summary-section-title"><span></span><h3>Request leave</h3></div><label class="summary-label full-field">Duration<select id="leaveType"><option value="LEAVE">Full day</option><option value="HALF_DAY">Half day</option></select></label><div class="leave-date-grid"><label class="summary-label"><span id="leaveStartLabel">From</span><input id="leaveStart" type="date"></label><label id="leaveEndWrap" class="summary-label">To<input id="leaveEnd" type="date"></label></div><div class="leave-request-total"><span>Number of days</span><strong id="leaveDaysRequested">—</strong></div><div id="leaveAllowance" class="leave-allowance" aria-live="polite"><p class="section-help">Loading leave allowance…</p></div><div id="leaveAllowanceWarning" class="leave-allowance-warning" role="status" hidden></div><label class="summary-label full-field">Reason<input id="leaveReason" placeholder="Reason (optional)"></label><button id="submitLeave" class="secondary" type="button">Submit leave request</button><div id="leaveMessage" class="purchase-message" hidden></div></section>`:''}
        <section class="summary-section"><div class="summary-section-title"><span></span><h3>${isAdmin?'Leave requests':'My leave requests'}</h3></div><div id="leaveReviewMessage" class="purchase-message" hidden></div><div id="leaveRequests"><p class="section-help">Loading leave requests…</p></div></section>
      </div>
    </div>`;
  const outletSelect=view.querySelector('#attOutlet'),staffSelect=view.querySelector('#attStaff'),monthInput=view.querySelector('#attMonth');
  const loadLeaveRequests=async()=>{const{data,error}=await supabase.rpc('get_leave_requests',{p_outlet_id:isAdmin?outletId:null});const box=view.querySelector('#leaveRequests');if(error){box.innerHTML='<p class="form-error">'+escapeHtml(error.message)+'</p>';return;}const rows=Array.isArray(data)?data:[];box.innerHTML=rows.length?rows.map(r=>`<div class="leave-row"><div><strong>${escapeHtml(r.staff_name||'Leave')}</strong><small>${escapeHtml(r.start_date)}${r.leave_type==='HALF_DAY'?'':' → '+escapeHtml(r.end_date)} · ${escapeHtml(({LEAVE:'Full day',HALF_DAY:'Half day',PAID_OFF:'Paid off'})[r.leave_type]||r.leave_type||'Leave')}</small>${r.reason?`<small>${escapeHtml(r.reason)}</small>`:''}</div><span class="soft-badge">${escapeHtml(r.status||'PENDING')}</span>${isAdmin&&r.status==='PENDING'?`<div class="leave-actions"><button class="secondary leave-review" data-id="${r.id}" data-status="APPROVED">Approve</button><button class="ghost leave-review" data-id="${r.id}" data-status="REJECTED">Reject</button></div>`:''}</div>`).join(''):'<div class="notice">No leave requests.</div>';box.querySelectorAll('.leave-review').forEach(btn=>btn.onclick=async()=>{btn.disabled=true;const{error}=await supabase.rpc('review_leave_request',{p_request_id:Number(btn.dataset.id),p_status:btn.dataset.status,p_review_note:null});const msg=view.querySelector('#leaveReviewMessage');msg.textContent=error?error.message:'Leave request '+btn.dataset.status.toLowerCase()+'.';msg.className='purchase-message '+(error?'error':'success');msg.hidden=false;if(error){btn.disabled=false;return;}await loadLeaveRequests();await updateLeaveAllowance();await refresh();});};
  const leaveType=view.querySelector('#leaveType'),leaveStart=view.querySelector('#leaveStart'),leaveEnd=view.querySelector('#leaveEnd');
  let allowanceRequest=0;
  const dayCount=(start,end)=>Math.round((new Date(end+'T00:00:00Z')-new Date(start+'T00:00:00Z'))/86400000)+1;
  const leaveDateLabel=date=>new Date(date+'T12:00:00Z').toLocaleDateString('en-GB',{day:'numeric',month:'short'});
  const updateLeaveAllowance=async()=>{
    if(!leaveType)return;
    const request=++allowanceRequest,hasDate=!!leaveStart.value,type=leaveType.value;
    const start=leaveStart.value||todayIST,end=type==='HALF_DAY'?start:(leaveEnd.value||start);
    const box=view.querySelector('#leaveAllowance'),warning=view.querySelector('#leaveAllowanceWarning'),days=view.querySelector('#leaveDaysRequested');
    warning.hidden=true;
    if(end<start||dayCount(start,end)>367){days.textContent='—';box.innerHTML='<p class="form-error">Choose a valid date range of up to one year.</p>';return;}
    const count=type==='HALF_DAY'?.5:dayCount(start,end);
    days.textContent=hasDate?count+(count===1?' day':' days'):'—';
    box.innerHTML='<p class="section-help">Checking leave allowance…</p>';
    const{data,error}=await supabase.rpc('get_leave_allowance',{p_start_date:start,p_end_date:end,p_leave_type:type});
    if(request!==allowanceRequest||!box.isConnected)return;
    if(error){box.innerHTML='<p class="form-error">'+escapeHtml(error.message)+'</p>';return;}
    const periods=data?.periods||[];
    box.innerHTML=periods.map(p=>`<div class="leave-allowance-item"><div><small>Salary month · ${escapeHtml(leaveDateLabel(p.period_start))} – ${escapeHtml(leaveDateLabel(p.period_end))}</small><strong>${Number(p.available_days)} ${Number(p.available_days)===1?'day':'days'} available</strong></div><span>${Number(p.used_days)} used · ${Number(p.pending_days)} pending</span></div>`).join('');
    const exceeded=hasDate?periods.filter(p=>p.exceeds_allowance):[];
    if(exceeded.length){warning.innerHTML=exceeded.map(p=>`<p><strong>${escapeHtml(leaveDateLabel(p.period_start))} – ${escapeHtml(leaveDateLabel(p.period_end))}: ${Number(p.projected_days_off)} days off</strong><br>This request exceeds the 3-day allowance. You will be paid only for days worked, at your basic salary ÷ 30 per day.</p>`).join('');warning.hidden=false;}
  };
  const syncLeaveDates=()=>{
    if(!leaveType)return;
    const half=leaveType.value==='HALF_DAY';
    view.querySelector('#leaveEndWrap').hidden=half;
    view.querySelector('#leaveStartLabel').textContent=half?'Date':'From';
    leaveEnd.min=leaveStart.value;
    if(half)leaveEnd.value=leaveStart.value;
    updateLeaveAllowance();
  };
  leaveType?.addEventListener('change',syncLeaveDates);leaveStart?.addEventListener('change',syncLeaveDates);leaveEnd?.addEventListener('change',updateLeaveAllowance);
  updateLeaveAllowance();
  const submitLeave=view.querySelector('#submitLeave');if(submitLeave)submitLeave.onclick=async()=>{
    const type=leaveType.value,start=leaveStart.value,end=type==='HALF_DAY'?start:(leaveEnd.value||start),reason=view.querySelector('#leaveReason').value.trim(),msg=view.querySelector('#leaveMessage');
    if(!start||end<start){msg.textContent=!start?'Choose a leave date.':'End date cannot be before start date.';msg.className='purchase-message error';msg.hidden=false;return;}
    submitLeave.disabled=true;
    const{error}=await supabase.rpc('submit_leave_request',{p_start_date:start,p_end_date:end,p_leave_type:type,p_reason:reason||null});
    submitLeave.disabled=false;
    if(error){msg.textContent=error.message;msg.className='purchase-message error';msg.hidden=false;return;}
    msg.textContent=(type==='HALF_DAY'?'Half-day':'Leave')+' request submitted.';msg.className='purchase-message success';msg.hidden=false;view.querySelector('#leaveReason').value='';await loadLeaveRequests();await updateLeaveAllowance();
  };
  loadLeaveRequests();
  const dateRange=()=>{if(filter==='today')return[todayIST,todayIST];if(filter==='yesterday')return[yesterday,yesterday];const[y,m]=selectedMonth.split('-').map(Number),last=new Date(Date.UTC(y,m,0)).getUTCDate();return[selectedMonth+'-01',selectedMonth+'-'+String(last).padStart(2,'0')];};
  const prettyTime=t=>t?String(t).slice(0,5):'—';
  const prettyDate=d=>new Date(d+'T12:00:00').toLocaleDateString('en-GB',{day:'2-digit',month:'short',year:filter==='month'?undefined:'numeric'});
  const statusLabel=r=>r.status==='LATE'?('Late · '+r.late_mins+' min'):r.status==='HALF_DAY'?(Number(r.late_mins)>0?'Half-day · '+r.late_mins+' min late':'Half-day'):({PRESENT:'On time',LEAVE:'Leave',HALF_DAY_LEAVE:'Half-day leave · no check-in',ABSENT:'Absent',WEEKLY_OFF:'Weekly off',UPCOMING:'Upcoming',NOT_CHECKED_IN:'Not checked in',NEEDS_REVIEW:'Needs review'})[r.status]||r.status;
  const statusClass=x=>({PRESENT:'ok',LATE:'warn',HALF_DAY:'warn',HALF_DAY_LEAVE:'info',LEAVE:'info',ABSENT:'bad',WEEKLY_OFF:'neutral',UPCOMING:'neutral',NOT_CHECKED_IN:'neutral',NEEDS_REVIEW:'bad'})[x]||'neutral';
  const loadStaff=async()=>{if(!isAdmin)return;const{data}=await supabase.rpc('get_staff_roster',{p_outlet_id:outletId});staffRows=data||[];if(isOwner&&staffId&&!staffRows.some(x=>Number(x.id)===Number(staffId))){const{data:archived}=await supabase.from('staff').select('id,name,outlet_id').eq('id',staffId).maybeSingle();if(archived)staffRows.push(archived);}staffSelect.innerHTML='<option value="">All staff</option>'+staffRows.map(x=>`<option value="${x.id}">${escapeHtml(x.name)}</option>`).join('');if(staffId)staffSelect.value=String(staffId);};
  const showAttendanceMessage=(message,type='error')=>{const box=view.querySelector('#attendanceMessage');box.textContent=message;box.className='purchase-message '+(type==='success'?'success':'error');box.hidden=false;if(type==='success')setTimeout(()=>{if(box.isConnected)box.hidden=true;},2200);};
  const openPhoto=async path=>{if(!path)return;if(/^https?:/i.test(path)){window.open(path,'_blank','noopener,noreferrer');return;}const{data,error}=await supabase.storage.from('attendance-photos').createSignedUrl(path,60);if(error)return showAttendanceMessage(error.message);window.open(data.signedUrl,'_blank','noopener,noreferrer');};
  let correctionRow=null;
  const closeCorrection=()=>{correctionRow=null;view.querySelector('#attendanceCorrection').hidden=true;view.querySelector('#correctionReason').value='';};
  view.querySelector('#cancelCorrection').onclick=closeCorrection;
  const correctionStatus=view.querySelector('#correctionStatus'),correctionTime=view.querySelector('#correctionTime');
  correctionStatus.onchange=()=>{const absent=['Absent','Leave'].includes(correctionStatus.value);correctionTime.disabled=absent;if(absent)correctionTime.value='';};
  const correctRow=async r=>{
    if(view.querySelector('#saveCorrection').disabled)return;
    try{
      const{data,error}=await supabase.rpc('get_attendance_correction_context',{p_staff_id:Number(r.staff_id),p_date:r.attendance_date});
      if(error||!data)throw new Error(error?.message||'Could not open attendance correction.');
      correctionRow={...r,expected:data.record||null};
      view.querySelector('#correctionPerson').textContent=r.staff_name+' · '+prettyDate(r.attendance_date);
      view.querySelector('#correctionShift').value=(data.shift_start||r.shift_start||'').slice(0,5);
      correctionTime.value=(data.record?.punch_time||'').slice(0,5);
      correctionStatus.value=isOwner?(data.record?.status==='HalfDay'&&!data.record?.manual_half_day?'Present':data.record?.status||'Present'):'Present';correctionStatus.onchange();
      view.querySelector('#correctionReason').value='';
      view.querySelector('#correctionHistory').innerHTML=(data.history||[]).map(h=>`<p><strong>${escapeHtml(h.reason)}</strong><br>${escapeHtml(h.before_record?.shift_start?.slice(0,5)||'—')} / ${escapeHtml(h.before_record?.punch_time?.slice(0,5)||'—')} → ${escapeHtml(h.after_record?.shift_start?.slice(0,5)||'—')} / ${escapeHtml(h.after_record?.punch_time?.slice(0,5)||'—')}</p>`).join('');
      const panel=view.querySelector('#attendanceCorrection');panel.hidden=false;panel.scrollIntoView?.({behavior:'smooth',block:'center'});
    }catch(error){showAttendanceMessage(error.message||'Could not open attendance correction.');}
  };
  view.querySelector('#saveCorrection').onclick=async()=>{
    if(!correctionRow)return;
    const row=correctionRow,newTime=correctionTime.value,shift=view.querySelector('#correctionShift').value,status=correctionStatus.value,
      reason=view.querySelector('#correctionReason').value.trim(),btn=view.querySelector('#saveCorrection'),cancel=view.querySelector('#cancelCorrection');
    const validTime=t=>/^([01]\d|2[0-3]):[0-5]\d$/.test(t);
    if(!validTime(shift))return showAttendanceMessage('Enter a valid shift start.');
    if(['Present','HalfDay'].includes(status)&&!validTime(newTime))return showAttendanceMessage('Enter a valid arrival time.');
    if(reason.length<3)return showAttendanceMessage('Enter a reason for the correction.');
    btn.disabled=true;cancel.disabled=true;btn.textContent='Saving…';
    try{
      const{error}=await supabase.rpc('save_attendance_correction',{p_staff_id:Number(row.staff_id),p_date:row.attendance_date,p_shift_start:shift+':00',
        p_punch_time:['Absent','Leave'].includes(status)?null:(newTime===(row.expected?.punch_time||'').slice(0,5)?row.expected.punch_time:newTime+':00'),p_status:status,p_reason:reason,p_expected:row.expected});
      if(error)throw error;
      closeCorrection();showAttendanceMessage('Attendance corrected.','success');await refresh();
    }catch(error){showAttendanceMessage(error.message||'Could not save attendance. Please retry.');}
    finally{btn.disabled=false;cancel.disabled=false;btn.textContent='Save correction';}
  };
  let attendanceRequest=0;
  const refresh=async()=>{
    const request=++attendanceRequest;
    const[startDate,endDate]=dateRange();view.querySelector('#attendanceState').textContent='Loading…';
    const [{data,error},sessionResult]=await Promise.all([
      supabase.rpc('get_attendance_calendar',{p_outlet_id:outletId,p_staff_id:staffId||null,p_start_date:startDate,p_end_date:endDate}),
      supabase.rpc('get_attendance_sessions',{p_outlet_id:outletId,p_staff_id:staffId||null,p_start:startDate,p_end:endDate})
    ]);
    const sessions=new Map((sessionResult.data||[]).map(x=>[x.staff_id+':'+x.date,x]));
    if(request!==attendanceRequest||!view.querySelector('#attendanceList'))return;
    if(error||sessionResult.error){view.querySelector('#attendanceList').innerHTML=`<p class="form-error">${escapeHtml((error||sessionResult.error).message)}</p>`;view.querySelector('#attendanceState').textContent='Error';return;}
    let attendanceAvatars=new Map();try{attendanceAvatars=await loadStaffAvatars(supabase,[...new Set((data||[]).map(r=>Number(r.staff_id)))]);}catch(error){console.warn(error.message);}
    if(request!==attendanceRequest||!view.querySelector('#attendanceList'))return;
    const rows=(data||[]).map(r=>({...r,session:sessions.get(r.staff_id+':'+r.attendance_date)})),counts={present:rows.filter(r=>['PRESENT','LATE','HALF_DAY','NEEDS_REVIEW'].includes(r.status)).length,late:rows.filter(r=>['LATE','HALF_DAY'].includes(r.status)&&Number(r.late_mins)>0).length,lateMins:rows.reduce((a,r)=>a+Number(r.late_mins||0),0),absent:rows.filter(r=>r.status==='ABSENT').length,leave:rows.filter(r=>r.status==='LEAVE').length,missing:rows.filter(r=>r.status==='NOT_CHECKED_IN').length,half:rows.filter(r=>['HALF_DAY','HALF_DAY_LEAVE'].includes(r.status)).length};
    view.querySelector('#attendanceStats').innerHTML=`<div class="attendance-stats"><div><strong>${counts.present}</strong><span>Present</span></div><div><strong>${counts.late}</strong><span>Late</span></div>${filter==='month'?`<div><strong>${counts.absent}</strong><span>Absent</span></div><div><strong>${counts.leave}</strong><span>Leave</span></div><div><strong>${counts.half}</strong><span>Half-day</span></div><div><strong>${counts.lateMins}</strong><span>Late min</span></div>`:`<div><strong>${counts.missing}</strong><span>Not in</span></div><div><strong>${counts.absent}</strong><span>Absent</span></div>`}</div>`;
    const outletName=isOwner?((outlets||[]).find(x=>Number(x.id)===Number(outletId))?.name||'Café'):(profile.outlets?.name||'Café');
    const dayLabel=new Date(todayIST+'T12:00:00').toLocaleDateString('en-GB',{weekday:'short',day:'2-digit',month:'short'});
    view.querySelector('#attendanceTodayContext').textContent=outletName+' · '+dayLabel;
    const reviewCount=rows.filter(r=>r.status==='NEEDS_REVIEW').length;
    const notInCount=rows.filter(r=>r.status==='NOT_CHECKED_IN').length;
    view.querySelector('#attendanceActionContext').textContent=filter!=='today'?'Viewing attendance history':!isAdmin?'':reviewCount?reviewCount+' attendance '+(reviewCount===1?'record needs':'records need')+' review':notInCount?notInCount+' '+(notInCount===1?'person has':'people have')+' not checked in':'No attendance action pending';
    view.querySelector('#attendanceContext').textContent=filter==='today'?'Today’s attendance':filter==='yesterday'?'Yesterday’s attendance':new Date(selectedMonth+'-01T12:00:00').toLocaleDateString('en-GB',{month:'long',year:'numeric'});
    view.querySelector('#attendanceState').textContent=rows.length+(filter==='month'?' calendar rows':' staff');view.querySelector('#attendanceListTitle').textContent=filter==='month'?'View daily attendance':'Attendance';const recordsDisclosure=view.querySelector('#attendanceRecordsDisclosure');if(recordsDisclosure)recordsDisclosure.open=filter!=='month';
    const priority={NEEDS_REVIEW:0,ABSENT:1,NOT_CHECKED_IN:2,LATE:3,HALF_DAY:4,HALF_DAY_LEAVE:5,LEAVE:6,PRESENT:7,WEEKLY_OFF:8,UPCOMING:9};
    const ordered=[...rows].sort((a,b)=>filter==='month'?(a.attendance_date.localeCompare(b.attendance_date)||a.staff_name.localeCompare(b.staff_name)):((priority[a.status]??9)-(priority[b.status]??9)||a.staff_name.localeCompare(b.staff_name)));
    view.querySelector('#attendanceList').innerHTML=ordered.length?ordered.map(r=>`<article class="attendance-row ${r.status==='NEEDS_REVIEW'?'attention':''}"><div class="attendance-main">${staffAvatar({id:r.staff_id,name:r.staff_name},{...attendanceAvatars.get(Number(r.staff_id)),checked_in:r.session?r.session.state==='on_duty':!!r.punch_time&&!(['ABSENT','LEAVE'].includes(r.status)),business_date:r.attendance_date},'small')}<div><div class="attendance-name">${escapeHtml(r.staff_name)}</div><div class="attendance-meta">${prettyDate(r.attendance_date)} · Shift ${prettyTime(r.shift_start)}</div></div></div><div class="attendance-result"><div class="attendance-time">${r.punch_time?prettyTime(r.punch_time):'—'}</div><span class="attendance-badge ${statusClass(r.status)}">${escapeHtml(statusLabel(r))}</span></div><div class="attendance-actions">${r.photo_url?'<button type="button" class="text-action photo-btn">View photo</button>':''}${isAdmin&&!r.session&&!r.is_future&&r.attendance_date<=todayIST&&(isOwner||(r.punch_time&&Number(r.staff_id)!==Number(userRow?.staff_id)&&r.photo_url&&r.attendance_date>=yesterday))?'<button type="button" class="text-action correct-btn">Correct</button>':''}</div>${r.session?attendanceSessionHtml(r.session,isOwner):''}</article>`).join(''):'<p class="section-help">No staff records for this period.</p>';
    bindAvatarImages(view);
    [...view.querySelectorAll('.attendance-row')].forEach((el,i)=>{const r=ordered[i];el.querySelector('.photo-btn')?.addEventListener('click',()=>openPhoto(r.photo_url));el.querySelector('.correct-btn')?.addEventListener('click',()=>correctRow(r));if(r.session)bindAttendanceSession(el,r.session,supabase,openPhoto,refresh);});
    if(!isOwner){const {data,error}=await supabase.rpc('get_photo_checkin_status'),btn=view.querySelector('#checkinBtn'),status=view.querySelector('#staffAttendanceStatus'),hint=view.querySelector('#staffAttendanceHint'),end=view.querySelector('#attendanceEndBtn');
      const state=data?.state||'not_in',resumable=!!data?.resumable_checkout;btn.dataset.state=state;btn.disabled=!!error||['legacy','completed'].includes(state);
      btn.textContent=({on_duty:'Take a break · check out',break:'Take photo & recheck in',completed:'Shift completed',legacy:'Checked in',not_in:'Take photo & check in'})[state];
      status.textContent=error?'Check-in status unavailable':resumable?'Checked out':({on_duty:'On duty',break:'On break',completed:'Shift completed',legacy:'Checked in',not_in:'Not checked in'})[state];
      hint.textContent=error?error.message:state==='legacy'?'Recorded before session tracking.':state==='not_in'?'Shift: '+prettyTime(data?.shift_start):resumable?'You can return with a selfie before '+attendanceClock(data?.close_at):'Café closing: '+attendanceClock(data?.close_at);
      end.hidden=!!error||resumable||!['break','on_duty'].includes(state);end.disabled=false;
      view.querySelector('#earlyDutyOption').hidden=!!error||!data?.early_option;
      if(!data?.early_option)view.querySelector('#earlyDutyType').value='regular';
    }
  };

  view.querySelectorAll('[data-att-view]').forEach(btn=>btn.onclick=()=>{const leave=btn.dataset.attView==='leave';view.querySelectorAll('[data-att-view]').forEach(b=>b.classList.toggle('active',b===btn));view.querySelector('#attendancePanel').hidden=leave;view.querySelector('#leavePanel').hidden=!leave;});
  if(isAdmin){await loadStaff();staffSelect.onchange=()=>{staffId=staffSelect.value?Number(staffSelect.value):null;return refresh();};}
  view.querySelectorAll('.attendance-tabs button').forEach(btn=>btn.onclick=()=>{filter=btn.dataset.range;history.range=filter;view.querySelectorAll('.attendance-tabs button').forEach(b=>b.classList.toggle('active',b===btn));view.querySelector('#monthPickerWrap').hidden=filter!=='month';return refresh();});
  const selectMonth=month=>{
    if(!/^\d{4}-(0[1-9]|1[0-2])$/.test(month)||month>monthKey)return;
    selectedMonth=month;
    history.month=selectedMonth;
    monthInput.innerHTML=attendanceMonthOptions();
    view.querySelector('#attNextMonth').disabled=selectedMonth===monthKey;
    return refresh();
  };
  monthInput.onchange=()=>selectMonth(monthInput.value||monthKey);
  const moveMonth=offset=>{const[y,m]=selectedMonth.split('-').map(Number);return selectMonth(new Date(Date.UTC(y,m-1+offset,1)).toISOString().slice(0,7));};
  view.querySelector('#attPreviousMonth').onclick=()=>moveMonth(-1);
  view.querySelector('#attNextMonth').onclick=()=>moveMonth(1);
  if(!isOwner){
    const photo=view.querySelector('#attendancePhoto'),btn=view.querySelector('#checkinBtn'),msg=view.querySelector('#checkinMsg');
    const end=view.querySelector('#attendanceEndBtn');
    const checkout=async action=>{
      if(action==='end'&&!confirm('Finished working for today? If you are only taking a break, cancel and use Take a break instead.'))return;
      if(action==='break'&&!confirm('Check out for a break? Take a new selfie when you return.'))return;
      btn.disabled=true;end.disabled=true;msg.hidden=true;
      const {error}=await supabase.rpc('attendance_checkout',{p_action:action});
      if(error){msg.textContent=error.message;msg.className='summary-inline-status bad';msg.hidden=false;btn.disabled=false;end.disabled=false;return;}
      await refresh();await refreshStaffAvatarElements(supabase,[Number(userRow.staff_id)]);
    };
    end.onclick=()=>checkout('end');
    btn.onclick=()=>btn.dataset.state==='on_duty'?checkout('break'):photo.click();
    photo.onchange=async()=>{
      const file=photo.files?.[0];if(!file||btn.disabled)return;
      btn.disabled=true;btn.textContent='Preparing selfie…';msg.hidden=true;
      let recorded=false;
      try{
        const prepared=await prepareAttendancePhoto(file),body=new FormData();
        body.append('photo',prepared,'attendance.jpg');body.append('duty_type',view.querySelector('#earlyDutyType').value);btn.textContent='Saving attendance…';
        const{data,error}=await supabase.functions.invoke('chaitracker-attendance',{body});
        if(error||!data?.ok){
          let detail=data?.error;
          if(!detail&&error?.context){try{detail=(await error.context.json()).error;}catch{}}
          throw new Error(detail||error?.message||'Check-in failed');
        }
        recorded=true;msg.textContent='Attendance recorded';msg.className='summary-inline-status ok';msg.hidden=false;btn.textContent='Checked in';
        await refresh();await refreshStaffAvatarElements(supabase,[Number(userRow.staff_id)]);
      }catch(error){
        msg.textContent=recorded?'Attendance recorded. Refresh to update the history.':attendancePhotoError(error);
        msg.className='summary-inline-status '+(recorded?'ok':'bad');msg.hidden=false;
        btn.disabled=recorded;btn.textContent=recorded?'Checked in':'Take photo & check in';
      }finally{photo.value='';}
    };
  }
  await refresh();
}

