const {JSDOM}=require('jsdom'); const fs=require('fs');
const html=fs.readFileSync(require('path').join(__dirname,'../../index.html'),'utf8');
const appjs=fs.readFileSync('/tmp/app.js','utf8');
const scenario=process.argv[2]||'faults';
const today=new Date(); const iso=d=>d.toISOString().slice(0,10);
const plus=n=>iso(new Date(Date.now()+n*864e5));
const fx={
  devices:[],faults:[],services:[],audits:[],hospital_locations:[],generator_fuel_logs:[],generator_maintenance:[],
  generators:[{id:'g1',asset_code:'001',name:'Main Generator - FG Wilson P150-5',hour_meter_reading:null,asset_id:'a1'}],
  generator_faults:[], generator_service_schedules:[{id:'s1',generator_id:'g1',task_name:'Routine',interval_hours:500,interval_months:12,next_due_date:null,next_due_hours:null}],
  app_user_roles:{role:'biomedical'},
  asset_work_orders:[{id:'w1',asset_id:'a1',priority:'urgent',status:'open',description:'Engine will not start <img src=x onerror=alert(1)>',reporter_name:'Nurse Ada',reported_at:new Date(Date.now()-2*864e5).toISOString()}],
  assets:[{id:'a1',asset_code:'GEN-001',name:'Main Generator',critical:true,department_id:'d1',operational_status:'in_service'},{id:'a2',asset_code:'CH-000001',name:'Patient monitor',critical:false,department_id:'d1',operational_status:'in_service'}],
  departments:[{id:'d1',name:'Biomedical Engineering'}]
};
if(scenario==='due'){fx.generator_service_schedules[0].next_due_date=plus(-5);fx.generators[0].hour_meter_reading=480;fx.generator_service_schedules[0].next_due_hours=500;fx.generator_faults=[{id:'f1',generator_id:'g1',reported_at:new Date().toISOString(),description:'Oil leak',priority:'Normal',status:'Reported'}];fx.asset_work_orders=[];}
if(scenario==='error'){fx.asset_work_orders=null;}
if(scenario==='clean'){fx.asset_work_orders=[];fx.generators=[];}
function builder(table){
  const b={}; ['select','eq','in','order','limit','neq','gte','lte','is','or','range'].forEach(m=>b[m]=()=>b);
  const res=()=>{ if(fx[table]===null) return {data:null,error:{message:'boom'}}; return {data:fx[table]||[],count:(fx[table]||[]).length,error:null}; };
  b.maybeSingle=async()=>({data:fx[table],error:null}); b.single=b.maybeSingle;
  b.then=(ok,bad)=>Promise.resolve(res()).then(ok,bad); return b;
}
const session={user:{id:'u1',email:'x@y.z'}};
const dom=new JSDOM(html.replace(/<script[^>]*src=[^>]*><\/script>/g,'').replace(/<script>window\.jsQR[^<]*<\/script>/,''),{url:'https://equipment-tracker-coral.vercel.app/#/',runScripts:'outside-only',pretendToBeVisual:true});
const w=dom.window; let authCb=null;
w.supabase={createClient:()=>({
  auth:{getSession:async()=>({data:{session}}),onAuthStateChange:cb=>{authCb=cb;return {data:{subscription:{unsubscribe(){}}}};},signOut:async()=>{}},
  from:builder, rpc:async()=>({data:null,error:null}),
  storage:{from:()=>({})} })};
w.qrcode=()=>({addData(){},make(){},createSvgTag(){return '<svg></svg>';}}); w.jsQR=()=>null; w.XLSX={};
Object.defineProperty(w.navigator,'serviceWorker',{value:{controller:null,register:()=>Promise.resolve({update(){},addEventListener(){}}),addEventListener(){},getRegistration:()=>Promise.resolve(null)}}); w.matchMedia=w.matchMedia||(()=>({matches:false,addEventListener(){}}));
w.scrollTo=()=>{}; w.alert=()=>{ w.__xss=true; };
try{ w.eval(appjs); }catch(e){ console.log('EVAL ERROR',e.message); process.exit(1); }
setTimeout(()=>{ const app=w.document.querySelector('#app'); const t=app?app.textContent.replace(/\s+/g,' '):'NO #app';
  console.log('--- scenario:',scenario); console.log(t.slice(0,700));
  console.log('XSS executed:',!!w.__xss,'| raw <img in DOM:',!!(app&&app.querySelector('img[onerror]')));
  const links=[...app.querySelectorAll('a.tag')].map(a=>a.getAttribute('href')); console.log('links:',links.join(', '));
  console.log('nav Equipment ->',(w.document.querySelector('nav a[data-nav=devices]')||{}).getAttribute&&w.document.querySelector('nav a[data-nav=devices]').getAttribute('href'),'|',w.document.querySelector('nav a[data-nav=devices]').textContent.trim());
  process.exit(0);},1500);
