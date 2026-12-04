import pgserver, psycopg2, uuid, json
srv = pgserver.get_server('/tmp/pg2/data', cleanup_mode='stop'); uri = srv.get_uri()
def conn():
    c = psycopg2.connect(uri); c.autocommit = True; return c
a = conn(); k = a.cursor()
base='/sessions/hopeful-ecstatic-johnson/mnt/outputs/binco-referencias-supabase/'
k.execute("""drop schema if exists public cascade; create schema public; grant usage on schema public to public;
drop schema if exists auth cascade; create schema auth;
create table auth.users(id uuid primary key, email text, raw_user_meta_data jsonb default '{}');
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
grant usage on schema auth to authenticated, anon; grant usage on schema public to authenticated, anon;
drop publication if exists supabase_realtime; create publication supabase_realtime;""")
for f in ['schema.sql','migracion_001_detector_telefonos.sql','migracion_002_renovacion_otro_asesor.sql','migracion_002_renovacion_otro_asesor.sql']: k.execute(open(base+f).read())
U={x:str(uuid.uuid4()) for x in ['adm','ale','car','val']}
for x,v in U.items(): k.execute("insert into auth.users(id,email) values (%s,%s)",(v,x+'@x'))
for x,r in [('adm','admin'),('ale','asesor'),('car','asesor'),('val','validador')]: k.execute("update public.usuarios set rol=%s,nombre=%s where id=%s",(r,x.upper(),U[x]))
def as_(u):
    c=conn(); cur=c.cursor(); cur.execute("set role authenticated; select set_config('request.jwt.claim.sub',%s,false)",(U[u],)); return cur
J=json.dumps; res={}
def check(n,ok,info=''): res[n]=bool(ok); print('PASA ' if ok else 'FALLA',n,'|',info)
# Alejandra: cliente + proceso completo + intento con respuestas
x=as_('ale')
x.execute("insert into public.clientes(id,data) values ('c1',%s)",(J({'nombre':'Cliente Renueva','telefono':'8123456789'}),))
x.execute("insert into public.procesos(id,data) values ('p1',%s)",(J({'clienteId':'c1','asesorId':U['ale'],'estatus':'borrador','canal':'Maat','fechaSolicitud':'2026-11-01'}),))
for i,(n,t) in enumerate([('Ana','8100000001'),('Beto','8100000002'),('Caro','8100000003')]):
    x.execute("insert into public.referencias(id,data) values (%s,%s)",(f'r{i}',J({'procesoId':'p1','clienteId':'c1','tipo':'personal','orden':i+1,'nombre':n,'telefono':t,'parentesco':'TÍO/A','observaciones':'nota de ale','estatus':'pendiente'})))
x.execute("update public.procesos set data=data||'{\"estatus\":\"pendiente\"}' where id='p1'")
v=as_('val'); v.execute("insert into public.intentos(id,data) values ('i1',%s)",(J({'referenciaId':'r0','procesoId':'p1','validadorId':U['val'],'estado':'abierto','respuestas':{'p_dom':'NO'},'comentarios':'secreto'}),))
# Carlos
c=as_('car')
c.execute("select count(*) from public.procesos where cliente_id='c1'"); antes=c.fetchone()[0]
c.execute("select folio, puede_ver from public.buscar_coincidencias_telefono('81 2345 6789')"); bus=c.fetchall()
err=None
try: c.execute("select public.iniciar_renovacion('p1','8100009999')")
except Exception as e: err=str(e).split('\n')[0]
check('R1 teléfono incorrecto → no permite iniciar', err and 'no coincide' in err, err)
c=as_('car'); c.execute("select public.iniciar_renovacion('p1','+52 81 2345 6789')"); nuevo=c.fetchone()[0]
c.execute("select public.iniciar_renovacion('p1','8123456789')"); otra=c.fetchone()[0]
check('R2 Carlos inicia renovación con el teléfono correcto (y no duplica si repite)', nuevo and otra==nuevo, nuevo)
c.execute("select id, estatus, data->>'tipoSolicitud', data->>'renovacionDe', asesor_id=%s from public.procesos where cliente_id='c1'",(U['car'],)); vis=c.fetchall()
check('R3 Carlos ve SOLO su proceso nuevo (no el de Alejandra)', antes==0 and len(vis)==1 and vis[0][0]==nuevo and vis[0][1]=='borrador' and vis[0][2]=='Renovación' and vis[0][4], vis)
c.execute("select data->>'nombre', data->>'telefono', data->>'parentesco', data->>'estatus', data->>'observaciones' from public.referencias where proceso_id=%s order by data->>'orden'",(nuevo,)); refs=c.fetchall()
check('R4 referencias copiadas como pendientes, sin observaciones del otro asesor', len(refs)==3 and all(r[3]=='pendiente' and r[4]=='' for r in refs) and refs[0][0]=='Ana', refs)
c.execute("select count(*) from public.intentos"); ni=c.fetchone()[0]
c.execute("select count(*) from public.referencias where proceso_id='p1'"); nr=c.fetchone()[0]
check('R5 Carlos NO ve llamadas ni referencias del proceso anterior', ni==0 and nr==0, (ni,nr))
c.execute("select count(*) from public.clientes where id='c1'"); vc=c.fetchone()[0]
k.execute("select count(*) from public.clientes"); totc=k.fetchone()[0]
check('R6 mismo expediente: no se duplica el cliente', vc==1 and totc==1, (vc,totc))
k.execute("select count(*) from public.alertas_telefono where proceso_id=%s",(nuevo,)); al=k.fetchone()[0]
check('R7 sin alertas falsas (mismo cliente, mismas referencias)', al==0, al)
k.execute("select usuario_id=%s, data->>'accion' from public.bitacora where proceso_id=%s",(U['car'],nuevo)); bt=k.fetchall()
check('R8 queda en bitácora a nombre de Carlos', bt and bt[0][0] and 'renovación' in bt[0][1], bt)
c.execute("update public.procesos set data=data||'{\"canal\":\"App\"}' where id=%s",(nuevo,)); upd=c.rowcount
c.execute("update public.procesos set data=data||'{\"canal\":\"App\"}' where id='p1'"); upd2=c.rowcount
check('R9 Carlos edita su proceso, no el de Alejandra', upd==1 and upd2==0, (upd,upd2))
v2=as_('val'); err=None
try: v2.execute("select public.iniciar_renovacion('p1','8123456789')")
except Exception as e: err=str(e).split('\n')[0]
check('R10 validación no puede iniciar renovaciones', err and 'perfil' in err, err)
# Transferir (admin)
ad=as_('adm'); ad.execute("update public.procesos set data = data || jsonb_build_object('asesorId', %s::text) where id='p1'",(U['car'],))
c=as_('car'); c.execute("select count(*) from public.procesos where cliente_id='c1'"); tr=c.fetchone()[0]
c.execute("select count(*) from public.intentos where proceso_id='p1'"); tri=c.fetchone()[0]
al_=as_('ale'); al_.execute("select count(*) from public.procesos where id='p1'"); ale_ve=al_.fetchone()[0]
check('T1 transferir: el nuevo asesor ve el historial y la anterior ya no', tr==2 and tri==1 and ale_ve==0, (tr,tri,ale_ve))
c2=as_('ale'); c2.execute("update public.procesos set data = data || jsonb_build_object('asesorId', %s::text) where id='p1'",(U['ale'],)); 
check('T2 un asesor no puede transferir', c2.rowcount==0, c2.rowcount)
print('\nRESUMEN 002:', sum(res.values()), 'de', len(res))
