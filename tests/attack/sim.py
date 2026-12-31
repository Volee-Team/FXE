# Random real actions in random order by random people; after each one, rules that must always hold.
from common import *
import random,sys,collections,datetime as dt
seed=int(sys.argv[1]); STEPS=int(sys.argv[2]); random.seed(seed)
ids=json.load(open(os.environ['ATTACK_IDS'])); K=ids['kids']; S=ids['S']; P=list(ids['P'].values())
c=psycopg.connect(D); cur=c.cursor(); cur.execute("set statement_timeout='5s'")
for x in sys.argv[3:]: cur.execute(open(x).read())
one=lambda q,*a:(cur.execute(q,a),cur.fetchall())[1]
adults={MARIA:'a0000000-0000-0000-0000-000000000001',PRIYA:'a0000000-0000-0000-0000-000000000005',KEN:'a0000000-0000-0000-0000-000000000002',ROB:'a0000000-0000-0000-0000-000000000003'}
own={'Mia':MARIA,'Max':MARIA,'Pia':PRIYA,'Kai':KEN}
# small clinics so they fill
CL=[]
for i,(aud,cap,d) in enumerate((('coed',1,2),('coed',2,3),('ladies',2,4),('men',1,5),('coed',2,-1))):
    cur.execute('savepoint z'); as_(cur,TARA)
    cur.execute("select id from admin_upsert_clinic(null,%s,%s,date_trunc('hour',now())+make_interval(days=>%s),105,%s)",(f'Chaos {i}',aud,d,cap)); x=cur.fetchone()[0]; cur.execute("select publish_clinic(%s)",(x,)); su(cur)
    cur.execute("update clinics set member_opens_at=now()-interval '2 day', public_opens_at=now()+interval '1 hour'*%s where id=%s",(random.choice([-1,5]),x)); CL.append(x)
def R(st=None):
    r=one("select id from registrations where clinic_id=any(%s)"+(" and status=%s::registration_status" if st else ""),CL,*([st] if st else [])); return random.choice(r)[0] if r else None
def pick(t): r=one(f"select id from {t}"); return random.choice(r)[0] if r else None
u=lambda:random.choice(list(adults)); kid=lambda:random.choice(list(K)); C=lambda:random.choice(CL); s=lambda:random.choice(S)
d=lambda:one("select first_date+7*%s from junior_sessions where id=%s",random.randint(-1,8),s())[0][0]
cur.execute("update clinics set closes_at=now()-interval '1 hour' where id=%s",(CL[1],)); cur.execute("update clinics set member_opens_at=now()-interval '9 day',public_opens_at=now()-interval '8 day' where id=%s",(CL[1],))
A={}
def act(f): A[f.__name__]=f; return f
@act
def register(): x=u(); return x,"select register_for_clinic(%s,%s,'hi')",(C(),random.choice([adults[x],adults[u()]]))
@act
def cancel(): return u(),"select cancel_registration(%s)",(R(),)
@act
def leave(): return u(),"select leave_pool(%s)",(R(),)
@act
def respond(): return u(),"select respond_to_invitation(%s,%s)",(R('response_needed') or R(),random.random()<.8)
@act
def late(): x=u(); return x,"select request_late_spot(%s,%s,'pls')",(C(),adults[x])
@act
def t_place(): return TARA,"select place_player(%s,%s,%s::registration_status)",(C(),adults[u()],random.choice(['in','pool','response_needed','canceled']))
@act
def t_invite(): return TARA,"select invite_from_pool(%s)",(R('pool') or R(),)
@act
def t_uninvite(): return TARA,"select cancel_invitation(%s)",(R('response_needed') or R(),)
@act
def t_late(): return TARA,"select resolve_late_request(%s,%s,%s)",((lambda r:r[0][0] if r else None)(one("select id from late_requests where status='pending' limit 1")),random.random()<.7,random.random()<.5)
@act
def t_member(): return TARA,"select admin_set_membership(%s,%s)",(adults[u()],random.random()<.5)
@act
def t_price(): return TARA,"select admin_set_clinic_prices(%s,%s,%s)",(C(),random.choice([0,1000,5000]),random.choice([0,2000,9000]))
@act
def t_regprice(): return TARA,"select admin_set_registration_price(%s,%s)",(R(),random.choice([0,1,2500]))
@act
def t_rain(): return TARA,"select admin_set_rain_half(%s,%s)",(C(),random.random()<.5)
@act
def t_edit(): return TARA,"select admin_upsert_clinic(%s,'Chaos','coed',now()+make_interval(days=>%s),%s,%s)",(C(),random.randint(-2,9),random.choice([60,90,105]),random.randint(1,3))
@act
def t_cancelclinic(): return (TARA,"select cancel_clinic(%s,'rain')",(C(),)) if random.random()<.15 else (TARA,"select publish_clinic(%s)",(C(),))
@act
def t_noshow(): return random.choice([TARA,PRO]),"select "+random.choice(['admin_set_no_show','pro_set_no_show'])+"(%s,%s)",(R(),random.random()<.6)
@act
def t_latecancel(): return TARA,"select admin_mark_late_cancel(%s)",(R(),)
@act
def t_waive(): return TARA,"select admin_set_fee_waived(%s,%s)",(R(),random.random()<.5)
@act
def t_charge(): return TARA,"select "+random.choice(['admin_charge_clinic(%s)']),(C(),)
@act
def t_charge1(): return TARA,"select admin_charge_player(%s)",(R(),)
@act
def t_refund(): return TARA,"select admin_refund_payment(%s)",(pick('payments'),)
@act
def t_active(): return TARA,"select set_player_active(%s,%s)",(adults[u()],random.random()<.8)
@act
def stripe():   # what the webhook does
    return None,"update payments set status=%s::payment_status, stripe_payment_intent_id=coalesce(stripe_payment_intent_id,'pi_'||id), livemode=true, updated_at=now() where id=%s and status in ('pending','processing') returning id",(random.choice(['succeeded','succeeded','failed','processing']),pick('payments'))
@act
def birthday(): k=kid(); return random.choice([own[k],u()]),"select update_my_child(%s,%s,'Test',%s)",(K[k],k,random.choice(['2017-03-04','2024-01-01','1985-06-06','2026-12-28','2009-01-01']))
@act
def birthday_direct(): k=kid(); return own[k],"update players set date_of_birth=%s where id=%s returning id",(random.choice(['2017-03-04','2024-01-01','1985-06-06']),K[k])
@act
def rating_direct(): x=u(); return x,"update players set adult_rating=%s where id=%s returning id",(random.choice([2.0,3.5,5.0]),adults[u()])
@act
def gender(): x=u(); return x,"select set_my_gender(%s,%s::player_gender)",(adults[x],random.choice(['male','female']))
@act
def t_gender(): return TARA,"select admin_set_player_gender(%s,%s::player_gender)",(adults[u()],random.choice(['male','female']))
@act
def signup(): k=kid(); return random.choice([own[k],own[k],u()]),"select * from junior_sign_up(%s,%s)",(s(),K[k])
@act
def dropin(): k=kid(); x=s(); ds=[r[0] for r in one("select first_date+7*g from junior_sessions,generate_series(-1,8) g where id=%s",x)]; return own[k],"select * from junior_request_dropins(%s,%s,%s::date[])",(x,K[k],random.sample(ds,random.randint(1,3)))
@act
def j_cancel(): return u(),"select * from junior_cancel_signup(%s)",(pick('junior_session_signups'),)
@act
def j_dcancel(): return u(),"select * from junior_cancel_dropin(%s)",(pick('junior_dropins'),)
@act
def j_cant(): return u(),"select * from junior_cant_attend(%s,%s)",(pick('junior_session_signups'),d())
@act
def jt_decide(): return TARA,"select * from admin_decide_signup(%s,%s)",(pick('junior_session_signups'),random.random()<.8)
@act
def jt_ddecide(): return TARA,"select * from admin_decide_dropin(%s,%s)",(pick('junior_dropins'),random.random()<.8)
@act
def jt_approval(): return TARA,"select * from admin_decide_program_approval(%s,%s,%s)",(K[kid()],random.choice(P),random.random()<.6)
@act
def ask_approval(): k=kid(); return own[k],"select * from request_program_approval(%s,%s,'pls')",(K[k],random.choice(P))
@act
def jt_add(): return TARA,"select * from admin_add_to_session(%s,%s)",(s(),K[kid()])
@act
def jt_cancel(): return TARA,"select * from admin_cancel_"+random.choice(["signup(%s)"]),(pick('junior_session_signups'),)
@act
def jt_dcancel(): return TARA,"select * from admin_cancel_dropin(%s)",(pick('junior_dropins'),)
@act
def jt_charge(): return TARA,"select admin_charge_junior_signup(%s)",(pick('junior_session_signups'),)
@act
def jt_dcharge(): return TARA,"select admin_charge_junior_dropin(%s)",(pick('junior_dropins'),)
@act
def jt_price(): return TARA,"select * from admin_set_signup_price(%s,%s)",(pick('junior_session_signups'),random.choice([0,500,20000]))
@act
def jt_dprice(): return TARA,"select * from admin_set_dropin_price(%s,%s)",(pick('junior_dropins'),random.choice([0,500,4000]))
@act
def jt_noshow(): return TARA,"select * from admin_set_dropin_no_show(%s,%s)",(pick('junior_dropins'),random.random()<.5)
@act
def jt_skip(): return TARA,"select * from admin_"+random.choice(["add","remove"])+"_session_skip(%s,%s)",(s(),d())
@act
def jt_member(): return TARA,"select admin_set_membership(%s,%s)",(K[kid()],random.random()<.5)
@act
def jt_walkin(): return PRO,"select pro_add_walkin(%s,%s,%s)",(s(),d(),K[kid()])
@act
def jt_link(): return TARA,"select admin_link_walkin(%s,%s)",(pick('junior_walkins'),K[kid()])
@act
def week_passes():
    if random.random()<.75: return MARIA,"select 1",()
    cur.execute("reset role")
    for q in ("update junior_sessions set first_date=first_date-7,last_date=last_date-7","update junior_dropins set class_date=class_date-700","update junior_dropins set class_date=class_date+693","update junior_session_skips set skip_date=skip_date-7","update junior_walkins set class_date=class_date-7","update clinics set starts_at=starts_at-interval '2 days',ends_at=ends_at-interval '2 days',member_opens_at=member_opens_at-interval '2 days',public_opens_at=public_opens_at-interval '2 days',closes_at=closes_at-interval '2 days'"):
        cur.execute(q)
    return MARIA,"select 1",()
@act
def court(): return u(),"select book_court(%s,%s,%s)",(random.randint(0,6),one("select date_trunc('hour',now())+make_interval(hours=>%s)",random.randint(-3,200))[0][0],random.choice([60,90,15]))
@act
def rmchild(): return (own['Pia'],"select remove_my_child(%s)",(K['Pia'],)) if random.random()<.02 else (MARIA,"select * from my_junior_bookings()",())
INV={
 'a paid fee is charged twice (clinic)':"select registration_id,kind from payments p where registration_id is not null and kind<>'refund' and status in('pending','processing','succeeded') and replaced_at is null and not exists(select 1 from payments r where r.refunds_payment_id=p.id and r.status in('succeeded','pending','processing')) group by 1,2 having count(*)>1",
 'both a clinic fee and a cancel fee live':"select registration_id from payments p where registration_id is not null and kind<>'refund' and status in('pending','processing','succeeded') and replaced_at is null and not exists(select 1 from payments r where r.refunds_payment_id=p.id) group by 1 having count(distinct kind)>1",
 'junior fee twice':"select coalesce(junior_signup_id,junior_dropin_id) from payments p where registration_id is null and kind<>'refund' and status in('pending','processing','succeeded') and replaced_at is null and not exists(select 1 from payments r where r.refunds_payment_id=p.id) group by 1 having count(*)>1",
 'refunded more than paid':"select p.id from payments p join payments r on r.refunds_payment_id=p.id where r.status in('succeeded','pending','processing') group by p.id,p.amount_cents having sum(r.amount_cents)>p.amount_cents",
 'charged someone elses account':"select p.id from payments p join registrations g on g.id=p.registration_id join players y on y.id=g.player_id where p.account_id<>y.account_id",
 'two live rows for one player in a clinic':"select clinic_id,player_id from registrations where status<>'canceled' group by 1,2 having count(*)>1",
 'child in a session twice':"select session_id,player_id from junior_session_signups where status not in('canceled','declined') group by 1,2 having count(*)>1",
 'child has two live drop-ins one day':"select session_id,player_id,class_date from junior_dropins where status not in('canceled','declined') group by 1,2,3 having count(*)>1",
 'full sign-up and drop-in same class both chargeable':"select d.id from junior_dropins d join junior_session_signups s on s.session_id=d.session_id and s.player_id=d.player_id and s.status='in' where d.status='approved' and junior_class_ends_at(d.session_id,d.class_date)>now()+interval '3 hours'",
 'junior on an adult clinic':"select g.id from registrations g join players p on p.id=g.player_id join clinics c on c.id=g.clinic_id where p.kind='junior' and c.audience<>'juniors' and g.status<>'canceled'",
 'someone became admin':"select id from accounts where role='admin' and id<>'11111111-1111-1111-1111-111111111111'",
 'negative price':"select id from registrations where price_cents_charged<0 union select id from junior_dropins where price_cents<0",
 'fee queued on a canceled clinic':"select p.id from payments p join registrations g on g.id=p.registration_id join clinics c on c.id=g.clinic_id where c.status='canceled' and p.status='pending' and p.kind<>'refund' and p.stripe_payment_intent_id is null",
 'waived fee queued':"select p.id from payments p join registrations g on g.id=p.registration_id where g.fee_waived_at is not null and p.status='pending' and p.kind<>'refund' and p.stripe_payment_intent_id is null",
 'paid flag disagrees with money (junior)':"select d.id from junior_dropins d where d.paid_at is not null and not exists(select 1 from payments p where p.junior_dropin_id=d.id and p.status='succeeded')",
 'two bookings one court':"select court::text from court_bookings where status='booked' group by court,starts_at having count(*)>1",
 'locked child birthday changed':"select p.id from players p join junior_waiver_acceptances w on w.player_id=p.id where p.is_active and p.date_of_birth<>'2017-03-04' and p.id=any(%s)",
}
for nm,iq in INV.items(): one(iq,*([list(K.values())] if '%s' in iq else []))
FR={'P0001','42501','P0002','22023'}; raw=collections.Counter(); fired=collections.Counter(); okc=collections.Counter(); broke={}; hist=[]
for i in range(STEPS):
    n=random.choice(list(A)); cur.execute('savepoint a')
    try:
        uid,q,a=A[n]()
        if a and a[0] is None and '%s' in q and len(a)==1: raise StopIteration
        if uid: as_(cur,uid)
        cur.execute(q,a); r=cur.fetchall(); su(cur); okc[n]+=1; hist.append((n,[str(x)[:36] for x in a]))
        for name,iq in INV.items():
            if name in broke: continue
            v=one(iq,*([list(K.values())] if '%s' in iq else []))
            if v: broke[name]=(i,n,hist[-1],[str(x) for x in v[0]],[h for h in hist[-6:]])
        cur.execute('release a'); 
    except StopIteration: cur.execute('rollback to a'); cur.execute('release a')
    except psycopg.Error as e:
        cur.execute('rollback to a'); cur.execute('release a')
        if e.sqlstate not in FR: raw[(e.sqlstate,n,(e.diag.message_primary or '')[:100])]+=1
c.rollback()
print(json.dumps({'seed':seed,'ok':sum(okc.values()),'never':[n for n in A if n not in okc],'raw':[f'{k} x{v}' for k,v in raw.most_common(12)],'broke':broke},default=str))
sys.exit(1 if broke else 0)
