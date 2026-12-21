import { AddressInfo } from 'node:net';
import bcrypt from 'bcryptjs';
import { reviewerPreview } from './reviewer-preview';

describe('isolated review HTTP session', () => {
  let origin: string;
  let cookie: string;
  let current: Date;
  let app: ReturnType<typeof reviewerPreview>;
  let slowProjection: (() => Promise<void>) | undefined;
  const localProjection = {title:'Учебная сводка',rows:[['Метка','Только учебные данные']]} as const;
  const port = 18329;
  const password = 'not-a-real-password';
  beforeEach(async () => {
    origin = `http://127.0.0.1:${port}`;
    slowProjection = undefined;
    current = new Date('2030-01-01T00:00:00Z');
    app = reviewerPreview({
      origin, username:'local-reviewer', passwordHash:await bcrypt.hash(password,12),
      accountEnds:new Date(current.getTime()+5*60_000), now:()=>current,
      load:async()=>{ await slowProjection?.(); return localProjection; },
    });
    await new Promise<void>(resolve=>app.server.listen(port,'127.0.0.1',resolve));
    expect((app.server.address() as AddressInfo).address).toBe('127.0.0.1');
  });
  afterEach(async()=>{ if(app?.server.listening) await new Promise<void>((resolve,reject)=>app.server.close(e=>e?reject(e):resolve())); });
  const login = (input: string, caller=origin) => fetch(origin+'/session',{
    method:'POST',headers:{Origin:caller,'Content-Type':'application/json'},body:JSON.stringify({username:'local-reviewer',password:input}),
  });
  async function signIn(){
    const res=await login(password);
    expect(res.status).toBe(200);
    expect(res.headers.get('set-cookie')).toContain('HttpOnly; SameSite=Strict');
    cookie=res.headers.get('set-cookie')!.split(';')[0];
  }
  const view = () => fetch(origin+'/review/admin/dashboard',{headers:{Cookie:cookie}});
  it('expires the session with the account window',async()=>{
    await signIn();
    expect((await view()).status).toBe(200);
    current=new Date(current.getTime()+5*60_000);
    expect((await view()).status).toBe(401);
  });
  it('drops active sessions and prevents sign-in on explicit revocation',async()=>{
    await signIn();
    app.revoke();
    expect((await view()).status).toBe(401);
    expect((await login(password)).status).toBe(401);
  });
  it('rejects a cross-origin login; normal incorrect credentials remain unauthorized',async()=>{
    expect((await login(password,'https://example.invalid')).status).toBe(403);
    expect((await login('wrong')).status).toBe(401);
    await signIn();
  });
  async function pendingRead() {
    let release!: () => void;
    let noteEntry!: () => void;
    const blocked = new Promise<void>(resolve=>{ release=resolve; });
    const entered = new Promise<void>(resolve=>{ noteEntry=resolve; });
    slowProjection=()=>{ noteEntry(); return blocked; };
    const response=view();
    await entered;
    return {release,response};
  }
  async function assertNoProjection(res: Response) {
    expect(res.status).toBe(401);
    expect(res.headers.get('cache-control')).toBe('no-store');
    expect(await res.json()).toEqual({error:'Доступ недоступен'});
  }
  it('does not disclose a projection when logout completes during a normal read',async()=>{
    await signIn();
    const read=await pendingRead();
    try {
      const logout=await fetch(origin+'/logout',{ method:'POST',headers:{Origin:origin,Cookie:cookie} });
      expect(logout.status).toBe(200);
    } finally { read.release(); }
    await assertNoProjection(await read.response);
  });
  it('does not disclose a projection when account expiry occurs during a normal read',async()=>{
    await signIn();
    const read=await pendingRead();
    try { current=new Date(current.getTime()+5*60_000); }
    finally { read.release(); }
    await assertNoProjection(await read.response);
  });
  it('does not disclose a projection when the account is revoked during a normal read',async()=>{
    await signIn();
    const read=await pendingRead();
    try { app.revoke(); }
    finally { read.release(); }
    await assertNoProjection(await read.response);
  });

});
