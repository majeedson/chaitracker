// Draft assignment editor: does not change live admin access.
// Remove draft naming only when server-side enforcement is verified.
export async function mountAdminOutletDrafts({supabase,list,adminRows,outlets}) {
  const document=list.ownerDocument;
  const controls = adminRows.map((admin,index) => {
    if (admin.deleted_at) return null;
    const section=document.createElement('section');
    section.className='access-domain-list';
    const heading=document.createElement('h4');heading.textContent='Café access';
    section.append(heading);list.children[index]?.append(section);
    if(admin.is_super_user) {
      section.append('All cafés — Super User');return null;
    }
    section.append('Loading draft access…');
    return {admin,section,heading};
  }).filter(Boolean);
  if(!controls.length) return;
  const {data,error}=await supabase.rpc('superuser_get_admin_outlet_drafts');
  for(const {admin,section,heading} of controls) {
    if(!section.isConnected) continue;
    section.replaceChildren(heading);
    if(error) {
      const message=document.createElement('p');message.className='form-error';
      message.textContent='Café assignment drafts are unavailable. Live access has not changed.';
      section.append(message);continue;
    }
    const draft=(data||[]).find(row=>row.admin_id===admin.id);
    if(!draft) {section.append('Café assignment unavailable.');continue;}
    const note=document.createElement('p');note.className='hint';
    note.textContent='Draft only — live access is unchanged until security enforcement is enabled.';
    const allLabel=document.createElement('label');allLabel.className='onboard-confirm';
    const all=document.createElement('input');all.type='checkbox';all.checked=draft.all_cafes;
    allLabel.append(all,' All cafés (including future cafés)');
    const selected=new Set((draft.outlet_ids||[]).map(Number));
    const choices=document.createElement('div');choices.className='access-domain-list';
    const inputs=outlets.map(outlet=>{
      const label=document.createElement('label');label.className='onboard-confirm';
      const input=document.createElement('input');input.type='checkbox';input.value=String(outlet.id);
      input.checked=selected.has(Number(outlet.id));label.append(input,' '+outlet.name);choices.append(label);
      return input;
    });
    const button=document.createElement('button');button.type='button';button.className='secondary';button.textContent='Save draft';
    const status=document.createElement('div');status.setAttribute('role','status');
    const refresh=()=>{choices.hidden=all.checked;inputs.forEach(input=>input.disabled=all.checked);button.disabled=!all.checked&&!inputs.some(input=>input.checked);};
    all.onchange=refresh;inputs.forEach(input=>input.onchange=refresh);
    button.onclick=async()=>{
      const ids=all.checked?[]:inputs.filter(input=>input.checked).map(input=>Number(input.value));
      const mode=all.checked;
      button.disabled=true;all.disabled=true;inputs.forEach(input=>input.disabled=true);
      status.textContent='Saving…';
      try {
        const {error}=await supabase.rpc('superuser_set_admin_outlet_draft',{p_admin_id:admin.id,p_all_cafes:mode,p_outlet_ids:ids});
        if(error)throw error;
        status.className='hint';status.textContent='Draft saved. Live access is unchanged.';
      } catch(error) {
        status.className='form-error';status.textContent=error.message||'Unable to save draft.';
      } finally {
        all.disabled=false;refresh();
      }
    };
    section.append(note,allLabel,choices,button,status);refresh();
  }
}
