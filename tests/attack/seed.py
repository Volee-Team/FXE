# Cards on file, four children with signed waivers, three small sessions, payments on.
from common import *
c=psycopg.connect(D); cur=c.cursor()
cur.execute("update app_settings set value='true' where key='payments_enabled'"); cur.execute("update app_settings set value='false' where key='level_check_enabled'"); cur.execute("update app_settings set value=now()::text where key='payments_enabled_at'")
for k,v in {'junior_waiver_version':'junior-2026-12','double_105_rule_enabled':'false','courts_live':'true','payments_enabled_at':'2026-10-14T00:00:00Z','stripe_live_since':'2026-10-14T00:00:00Z'}.items():
    cur.execute("insert into app_settings(key,value) values(%s,%s) on conflict(key) do update set value=excluded.value",(k,v))
cur.execute("update accounts set card_last4='4242', card_brand='visa', stripe_customer_id='cus_'||left(id::text,8), card_payment_method_id='pm_'||left(id::text,8), card_added_at=now() where role<>'admin'")
c.commit()
def call(uid,sql,*a):
    with c.transaction():
        as_(cur,uid); cur.execute(sql,a); r=cur.fetchall(); su(cur); return r
kids={}
for u,n in((MARIA,'Mia'),(MARIA,'Max'),(PRIYA,'Pia'),(KEN,'Kai')):
    kids[n]=call(u,"select id from add_my_child(%s,'Test','2017-03-04')",n)[0][0]
    v=call(u,"select junior_waiver_version()")[0][0]; call(u,"select 1 from accept_child_waiver(%s,%s,'Parent Test')",kids[n],v)
for u in (MARIA,PRIYA,KEN,ROB):
    v=call(u,"select waiver_version()")[0][0]; call(u,"select accept_waiver(%s,'Test Person')",v); call(u,"select record_card_consent('1')")
progs=dict(call(TARA,"select name,id from admin_junior_programs()"))
S=[]
for name,cap in(('Orange Dot',2),('Junior Elite',3),('Recreational Yellow',2)):
    s=call(TARA,"select id from admin_save_junior_session(null,%s,'',current_date-7,current_date+42,'16:00','17:00',%s,10000,12000,2500,3000,now()-interval '3 day',now()-interval '1 day',true)",progs[name],cap)[0][0]
    call(TARA,"select id from admin_publish_junior_session(%s)",s); S.append(s)

c.commit()
import json; json.dump({'kids':{k:str(v) for k,v in kids.items()},'S':[str(x) for x in S],'P':{k:str(v) for k,v in progs.items()}},open(os.environ['ATTACK_IDS'],'w'))
