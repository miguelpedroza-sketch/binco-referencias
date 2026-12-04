-- =====================================================================
-- BINCO Referencias 2.1 · Migración 002 · Renovación por otro asesor
--
-- Permite que un asesor inicie la renovación de un cliente que registró
-- otro asesor, SIN darle acceso a la validación anterior:
--  * Se crea un proceso nuevo (borrador) a su nombre dentro del MISMO
--    expediente del cliente, con las referencias del último proceso copiadas
--    como "pendiente de llamada" (sin respuestas, intentos ni comentarios
--    de validación).
--  * Para evitar abusos, el asesor debe capturar el teléfono del cliente y
--    debe coincidir con el registrado.
--  * Queda en la bitácora.
-- No borra ni modifica datos existentes. Se puede ejecutar más de una vez.
-- =====================================================================

create or replace function public.iniciar_renovacion(p_proceso_ref text, p_telefono text)
returns text language plpgsql security definer set search_path = public as $$
declare
  r text := public.mi_rol();
  v_cliente text; v_folio_ant text; v_nombre_cli text; v_tel text;
  v_base text; v_nuevo text; ref record; k int := 0;
begin
  if r is null or r not in ('asesor', 'admin', 'supervisor') then
    raise exception 'Tu perfil no puede iniciar renovaciones';
  end if;
  select p.cliente_id, p.data->>'folio' into v_cliente, v_folio_ant from public.procesos p where p.id = p_proceso_ref;
  if v_cliente is null then raise exception 'Expediente no encontrado'; end if;
  select c.data->>'nombre', c.telefono_norm into v_nombre_cli, v_tel from public.clientes c where c.id = v_cliente;
  if v_tel is null or v_tel <> public.normalizar_telefono(p_telefono) then
    raise exception 'El teléfono capturado no coincide con el del cliente registrado';
  end if;
  -- no duplicar: si este asesor ya tiene una renovación abierta de este cliente, se reutiliza
  select id into v_nuevo from public.procesos
   where cliente_id = v_cliente and asesor_id = auth.uid() and estatus in ('borrador', 'aclaracion')
   order by creado_en desc limit 1;
  if v_nuevo is not null then return v_nuevo; end if;

  -- proceso base para copiar referencias: el más reciente no cancelado (o el más reciente)
  select id into v_base from public.procesos where cliente_id = v_cliente
   order by (estatus = 'cancelado'), creado_en desc limit 1;

  v_nuevo := 'pro-' || replace(gen_random_uuid()::text, '-', '');
  insert into public.procesos(id, data) values (v_nuevo, jsonb_build_object(
    'id', v_nuevo, 'clienteId', v_cliente, 'asesorId', auth.uid(), 'estatus', 'borrador',
    'tipoSolicitud', 'Renovación', 'canal', '', 'fechaSolicitud', to_char(now() at time zone 'America/Monterrey', 'YYYY-MM-DD'),
    'validadorId', '', 'renovacionDe', v_folio_ant, 'iniciadaPorOtroAsesor', true));

  for ref in select * from public.referencias where proceso_id = v_base and coalesce(data->>'retirada', 'false') <> 'true'
             order by tipo, (data->>'orden')::int loop
    k := k + 1;
    insert into public.referencias(id, data) values ('ref-' || replace(gen_random_uuid()::text, '-', ''), jsonb_build_object(
      'procesoId', v_nuevo, 'clienteId', v_cliente, 'tipo', ref.tipo, 'orden', (ref.data->>'orden')::int,
      'subtipo', coalesce(ref.data->>'subtipo', ''), 'nombre', coalesce(ref.data->>'nombre', ''),
      'telefono', coalesce(ref.data->>'telefono', ''), 'parentesco', coalesce(ref.data->>'parentesco', ''),
      'empresa', coalesce(ref.data->>'empresa', ''), 'puesto', coalesce(ref.data->>'puesto', ''),
      'observaciones', '', 'estatus', 'pendiente', 'origenRefId', ref.id, 'creadoEn', public.iso_ahora()));
  end loop;

  insert into public.bitacora(id, data) values ('log-' || replace(gen_random_uuid()::text, '-', ''), jsonb_build_object(
    'accion', 'Inició renovación de un cliente de otro asesor', 'entidad', 'proceso', 'entidadId', v_nuevo,
    'procesoId', v_nuevo, 'clienteId', v_cliente,
    'detalle', 'Cliente ' || coalesce(v_nombre_cli, '') || ' · expediente anterior ' || coalesce(v_folio_ant, '') || ' · ' || k || ' referencias copiadas',
    'motivo', '', 'cambios', null, 'demo', false));
  return v_nuevo;
end $$;
revoke all on function public.iniciar_renovacion(text, text) from public, anon;
grant execute on function public.iniciar_renovacion(text, text) to authenticated;
