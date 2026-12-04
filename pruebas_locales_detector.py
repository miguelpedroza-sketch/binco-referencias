import pgserver, psycopg2, uuid, json, threading, time, sys
srv = pgserver.get_server('/tmp/pg2/data', cleanup_mode='stop')
uri = srv.get_uri()
def conn():
    c = psycopg2.connect(uri); c.autocommit = True; return c
admin = conn(); cur = admin.cursor()
cur.execute("""
drop schema if exists public cascade; create schema public; grant usage on schema public to public;
drop schema if exists auth cascade; create schema auth;
create table auth.users(id uuid primary key, email text, raw_user_meta_data jsonb default '{}');
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if; if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if; end $$;
grant usage on schema public to authenticated, anon; grant usage on schema auth to authenticated, anon;
drop publication if exists supabase_realtime; create publication supabase_realtime;
""")
base = '/sessions/hopeful-ecstatic-johnson/mnt/outputs/binco-referencias-supabase/'
cur.execute(open(base+'schema.sql').read())
cur.execute(open(base+'migracion_001_detector_telefonos.sql').read())
cur.execute(open(base+'migracion_001_detector_telefonos.sql').read())  # idempotente
U = {k: str(uuid.uuid4()) for k in ['adm','ase1','ase2','val']}
for k,v in U.items():
    cur.execute("insert into auth.users(id,email) values (%s,%s)", (v, k+'@x.mx'))
for k,r in [('adm','admin'),('ase1','asesor'),('ase2','asesor'),('val','validador')]:
    cur.execute("update public.usuarios set rol=%s, nombre=%s where id=%s", (r, k.upper(), U[k]))
def as_user(c, u):
    k = c.cursor(); k.execute("set role authenticated; select set_config('request.jwt.claim.sub', %s, false)", (U[u],)); return k
J = json.dumps
seq = [0]
def nuevo_exp(u, cli_tel, refs, nombre=None, estatus='borrador', cid=None):
    seq[0]+=1; n = seq[0]
    c = conn(); k = as_user(c, u)
    if not cid:
        cid = f'c{n}'
        k.execute("insert into public.clientes(id,data) values (%s,%s)", (cid, J({'nombre': nombre or f'Cliente {n}', 'telefono': cli_tel})))
    pid = f'p{n}'
    k.execute("insert into public.procesos(id,data) values (%s,%s)", (pid, J({'clienteId': cid, 'asesorId': U[u] if u.startswith('ase') else U['ase1'], 'estatus': 'borrador', 'canal': 'Maat', 'fechaSolicitud': '2026-12-04'})))
    for i,(tipo,tel,nom) in enumerate(refs):
        orden = sum(1 for t in refs[:i] if t[0]==tipo)+1
        k.execute("insert into public.referencias(id,data) values (%s,%s)", (f'{pid}r{i}', J({'procesoId': pid, 'clienteId': cid, 'tipo': tipo, 'orden': orden, 'nombre': nom, 'telefono': tel, 'parentesco': 'TÍO/A' if tipo=='personal' else '', 'empresa': 'ACME' if tipo=='laboral' else '', 'estatus': 'pendiente'})))
    c.close(); return pid, cid
def alertas(pid):
    cur.execute("select nivel, campo, relacionado->>'folio', relacionado->>'tipo' from public.alertas_telefono where proceso_id=%s order by id", (pid,)); return cur.fetchall()
def folio(pid):
    cur.execute("select data->>'folio' from public.procesos where id=%s",(pid,)); return cur.fetchone()[0]
res = {}
def check(name, ok, info=''):
    res[name] = ok; print(('PASA ' if ok else 'FALLA'), name, '|', info)

# normalización
cur.execute("select public.normalizar_telefono(x) from unnest(array['81 1000 0012','(81)1000-0012','+52 81 1000 0012','+52 1 81 1000 0012','044 81 1000 0012','01 81 1000 0012','0052 81 1000 0012','+1 555 123 4567']) x")
norms = [r[0] for r in cur.fetchall()]
check('Normalización', norms[:7] == ['8110000012']*7 and norms[7]=='15551234567', norms)

# P1
p1,c1 = nuevo_exp('ase1','8110000001',[('personal','8110000011','Ana'),('personal','8110000012','Beto'),('personal','8110000013','Caro')])
k = as_user(conn(),'ase1'); k.execute("select count(*) from public.buscar_coincidencias_telefono('8119999999', %s, %s)", (p1,c1)); verde = k.fetchone()[0]
check('P1 tres referencias distintas → sin alerta', alertas(p1)==[] and verde==0, alertas(p1))
# P2
p2,c2 = nuevo_exp('ase1','8120000001',[('personal','8120000011','Dora'),('personal','8120000011','Eli'),('personal','8120000013','Fer')])
a2 = alertas(p2)
check('P2 dos referencias con el mismo teléfono → rojo', any(a[0]=='rojo' for a in a2), a2)
# P3
p3,c3 = nuevo_exp('ase1','8130000001',[('personal','8130000001','Gil'),('personal','8130000012','Hugo'),('personal','8130000013','Ivan')])
a3 = alertas(p3)
check('P3 referencia = teléfono del cliente → rojo', any(a[0]=='rojo' and a[3]=='Teléfono del cliente' for a in a3), a3)
# P4
p4,c4 = nuevo_exp('ase2','8140000001',[('personal','8110000011','Juan'),('personal','8140000012','Kim'),('personal','8140000013','Leo')])
a4 = alertas(p4); a1 = alertas(p1)
k2 = as_user(conn(),'ase2'); k2.execute("select nivel, folio, cliente_nombre, asesor_nombre, tipo_registro, estatus, puede_ver from public.buscar_coincidencias_telefono('8110000011', %s, %s)", (p4,c4)); b4 = k2.fetchall()
check('P4 teléfono de otro expediente de otro asesor → naranja (y aviso al otro expediente)', any(a[0]=='naranja' and a[2]==folio(p1) for a in a4) and any(a[0]=='naranja' and a[2]==folio(p4) for a in a1) and b4 and b4[0][0]=='naranja' and b4[0][6] is False, {'p4':a4,'p1':a1,'busqueda':b4})
# P5
p5,c5 = nuevo_exp('ase2','8150000001',[('personal','+52 (81) 1000-0012','Mia'),('personal','044 81 1000 0013','Noe'),('personal','8150000013','Oli')])
a5 = alertas(p5)
check('P5 mismo número con formato distinto → detectado', sum(1 for a in a5 if a[0]=='naranja' and a[2]==folio(p1))==2, a5)
# P6
p6,c6 = nuevo_exp('adm','8160000001',[('personal','8110000011','Pau'),('personal','8160000012','Quin'),('personal','8160000013','Rui')])
k3 = as_user(conn(),'ase2'); k3.execute("select folio from public.buscar_coincidencias_telefono('81-1000-0011')"); b6 = sorted(r[0] for r in k3.fetchall())
check('P6 número en tres expedientes → muestra las tres coincidencias', b6 == sorted([folio(p1),folio(p4),folio(p6)]), b6)
# P7
c7 = conn(); k7 = as_user(c7,'ase2')
k7.execute("select public.justificar_telefono_proceso(%s,'8110000011','Son hermanos y comparten teléfono')", (p4,)); nj = k7.fetchone()[0]
k7.execute("update public.procesos set data = data || '{\"estatus\":\"pendiente\"}' where id=%s", (p4,)); sent = k7.rowcount
cur.execute("select resultado, justificacion, revisado_por=%s from public.alertas_revision where proceso_id=%s", (U['ase2'],p4)); rv = cur.fetchall()
kv = as_user(conn(),'val'); kv.execute("select id from public.alertas_telefono where proceso_id=%s limit 1",(p4,)); aid = kv.fetchone()[0]
kv.execute("select public.revisar_alerta_telefono(%s,'procede','Confirmado por llamada: misma familia')",(aid,))
cur.execute("select count(*) from public.alertas_revision where alerta_id=%s",(aid,)); nrev = cur.fetchone()[0]
err = None
try:
    k7.execute("select public.revisar_alerta_telefono(%s,'procede','asesor no puede')",(aid,))
except Exception as e: err = str(e).split('\n')[0]
check('P7 duplicado legítimo → justificación registrada, envío permitido, validación revisa', nj>=1 and sent==1 and rv and rv[0][2] and nrev==2 and err and 'justificación' in err, {'justificadas':nj,'enviado':sent,'revisiones':nrev,'asesor_procede':err})
# P8
k8 = as_user(conn(),'ase2')
k8.execute("select count(*) from public.procesos where id=%s",(p1,)); v1 = k8.fetchone()[0]
k8.execute("select count(*) from public.referencias where proceso_id=%s",(p1,)); v2 = k8.fetchone()[0]
k8.execute("select count(*) from public.alertas_telefono where proceso_id=%s",(p1,)); v3 = k8.fetchone()[0]
errs = []
for q in ["select * from public._ocurrencias_telefono('8110000011')", "insert into public.alertas_telefono(proceso_id,telefono_norm,nivel,campo) values ('%s','1','rojo','x')" % p1, "delete from public.alertas_telefono", "truncate public.clientes", "update public.procesos set data = data || '{\"canal\":\"App\"}' where id='%s'" % p1]:
    c8 = conn(); kk = as_user(c8,'ase2')
    try:
        kk.execute(q); errs.append('PERMITIDO:'+str(kk.rowcount))
    except Exception as e: errs.append('negado')
    c8.close()
check('P8 asesor no ve ni modifica expedientes ajenos', v1==0 and v2==0 and v3==0 and errs[:4]==['negado']*4 and errs[4] in ('PERMITIDO:0','negado'), {'ve':[v1,v2,v3],'intentos':errs})
# P9 concurrencia
ca = psycopg2.connect(uri); cb = psycopg2.connect(uri)
ka = ca.cursor(); kb = cb.cursor()
for kx,u in [(ka,'ase1'),(kb,'ase2')]:
    kx.execute("set role authenticated; select set_config('request.jwt.claim.sub', %s, false)", (U[u],))
pa,ca_ = nuevo_exp('ase1','8190000001',[('personal','8190000011','S1'),('personal','8190000012','S2'),('personal','8190000013','S3')])
pb,cb_ = nuevo_exp('ase2','8190000002',[('personal','8190000021','T1'),('personal','8190000022','T2'),('personal','8190000023','T3')])
ka.execute("insert into public.referencias(id,data) values ('rA',%s)", (J({'procesoId':pa,'clienteId':ca_,'tipo':'laboral','orden':1,'nombre':'Jefe A','telefono':'8199999999','empresa':'X','estatus':'pendiente'}),))
done = {}
def tb():
    kb.execute("insert into public.referencias(id,data) values ('rB',%s)", (J({'procesoId':pb,'clienteId':cb_,'tipo':'laboral','orden':1,'nombre':'Jefe B','telefono':'81 9999 9999','empresa':'Y','estatus':'pendiente'}),))
    done['b'] = time.time(); cb.commit()
t = threading.Thread(target=tb); t.start(); time.sleep(1.5)
esperando = 'b' not in done
ca.commit(); t.join(5)
check('P9 dos asesores guardan el mismo teléfono al mismo tiempo → se detecta', esperando and (any(a[2]==folio(pa) for a in alertas(pb)) or any(a[2]==folio(pb) for a in alertas(pa))), {'B_esperó':esperando,'pb':alertas(pb),'pa':alertas(pa)})
# P10
pi,ci = nuevo_exp('ase1','81',[('personal','8100000001','U1'),('personal','','')])
c10 = conn(); k10 = as_user(c10,'ase1'); err = None
try: k10.execute("update public.procesos set data = data || '{\"estatus\":\"pendiente\"}' where id=%s",(pi,))
except Exception as e: err = str(e).split('\n')[0]
cur.execute("select estatus from public.procesos where id=%s",(pi,)); st = cur.fetchone()[0]
check('P10 información obligatoria incompleta → no se puede enviar y lista lo pendiente', err and 'Faltan datos' in err and st=='borrador', err)
# extras
cur.execute("select count(*) from public.consultas_telefono where telefono_mask like '%%0011'"); nq = cur.fetchone()[0]
cur.execute("select telefono_mask from public.consultas_telefono limit 1"); mask = cur.fetchone()[0]
check('Extra: consultas registradas con teléfono enmascarado', nq>=1 and '•' in mask, mask)
c11 = conn(); k11 = as_user(c11,'ase1'); e11=None
try: k11.execute("update public.alertas_revision set justificacion='x'")
except Exception as e: e11='negado'
check('Extra: historial de revisiones no se puede editar', e11=='negado')

# Renovación mismo cliente, mismos nombres → sin alerta; nombre distinto → amarillo
pr,_ = nuevo_exp('ase1','8110000001',[('personal','8110000011','Ana'),('personal','8110000012','Beto Cambiado'),('personal','8170000013','Zoe')], cid=c1)
ar = alertas(pr)
check('Extra: renovación con mismas referencias → sin alerta falsa; nombre distinto → amarillo', not any(a[2]==folio(p1) and a[0]!='amarillo' for a in ar) and any(a[0]=='amarillo' and a[2]==folio(p1) for a in ar) and not any(a[1]=='Teléfono del cliente' for a in ar), ar)
kv = as_user(conn(),'val'); kv.execute("select folio, puede_ver from public.buscar_coincidencias_telefono('8110000011')"); bv = kv.fetchall()
check('Extra: validación puede abrir coincidencias enviadas, no borradores', any(f==folio(p4) and pv for f,pv in bv) and any(f==folio(p1) and not pv for f,pv in bv), bv)

print('\nRESUMEN:', sum(bool(v) for v in res.values()), 'de', len(res))
