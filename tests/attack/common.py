import psycopg,json
import os
# Only ever the throwaway copies run.sh makes, on this Mac.
D="postgresql://postgres:postgres@127.0.0.1:54322/"+os.environ.get("ATTACK_DB","attack")
MARIA='22222222-2222-2222-2222-222222222222';PRIYA='55555555-5555-5555-5555-555555555555';TARA='11111111-1111-1111-1111-111111111111';PRO='77777777-7777-7777-7777-777777777777'
KEN='33333333-3333-3333-3333-333333333333';ROB='44444444-4444-4444-4444-444444444444'
def as_(c,uid,role='authenticated'):
    c.execute("select set_config('request.jwt.claims',%s,true)",(json.dumps({'sub':uid,'role':role}),)); c.execute(f"set local role {role}")
def su(c): c.execute("reset role")
