-- ===== PRUEBA EN PRODUCCIÓN QUE SE DESHACE SOLA =====
-- Todo el texto se ejecuta en una sola transacción. El bloque final termina
-- con RAISE EXCEPTION a propósito: Postgres deshace la migración y los datos
-- de prueba. El mensaje del error muestra los resultados.
DO $T$
DECLARE
  u_adm uuid := gen_random_uuid(); u_a1 uuid := gen_random_uuid(); u_a2 uuid := gen_random_uuid(); u_val uuid := gen_random_uuid();
  res text := ''; n int; t text; e text; ok boolean; fol text; fol2 text; fol3 text;
  procedure_dummy int;
BEGIN
  insert into auth.users(id, email) values (u_adm,'zzp-adm@prueba.invalid'),(u_a1,'zzp-a1@prueba.invalid'),(u_a2,'zzp-a2@prueba.invalid'),(u_val,'zzp-val@prueba.invalid');
  update public.usuarios set rol='admin', nombre='PRUEBA ADM' where id=u_adm;
  update public.usuarios set rol='asesor', nombre='PRUEBA ASESOR 1' where id=u_a1;
  update public.usuarios set rol='asesor', nombre='PRUEBA ASESOR 2' where id=u_a2;
  update public.usuarios set rol='validador', nombre='PRUEBA VALIDA' where id=u_val;

  -- helper: actuar como usuario
  -- P1 (asesor 1)
  perform set_config('request.jwt.claim.sub', u_a1::text, true); execute 'set local role authenticated';
  insert into public.clientes(id,data) values ('zzc1','{"nombre":"Cliente Prueba 1","telefono":"8155500001"}');
  insert into public.procesos(id,data) values ('zzp1', jsonb_build_object('clienteId','zzc1','asesorId',u_a1,'estatus','borrador','canal','Maat','fechaSolicitud','2026-12-04'));
  insert into public.referencias(id,data) values
   ('zzp1r1','{"procesoId":"zzp1","clienteId":"zzc1","tipo":"personal","orden":1,"nombre":"Ana","telefono":"8155500011","parentesco":"TÍO/A","estatus":"pendiente"}'),
   ('zzp1r2','{"procesoId":"zzp1","clienteId":"zzc1","tipo":"personal","orden":2,"nombre":"Beto","telefono":"8155500012","parentesco":"TÍO/A","estatus":"pendiente"}'),
   ('zzp1r3','{"procesoId":"zzp1","clienteId":"zzc1","tipo":"personal","orden":3,"nombre":"Caro","telefono":"8155500013","parentesco":"TÍO/A","estatus":"pendiente"}');
  execute 'reset role';
  select count(*) into n from public.alertas_telefono where proceso_id='zzp1';
  res := res || ' | P1:' || case when n=0 then 'PASA' else 'FALLA('||n||')' end;

  -- P2 y P3 (asesor 1)
  perform set_config('request.jwt.claim.sub', u_a1::text, true); execute 'set local role authenticated';
  insert into public.clientes(id,data) values ('zzc2','{"nombre":"Cliente Prueba 2","telefono":"8155500101"}');
  insert into public.procesos(id,data) values ('zzp2', jsonb_build_object('clienteId','zzc2','asesorId',u_a1,'estatus','borrador','canal','Maat','fechaSolicitud','2026-12-04'));
  insert into public.referencias(id,data) values
   ('zzp2r1','{"procesoId":"zzp2","clienteId":"zzc2","tipo":"personal","orden":1,"nombre":"Dora","telefono":"8155500111","parentesco":"TÍO/A","estatus":"pendiente"}'),
   ('zzp2r2','{"procesoId":"zzp2","clienteId":"zzc2","tipo":"personal","orden":2,"nombre":"Eli","telefono":"81 5550 0111","parentesco":"TÍO/A","estatus":"pendiente"}'),
   ('zzp2r3','{"procesoId":"zzp2","clienteId":"zzc2","tipo":"personal","orden":3,"nombre":"Fer","telefono":"8155500101","parentesco":"TÍO/A","estatus":"pendiente"}');
  execute 'reset role';
  select count(*) into n from public.alertas_telefono where proceso_id='zzp2' and nivel='rojo' and campo='Referencia personal 2';
  res := res || ' | P2:' || case when n>=1 then 'PASA' else 'FALLA' end;
  select count(*) into n from public.alertas_telefono where proceso_id='zzp2' and nivel='rojo' and relacionado->>'tipo'='Teléfono del cliente';
  res := res || ' | P3:' || case when n>=1 then 'PASA' else 'FALLA' end;

  -- P4 y P5 (asesor 2 usa teléfonos de asesor 1, con formatos distintos)
  perform set_config('request.jwt.claim.sub', u_a2::text, true); execute 'set local role authenticated';
  insert into public.clientes(id,data) values ('zzc4','{"nombre":"Cliente Prueba 4","telefono":"8155500401"}');
  insert into public.procesos(id,data) values ('zzp4', jsonb_build_object('clienteId','zzc4','asesorId',u_a2,'estatus','borrador','canal','App','fechaSolicitud','2026-12-04'));
  insert into public.referencias(id,data) values
   ('zzp4r1','{"procesoId":"zzp4","clienteId":"zzc4","tipo":"personal","orden":1,"nombre":"Juan","telefono":"8155500011","parentesco":"TÍO/A","estatus":"pendiente"}'),
   ('zzp4r2','{"procesoId":"zzp4","clienteId":"zzc4","tipo":"personal","orden":2,"nombre":"Kim","telefono":"+52 (81) 5550-0012","parentesco":"TÍO/A","estatus":"pendiente"}'),
   ('zzp4r3','{"procesoId":"zzp4","clienteId":"zzc4","tipo":"personal","orden":3,"nombre":"Leo","telefono":"044 81 5550 0013","parentesco":"TÍO/A","estatus":"pendiente"}');
  select count(*) into n from public.procesos where id='zzp1';
  res := res || ' | P8a(no ve ajeno):' || case when n=0 then 'PASA' else 'FALLA' end;
  select count(*) into n from public.referencias where proceso_id='zzp1';
  res := res || ' | P8b(no ve refs ajenas):' || case when n=0 then 'PASA' else 'FALLA' end;
  update public.procesos set data = data || '{"canal":"App"}' where id='zzp1'; get diagnostics n = row_count;
  res := res || ' | P8c(no modifica ajeno):' || case when n=0 then 'PASA' else 'FALLA' end;
  select count(*) into n from public.buscar_coincidencias_telefono('8155500011','zzp4','zzc4') where nivel='naranja' and asesor_nombre='PRUEBA ASESOR 1' and cliente_nombre='Cliente Prueba 1' and puede_ver = false;
  res := res || ' | P4(busqueda):' || case when n=1 then 'PASA' else 'FALLA('||n||')' end;
  begin
    perform * from public._ocurrencias_telefono('8155500011'); e := 'FALLA';
  exception when others then e := 'PASA'; end;
  res := res || ' | P8d(función interna bloqueada):' || e;
  begin
    insert into public.alertas_telefono(proceso_id,telefono_norm,nivel,campo) values ('zzp4','1','rojo','x'); e := 'FALLA';
  exception when others then e := 'PASA'; end;
  res := res || ' | P8e(no inserta alertas):' || e;
  execute 'reset role';
  select count(*) into n from public.alertas_telefono where proceso_id='zzp4' and nivel='naranja' and proceso_relacionado_id='zzp1';
  res := res || ' | P4(alerta):' || case when n>=1 then 'PASA' else 'FALLA' end;
  select count(*) into n from public.alertas_telefono where proceso_id='zzp1' and nivel='naranja' and proceso_relacionado_id='zzp4';
  res := res || ' | P4(aviso al otro):' || case when n>=1 then 'PASA' else 'FALLA' end;
  select count(*) into n from public.alertas_telefono where proceso_id='zzp4' and proceso_relacionado_id='zzp1' and campo in ('Referencia personal 2','Referencia personal 3');
  res := res || ' | P5(formatos):' || case when n=2 then 'PASA' else 'FALLA('||n||')' end;

  -- P6 tercer expediente (admin)
  perform set_config('request.jwt.claim.sub', u_adm::text, true); execute 'set local role authenticated';
  insert into public.clientes(id,data) values ('zzc6','{"nombre":"Cliente Prueba 6","telefono":"8155500601"}');
  insert into public.procesos(id,data) values ('zzp6', jsonb_build_object('clienteId','zzc6','asesorId',u_a1,'estatus','borrador','canal','Maat','fechaSolicitud','2026-12-04'));
  insert into public.referencias(id,data) values ('zzp6r1','{"procesoId":"zzp6","clienteId":"zzc6","tipo":"laboral","orden":1,"nombre":"Jefe","telefono":"81-5550-0011","empresa":"ACME","estatus":"pendiente"}');
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', u_a2::text, true); execute 'set local role authenticated';
  select count(distinct folio) into n from public.buscar_coincidencias_telefono('(81) 5550 0011');
  execute 'reset role';
  res := res || ' | P6(3 expedientes):' || case when n=3 then 'PASA' else 'FALLA('||n||')' end;

  -- P7 justificación + envío + revisión de validación
  perform set_config('request.jwt.claim.sub', u_a2::text, true); execute 'set local role authenticated';
  select public.justificar_telefono_proceso('zzp4','8155500011','Son hermanos y comparten teléfono') into n;
  update public.procesos set data = data || '{"estatus":"pendiente"}' where id='zzp4';
  execute 'reset role';
  select count(*) into n from public.alertas_revision where proceso_id='zzp4' and resultado='justificado' and revisado_por=u_a2;
  ok := exists (select 1 from public.procesos where id='zzp4' and estatus='pendiente');
  perform set_config('request.jwt.claim.sub', u_val::text, true); execute 'set local role authenticated';
  perform public.revisar_alerta_telefono((select id from public.alertas_telefono where proceso_id='zzp4' order by id limit 1),'procede','Confirmado: misma familia');
  execute 'reset role';
  select count(*) into procedure_dummy from public.alertas_revision where proceso_id='zzp4' and resultado='procede';
  res := res || ' | P7:' || case when n>=1 and ok and procedure_dummy>=1 then 'PASA' else 'FALLA('||n||','||ok||','||procedure_dummy||')' end;

  -- P9: el bloqueo por número existe (la concurrencia real se probó en local)
  select count(*) into n from pg_proc where proname='_detectar_telefono' and prosrc like '%pg_advisory_xact_lock%';
  res := res || ' | P9(bloqueo instalado):' || case when n=1 then 'PASA' else 'FALLA' end;

  -- P10 incompleto
  perform set_config('request.jwt.claim.sub', u_a1::text, true); execute 'set local role authenticated';
  insert into public.clientes(id,data) values ('zzc10','{"nombre":"Cliente Prueba 10","telefono":"81"}');
  insert into public.procesos(id,data) values ('zzp10', jsonb_build_object('clienteId','zzc10','asesorId',u_a1,'estatus','borrador','canal','Maat','fechaSolicitud','2026-12-04'));
  begin
    update public.procesos set data = data || '{"estatus":"pendiente"}' where id='zzp10'; e := 'FALLA';
  exception when others then e := case when sqlerrm like 'Faltan datos obligatorios%' then 'PASA' else 'FALLA:'||sqlerrm end; end;
  execute 'reset role';
  res := res || ' | P10:' || e;

  -- Datos reales intactos
  select count(*) into n from public.procesos where id not like 'zz%';
  res := res || ' | Reales(procesos)=' || n;

  RAISE EXCEPTION 'RESULTADOS%  ·  (prueba revertida, nada se guardó)', res;
END $T$;
