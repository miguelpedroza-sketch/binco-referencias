-- =====================================================================
-- BINCO Referencias 2.0 · Migración 001 · Detector de teléfonos duplicados
--
-- Qué agrega (no borra ni modifica datos existentes):
--  1. normalizar_telefono(): una sola regla de normalización.
--  2. Columna calculada telefono_norm en clientes y referencias + índices.
--  3. Tablas de solo-agregar: alertas_telefono, alertas_revision,
--     consultas_telefono (bitácora de búsquedas, teléfono enmascarado).
--  4. Función segura buscar_coincidencias_telefono(): revisa TODOS los
--     expedientes sin abrir el acceso a los expedientes ajenos.
--  5. Triggers que detectan coincidencias al GUARDAR, con bloqueo por
--     número para que dos capturas simultáneas no se pierdan.
--  6. Funciones para justificar / revisar alertas.
--  7. Quita permisos sobrantes (TRUNCATE, TRIGGER, REFERENCES).
--
-- Se puede ejecutar más de una vez (idempotente).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Normalización
--    Quita todo lo que no sea dígito. Para México conserva los últimos 10
--    dígitos cuando trae lada de país (52, 521, 0052), larga distancia (01)
--    o prefijo de celular antiguo (044 / 045). Otros formatos se conservan
--    completos para no confundir números de otros países.
-- ---------------------------------------------------------------------
create or replace function public.normalizar_telefono(t text) returns text
language sql immutable as $$
  select case
    when d = '' then null
    when length(d) = 10 then d
    when length(d) = 12 and left(d, 2) in ('52', '01') then right(d, 10)
    when length(d) = 13 and (left(d, 3) in ('521', '044', '045')) then right(d, 10)
    when length(d) = 14 and left(d, 4) = '0052' then right(d, 10)
    when length(d) = 15 and left(d, 5) = '00521' then right(d, 10)
    else d
  end
  from (select regexp_replace(coalesce(t, ''), '\D', '', 'g') as d) x
$$;

create or replace function public.normalizar_nombre(t text) returns text
language sql immutable as $$
  select nullif(regexp_replace(lower(translate(trim(coalesce(t, '')),
    'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun')), '\s+', ' ', 'g'), '')
$$;

create or replace function public.enmascarar_telefono(t text) returns text
language sql immutable as $$
  select case when t is null then null
              when length(t) <= 4 then '****'
              else repeat('•', length(t) - 4) || right(t, 4) end
$$;

-- ---------------------------------------------------------------------
-- 2. Columnas calculadas e índices (no disparan triggers ni cambian data)
-- ---------------------------------------------------------------------
alter table public.clientes
  add column if not exists telefono_norm text
  generated always as (public.normalizar_telefono(data->>'telefono')) stored;
alter table public.referencias
  add column if not exists telefono_norm text
  generated always as (public.normalizar_telefono(data->>'telefono')) stored;

create index if not exists clientes_tel_norm_idx    on public.clientes(telefono_norm);
create index if not exists referencias_tel_norm_idx on public.referencias(telefono_norm);

-- ---------------------------------------------------------------------
-- 3. Tablas nuevas (solo se agregan registros)
-- ---------------------------------------------------------------------
create table if not exists public.alertas_telefono (
  id                     bigserial primary key,
  proceso_id             text not null references public.procesos(id),
  telefono_norm          text not null,
  nivel                  text not null check (nivel in ('rojo','naranja','amarillo')),
  campo                  text not null,          -- dónde está en ESTE expediente
  proceso_relacionado_id text references public.procesos(id),
  cliente_relacionado_id text references public.clientes(id),
  relacionado            jsonb not null default '{}'::jsonb, -- folio, cliente, asesor, tipo, estatus
  detectado_por          uuid references public.usuarios(id),
  detectado_en           timestamptz not null default now(),
  origen                 text not null default 'guardado' -- guardado | coincidencia_nueva
);
create unique index if not exists alertas_unica_idx on public.alertas_telefono
  (proceso_id, telefono_norm, campo, coalesce(proceso_relacionado_id, ''), coalesce((relacionado->>'tipo'), ''));
create index if not exists alertas_proceso_idx on public.alertas_telefono(proceso_id);
create index if not exists alertas_tel_idx on public.alertas_telefono(telefono_norm);

create table if not exists public.alertas_revision (
  id            bigserial primary key,
  alerta_id     bigint not null references public.alertas_telefono(id),
  proceso_id    text not null references public.procesos(id),
  resultado     text not null check (resultado in ('justificado','procede','sospechoso','descartado')),
  justificacion text not null check (length(trim(justificacion)) >= 5),
  revisado_por  uuid not null references public.usuarios(id),
  rol           text,
  revisado_en   timestamptz not null default now()
);
create index if not exists alertas_rev_alerta_idx on public.alertas_revision(alerta_id);
create index if not exists alertas_rev_proceso_idx on public.alertas_revision(proceso_id);

create table if not exists public.consultas_telefono (
  id            bigserial primary key,
  usuario_id    uuid,
  telefono_mask text,
  resultados    int,
  en            timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 4. Ocurrencias de un número en TODO el sistema (uso interno)
-- ---------------------------------------------------------------------
create or replace function public._ocurrencias_telefono(n text)
returns table (
  origen text, referencia_id text, cliente_id text, proceso_id text, folio text,
  cliente_nombre text, nombre_registro text, tipo_registro text, estatus text,
  asesor_id uuid, asesor_nombre text, fecha timestamptz)
language sql stable security definer set search_path = public as $$
  -- como teléfono del cliente (una fila por proceso del cliente)
  select 'cliente', null::text, c.id, p.id, p.data->>'folio',
         c.data->>'nombre', c.data->>'nombre', 'Teléfono del cliente', p.estatus,
         p.asesor_id, ua.nombre, p.creado_en
  from public.clientes c
  join public.procesos p on p.cliente_id = c.id
  left join public.usuarios ua on ua.id = p.asesor_id
  where c.telefono_norm = n
  union all
  -- como referencia
  select 'referencia', r.id, r.cliente_id, r.proceso_id, p.data->>'folio',
         c.data->>'nombre', r.data->>'nombre',
         case r.tipo when 'personal' then 'Referencia personal ' || coalesce(r.data->>'orden', '')
                     when 'laboral'  then 'Referencia laboral ' || coalesce(r.data->>'orden', '')
                     else 'Referencia adicional' end,
         p.estatus, p.asesor_id, ua.nombre, p.creado_en
  from public.referencias r
  join public.procesos p on p.id = r.proceso_id
  join public.clientes c on c.id = r.cliente_id
  left join public.usuarios ua on ua.id = p.asesor_id
  where r.telefono_norm = n and coalesce(r.data->>'retirada', 'false') <> 'true'
$$;
revoke all on function public._ocurrencias_telefono(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 5. Búsqueda segura para la pantalla (asesor, validación, admin)
--    Devuelve solo lo necesario para advertir. "puede_ver" indica si el
--    usuario tiene permiso de abrir ese expediente (los permisos no cambian).
-- ---------------------------------------------------------------------
create or replace function public.buscar_coincidencias_telefono(
  p_telefono text, p_excluir_proceso text default null, p_cliente text default null)
returns table (
  nivel text, origen text, proceso_id text, folio text, cliente_nombre text,
  tipo_registro text, estatus text, asesor_nombre text, fecha timestamptz,
  mismo_cliente boolean, puede_ver boolean)
language plpgsql volatile security definer set search_path = public as $$
declare n text := public.normalizar_telefono(p_telefono); cnt int;
begin
  if public.mi_rol() is null then raise exception 'Sin permiso'; end if;
  if n is null or length(n) < 8 then return; end if;
  return query
    select case when o.cliente_id = p_cliente or o.estatus = 'cancelado' then 'amarillo' else 'naranja' end,
           o.origen, o.proceso_id, o.folio, o.cliente_nombre, o.tipo_registro, o.estatus,
           o.asesor_nombre, o.fecha, (o.cliente_id = p_cliente), public.puede_ver_proceso(o.proceso_id)
    from public._ocurrencias_telefono(n) o
    where o.proceso_id is distinct from p_excluir_proceso
    order by o.fecha desc
    limit 50;
  get diagnostics cnt = row_count;
  insert into public.consultas_telefono(usuario_id, telefono_mask, resultados)
  values (auth.uid(), public.enmascarar_telefono(n), cnt);
end $$;
revoke all on function public.buscar_coincidencias_telefono(text, text, text) from public, anon;
grant execute on function public.buscar_coincidencias_telefono(text, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 6. Detección al guardar (triggers) con bloqueo por número
-- ---------------------------------------------------------------------
create or replace function public._detectar_telefono(
  p_proceso text, p_cliente text, p_n text, p_campo text, p_nombre text, p_excluir_ref text, p_origen_cliente boolean)
returns void language plpgsql security definer set search_path = public as $$
declare o record; v_nivel text; rel jsonb; mi_folio text; mi_cliente text; mi_asesor text; mi_estatus text;
begin
  if p_n is null or length(p_n) < 8 or p_proceso is null then return; end if;
  -- Serializa a quien guarda el mismo número al mismo tiempo: el segundo
  -- espera a que el primero termine y entonces sí lo ve.
  perform pg_advisory_xact_lock(hashtext('binco-tel:' || p_n));
  select p.data->>'folio', c.data->>'nombre', ua.nombre, p.estatus into mi_folio, mi_cliente, mi_asesor, mi_estatus
    from public.procesos p join public.clientes c on c.id = p.cliente_id left join public.usuarios ua on ua.id = p.asesor_id
   where p.id = p_proceso;
  for o in select * from public._ocurrencias_telefono(p_n) loop
    -- no compararse consigo mismo
    if p_excluir_ref is not null and o.referencia_id = p_excluir_ref then continue; end if;
    if p_origen_cliente and o.origen = 'cliente' and o.proceso_id = p_proceso then continue; end if;
    if o.proceso_id = p_proceso then
      v_nivel := 'rojo';
    elsif o.cliente_id = p_cliente then
      -- expediente anterior del mismo cliente: solo alerta si el nombre cambió
      if public.normalizar_nombre(o.nombre_registro) = public.normalizar_nombre(p_nombre) then continue; end if;
      v_nivel := 'amarillo';
    elsif o.estatus = 'cancelado' then
      v_nivel := 'amarillo';
    else
      v_nivel := 'naranja';
    end if;
    rel := jsonb_build_object('folio', o.folio, 'cliente', o.cliente_nombre, 'asesor', o.asesor_nombre,
                              'tipo', o.tipo_registro, 'estatus', o.estatus, 'fecha', o.fecha);
    insert into public.alertas_telefono(proceso_id, telefono_norm, nivel, campo, proceso_relacionado_id, cliente_relacionado_id, relacionado, detectado_por)
    values (p_proceso, p_n, v_nivel, p_campo, o.proceso_id, o.cliente_id, rel, auth.uid())
    on conflict do nothing;
    -- avisar también al otro expediente (si es otro y está activo)
    if o.proceso_id <> p_proceso and o.estatus not in ('cancelado') then
      insert into public.alertas_telefono(proceso_id, telefono_norm, nivel, campo, proceso_relacionado_id, cliente_relacionado_id, relacionado, detectado_por, origen)
      values (o.proceso_id, p_n, case when v_nivel = 'amarillo' then 'amarillo' else 'naranja' end, o.tipo_registro, p_proceso, p_cliente,
              jsonb_build_object('folio', mi_folio, 'cliente', mi_cliente, 'asesor', mi_asesor, 'tipo', p_campo, 'estatus', mi_estatus, 'fecha', now()),
              auth.uid(), 'coincidencia_nueva')
      on conflict do nothing;
    end if;
  end loop;
end $$;
revoke all on function public._detectar_telefono(text, text, text, text, text, text, boolean) from public, anon, authenticated;

create or replace function public.tg_tel_referencias() returns trigger
language plpgsql security definer set search_path = public as $$
declare campo text;
begin
  if coalesce(new.data->>'retirada', 'false') = 'true' then return new; end if;
  if tg_op = 'UPDATE' and new.telefono_norm is not distinct from old.telefono_norm then return new; end if;
  campo := case new.tipo when 'personal' then 'Referencia personal ' || coalesce(new.data->>'orden', '')
                         when 'laboral'  then 'Referencia laboral ' || coalesce(new.data->>'orden', '')
                         else 'Referencia adicional' end;
  perform public._detectar_telefono(new.proceso_id, new.cliente_id, new.telefono_norm, campo, new.data->>'nombre', new.id, false);
  return new;
end $$;

create or replace function public.tg_tel_procesos() returns trigger
language plpgsql security definer set search_path = public as $$
declare c record;
begin
  select telefono_norm, data->>'nombre' nombre into c from public.clientes where id = new.cliente_id;
  perform public._detectar_telefono(new.id, new.cliente_id, c.telefono_norm, 'Teléfono del cliente', c.nombre, null, true);
  return new;
end $$;

create or replace function public.tg_tel_clientes() returns trigger
language plpgsql security definer set search_path = public as $$
declare p record;
begin
  if new.telefono_norm is not distinct from old.telefono_norm then return new; end if;
  for p in select id from public.procesos where cliente_id = new.id and estatus not in ('completada','parcial','cancelado') loop
    perform public._detectar_telefono(p.id, new.id, new.telefono_norm, 'Teléfono del cliente', new.data->>'nombre', null, true);
  end loop;
  return new;
end $$;

drop trigger if exists t_tel_referencias on public.referencias;
create trigger t_tel_referencias after insert or update on public.referencias
  for each row execute function public.tg_tel_referencias();
drop trigger if exists t_tel_procesos on public.procesos;
create trigger t_tel_procesos after insert on public.procesos
  for each row execute function public.tg_tel_procesos();
drop trigger if exists t_tel_clientes on public.clientes;
create trigger t_tel_clientes after update on public.clientes
  for each row execute function public.tg_tel_clientes();

-- ---------------------------------------------------------------------
-- 7. Revisión / justificación de alertas
--    Asesor: solo "justificado", en sus propios expedientes.
--    Validación, supervisor y admin: procede / sospechoso / descartado.
-- ---------------------------------------------------------------------
create or replace function public.revisar_alerta_telefono(p_alerta bigint, p_resultado text, p_justificacion text)
returns bigint language plpgsql security definer set search_path = public as $$
declare a record; r text := public.mi_rol(); nid bigint;
begin
  select * into a from public.alertas_telefono where id = p_alerta;
  if a is null then raise exception 'Alerta no encontrada'; end if;
  if r is null or not public.puede_ver_proceso(a.proceso_id) then raise exception 'Sin permiso sobre este expediente'; end if;
  if r = 'asesor' and p_resultado <> 'justificado' then raise exception 'El asesor solo puede registrar una justificación'; end if;
  if r <> 'asesor' and p_resultado not in ('justificado','procede','sospechoso','descartado') then raise exception 'Resultado no válido'; end if;
  insert into public.alertas_revision(alerta_id, proceso_id, resultado, justificacion, revisado_por, rol)
  values (p_alerta, a.proceso_id, p_resultado, trim(p_justificacion), auth.uid(), r) returning id into nid;
  return nid;
end $$;
revoke all on function public.revisar_alerta_telefono(bigint, text, text) from public, anon;
grant execute on function public.revisar_alerta_telefono(bigint, text, text) to authenticated;

-- Justificar de una vez todas las alertas de un número en un expediente
create or replace function public.justificar_telefono_proceso(p_proceso text, p_telefono text, p_justificacion text)
returns int language plpgsql security definer set search_path = public as $$
declare a record; n text := public.normalizar_telefono(p_telefono); k int := 0;
begin
  for a in select id from public.alertas_telefono at
            where at.proceso_id = p_proceso and at.telefono_norm = n
              and not exists (select 1 from public.alertas_revision rv where rv.alerta_id = at.id) loop
    perform public.revisar_alerta_telefono(a.id, 'justificado', p_justificacion);
    k := k + 1;
  end loop;
  return k;
end $$;
revoke all on function public.justificar_telefono_proceso(text, text, text) from public, anon;
grant execute on function public.justificar_telefono_proceso(text, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 8. Permisos y protección de las tablas nuevas
-- ---------------------------------------------------------------------
alter table public.alertas_telefono   enable row level security;
alter table public.alertas_revision   enable row level security;
alter table public.consultas_telefono enable row level security;

drop policy if exists alertas_sel on public.alertas_telefono;
create policy alertas_sel on public.alertas_telefono for select to authenticated
  using (public.puede_ver_proceso(proceso_id));
drop policy if exists alertas_rev_sel on public.alertas_revision;
create policy alertas_rev_sel on public.alertas_revision for select to authenticated
  using (public.puede_ver_proceso(proceso_id));
drop policy if exists consultas_sel on public.consultas_telefono;
create policy consultas_sel on public.consultas_telefono for select to authenticated
  using (public.mi_rol() = 'admin');
-- Sin políticas de INSERT/UPDATE/DELETE: solo escriben las funciones seguras.

revoke all on public.alertas_telefono, public.alertas_revision, public.consultas_telefono from anon, authenticated;
grant select on public.alertas_telefono, public.alertas_revision, public.consultas_telefono to authenticated;

do $$
declare t text;
begin
  foreach t in array array['alertas_telefono','alertas_revision','consultas_telefono'] loop
    execute format('drop trigger if exists t_sin_borrar on public.%I', t);
    execute format('create trigger t_sin_borrar before delete on public.%I for each row execute function public.tg_sin_borrar()', t);
    execute format('drop trigger if exists t_sin_cambios on public.%I', t);
    execute format('create trigger t_sin_cambios before update on public.%I for each row execute function public.tg_sin_cambios()', t);
  end loop;
  foreach t in array array['alertas_telefono','alertas_revision'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- Permisos sobrantes que Supabase da por defecto (no se usan desde la app)
revoke truncate, trigger, references on all tables in schema public from anon, authenticated;

-- ---------------------------------------------------------------------
-- 9. Información obligatoria completa antes de enviar a validación
--    Se revisa en el servidor al pasar de borrador/aclaración a pendiente.
-- ---------------------------------------------------------------------
create or replace function public.faltantes_proceso(p_proceso text, p_data jsonb default null, p_asesor uuid default null) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare f text[] := '{}'; p record; c record; r record; nper int := 0;
begin
  if public.mi_rol() is not null and not public.puede_ver_proceso(p_proceso) then raise exception 'Sin permiso'; end if;
  select * into p from public.procesos where id = p_proceso;
  if p_data is not null then p.data := p_data; end if;
  if p_asesor is not null then p.asesor_id := p_asesor; end if;
  select * into c from public.clientes where id = p.cliente_id;
  if coalesce(trim(c.data->>'nombre'), '') = '' then f := array_append(f, 'Nombre del cliente'::text); end if;
  if coalesce(length(c.telefono_norm), 0) <> 10 then f := array_append(f, 'Teléfono del cliente (10 dígitos)'::text); end if;
  if coalesce(p.data->>'canal', '') = '' then f := array_append(f, 'Canal'::text); end if;
  if coalesce(p.data->>'fechaSolicitud', '') = '' then f := array_append(f, 'Fecha de solicitud'::text); end if;
  if p.asesor_id is null then f := array_append(f, 'Asesor responsable'::text); end if;
  for r in select * from public.referencias where proceso_id = p_proceso and coalesce(data->>'retirada', 'false') <> 'true' loop
    if r.tipo = 'personal' then nper := nper + 1; end if;
    if coalesce(trim(r.data->>'nombre'), '') = '' then f := array_append(f, ('Nombre · ' || r.tipo || ' ' || coalesce(r.data->>'orden', ''))::text); end if;
    if coalesce(length(r.telefono_norm), 0) <> 10 then f := array_append(f, ('Teléfono (10 dígitos) · ' || r.tipo || ' ' || coalesce(r.data->>'orden', ''))::text); end if;
    if r.tipo = 'personal' and coalesce(r.data->>'parentesco', '') = '' then f := array_append(f, ('Parentesco · personal ' || coalesce(r.data->>'orden', ''))::text); end if;
    if r.tipo = 'laboral' and coalesce(trim(r.data->>'empresa'), '') = '' then f := array_append(f, ('Empresa · laboral ' || coalesce(r.data->>'orden', ''))::text); end if;
  end loop;
  if nper < 3 then f := array_append(f, ('Referencias personales: ' || nper || ' de 3')::text); end if;
  return f;
end $$;
revoke all on function public.faltantes_proceso(text, jsonb, uuid) from public, anon;
grant execute on function public.faltantes_proceso(text, jsonb, uuid) to authenticated;

create or replace function public.tg_completitud() returns trigger
language plpgsql security definer set search_path = public as $$
declare f text[];
begin
  -- Se usa el estatus de "data" porque este trigger corre antes de t_procesos.
  if (new.data->>'estatus') = 'pendiente' and old.estatus in ('borrador', 'aclaracion') then
    f := public.faltantes_proceso(new.id, new.data, nullif(new.data->>'asesorId', '')::uuid);
    if array_length(f, 1) > 0 then
      raise exception 'Faltan datos obligatorios: %', array_to_string(f, '; ');
    end if;
  end if;
  return new;
end $$;
drop trigger if exists t_completitud on public.procesos;
create trigger t_completitud before update on public.procesos
  for each row execute function public.tg_completitud();
