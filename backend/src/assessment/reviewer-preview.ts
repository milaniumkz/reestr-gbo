import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { createServer, IncomingMessage, ServerResponse } from 'node:http';
import { createServer as createSecureServer } from 'node:https';
import bcrypt from 'bcryptjs';
import { assessmentViews, AssessmentSession, canReadAssessment } from './assessment-access';

import { parseWorkspace, reviewerWorkspaceHtml, reviewerWorkspaceCss, reviewerWorkspaceJs } from './reviewer-workspace';
import { allowedIssuedMedia, issuedMediaPath, openIssuedMedia, publicIssuedMedia } from './reviewer-issued-media';
import type { IssuedMedia } from './reviewer-issued-media';
import type { WorkspaceQuery } from './reviewer-workspace';
import type { ReviewerScreen } from './reviewer-projection';

const fixture = {
  admin: {
    dashboard: { title: 'Администрирование', rows: [['Активные организации', '2'], ['Рабочие роли', '6']] },
    'organization-summary': { title: 'Организации', rows: [['Учебная организация А', 'Активна'], ['Учебная организация Б', 'Активна']] },
  },
  inspector: {
    dashboard: { title: 'Рабочее место инспектора', rows: [['Черновики', '1'], ['На проверке качества', '1']] },
    'inspection-summary': { title: 'Инспекции', rows: [['Учебная инспекция A-01', 'Черновик'], ['Учебная инспекция A-02', 'На проверке качества']] },
  },
  control: {
    dashboard: { title: 'Контрольный орган', rows: [['Свидетельства', '1']] },
    'registry-summary': { title: 'Реестр свидетельств', rows: [['Учебное свидетельство К-01', 'Действует'], ['Оригинал PDF', 'Недоступен на учебном стенде']] },
  },
} as const;

const doc = `<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>ЕРСИ ГБО · Проверка</title><link rel="stylesheet" href="/style.css">
<body><main><small>ЕРСИ ГБО · УЧЕБНЫЙ СТЕНД</small><h1>Кабинет проверяющего</h1>
<p>Одна учётная запись, три режима. Данные доступны только для просмотра.</p>
<form id="login"><label>Имя пользователя <input name="username" autocomplete="username" required maxlength="64"></label><label>Пароль <input type="password" name="password" autocomplete="current-password" required maxlength="72"></label><button>Войти</button></form>
<section id="workspace" hidden><nav aria-label="Режим просмотра"><button data-view="admin">Админ</button><button data-view="inspector">Инспектор</button><button data-view="control">Контрольный орган</button></nav><h2 id="heading"></h2><dl id="summary"></dl><dl id="details"></dl><button id="prev" hidden>Назад</button><button id="next" hidden>Далее</button><button id="exit">Выйти</button></section>
<p id="status" role="status"></p></main><script src="/client.js" defer></script></body></html>`;
const css = `*{box-sizing:border-box}body{margin:0;background:#eef4f1;color:#162923;font:16px system-ui}main{max-width:760px;margin:4vh auto;padding:clamp(20px,6vw,48px);background:white;border-radius:24px}small{color:#45675a;font-weight:700}h1{font-size:clamp(28px,6vw,44px)}label{display:block;margin:12px 0}input{display:block;width:min(100%,320px);padding:12px}button{background:#194939;color:white;border:0;border-radius:8px;padding:12px;margin:4px 4px 4px 0;cursor:pointer}button[aria-pressed=true]{outline:3px solid #729887;outline-offset:2px}dt{font-weight:700}dd{margin:5px 0 14px}`;
const js = `
const login=document.getElementById('login'), work=document.getElementById('workspace'), status=document.getElementById('status');
const views={admin:'organization-summary',inspector:'inspection-summary',control:'registry-summary'};
let revision=0, activeView=null, activePage=0, freshness=0;
const paged=!document.querySelector('main small').textContent.includes('УЧЕБНЫЙ');
const prev=document.getElementById('prev'),next=document.getElementById('next');
const channel=typeof BroadcastChannel==='function'?new BroadcastChannel('ersi-reviewer-local-session'):null;
function clearProjection(){
  ++revision;clearTimeout(freshness);prev.hidden=true;next.hidden=true;
  document.getElementById('heading').textContent='';
  document.getElementById('summary').replaceChildren();
  document.getElementById('details').replaceChildren();
}
function closeView(message){
  activeView=null;clearProjection();work.hidden=true;login.hidden=false;status.textContent=message;
}
if(channel) channel.onmessage=({data})=>{
  if(data==='signed-out'&&activeView) closeView('Вы вышли в другой вкладке.');
};
async function json(path, init){
  const controller=new AbortController();
  const timer=setTimeout(()=>controller.abort(),4000);
  try {
    const r=await fetch(path,{...init,redirect:'error',cache:'no-store',signal:controller.signal});
    if(!r.ok) throw Object.assign(Error(r.status===429?'Подождите перед следующей попыткой.':'Проверьте данные входа или войдите заново.'),{code:r.status});
    return await r.json();
  } finally { clearTimeout(timer); }
}
function renewDisplay(n){
  if(!paged) return;
  clearTimeout(freshness);
  freshness=setTimeout(()=>{if(n===revision) closeView('Не удалось подтвердить доступ. Войдите заново.');},25000);
}
function display(target, rows){
  target.replaceChildren(...rows.flatMap(([label,value])=>{const dt=document.createElement('dt'),dd=document.createElement('dd'); dt.textContent=label;dd.textContent=value;return[dt,dd]}));
}
async function show(view,page=0){
  activeView=view;activePage=page;clearProjection();
  const n=revision;
  for(const button of work.querySelectorAll('[data-view]')) button.setAttribute('aria-pressed',String(button.dataset.view===view));
  status.textContent='Проверяем доступ…';
  try{
    const [a,b]=await Promise.all([json('/review/'+view+'/dashboard'),json('/review/'+view+'/'+views[view]+(paged&&page?'?page='+page:''))]);
    if(n!==revision||document.visibilityState==='hidden') return;
    document.getElementById('heading').textContent=a.title;
    display(document.getElementById('summary'),a.rows);display(document.getElementById('details'),b.rows);
    prev.hidden=!(paged&&page>0);next.hidden=!(paged&&b.rows.length===100&&page<99999);
    renewDisplay(n);
    status.textContent='';
  }catch(e){
    if(n!==revision) return;
    if(e.code===401||e.code===403) closeView('Сеанс завершён. Войдите заново.');
    else status.textContent='Не удалось проверить доступ. Повторите попытку.';
  }
}
document.addEventListener('visibilitychange',()=>{
  if(!activeView) return;
  if(document.visibilityState==='hidden') clearProjection();
  else show(activeView,activePage);
});
if(paged) setInterval(async()=>{
  if(!activeView||document.visibilityState!=='visible') return;
  const n=revision;
  try {
    await json('/session-status');
    if(n===revision) renewDisplay(n);
  } catch(e){
    if(n===revision) closeView(e.code===401||e.code===403 ? 'Доступ закрыт.' : 'Не удалось подтвердить доступ. Войдите заново.');
  }
},10000);
if(paged) window.addEventListener('offline',()=>{if(activeView) closeView('Нет связи. Войдите снова после подключения.');});
window.addEventListener('pagehide',clearProjection);
window.addEventListener('pageshow',event=>{if(event.persisted&&activeView) show(activeView,activePage);});
login.onsubmit=async(e)=>{
  e.preventDefault(); const button=login.querySelector('button'); button.disabled=true;
  try{
    const payload=Object.fromEntries(new FormData(login));
    await json('/session',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(payload)});
    login.reset();login.hidden=true;work.hidden=false;await show('admin');
  }catch(e){status.textContent=e.message;}finally{button.disabled=false;}
};
for(const button of work.querySelectorAll('[data-view]'))button.onclick=()=>show(button.dataset.view);
prev.onclick=()=>show(activeView,Math.max(0,activePage-1));
next.onclick=()=>show(activeView,activePage+1);
document.getElementById('exit').onclick=async()=>{
  closeView('Завершаем сеанс…');
  const button=login.querySelector('button');button.disabled=true;
  try{
    await json('/logout',{method:'POST'});
    channel?.postMessage('signed-out');status.textContent='Вы вышли.';
  }catch(e){status.textContent='Просмотр закрыт. Сервер не подтвердил выход.';}
  finally{button.disabled=false;}
};
`;

type AuditEntry = { time: string; event: 'sign-in' | 'sign-out' | 'read' | 'revoke'; status: number };
type PublicOptions = { enabled: () => boolean };
type Options = { issuedStorageRoot?: string; issuedDocuments?: (certRef: string, mediaRef: string, page: number) => Promise<IssuedMedia[]>; workspace?: (query: WorkspaceQuery) => Promise<unknown>; external?: PublicOptions; tls?: { key: Buffer; cert: Buffer }; audit?: (entry: AuditEntry) => void; username: string; passwordHash: string; accountEnds: Date | null; origin: string; now?: () => Date; load?: (view: string, resource: string, page: number) => Promise<ReviewerScreen | undefined> };
const sessionSecret = (value: string) => createHash('sha256').update(value).digest('hex');
async function boundedBody(req: IncomingMessage) {
  const parts: Buffer[] = [];
  let size = 0;
  for await (const part of req) {
    size += (part as Buffer).byteLength;
    if (size > 2048) return null;
    parts.push(part as Buffer);
  }
  try { return JSON.parse(Buffer.concat(parts).toString('utf8')); } catch { return null; }
}

/** A separate assessment session and allowlisted projection, not product RBAC. */
export function reviewerPreview(opts: Options) {
  const scheme = opts.tls ? 'https' : 'http';
  const secure = Boolean(opts.tls || opts.external);
  const originOk = opts.external
    ? /^https:\/\/(?:[a-z0-9-]+[.])+[a-z]{2,}$/.test(opts.origin) && opts.accountEnds === null && Boolean(opts.load)
    : new RegExp('^' + scheme + '://127[.]0[.]0[.]1:[1-9][0-9]{0,4}$').test(opts.origin) && opts.accountEnds !== null && Number.isFinite(opts.accountEnds.getTime());
  if (!originOk ||
      !/^[A-Za-z0-9._-]{3,64}$/.test(opts.username) ||
      !/^\$2[aby]\$12\$[./A-Za-z0-9]{53}$/.test(opts.passwordHash)) throw new Error('Invalid local preview configuration');
  const sessions = new Map<string, AssessmentSession>();
  let attempts = 0, minute = -1;
  const now = opts.now ?? (() => new Date());
  const revoke = () => sessions.clear();
  let disabled = false;
  const accountActive = () => {
    if (disabled) return false;
    if (opts.accountEnds) return now() < opts.accountEnds;
    try { if (opts.external?.enabled()) return true; } catch { /* fail closed */ }
    disabled = true;
    revoke();
    return false;
  };
  let activeFiles=0;
  const cookieName = opts.external ? '__Host-ersi_review' : 'ersi_review';
  const settings = {requestTimeout: 7000, headersTimeout: 4000, maxHeaderSize: 8192};
  const audit = (event: AuditEntry['event'], status: number) => {
    // This hook receives only stable labels and status, never request data.
    try { opts.audit?.({ time: now().toISOString(), event, status }); } catch { /* local telemetry is best effort */ }
  };
  const handle = async (req: IncomingMessage, res: ServerResponse) => {
    const raw = req.url ?? '';
    const event = raw === '/session' && req.method === 'POST' ? 'sign-in'
      : raw === '/logout' && req.method === 'POST' ? 'sign-out'
      : req.method === 'GET' && (raw.startsWith('/review/') || raw.startsWith('/workspace/') || raw.startsWith('/issued-documents/')) ? 'read' : null;
    const cookieFlags = `HttpOnly; SameSite=Strict; Path=/${secure ? '; Secure' : ''}`;
    res.setHeader('Cache-Control','no-store');
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('X-Frame-Options','DENY');
    res.setHeader('Referrer-Policy','no-referrer');
    res.setHeader('Content-Security-Policy',"default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'");
    const reply = (code:number,data:unknown,type='application/json') => {
      if (event) audit(event, code);
      res.writeHead(code,{'Content-Type':type});
      res.end(type==='application/json' ? JSON.stringify(data) : String(data));
    };
    const denied = (status:number) => reply(status,{error:'Доступ недоступен'});
    try {
      if (req.headers.host !== new URL(opts.origin).host) return denied(421);
      // Only the static login shell may be opened from a chat or another site.
      if (req.method==='GET' && raw==='/' && opts.external && opts.workspace &&
          (!req.headers['sec-fetch-mode'] || req.headers['sec-fetch-mode']==='navigate') &&
          (!req.headers['sec-fetch-dest'] || req.headers['sec-fetch-dest']==='document')) {
        return reply(200,reviewerWorkspaceHtml,'text/html; charset=utf-8');
      }
      if ((req.method==='POST' && req.headers.origin !== opts.origin) ||
          (req.headers['sec-fetch-site'] && !['same-origin','none'].includes(req.headers['sec-fetch-site']))) return denied(403);
      if (req.method==='GET') {
        if(raw==='/workspace.css'&&opts.external&&opts.workspace) return reply(200,reviewerWorkspaceCss,'text/css; charset=utf-8');
        if(raw==='/workspace.js'&&opts.external&&opts.workspace) return reply(200,reviewerWorkspaceJs,'text/javascript; charset=utf-8');
        if(raw==='/') return reply(200,opts.external ? doc.replace('УЧЕБНЫЙ СТЕНД','ТОЛЬКО ПРОСМОТР') : doc,'text/html; charset=utf-8');
        if(raw==='/style.css') return reply(200,css,'text/css; charset=utf-8');
        if(raw==='/client.js') return reply(200,js,'text/javascript; charset=utf-8');
      }
      const date = now();
      const jar = req.headers.cookie?.split(';').map(value=>value.trim())
        .find(value=>value.startsWith(cookieName+'='))?.slice(cookieName.length+1);
      const digest = jar && /^[A-Za-z0-9_-]{43}$/.test(jar) ? sessionSecret(jar) : '';
      if (!accountActive()) return denied(401);
      for (const [key,value] of sessions) if (value.expiresAt<=date) sessions.delete(key);
      if (raw==='/session' && req.method==='POST') {
        const bucket = Math.floor(date.getTime()/60_000);
        if(bucket!==minute){ minute=bucket;attempts=0; }
        if(++attempts>8) return denied(429);
        if(req.headers['content-type']!=='application/json') return denied(415);
        const body=await boundedBody(req);
        if(!body || typeof body.username!=='string' || body.username.length>64 ||
            typeof body.password!=='string' || Buffer.byteLength(body.password)>72) return denied(400);
        const known=timingSafeEqual(Buffer.from(sessionSecret(opts.username),'hex'),Buffer.from(sessionSecret(body.username),'hex'));
        const passwordOK=await bcrypt.compare(body.password,opts.passwordHash);
        if(!known || !passwordOK || !accountActive()) return denied(401);
        if(digest) sessions.delete(digest);
        if(sessions.size>=8) return denied(429);
        const value=randomBytes(32).toString('base64url');
        sessions.set(sessionSecret(value),{kind:'assessment',revokedAt:null,expiresAt:new Date(Math.min(date.getTime()+1800_000,opts.accountEnds?.getTime() ?? Infinity)),views:assessmentViews});
        res.setHeader('Set-Cookie',`${cookieName}=${value}; ${cookieFlags}; Max-Age=1800`);
        return reply(200,{ok:true});
      }
      if (raw==='/logout' && req.method==='POST') {
        sessions.delete(digest);
        res.setHeader('Set-Cookie',`${cookieName}=; ${cookieFlags}; Max-Age=0`);
        return reply(200,{ok:true});
      }
      if(opts.external && raw==='/session-status' && req.method==='GET')
        return sessions.has(digest) ? reply(200,{ok:true}) : denied(401);
      if (raw.startsWith('/issued-documents/')) {
        if (!opts.external || !opts.issuedDocuments) return denied(404);
        const path=issuedMediaPath.exec(raw);
        if (!path) return denied(404);
        const session=sessions.get(digest)??null;
        if (!session) return denied(401);
        if (!canReadAssessment(session,req.method??'','control','dashboard',date)) return denied(403);
        const page=Number(path[3]??0);
        let rows:IssuedMedia[];
        try {rows=await opts.issuedDocuments(path[1],path[2]??'',page);} catch {return denied(503);}
        if (!accountActive() || !canReadAssessment(sessions.get(digest)??null,'GET','control','dashboard',now())) return denied(401);
        if (!path[2]) return reply(200,{documents:rows.slice(0,12).filter(allowedIssuedMedia).map(publicIssuedMedia),more:rows.length>12&&page<9999});
        const row=rows.find(x=>x.media_ref===path[2]&&allowedIssuedMedia(x));
        if(!row||!opts.issuedStorageRoot) return denied(404);
        if(activeFiles>=2) return denied(429);
        activeFiles++;
        let file:Awaited<ReturnType<typeof openIssuedMedia>>;
        try {file=await openIssuedMedia(opts.issuedStorageRoot,row);} catch {activeFiles--;return denied(404);}
        if(!file){activeFiles--;return denied(404);}
        const permitted=()=>accountActive()&&canReadAssessment(sessions.get(digest)??null,'GET','control','dashboard',now());
        if(!permitted()||res.destroyed){await file.close();activeFiles--;if(!res.destroyed)return denied(401);return;}
        const stream=file.createReadStream({start:0,end:row.size_bytes-1,autoClose:true});
        const guard=setInterval(()=>{if(!permitted())res.destroy();},750);
        const deadline=setTimeout(()=>res.destroy(),45000);
        res.once('close',()=>{clearInterval(guard);clearTimeout(deadline);stream.destroy();activeFiles--;});
        stream.on('error',()=>res.destroy());
        const ext=row.mime==='application/pdf'?'pdf':row.mime==='image/jpeg'?'jpg':row.mime==='image/png'?'png':row.mime==='image/gif'?'gif':'webp';
        if(event) audit(event,200);
        res.writeHead(200,{'Content-Type':row.mime,'Content-Length':row.size_bytes,
          'Content-Disposition':'inline; filename="ersigbo-certificate.'+ext+'"','Cross-Origin-Resource-Policy':'same-origin'});
        stream.pipe(res);
        return;
      }
      if (raw.startsWith('/workspace/')) {
        if (!opts.external || !opts.workspace) return denied(404);
        const query=parseWorkspace(raw);
        if (!query) return denied(404);
        const session=sessions.get(digest)??null;
        if (!session) return denied(401);
        if (!canReadAssessment(session,req.method??'',query.mode,'dashboard',date)) return denied(403);
        let data: unknown;
        try {data=await opts.workspace(query);} catch {return denied(503);}
        if (!accountActive() || !canReadAssessment(sessions.get(digest)??null,'GET',query.mode,'dashboard',now())) return denied(401);
        return reply(200,data);
      }
      const route=/^\/review\/(admin|inspector|control)\/([a-z-]+)(?:[?]page=([0-9]{1,5}))?$/.exec(raw);
      if(!route || (route[3] && (!opts.external || route[2]==='dashboard'))) return denied(404);
      const session=sessions.get(digest) ?? null;
      if(!session) return denied(401);
      const view=route[1] as keyof typeof fixture;
      if(!canReadAssessment(session,req.method??'',view,route[2],date)) return denied(403);
      const data=fixture[view] as Record<string,ReviewerScreen>;
      let screen: ReviewerScreen | undefined;
      try { screen=opts.load ? await opts.load(view,route[2],Number(route[3] ?? 0)) : data[route[2]]; }
      catch { return denied(503); }
      if (!accountActive() || !canReadAssessment(sessions.get(digest) ?? null, 'GET', view, route[2], now())) return denied(401);
      return screen ? reply(200,screen) : denied(404);
    } catch { if (!res.headersSent && !res.destroyed) denied(400); }
  };
  const server = opts.tls ? createSecureServer({...settings, ...opts.tls, minVersion:'TLSv1.2'}, handle) : createServer(settings, handle);
  return {server,revoke:()=>{if (!disabled) {disabled=true;revoke();audit('revoke', 200);}}};
}
