export const APP_DOMAINS=[
  ['orders','Orders','Purchase suggestions and order checklist'],
  ['purchase','Purchases','Record purchases and invoices'],
  ['extra-time','Transfers','Request, dispatch and receive transfers'],
  ['summary','Daily Summary','Sales, expenses and daily closing'],
  ['cigarettes','Cigarettes','Cigarette orders, purchases, POS sales and daily stock check'],
  ['stock','Stock','Record daily and monthly stock counts'],
  ['delta','Delta','Compare café stock counts']
];
export function roleModuleAccess(role='Staff',accessClass='STAFF'){
  const admin=accessClass==='ADMIN',manager=['Manager','Ops Manager'].includes(role);
  return Object.fromEntries(['dashboard','credits','attendance','salary','cigarettes','stock','orders','purchase','extra-time','summary','delta','people','my-profile'].map(id=>[id,id==='my-profile'?!admin:admin||['attendance','salary','cigarettes','stock','orders','purchase','extra-time'].includes(id)||(manager&&id==='summary')]));
}
export const OUTLET_DOMAINS=[['dashboard','Business dashboard'],['credits','Credits'],...APP_DOMAINS.map(([id,label])=>[id,label])];
export function outletModuleEnabled(profile,id){
  if(profile.is_super_user||!OUTLET_DOMAINS.some(([key])=>key===id))return true;
  const outlets=profile.module_outlets;
  if(!Array.isArray(outlets))return true;
  const selected=profile.access_class==='ADMIN'?profile.context_outlet_id:profile.outlet_id;
  const relevant=selected?outlets.filter(o=>Number(o.id)===Number(selected)):outlets;
  return relevant.length>0&&relevant.every(o=>o.enabled_modules?.[id]!==false);
}
export function effectiveModuleAccess(profile){
  const defaults=roleModuleAccess(profile.role,profile.access_class);
  if(profile.access_class==='ADMIN')return {...defaults,...Object.fromEntries(OUTLET_DOMAINS.map(([id])=>[id,defaults[id]&&outletModuleEnabled(profile,id)]))};
  const custom=profile.permissions?.module_access;
  return {...defaults,...Object.fromEntries(APP_DOMAINS.map(([id])=>[id,(typeof custom?.[id]==='boolean'?custom[id]:defaults[id])&&outletModuleEnabled(profile,id)]))};
}
export const hasModuleAccess=(profile,id)=>effectiveModuleAccess(profile)[id]===true;

