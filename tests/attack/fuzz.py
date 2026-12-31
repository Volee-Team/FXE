# every callable function x hostile values x role. Rolls each call back. Reports raw database errors, slow calls, and writes to rows that aren't yours.
from common import *
import random,collections,sys,time,hashlib
random.seed(int(sys.argv[1]) if len(sys.argv)>1 else 1); N=int(sys.argv[2]) if len(sys.argv)>2 else 60
ids=json.load(open(os.environ['ATTACK_IDS']))
c=psycopg.connect(D); cur=c.cursor()
cur.execute("set statement_timeout='4s'")
cur.execute("select p.oid::regprocedure::text,p.proname,array(select format_type(t,null) from unnest(p.proargtypes) t),p.proretset from pg_proc p join pg_namespace n on n.oid=pronamespace where nspname='public' and has_function_privilege('authenticated',p.oid,'execute') and prorettype not in ('trigger'::regtype,'event_trigger'::regtype) order by 1")
F=cur.fetchall()
U=[]
for t in('clinics','players','registrations','junior_sessions','junior_programs','accounts','payments','junior_session_signups','junior_dropins','news_posts','clinic_templates','late_requests'):
    cur.execute(f"select id::text from {t} limit 12"); U+= [r[0] for r in cur.fetchall()]
U+=['00000000-0000-0000-0000-000000000000',None]
LONG='x'*200000
V={'uuid':U,
 'text':[None,'','   ','a','Ann','👩‍👩‍👧‍👦🎾','\u202eevil','O\'Brien; drop table players;--','<script>alert(1)</script>',LONG,'\u0000'.replace('\0',' '),'junior-2026-12','2026-09','everyone','members','ladies','juniors','in','true','%','_','\\','null','1e400','-1','Mia Test','5634196818'],
 'date':[None,'1000-01-01','1900-02-28','2016-02-29','2026-12-28','2027-01-04','2027-03-14','2027-11-07','2099-12-31','9999-12-31','infinity','-infinity','0001-01-01 BC'],
 'timestamp with time zone':[None,'1970-01-01Z','2026-12-28T12:00Z','2027-01-05T15:00Z','2027-03-14T07:30Z','2027-11-07T05:30Z','2999-01-01Z','infinity','-infinity'],
 'time without time zone':[None,'00:00','16:00','17:00','23:59','24:00'],
 'integer':[None,0,1,-1,2,60,90,5000,99999999,2147483647,-2147483648],
 'smallint':[None,0,1,5,6,-1,32767],
 'numeric':[None,'0','2.5','3.0','3.3','5.5','-1','NaN','Infinity','1e30'],
 'boolean':[None,True,False],
 'jsonb':[None,'{}','[]','null','"x"','{"court_max_per_day":-5}','{"court_max_per_day":"abc"}','{"zzz":1}','{"court_lengths":"0,-5"}',json.dumps({'a':LONG[:70000]})],
 'uuid[]':[None,'{}','{'+','.join(U[:3])+'}','{'+U[0]+','+U[0]+'}','{NULL}'],
 'date[]':[None,'{}','{2027-01-04}','{2027-01-04,2027-01-04}','{NULL}','{infinity}','{1900-01-01}'],
 'text[]':[None,'{}','{a}','{NULL}','{../../x}']}
def val(t):
    if t in V: return random.choice(V[t])
    cur.execute("select enumlabel from pg_enum e join pg_type y on y.oid=e.enumtypid where y.typname=%s",(t.replace('public.',''),)); L=[r[0] for r in cur.fetchall()]; V[t]=L+[None]; return random.choice(V[t])
cur.execute("select tablename from pg_tables where schemaname='public'"); T=[r[0] for r in cur.fetchall()]
own={'players':'account_id','accounts':'id','registrations':"(select account_id from players p where p.id=x.player_id)",'junior_session_signups':'account_id','junior_dropins':'account_id','devices':'account_id','notifications':'account_id'}
def snap(uid):
    o={}
    for t in('accounts','players','registrations','payments','clinics','junior_sessions','junior_programs','junior_session_signups','junior_dropins','app_settings','program_approvals','level_approvals','clinic_messages','news_posts','player_notes','clinic_guests'):
        w=f"where {own[t]} is distinct from '{uid}'" if t in own else ''
        cur.execute(f"select md5(coalesce(string_agg(x::text,'|' order by x::text),'')) from {t} x {w}"); o[t]=cur.fetchone()[0]
    return o
FR={'P0001','42501','P0002','22023'}
bad=collections.defaultdict(lambda:[0,None]); slow={}; leak=collections.defaultdict(set); n=0; ok=0
who=[('player',MARIA),('nonmember',PRIYA),('pro',PRO),('admin',TARA)]
for sig,name,args,sr in F:
  for rn,uid in who:
    base=None; c.rollback(); cur.execute("set statement_timeout='4s'")
    for i in range(N if args else 1):
        a=[val(t) for t in args]; n+=1
        cur.execute('savepoint s')
        t0=time.time()
        try:
            as_(cur,uid); cur.execute(f"select * from public.{name}("+','.join(f'%s::{t}' for t in args)+")",a); cur.fetchall(); su(cur); ok+=1
            if rn!='admin' :
                after=snap(uid)
                if base is None:
                    cur.execute('rollback to s'); base=snap(uid)
                for t in after:
                    if after[t]!=base[t]: leak[(rn,sig.split('(')[0],t)].add(str([str(x)[:40] for x in a])[:200])
            else: cur.execute('set constraints all immediate')
        except psycopg.Error as e:
            st=e.sqlstate or '?'
            if st not in FR:
                k=(st,name,(e.diag.message_primary or str(e))[:110]); bad[k][0]+=1; bad[k][1]=bad[k][1] or (rn,[str(x)[:45] for x in a])
        dt=time.time()-t0
        if dt>0.7: slow[name]=max(dt,slow.get(name,0))
        cur.execute('rollback to s'); cur.execute('release s')
c.rollback()
print(n,'calls',ok,'succeeded')
for k,v in sorted(bad.items()): print(k,v[0],v[1])
print('SLOW',slow)
for k,v in sorted(leak.items()): print('TOUCHED OTHERS',k,len(v),list(v)[0])
sys.exit(1 if leak else 0)
