// Runs the real index.html in jsdom against a fake Supabase client.
// Usage: node tests/ui/app.jsdom.js   (needs: npm i jsdom)
const {JSDOM}=require('jsdom'); const fs=require('fs'); const path=require('path');
const html=fs.readFileSync(path.join(__dirname,'../../index.html'),'utf8');
const appjs=[...html.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi)].pop()[1];
const ago=n=>new Date(Date.now()-n*864e5).toISOString();
let failures=0; const ok=(c,m)=>{console.log((c?'PASS ':'FAIL ')+m); if(!c)failures++;};

function makeEnv(hash,overrides){
  const fx={
    hospital_locations:[{id:'l1',name:'Maternity Ward',location_type:'ward',active:true,department_id:'d2'}],
    generators:[{id:'g1',asset_code:'001',name:'Main Generator',hour_meter_reading:480,asset_id:'a1',operational_status:'operational'}],
    generator_fuel_logs:[{id:'fu1',generator_id:'g1',refuelled_at:ago(2),quantity_litres:200,amount_paid_ngn:300000}],
    generator_maintenance:[],
    generator_faults:[{id:'gf1',generator_id:'g1',reported_at:ago(1),description:'Oil leak',priority:'Normal',status:'Reported'}],
    generator_service_schedules:[{id:'s1',generator_id:'g1',interval_hours:500,interval_months:12,next_due_date:null,next_due_hours:null,active:true}],
    app_user_roles:{role:'biomedical'},
    asset_work_orders:[
      {id:'w1',asset_id:'a2',work_order_type:'fault',priority:'normal',status:'open',description:'Blank screen <img src=x onerror=alert(1)>',reporter_name:'Divinw',reported_at:ago(1),completed_at:null},
      {id:'w2',asset_id:'a2',work_order_type:'fault',priority:'normal',status:'completed',description:'Power fault',reporter_name:'X',reported_at:ago(6),completed_at:ago(3),action_taken:'Replaced PSU',performed_by:'Eng',cost_ngn:40000}],
    assets:[{id:'a1',asset_code:'GEN-001',name:'Main Generator',critical:true,department_id:'d1',operational_status:'in_service'},{id:'a2',asset_code:'CH-000001',name:'Patient monitor',critical:false,department_id:'d2',operational_status:'in_service',replacement_cost:60000}],
    departments:[{id:'d1',name:'Biomedical Engineering'},{id:'d2',name:'Maternity Ward'}],
    asset_categories:[],asset_audit_logs:[],...overrides};
  const calls=[],updates=[];
  const builder=table=>{let upd=null;const b={};
    ['select','eq','in','order','limit','neq','gte','lte','gt','is','or','range','not'].forEach(m=>b[m]=(...a)=>{if(m==='eq'&&upd)upd.eq=a;return b;});
    b.update=p=>{upd={table,payload:p};updates.push(upd);return b;};
    b.maybeSingle=async()=>({data:fx[table],error:null});b.single=b.maybeSingle;
    b.then=(res,rej)=>{calls.push(table);return Promise.resolve(fx[table]===null?{data:null,error:{message:'boom'}}:{data:upd?null:(fx[table]||[]),count:(fx[table]||[]).length,error:null}).then(res,rej);};return b;};
  const dom=new JSDOM(html.replace(/<script[^>]*src=[^>]*><\/script>/g,''),{url:'https://equipment-tracker-coral.vercel.app/'+hash,runScripts:'outside-only',pretendToBeVisual:true});
  const w=dom.window;
  w.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:{user:{id:'u1',email:'eng@x.y'}}}}),onAuthStateChange:cb=>{setTimeout(()=>cb('SIGNED_IN',{user:{id:'u1',email:'eng@x.y'}}),0);return {data:{subscription:{unsubscribe(){}}}};},signOut:async()=>{}},from:builder,rpc:async()=>({data:null,error:null}),storage:{from:()=>({})}})};
  Object.defineProperty(w.navigator,'serviceWorker',{value:{controller:null,register:()=>Promise.resolve({update(){},addEventListener(){}}),addEventListener(){},getRegistration:()=>Promise.resolve(null)}});
  w.qrcode=()=>({addData(){},make(){},createSvgTag(){return '<svg></svg>';}});w.jsQR=()=>null;w.scrollTo=()=>{};w.matchMedia=()=>({matches:false,addEventListener(){}});
  w.__xss=false;w.alert=()=>{w.__xss=true;};
  w.eval(appjs);
  return {w,calls,updates,text:()=>w.document.querySelector('#app').textContent.replace(/\s+/g,' '),wait:ms=>new Promise(r=>setTimeout(r,ms))};
}

(async()=>{
  let e=makeEnv('#/');await e.wait(900);
  let t=e.text();
  ok(/Open asset faults/.test(t)&&/Patient monitor/.test(t),'Today lists the open fault on the patient monitor');
  ok(/Main Generator/.test(t)&&/Setup needed/.test(t),'Today shows the generator and flags the missing maintenance baseline');
  ok(!e.w.__xss&&!e.w.document.querySelector('#app img[onerror]'),'hostile text in a fault description is escaped');
  const tabs=[...e.w.document.querySelectorAll('nav.bar a')].map(a=>a.textContent.trim());
  ok(tabs.length===6&&/Faults/.test(tabs.join()),'bottom bar has six tabs including Faults ('+tabs.join(', ')+')');
  ok(e.w.document.querySelector('#faultBadge').textContent==='2'&&!e.w.document.querySelector('#faultBadge').hidden,'Faults tab badge shows 2 open faults');
  ok(e.w.document.querySelector('nav.bar').style.display!=='none','bottom bar visible on Today');
  ok(e.calls.length<=14,'loading uses '+e.calls.length+' queries in total (target <= 14)');

  e.w.location.hash='#/faults';await e.wait(200);t=e.text();
  ok(/Open \(2\)/.test(t)&&/Fixed, last 30 days \(1\)/.test(t),'Faults tab shows 2 open and 1 recently fixed');
  const fixBtn=e.w.document.querySelector('[data-act=faultUpdate][data-fix="1"]');
  ok(!!fixBtn,'each open fault has a Mark fixed button');
  fixBtn.click();await e.wait(150);
  const sheetText=e.w.document.querySelector('#sheet').textContent;
  ok(/Mark fixed/.test(sheetText)&&/What was done to fix it/.test(sheetText),'Mark fixed opens a form asking what was done');
  const form=e.w.document.querySelector('#sheet form');
  form.querySelector('[name=action]').value='Replaced display';form.querySelector('[name=by]').value='Eng Ade';
  form.dispatchEvent(new e.w.Event('submit',{cancelable:true,bubbles:true}));await e.wait(300);
  const u=e.updates.find(x=>x.table==='asset_work_orders');
  ok(u&&u.payload.status==='completed'&&u.payload.action_taken==='Replaced display'&&u.payload.performed_by==='Eng Ade'&&!!u.payload.completed_at,'saving marks the work order completed with action and engineer');
  ok(u&&u.eq&&u.eq[0]==='id','update targets the one work order');

  e=makeEnv('#/generators');await e.wait(700);t=e.text();
  ok(/Main Generator/.test(t)&&/Register generator/.test(t),'Generators screen lists the generator');
  ok(e.w.document.querySelector('nav.bar').style.display!=='none','bottom bar stays visible on Generators');
  ok(e.w.document.querySelector('nav.bar a[data-nav=generators]').getAttribute('href')==='#/generators','Generators tab stays inside the app');

  e=makeEnv('#/generator/g1');await e.wait(700);t=e.text();
  ok(/Report breakdown/.test(t)&&e.w.document.querySelector('nav.bar').style.display!=='none','generator record opens with bottom bar');
  ok(e.w.document.querySelector('nav.bar a[data-nav=devices]').getAttribute('href')==='#/assets','Equipment tab opens the asset register');

  e=makeEnv('#/devices');await e.wait(700);t=e.text();
  ok(/Today/.test(t)&&!/No medical equipment/.test(t),'old #/devices route falls back to Today');

  e=makeEnv('#/',{asset_work_orders:null});await e.wait(900);
  ok(/Some faults may be missing/.test(e.text())&&/Main Generator/.test(e.text()),'a fault loading failure shows a warning and the rest still loads');

  e=makeEnv('#/report');await e.wait(1200);t=e.text();
  ok(/Equipment report/.test(t)&&/Patient monitor/.test(t),'Monthly report shows registered equipment faults');
  console.log(failures?('\n'+failures+' FAILURE(S)'):'\nALL PASSED');process.exit(failures?1:0);
})();
