-- =====================================================================
-- BINCO Referencias · Esquema de base de datos para Supabase
-- Proyecto independiente: no comparte tablas, usuarios ni datos con
-- ninguna otra aplicación (por ejemplo, Reto BINCO).
--
-- Cómo usarlo: Supabase → SQL Editor → New query → pegar todo → Run.
-- Se puede volver a ejecutar sin perder datos (usa IF NOT EXISTS /
-- CREATE OR REPLACE).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. TABLAS
-- Cada tabla guarda el registro completo en "data" (JSON) y copia en
-- columnas propias los campos que usan los permisos. Las columnas las
-- llena un trigger, así que siempre coinciden con "data".
-- ---------------------------------------------------------------------

create table if not exists public.usuarios (
  id          uuid primary key references auth.users(id),
  email       text,
  nombre      text not null default '',
  rol         text check (rol in ('asesor','validador','supervisor','admin')),
  activo      boolean not null default true,
  creado_en   timestamptz not null default now(),
  actualizado_por uuid
);

create table if not exists public.clientes (
  id          text primary key,
  data        jsonb not null,
  creado_por  uuid,
  creado_en   timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);

create table if not exists public.procesos (
  id           text primary key,
  data         jsonb not null,
  cliente_id   text not null references public.clientes(id),
  asesor_id    uuid references public.usuarios(id),
  validador_id uuid references public.usuarios(id),
  estatus      text not null check (estatus in ('borrador','pendiente','en_proceso','segundo_intento','aclaracion','parcial','completada','cancelado')),
  creado_en    timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);

create table if not exists public.referencias (
  id          text primary key,
  data        jsonb not null,
  proceso_id  text not null references public.procesos(id),
  cliente_id  text not null references public.clientes(id),
  tipo        text not null check (tipo in ('personal','laboral','adicional')),
  estatus     text not null check (estatus in ('pendiente','en_proceso','no_contesto','segundo_intento','validada','no_localizable')),
  creado_en   timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);

create table if not exists public.intentos (
  id            text primary key,
  data          jsonb not null,
  referencia_id text not null references public.referencias(id),
  proceso_id    text not null references public.procesos(id),
  validador_id  uuid not null references public.usuarios(id),
  estado        text not null check (estado in ('abierto','cerrado')),
  creado_en     timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);

create table if not exists public.bitacora (
  id          text primary key,
  data        jsonb not null,
  usuario_id  uuid not null references public.usuarios(id),
  proceso_id  text,
  cliente_id  text,
  en          timestamptz not null default now()
);

create table if not exists public.config (
  id          text primary key,
  data        jsonb not null,
  actualizado_en timestamptz not null default now()
);

-- Auditoría del servidor: copia de cada alta y cambio con el antes y el
-- después. La escribe la base de datos, no la aplicación, y solo la lee
-- el administrador.
create table if not exists public.auditoria (
  id          bigserial primary key,
  tabla       text not null,
  registro_id text not null,
  accion      text not null,
  usuario_id  uuid,
  en          timestamptz not null default now(),
  antes       jsonb,
  despues     jsonb
);

create index if not exists procesos_cliente_idx   on public.procesos(cliente_id);
create index if not exists procesos_asesor_idx    on public.procesos(asesor_id);
create index if not exists referencias_proc_idx   on public.referencias(proceso_id);
create index if not exists intentos_ref_idx       on public.intentos(referencia_id);
create index if not exists intentos_proc_idx      on public.intentos(proceso_id);
create index if not exists bitacora_proc_idx      on public.bitacora(proceso_id);
create index if not exists auditoria_reg_idx      on public.auditoria(tabla, registro_id);

create sequence if not exists public.folio_cliente;
create sequence if not exists public.folio_proceso;

-- ---------------------------------------------------------------------
-- 2. FUNCIONES DE APOYO PARA PERMISOS
-- ---------------------------------------------------------------------

create or replace function public.mi_rol() returns text
language sql stable security definer set search_path = public as $$
  select rol from public.usuarios where id = auth.uid() and activo
$$;

create or replace function public.ve_todo() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.mi_rol() in ('admin','supervisor'), false)
$$;

create or replace function public.puede_ver_proceso(pid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.procesos p
    where p.id = pid and (
      public.mi_rol() in ('admin','supervisor')
      or (public.mi_rol() = 'validador' and p.estatus <> 'borrador')
      or (public.mi_rol() = 'asesor' and p.asesor_id = auth.uid())
    )
  )
$$;

create or replace function public.puede_ver_cliente(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.ve_todo()
      or exists (select 1 from public.clientes c where c.id = cid and c.creado_por = auth.uid() and public.mi_rol() is not null)
      or exists (select 1 from public.procesos p where p.cliente_id = cid and public.puede_ver_proceso(p.id))
$$;

create or replace function public.iso_ahora() returns text
language sql stable as $$
  select to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
$$;

-- ---------------------------------------------------------------------
-- 3. TRIGGERS: columnas, folios y reglas que la aplicación no puede saltar
-- ---------------------------------------------------------------------

create or replace function public.tg_clientes() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.creado_por := auth.uid();
    new.creado_en := now();
    new.data := new.data || jsonb_build_object(
      'id', new.id,
      'folio', 'CL-' || lpad(nextval('public.folio_cliente')::text, 5, '0'),
      'creadoPor', auth.uid(),
      'creadoEn', public.iso_ahora());
  else
    new.creado_por := old.creado_por;
    new.creado_en := old.creado_en;
    -- folio y alta no se pueden cambiar
    new.data := new.data || jsonb_build_object('id', old.id, 'folio', old.data->'folio',
      'creadoPor', old.data->'creadoPor', 'creadoEn', old.data->'creadoEn');
    if public.mi_rol() = 'validador' then
      raise exception 'El área de validación no puede modificar los datos del cliente';
    end if;
  end if;
  new.actualizado_en := now();
  return new;
end $$;

create or replace function public.tg_procesos() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := public.mi_rol();
begin
  new.cliente_id   := new.data->>'clienteId';
  new.asesor_id    := nullif(new.data->>'asesorId', '')::uuid;
  new.validador_id := nullif(new.data->>'validadorId', '')::uuid;
  new.estatus      := new.data->>'estatus';

  if tg_op = 'INSERT' then
    new.creado_en := now();
    new.data := new.data || jsonb_build_object(
      'id', new.id,
      'folio', 'VAL-' || to_char(now(), 'YY') || '-' || lpad(nextval('public.folio_proceso')::text, 4, '0'),
      'creadoPor', auth.uid(),
      'creadoEn', public.iso_ahora());
    if r = 'asesor' and (new.asesor_id is distinct from auth.uid()) then
      raise exception 'El asesor solo puede crear expedientes a su nombre';
    end if;
    if new.estatus not in ('borrador','pendiente') then
      raise exception 'Un proceso nuevo debe iniciar como borrador o pendiente';
    end if;
  else
    new.creado_en := old.creado_en;
    new.data := new.data || jsonb_build_object('id', old.id, 'folio', old.data->'folio',
      'creadoPor', old.data->'creadoPor', 'creadoEn', old.data->'creadoEn', 'clienteId', old.data->'clienteId');
    new.cliente_id := old.cliente_id;
    if old.estatus in ('completada','parcial','cancelado') and r <> 'admin' then
      raise exception 'El proceso ya está cerrado; solo un administrador puede modificarlo';
    end if;
    if r = 'asesor' then
      if old.estatus not in ('borrador','pendiente','aclaracion') then
        raise exception 'El asesor solo puede modificar procesos en borrador, pendientes o en aclaración';
      end if;
      if new.estatus <> old.estatus and new.estatus not in ('borrador','pendiente','en_proceso','segundo_intento','cancelado') then
        raise exception 'El asesor no puede asignar el estatus %', new.estatus;
      end if;
      if new.asesor_id is distinct from old.asesor_id or new.validador_id is distinct from old.validador_id then
        raise exception 'El asesor no puede cambiar el asesor ni el responsable de validación';
      end if;
    elsif r = 'validador' then
      if new.estatus = 'borrador' then
        raise exception 'Validación no puede regresar un proceso a borrador';
      end if;
      if new.asesor_id is distinct from old.asesor_id
         or (new.data->>'canal') is distinct from (old.data->>'canal')
         or (new.data->>'fechaSolicitud') is distinct from (old.data->>'fechaSolicitud') then
        raise exception 'Validación no puede modificar la captura del asesor';
      end if;
      if new.estatus = 'cancelado' then
        raise exception 'Validación no puede cancelar procesos';
      end if;
    end if;
  end if;
  if new.estatus in ('completada','parcial') and (tg_op = 'INSERT' or old.estatus not in ('completada','parcial')) then
    new.data := new.data || jsonb_build_object('concluidoEn', public.iso_ahora(), 'finalizadoPor', auth.uid());
  end if;
  new.actualizado_en := now();
  return new;
end $$;

create or replace function public.tg_referencias() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := public.mi_rol(); est_proc text;
begin
  new.proceso_id := new.data->>'procesoId';
  new.cliente_id := new.data->>'clienteId';
  new.tipo       := new.data->>'tipo';
  new.estatus    := new.data->>'estatus';
  select estatus into est_proc from public.procesos where id = new.proceso_id;
  if tg_op = 'INSERT' then
    new.creado_en := now();
    new.data := new.data || jsonb_build_object('id', new.id);
    if new.estatus <> 'pendiente' then
      raise exception 'Una referencia nueva debe iniciar como pendiente de llamada';
    end if;
    if est_proc not in ('borrador','pendiente','aclaracion') and r not in ('admin','supervisor') then
      raise exception 'No se pueden agregar referencias a un proceso en validación';
    end if;
  else
    new.creado_en := old.creado_en;
    if new.proceso_id is distinct from old.proceso_id or new.tipo is distinct from old.tipo then
      raise exception 'No se puede mover una referencia a otro proceso ni cambiar su tipo';
    end if;
    if est_proc in ('completada','parcial','cancelado') and r <> 'admin' then
      raise exception 'El proceso ya está cerrado';
    end if;
    if old.estatus = 'validada' and new.estatus <> 'validada' and r <> 'admin' then
      raise exception 'Una referencia validada no puede cambiar de estatus';
    end if;
    if r = 'asesor' then
      if new.estatus is distinct from old.estatus
         or (new.data->>'validadaEn') is distinct from (old.data->>'validadaEn') then
        raise exception 'El asesor no puede cambiar el resultado de una referencia';
      end if;
      if est_proc not in ('borrador','pendiente','aclaracion') then
        raise exception 'Solo se corrigen referencias en procesos en borrador, pendientes o en aclaración';
      end if;
    elsif r = 'validador' then
      if (new.data->>'nombre')   is distinct from (old.data->>'nombre')
         or (new.data->>'telefono') is distinct from (old.data->>'telefono')
         or (new.data->>'parentesco') is distinct from (old.data->>'parentesco')
         or (new.data->>'empresa')  is distinct from (old.data->>'empresa')
         or (new.data->>'puesto') is distinct from (old.data->>'puesto')
         or (new.data->>'observaciones') is distinct from (old.data->>'observaciones')
         or (new.data->>'subtipo')  is distinct from (old.data->>'subtipo')
         or (new.data->>'retirada') is distinct from (old.data->>'retirada') then
        raise exception 'Validación no puede modificar los datos capturados por el asesor; solicita una aclaración';
      end if;
    end if;
  end if;
  new.actualizado_en := now();
  return new;
end $$;

create or replace function public.tg_intentos() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.referencia_id := new.data->>'referenciaId';
  new.proceso_id    := new.data->>'procesoId';
  new.validador_id  := nullif(new.data->>'validadorId', '')::uuid;
  new.estado        := new.data->>'estado';
  if tg_op = 'INSERT' then
    new.creado_en := now();
    new.data := new.data || jsonb_build_object('id', new.id);
    if new.validador_id is distinct from auth.uid() then
      raise exception 'El intento debe registrarse a nombre de quien llama';
    end if;
    if new.estado <> 'abierto' then
      raise exception 'Un intento nuevo debe iniciar abierto';
    end if;
    if exists (select 1 from public.procesos where id = new.proceso_id and estatus in ('borrador','aclaracion','completada','parcial','cancelado')) then
      raise exception 'El proceso no está disponible para llamadas';
    end if;
  else
    if old.estado = 'cerrado' then
      raise exception 'Un intento registrado no se puede modificar';
    end if;
    if new.validador_id is distinct from old.validador_id or new.referencia_id is distinct from old.referencia_id then
      raise exception 'No se puede cambiar el autor ni la referencia del intento';
    end if;
    new.creado_en := old.creado_en;
    if new.estado = 'cerrado' then
      new.data := new.data || jsonb_build_object('cerradoEn', public.iso_ahora());
    end if;
  end if;
  new.actualizado_en := now();
  return new;
end $$;

create or replace function public.tg_bitacora() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.usuario_id := auth.uid();
  new.en := now();
  new.proceso_id := nullif(new.data->>'procesoId', '');
  new.cliente_id := nullif(new.data->>'clienteId', '');
  new.data := new.data || jsonb_build_object('id', new.id, 'usuarioId', auth.uid(), 'en', public.iso_ahora(), 'realId', null);
  return new;
end $$;

create or replace function public.tg_usuarios() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' then
    new.id := old.id; new.email := old.email; new.creado_en := old.creado_en;
    if old.id = auth.uid() and (new.rol is distinct from old.rol or new.activo is distinct from old.activo) then
      raise exception 'No puedes cambiar tu propio perfil ni desactivarte';
    end if;
    new.actualizado_por := auth.uid();
  end if;
  return new;
end $$;

create or replace function public.tg_sin_borrar() returns trigger
language plpgsql as $$
begin
  raise exception 'En BINCO Referencias no se eliminan registros (tabla %). Usa cancelar o desactivar.', tg_table_name;
end $$;

create or replace function public.tg_sin_cambios() returns trigger
language plpgsql as $$
begin
  raise exception 'La tabla % solo admite registros nuevos', tg_table_name;
end $$;

create or replace function public.tg_auditoria() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.auditoria(tabla, registro_id, accion, usuario_id, antes, despues)
  values (tg_table_name, new.id::text, tg_op, auth.uid(),
          case when tg_op = 'UPDATE' then to_jsonb(old) end, to_jsonb(new));
  return new;
end $$;

-- Alta automática del perfil cuando se crea un usuario en Authentication.
-- Queda sin perfil (rol vacío) hasta que el administrador lo asigna.
create or replace function public.tg_nuevo_usuario() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.usuarios(id, email, nombre)
  values (new.id, new.email, coalesce(nullif(new.raw_user_meta_data->>'nombre', ''), split_part(new.email, '@', 1)))
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.tg_nuevo_usuario();

drop trigger if exists t_clientes on public.clientes;
create trigger t_clientes before insert or update on public.clientes for each row execute function public.tg_clientes();
drop trigger if exists t_procesos on public.procesos;
create trigger t_procesos before insert or update on public.procesos for each row execute function public.tg_procesos();
drop trigger if exists t_referencias on public.referencias;
create trigger t_referencias before insert or update on public.referencias for each row execute function public.tg_referencias();
drop trigger if exists t_intentos on public.intentos;
create trigger t_intentos before insert or update on public.intentos for each row execute function public.tg_intentos();
drop trigger if exists t_bitacora on public.bitacora;
create trigger t_bitacora before insert on public.bitacora for each row execute function public.tg_bitacora();
drop trigger if exists t_usuarios on public.usuarios;
create trigger t_usuarios before update on public.usuarios for each row execute function public.tg_usuarios();

-- Nada se borra; bitácora y auditoría tampoco se editan.
do $$
declare t text;
begin
  foreach t in array array['usuarios','clientes','procesos','referencias','intentos','bitacora','config','auditoria'] loop
    execute format('drop trigger if exists t_sin_borrar on public.%I', t);
    execute format('create trigger t_sin_borrar before delete on public.%I for each row execute function public.tg_sin_borrar()', t);
  end loop;
  foreach t in array array['bitacora','auditoria'] loop
    execute format('drop trigger if exists t_sin_cambios on public.%I', t);
    execute format('create trigger t_sin_cambios before update on public.%I for each row execute function public.tg_sin_cambios()', t);
  end loop;
  foreach t in array array['usuarios','clientes','procesos','referencias','intentos','config'] loop
    execute format('drop trigger if exists t_auditoria on public.%I', t);
    execute format('create trigger t_auditoria after insert or update on public.%I for each row execute function public.tg_auditoria()', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 4. PERMISOS POR RENGLÓN (Row Level Security)
-- Sin una política que lo permita, la base niega la operación.
-- No existe ninguna política DELETE: nadie puede borrar.
-- ---------------------------------------------------------------------

alter table public.usuarios    enable row level security;
alter table public.clientes    enable row level security;
alter table public.procesos    enable row level security;
alter table public.referencias enable row level security;
alter table public.intentos    enable row level security;
alter table public.bitacora    enable row level security;
alter table public.config      enable row level security;
alter table public.auditoria   enable row level security;

drop policy if exists usuarios_sel on public.usuarios;
create policy usuarios_sel on public.usuarios for select to authenticated
  using (id = auth.uid() or public.mi_rol() is not null);
drop policy if exists usuarios_upd on public.usuarios;
create policy usuarios_upd on public.usuarios for update to authenticated
  using (public.mi_rol() = 'admin') with check (public.mi_rol() = 'admin');

drop policy if exists clientes_sel on public.clientes;
create policy clientes_sel on public.clientes for select to authenticated
  using (public.ve_todo()
         or (creado_por = auth.uid() and public.mi_rol() is not null)
         or public.puede_ver_cliente(id));
drop policy if exists clientes_ins on public.clientes;
create policy clientes_ins on public.clientes for insert to authenticated
  with check (public.mi_rol() in ('asesor','admin','supervisor'));
drop policy if exists clientes_upd on public.clientes;
create policy clientes_upd on public.clientes for update to authenticated
  using (public.mi_rol() in ('asesor','admin','supervisor') and public.puede_ver_cliente(id))
  with check (public.mi_rol() in ('asesor','admin','supervisor'));

drop policy if exists procesos_sel on public.procesos;
create policy procesos_sel on public.procesos for select to authenticated
  using (public.ve_todo()
         or (public.mi_rol() = 'validador' and estatus <> 'borrador')
         or (public.mi_rol() = 'asesor' and asesor_id = auth.uid()));
drop policy if exists procesos_ins on public.procesos;
create policy procesos_ins on public.procesos for insert to authenticated
  with check (public.mi_rol() in ('asesor','admin','supervisor') and public.puede_ver_cliente(cliente_id));
drop policy if exists procesos_upd on public.procesos;
create policy procesos_upd on public.procesos for update to authenticated
  using (public.ve_todo()
         or (public.mi_rol() = 'validador' and estatus <> 'borrador')
         or (public.mi_rol() = 'asesor' and asesor_id = auth.uid()))
  with check (public.ve_todo()
         or (public.mi_rol() = 'validador' and estatus <> 'borrador')
         or (public.mi_rol() = 'asesor' and asesor_id = auth.uid()));

drop policy if exists referencias_sel on public.referencias;
create policy referencias_sel on public.referencias for select to authenticated
  using (public.puede_ver_proceso(proceso_id));
drop policy if exists referencias_ins on public.referencias;
create policy referencias_ins on public.referencias for insert to authenticated
  with check (public.mi_rol() in ('asesor','admin','supervisor') and public.puede_ver_proceso(proceso_id));
drop policy if exists referencias_upd on public.referencias;
create policy referencias_upd on public.referencias for update to authenticated
  using (public.puede_ver_proceso(proceso_id)) with check (public.puede_ver_proceso(proceso_id));

drop policy if exists intentos_sel on public.intentos;
create policy intentos_sel on public.intentos for select to authenticated
  using (public.puede_ver_proceso(proceso_id));
drop policy if exists intentos_ins on public.intentos;
create policy intentos_ins on public.intentos for insert to authenticated
  with check (public.mi_rol() in ('validador','admin','supervisor')
              and validador_id = auth.uid() and public.puede_ver_proceso(proceso_id));
drop policy if exists intentos_upd on public.intentos;
-- Quien hizo la llamada la continúa; un supervisor o administrador puede liberarla.
create policy intentos_upd on public.intentos for update to authenticated
  using ((validador_id = auth.uid() or public.ve_todo()) and estado = 'abierto' and public.mi_rol() is not null)
  with check (validador_id = auth.uid() or public.ve_todo());

drop policy if exists bitacora_sel on public.bitacora;
create policy bitacora_sel on public.bitacora for select to authenticated
  using (public.ve_todo()
         or usuario_id = auth.uid()
         or (proceso_id is not null and public.puede_ver_proceso(proceso_id))
         or (proceso_id is null and cliente_id is not null and public.puede_ver_cliente(cliente_id)));
drop policy if exists bitacora_ins on public.bitacora;
create policy bitacora_ins on public.bitacora for insert to authenticated
  with check (public.mi_rol() is not null and usuario_id = auth.uid());

drop policy if exists config_sel on public.config;
create policy config_sel on public.config for select to authenticated
  using (public.mi_rol() is not null);
drop policy if exists config_ins on public.config;
create policy config_ins on public.config for insert to authenticated
  with check (public.mi_rol() = 'admin');
drop policy if exists config_upd on public.config;
create policy config_upd on public.config for update to authenticated
  using (public.mi_rol() = 'admin') with check (public.mi_rol() = 'admin');

drop policy if exists auditoria_sel on public.auditoria;
create policy auditoria_sel on public.auditoria for select to authenticated
  using (public.mi_rol() = 'admin');

-- Los visitantes sin sesión no tienen acceso a nada.
revoke all on all tables in schema public from anon;
grant select, insert, update on public.clientes, public.procesos, public.referencias, public.intentos, public.config to authenticated;
grant select, update on public.usuarios to authenticated;
grant select, insert on public.bitacora to authenticated;
grant select on public.auditoria to authenticated;
revoke delete on all tables in schema public from authenticated;

-- ---------------------------------------------------------------------
-- 5. TIEMPO REAL: avisa a las pantallas abiertas cuando algo cambia.
-- Supabase solo envía los renglones que cada usuario tiene permiso de ver.
-- ---------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['usuarios','clientes','procesos','referencias','intentos','bitacora','config'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 6. PRIMER ADMINISTRADOR
-- Después de crear tu usuario en Authentication → Users, ejecuta esta
-- línea con tu correo (solo una vez):
--
--   update public.usuarios set rol = 'admin', nombre = 'Miguel Pedroza'
--   where email = 'TU_CORREO@bincomx.com';
--
-- (El trigger impide que un usuario cambie su propio perfil desde la
-- aplicación; desde el SQL Editor sí se puede porque no hay sesión.)
-- ---------------------------------------------------------------------
