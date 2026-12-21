export const workspaceMenu = {
  admin: {
    dashboard:'Главная', organizations:'Инспекционные органы', users:'Пользователи и роли',
    authorities:'Контрольный орган', installers:'Установщики', banners:'Баннеры',
    equipment:'Оборудование ГБО', laws:'Законы', registry:'Реестр ТС/ГБО',
    checks:'Проверки свидетельств', inspections:'Инспекции', certificates:'Свидетельства',
    imports:'XLSX импорт', notifications:'Уведомления', audit:'Журнал действий', blocks:'Блокировки',
  },
  inspector: {
    dashboard:'Рабочее место', organizations:'Организации', drafts:'Черновики',
    inspections:'Инспекции ГБО', quality:'Контроль качества', certificates:'Свидетельства',
  },
  control: {
    dashboard:'Рабочее место', registry:'Реестр ТС/ГБО', checks:'Проверки свидетельств',
    certificates:'Свидетельства', authorities:'Контрольный орган', audit:'Журнал действий',
  },
} as const;
export type WorkspaceQuery = {mode:string;section:string;page:number;status:string;item:string;org:string;code:string};
export function parseWorkspace(raw:string): WorkspaceQuery | null {
  const path=/^\/workspace\/(admin|inspector|control)\/([a-z]+)(?:\?([A-Za-z0-9=&-]{1,180}))?$/.exec(raw);
  if(!path || !Object.hasOwn(workspaceMenu[path[1] as keyof typeof workspaceMenu],path[2])) return null;
  const qs=new URLSearchParams(path[3] ?? '');
  for(const k of qs.keys()) if(!['page','status','item','org','code'].includes(k)||qs.getAll(k).length!==1) return null;
  const page=qs.get('page') ?? '0',status=qs.get('status') ?? '', item=qs.get('item') ?? '',
    org=qs.get('org') ?? '', code=qs.get('code') ?? '';
  if(!/^[0-9]{1,4}$/.test(page) || !/^[a-z-]{0,24}$/.test(status) || !/^(?:[a-f0-9]{32})?$/.test(item) ||
    !/^(?:[a-f0-9]{32})?$/.test(org) || !/^[A-Z0-9-]{0,16}$/.test(code)) return null;
  if(item&&(status||org||code||page!=='0')) return null;
  return {mode:path[1],section:path[2],page:Number(page),status,item,org,code};
}
export const reviewerWorkspaceHtml = `<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>ЕРСИ ГБО · Кабинет проверяющего</title><link rel="stylesheet" href="/workspace.css"></head><body>
<section id="login-screen" class="login-screen"><form id="login" class="login-panel"><div class="brand">ЕРСИ ГБО</div><h1>Кабинет проверяющего</h1><p>Один вход для трёх режимов просмотра.</p><label>Имя пользователя<input name="username" required maxlength="64" autocomplete="username"></label><label>Пароль<input name="password" type="password" required maxlength="72" autocomplete="current-password"></label><button class="primary" type="submit">Войти</button><p id="login-error" role="status"></p></form></section>
<div class="shell" id="workspace" hidden><aside class="sidebar"><div class="brand">ЕРСИ ГБО</div><div class="role-title">Режим просмотра</div><nav id="roles" aria-label="Роли"><button data-role="admin">Админ</button><button data-role="inspector">Инспектор</button><button data-role="control">Контрольный орган</button></nav><div class="role-title sections-title">Разделы</div><nav id="sections" aria-label="Разделы"></nav><button id="exit" class="exit">Выйти</button></aside>
<main class="content"><header class="top"><div><p id="breadcrumb"></p><h1 id="title"></h1></div><span class="readonly">Только просмотр</span></header>
<div id="filter-box"></div><p id="notice" role="status"></p><div id="panel"></div><nav id="paging" class="paging" aria-label="Страницы"></nav><p class="foot">Данные в карточках обезличены. Оригиналы доступны только для выданных свидетельств; изменять записи нельзя.</p></main></div>
<script src="/workspace.js" defer></script></body></html>`;
export const reviewerWorkspaceCss = `
:root{--green:#007a4d;--dark:#003c2b;--mint:#eff7f3;--line:#ddebe5;--text:#173a30;--muted:#546f62;--card:#fff}*{box-sizing:border-box}html,body{min-width:300px}body{margin:0;background:var(--mint);color:var(--text);font:15px Arial,Helvetica,sans-serif}[hidden]{display:none!important}button,input,select{font:inherit}button{cursor:pointer}button:disabled{cursor:not-allowed;opacity:.5}button:focus-visible,input:focus-visible,select:focus-visible{outline:3px solid #52ac88;outline-offset:2px}.shell{display:grid;grid-template-columns:248px minmax(0,1fr);min-height:100vh}.sidebar{padding:24px 17px;background:var(--dark);color:#fff}.brand{font-weight:800;font-size:22px;margin-bottom:18px}.role-title{font-size:12px;color:#b7d6c8;text-transform:uppercase;letter-spacing:.05em;margin:12px 0 8px}.sections-title{margin-top:22px}.sidebar nav{display:grid;gap:4px}.sidebar button{border:0;color:white;border-radius:8px;text-align:left;background:rgba(255,255,255,.08);font-weight:600;padding:9px 10px}.sidebar button[aria-current=true]{background:#fff;color:var(--dark)}.sidebar .exit{margin-top:20px;background:transparent;border:1px solid #9dc9b6}.content{width:100%;max-width:1450px;margin:auto;align-self:start;padding:25px 28px}.top{display:flex;gap:10px;justify-content:space-between;align-items:flex-end;margin-bottom:18px}.top p{margin:0 0 6px;color:var(--muted);font-size:13px}.top h1,.login-panel h1{font-size:clamp(25px,4vw,34px);margin:0}.readonly{white-space:nowrap;background:#e3f0e9;padding:7px 11px;border:1px solid #c4e0d1;border-radius:18px;font-size:12px;font-weight:700}.primary,.secondary{display:inline-block;text-decoration:none;border-radius:9px;padding:10px 13px;font-weight:700;border:1px solid var(--line);background:white;color:var(--green)}.primary{background:var(--green);border-color:var(--green);color:white}.filters{display:flex;align-items:end;flex-wrap:wrap;gap:10px;background:white;padding:13px 15px;border:1px solid var(--line);border-radius:12px}.filters label,.login-panel label{display:grid;gap:6px;font-size:13px;font-weight:700}input,select{min-height:38px;border:1px solid #cedfd5;border-radius:8px;padding:8px 10px;background:white;color:var(--text)}.filters input{width:min(210px,100%)}.table-wrap,.detail,.empty,.stat{border:1px solid var(--line);border-radius:12px;background:white}.table-wrap{overflow:auto}table{width:100%;border-collapse:collapse;text-align:left}th,td{padding:13px 14px;border-bottom:1px solid var(--line);vertical-align:middle}th{background:#f8fbf9;color:var(--muted);font-weight:700;font-size:12px}td{font-size:14px}tbody tr:last-child td{border-bottom:0}.badge{display:inline-block;border-radius:15px;padding:4px 9px;background:#edf3ee;font-size:12px;color:#285745}.badge[data-status=approved],.badge[data-status=active]{background:#e0f4e8}.badge[data-status=rejected],.badge[data-status=revoked]{background:#fcebea;color:#8a3935}.detail,.empty,.stat{padding:18px 20px}.detail h2{margin:5px 0 12px}.detail-actions,.paging{display:flex;gap:8px;flex-wrap:wrap;margin:12px 0}.detail dl{display:grid;grid-template-columns:minmax(140px,1fr) 1fr;gap:10px 15px;padding:10px 0;margin:0}.detail dt{color:var(--muted)}.detail dd{margin:0;font-weight:600}.stat-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:12px}.stat strong{display:block;margin:8px 0 0;font-size:25px}.foot,#notice{font-size:13px;color:var(--muted)}#notice:empty,#login-error:empty{display:none}.login-screen{min-height:100dvh;display:grid;place-items:center;padding:18px;background:linear-gradient(135deg,#003c2b 0 42%,#eff7f3 42% 100%)}.login-panel{width:min(100%,440px);border:1px solid var(--line);border-radius:18px;background:white;padding:26px 32px;box-shadow:0 12px 50px #003c2b35}.login-panel .brand{color:var(--green)}.login-panel label{margin:12px 0}.login-panel .primary{width:100%;margin-top:8px}
.document-gallery{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:12px;margin:10px 0}.document-tile{margin:0;border:1px solid var(--line);border-radius:10px;background:#f8fbf9;overflow:hidden;min-width:0}.document-tile a{display:block;text-decoration:none;color:var(--green);font-weight:700}.document-tile img{width:100%;height:180px;object-fit:contain;background:#edf5ef;display:block}.document-tile figcaption{padding:10px 12px}.document-tile a:focus-visible{outline:3px solid #52ac88;outline-offset:-4px}.document-pager{margin:10px 0}
@media(max-width:760px){.shell{grid-template-columns:1fr}.sidebar{padding:12px}.sidebar .brand{margin-bottom:6px}.sidebar #roles,.sidebar #sections{display:flex;overflow:auto;gap:5px}.sidebar nav button{white-space:nowrap}.sections-title,.sidebar .exit{margin-top:9px}.content{padding:14px 12px}.top{align-items:flex-start}.readonly{padding:5px 7px}.filters label{flex:1 1 140px}.filters input,.filters select{width:100%}th,td{padding:9px 8px}.detail{padding:13px 15px}}
`;
export const reviewerWorkspaceJs = 'const MENU='+JSON.stringify(workspaceMenu)+';\n'+String.raw`
const roles={admin:'Админ',inspector:'Инспектор',control:'Контрольный орган'};
const labels={active:'Действует',inactive:'Неактивен',draft:'Черновик',submitted:'На контроле качества','quality-approved':'На утверждении',approved:'Утверждена',rejected:'На доработке',revoked:'Отозвано',expired:'Истекло',other:'Другой статус',metric:'Сводка',pending:'В очереди',done:'Завершено',failed:'Ошибки',enabled:'Включено',disabled:'Выключено'};
const filters={organizations:['active','inactive'],authorities:['active','inactive'],installers:['active','inactive'],inspections:['draft','submitted','quality-approved','approved','rejected'],drafts:['draft'],quality:['submitted','quality-approved','approved','rejected'],certificates:['active','expired','revoked'],registry:['active','expired','revoked'],banners:['enabled','disabled'],equipment:['enabled','disabled'],laws:['enabled','disabled'],imports:['pending','done','failed']};
const related=['organizations','authorities','installers'];
const documentSection=document.getElementById('workspace'), login=document.getElementById('login'), panel=document.getElementById('panel'), notice=document.getElementById('notice'), paging=document.getElementById('paging'), filterBox=document.getElementById('filter-box');
let state=null, revision=0, freshness=0, pending=null;
const channel=typeof BroadcastChannel==='function'?new BroadcastChannel('ersi-reviewer-local-session'):null;
const defaults={section:'dashboard',page:0,status:'',code:'',org:'',item:''};
function el(tag,text,cls){const n=document.createElement(tag);if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n;}
function button(text,onClick,cls='secondary'){const b=el('button',text,cls);b.type='button';b.onclick=onClick;return b;}
function clear(){revision++;clearTimeout(freshness); pending?.abort(); panel.replaceChildren(); paging.replaceChildren();}
function close(message){clear();state=null;documentSection.hidden=true;document.getElementById('login-screen').hidden=false;document.getElementById('login-error').textContent=message||'';}
function lease(n){clearTimeout(freshness);freshness=setTimeout(()=>{if(n===revision)close('Не удалось подтвердить доступ. Войдите заново.');},25000);}
async function get(path,options={},signal){
  const controller=new AbortController(), abort=()=>controller.abort();
  signal?.addEventListener('abort',abort,{once:true});
  if(signal?.aborted)controller.abort();
  const timer=setTimeout(abort,5000);
  try {const response=await fetch(path,{...options,signal:controller.signal,cache:'no-store',redirect:'error'});
    if(!response.ok)throw Object.assign(Error('Данные недоступны'),{status:response.status});
    return await response.json();
  } finally {clearTimeout(timer);signal?.removeEventListener('abort',abort);}
}
function jump(changes,reset=false){
  state={...(reset?{...defaults,mode:state.mode}:state),...changes}; show();
}
function browse(section,org=''){jump({section,org},true);}
function nav(){
  for(const b of document.querySelectorAll('[data-role]'))b.setAttribute('aria-current',String(b.dataset.role===state.mode));
  const nav=document.getElementById('sections');nav.replaceChildren();
  for(const [k,label] of Object.entries(MENU[state.mode])){
    const b=button(label,()=>browse(k),'');b.setAttribute('aria-current',String(k===state.section));nav.append(b);
  }
  document.getElementById('breadcrumb').textContent=roles[state.mode]+' / '+MENU[state.mode][state.section];
  document.getElementById('title').textContent=state.item?'Карточка записи':MENU[state.mode][state.section];
}
function drawFilters(){
  filterBox.replaceChildren();
  if(state.item||state.section==='dashboard')return;
  const f=el('form',undefined,'filters'), label=el('label','Код записи'), input=el('input');
  input.placeholder='Например, INS-…';input.value=state.code;input.maxLength=16;input.autocomplete='off';label.append(input);f.append(label);
  const names=filters[state.section]||[];let select=null;
  if(names.length){const l=el('label','Статус');select=el('select');const all=el('option','Все статусы');all.value='';select.append(all);
    for(const name of names){const o=el('option',labels[name]);o.value=name;select.append(o);} select.value=state.status;l.append(select);f.append(l);}
  const submit=el('button','Найти','primary');submit.type='submit';f.append(submit,button(state.org?'Снять фильтр организации':'Сбросить',()=>browse(state.section)));
  if(state.org)f.append(el('span','Выбрана организация','readonly'));
  f.onsubmit=e=>{e.preventDefault();const code=input.value.trim().toUpperCase();if(!/^[A-Z0-9-]{0,16}$/.test(code)){notice.textContent='Используй код записи из кабинета, без личных данных.';return;}jump({code,status:select?.value||'',page:0,item:''});};
  filterBox.append(f);
}
function drawDetail(row){
  const box=el('section',undefined,'detail');box.append(el('h2',row.label),el('p',row.code+' · '+(labels[row.status]||'Только просмотр')));
  const certificate=['registry','certificates'].includes(state.section);
  const dl=el('dl');for(const [a,b] of row.details||[]){if(certificate&&a==='Оригинал, QR и номер')continue;dl.append(el('dt',a),el('dd',b));}box.append(dl);
  if(certificate){
    const n=revision,docs=el('section');docs.append(el('h3','Выданное свидетельство'));
    const list=el('div',undefined,'document-gallery'), pager=el('div',undefined,'document-pager');
    docs.append(list,pager);box.append(docs);
    let page=0,first=true;
    async function thumbnails(queue){
      for(const job of queue){
        if(n!==revision||document.hidden) return;
        await new Promise(done=>{
          let timeout;
          const finish=()=>{clearTimeout(timeout);job.img.onload=null;job.img.onerror=null;done();};
          job.img.onload=finish;
          job.img.onerror=()=>{job.img.remove();finish();};
          timeout=setTimeout(()=>{job.img.removeAttribute('src');job.img.remove();finish();},9500);
          job.img.src=job.href;
        });
      }
    }
    async function gallery(){
      if(n!==revision)return;
      pager.replaceChildren(el('span','Загружаю файлы…'));
      try{
        const data=await get('/issued-documents/'+row.ref+'?page='+page,{},pending?.signal);
        if(n!==revision||document.hidden)return;
        list.querySelector('.gallery-empty')?.remove();
        const queue=[];
        for(const file of data.documents){
          if(!/^[a-f0-9]{32}$/.test(file.ref))continue;
          const href='/issued-documents/'+row.ref+'/'+file.ref;
          const tile=el('figure',undefined,'document-tile'),link=el('a');
          link.href=href;link.target='_blank';link.rel='noopener noreferrer';
          if(['image/jpeg','image/png','image/webp','image/gif'].includes(file.mime)){
            const img=el('img');img.alt=file.label;img.decoding='async';img.referrerPolicy='no-referrer';
            link.append(img);queue.push({img,href});
          }
          link.append(el('figcaption',file.label));tile.append(link);list.append(tile);
        }
        if(first&&!list.children.length&&!data.more)list.append(el('p','В реестре нет сохранённого файла выданного свидетельства, доступного для просмотра.','gallery-empty'));
        first=false;pager.replaceChildren();
        // Begin loading this page sequentially to keep document streams bounded.
        await thumbnails(queue);
        if(n!==revision||document.hidden)return;
        if(data.more)pager.append(button('Показать ещё файлы',()=>{page++;gallery();}));
      }catch{
        if(n===revision)pager.replaceChildren(el('span','Файлы временно недоступны.'),button('Повторить',gallery));
      }
    }
    gallery();
  }
  const actions=el('div',undefined,'detail-actions');actions.append(button('К списку',()=>jump({item:''})));
  if(related.includes(state.section)&&row.org){
    if(MENU[state.mode].inspections)actions.append(button('Инспекции организации',()=>browse('inspections',row.org)));
    if(MENU[state.mode].certificates)actions.append(button('Свидетельства организации',()=>browse('certificates',row.org)));
  }
  if(row.link&&MENU[state.mode].certificates&&(state.section==='inspections'||state.section==='drafts'||state.section==='quality'))
    actions.append(button('Открыть связанное свидетельство',()=>jump({section:'certificates',item:row.link},true)));
  box.append(actions);panel.append(box);
}
function drawTable(rows){
  if(!rows.length){panel.append(el('div','По этим фильтрам записей нет.','empty'));return;}
  const wrap=el('div',undefined,'table-wrap'), t=el('table'), head=el('thead'), tr=el('tr'), body=el('tbody');
  for(const x of ['Запись','Организация','Статус','Кратко','Просмотр'])tr.append(el('th',x));
  head.append(tr);t.append(head,body);
  for(const item of rows){const r=el('tr'), status=el('td'), chip=el('span',labels[item.status]||'Учтено','badge');chip.dataset.status=item.status;status.append(chip);
    const action=el('td');action.append(button('Открыть',()=>jump({item:item.ref})));
    r.append(el('td',item.label+' · '+item.code),el('td',item.orgCode||'—'),status,el('td',item.summary||'—'),action);body.append(r);}
  wrap.append(t);panel.append(wrap);
}
function drawDashboard(rows){
  const grid=el('div',undefined,'stat-grid');for(const row of rows){const box=el('section',undefined,'stat');box.append(el('span',row.label),el('strong',row.summary));grid.append(box);}panel.append(grid);
  const nav=el('div',undefined,'detail-actions');
  for(const k of ['organizations','inspections','drafts','quality','registry','certificates','checks'])if(MENU[state.mode][k])nav.append(button(MENU[state.mode][k],()=>browse(k)));
  panel.append(nav);
}
async function show(){
  clear();if(!state||document.visibilityState==='hidden')return;
  pending=new AbortController();const n=revision,c=pending, snapshot={...state};nav();drawFilters();notice.textContent='Загружаю…';
  const args=snapshot.item?{item:snapshot.item}:{page:snapshot.page,status:snapshot.status,org:snapshot.org,code:snapshot.code};
  const query=new URLSearchParams(Object.entries(args).filter(([,v])=>v!==''));
  try{
    const result=await get('/workspace/'+snapshot.mode+'/'+snapshot.section+'?'+query,{},c.signal);
    if(n!==revision||document.visibilityState==='hidden')return;
    notice.textContent='';
    if(snapshot.item){if(result.rows.length)drawDetail(result.rows[0]);else{panel.append(el('div','Запись больше недоступна.','empty'),button('К списку',()=>jump({item:''})));}}
    else if(snapshot.section==='dashboard')drawDashboard(result.rows);
    else{
      drawTable(result.rows);
      if(snapshot.page)paging.append(button('Предыдущая',()=>jump({page:snapshot.page-1})));
      paging.append(el('span','Страница '+(snapshot.page+1)));
      if(result.more)paging.append(button('Следующая',()=>jump({page:snapshot.page+1})));
    }
    lease(n);
  } catch(e){
    if(n!==revision)return;
    if(e.status===401||e.status===403)close('Сеанс закрыт. Войдите заново.');
    else notice.textContent='Данные временно недоступны. Повторите попытку.';
  }
}
function enter(){state={...defaults,mode:'admin'};documentSection.hidden=false;document.getElementById('login-screen').hidden=true;show();}
login.onsubmit=async e=>{
  e.preventDefault();const b=login.querySelector('button');b.disabled=true;document.getElementById('login-error').textContent='';
  try{await get('/session',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(Object.fromEntries(new FormData(login)))});login.reset();enter();}
  catch(e){document.getElementById('login-error').textContent=e.status===429?'Подожди перед следующей попыткой.':'Проверь логин и пароль.';}finally{b.disabled=false;}
};
for(const b of document.querySelectorAll('[data-role]'))b.onclick=()=>jump({mode:b.dataset.role},true);
document.getElementById('exit').onclick=async()=>{close('Завершаю сеанс…');try{await get('/logout',{method:'POST'});channel?.postMessage('signed-out');close('Вы вышли.');}catch{close('Просмотр закрыт. Сервер не подтвердил выход.');}};
if(channel)channel.onmessage=e=>{if(state&&e.data==='signed-out')close('Вы вышли в другой вкладке.');};
window.addEventListener('offline',()=>{if(state)close('Нет связи. Войдите снова после подключения.');});
window.addEventListener('pagehide',clear);
window.addEventListener('pageshow',e=>{if(e.persisted&&state)show();});
document.addEventListener('visibilitychange',()=>{if(!state)return;if(document.hidden)clear();else show();});
setInterval(async()=>{if(!state||document.hidden)return;const n=revision;try{await get('/session-status');if(n===revision)lease(n);}catch{if(n===revision)close('Не удалось подтвердить доступ. Войдите заново.');}},10000);
get('/session-status').then(()=>{if(!state)enter();}).catch(()=>{});
`;
