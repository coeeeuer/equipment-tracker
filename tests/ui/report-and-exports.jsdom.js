const {JSDOM}=require('jsdom'); const fs=require('fs');
const html=fs.readFileSync(require('path').join(__dirname,'../../index.html'),'utf8'); const appjs=[...html.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi)].pop()[1];
const nowIso=new Date().toISOString(); const ago=n=>new Date(Date.now()-n*864e5).toISOString();
const fx={devices:[],faults:[],services:[],audits:[],hospital_locations:[],
 generators:[{id:'g1',asset_code:'001',name:'Main Generator',hour_meter_reading:480,asset_id:'a1'}],
 generator_fuel_logs:[{generator_id:'g1',refuelled_at:ago(2),quantity_litres:200,amount_paid_ngn:300000}],
 generator_maintenance:[{generator_id:'g1',service_date:nowIso.slice(0,10),service_type:'Preventive maintenance',cost_ngn:50000}],
 generator_faults:[{id:'f1',generator_id:'g1',reported_at:ago(1),description:'Oil leak',priority:'Normal',status:'Reported'}],
 generator_service_schedules:[{id:'s1',generator_id:'g1',interval_hours:500,interval_months:12,next_due_date:nowIso.slice(0,10),next_due_hours:500}],
 app_user_roles:{role:'biomedical'},
 asset_work_orders:[{id:'w1',asset_id:'a2',work_order_type:'fault',priority:'normal',status:'open',description:'Blank screen',reporter_name:'Divinw',reported_at:ago(1),completed_at:null,cost_ngn:null},
                    {id:'w2',asset_id:'a2',work_order_type:'fault',priority:'normal',status:'completed',description:'Power fault',reporter_name:'X',reported_at:ago(4),completed_at:ago(2),cost_ngn:40000,action_taken:'Replaced PSU'}],
 assets:[{id:'a1',asset_code:'GEN-001',name:'Main Generator',critical:true,department_id:'d1',operational_status:'in_service'},{id:'a2',asset_code:'CH-000001',name:'Patient monitor',critical:false,department_id:'d2',operational_status:'in_service',replacement_cost:60000}],
 departments:[{id:'d1',name:'Biomedical Engineering'},{id:'d2',name:'Maternity Ward'}],
 asset_categories:[],asset_audit_logs:[{id:1,asset_id:'a2',action:'create',created_at:nowIso}]};
function builder(table){const b={};['select','eq','in','order','limit','neq','gte','lte','gt','is','or','range','not'].forEach(m=>b[m]=()=>b);
 b.maybeSingle=async()=>({data:fx[table],error:null});b.single=b.maybeSingle;
 b.then=(ok,bad)=>Promise.resolve({data:fx[table]||[],count:(fx[table]||[]).length,error:null}).then(ok,bad);return b;}
const dom=new JSDOM(html.replace(/<script[^>]*src=[^>]*><\/script>/g,''),{url:'https://equipment-tracker-coral.vercel.app/#/report',runScripts:'outside-only',pretendToBeVisual:true});
const w=dom.window;
w.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:{user:{id:'u1',email:'eng@x.y'}}}}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),signOut:async()=>{}},from:builder,rpc:async()=>({data:null,error:null}),storage:{from:()=>({})}})};
Object.defineProperty(w.navigator,'serviceWorker',{value:{controller:null,register:()=>Promise.resolve({update(){},addEventListener(){}}),addEventListener(){},getRegistration:()=>Promise.resolve(null)}});
w.qrcode=()=>({}); w.jsQR=()=>null; w.scrollTo=()=>{}; w.matchMedia=()=>({matches:false,addEventListener(){}});
const sheets=[]; w.XLSX={utils:{book_new:()=>({}),aoa_to_sheet:r=>({rows:r}),book_append_sheet:(wb,ws,n)=>sheets.push(n+':'+ws.rows.length)},writeFile:()=>{}};
w.eval(appjs);
const files={}; const blobs=[];
w.URL.createObjectURL=b=>{blobs.push(b);return 'blob:x'+(blobs.length-1);}; w.URL.revokeObjectURL=()=>{};
w.HTMLAnchorElement.prototype.click=function(){ files[this.download]=blobs[blobs.length-1]; };
const readBlob=b=>new Promise(r=>{const fr=new w.FileReader();fr.onload=()=>r(fr.result);fr.readAsText(b);});
w.location.hash='#/more';
setTimeout(async()=>{
  const menu=[...w.document.querySelectorAll('#app .tag .n')].map(x=>x.textContent); console.log('ACCOUNT MENU:',menu.join(' | '));
  console.log('DATA FOOTER:',[...w.document.querySelectorAll('#app .tag .m')].pop().textContent);
  for(const act of ['exportJson','exportCsv','handover']){ w.document.querySelector('[data-act='+act+']').click(); await new Promise(r=>setTimeout(r,600)); }
  const bk=Object.keys(files).find(k=>k.startsWith('hospital-backup')); const j=JSON.parse(await readBlob(files[bk]));
  console.log('BACKUP tables:',Object.entries(j.tables).map(([k,v])=>k+'='+v.length).join(', '));
  const csv=Object.keys(files).find(k=>k.startsWith('fault-log')); console.log('CSV:\n'+(await readBlob(files[csv])));
  console.log('XLSX sheets:',sheets.join(' | '));
  process.exit(0);},1800);
