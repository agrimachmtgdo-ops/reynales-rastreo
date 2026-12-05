-- W3a · Prospectos (plan W3 aprobado por Ronald el 2026-12-04 con las 6 decisiones recomendadas).
--
-- * prospectos: empresa interesada que todavía no compra, con estado del embudo (nuevo, contactado,
--   calificado, cotizado, ganado, perdido con motivo fijo), temperatura, origen, producto, volumen,
--   Incoterm y lugar, y comercial responsable.
-- * prospectos_contactos y prospectos_historial.
-- * Ver: administración y gerencia todo; el comercial los suyos y los sin asignar (igual que WhatsApp).
--   Nadie escribe directo en las tablas: todo pasa por las funciones prospecto_*.
-- * «Cotizar» (prospecto_cotizar): crea el cliente con los datos llenos (o usa el que ya tiene ese
--   NIT), une sus conversaciones de WhatsApp y deja el prospecto en «cotizado». No cambia cotizaciones.
-- * Revisión diaria (prospectos_revisar, 07:00 La Paz): cotizado → ganado al primer pedido del cliente;
--   60 días sin movimiento → perdido «sin respuesta» (se puede reabrir).
-- * El prospecto rápido de WhatsApp (W2d) pasa a esta tabla: se copian los de wa_prospectos y
--   wa_guardar_prospecto escribe aquí. wa_prospectos queda sin uso (no se borra).
--
-- No borra ni cambia datos existentes. Reversión: supabase/revertir/20270429000100_prospectos_w3a.sql
set search_path = public, extensions;

-- ── Tablas ──────────────────────────────────────────────────────────────────────────────────
create table public.prospectos (
  id              uuid primary key default gen_random_uuid(),
  empresa         text check (empresa is null or length(btrim(empresa)) between 1 and 120),
  nit             text check (nit is null or length(btrim(nit)) between 1 and 30),
  pais            text check (pais is null or length(btrim(pais)) between 1 and 40),
  ciudad          text check (ciudad is null or length(btrim(ciudad)) between 1 and 60),
  origen          text not null default 'otro' check (origen in ('whatsapp', 'referido', 'feria', 'web', 'visita', 'otro')),
  producto_id     uuid references public.productos (id) on delete set null,
  camiones_mes    numeric(6, 1) check (camiones_mes is null or camiones_mes >= 0),
  incoterm        text check (incoterm is null or incoterm in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF')),
  lugar_id        uuid references public.ubicaciones (id) on delete set null,
  temperatura     text not null default 'por_aclarar' check (temperatura in ('caliente', 'calificado', 'por_aclarar')),
  estado          text not null default 'nuevo' check (estado in ('nuevo', 'contactado', 'calificado', 'cotizado', 'ganado', 'perdido')),
  motivo_perdido  text check (motivo_perdido is null or motivo_perdido in ('precio', 'plazo', 'calidad', 'sin_respuesta', 'otro_proveedor', 'otro')),
  nota_perdido    text check (nota_perdido is null or length(nota_perdido) <= 300),
  nota            text check (nota is null or length(nota) <= 1000),
  comercial_id    uuid references public.usuarios (id) on delete set null,
  cliente_id      uuid references public.clientes (id) on delete set null,
  conversacion_id uuid unique references public.wa_conversaciones (id) on delete set null,
  estado_desde    timestamptz not null default now(),
  movimiento_en   timestamptz not null default now(),
  creado_por      uuid references public.usuarios (id) on delete set null,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint prospectos_motivo check ((estado = 'perdido') = (motivo_perdido is not null)),
  constraint prospectos_nombre check (empresa is not null or conversacion_id is not null)
);
create index prospectos_estado_idx on public.prospectos (estado, movimiento_en);
create index prospectos_comercial_idx on public.prospectos (comercial_id);
comment on table public.prospectos is 'Prospectos comerciales (W3a). Se escriben solo con las funciones prospecto_*.';

create table public.prospectos_contactos (
  id           uuid primary key default gen_random_uuid(),
  prospecto_id uuid not null references public.prospectos (id) on delete cascade,
  nombre       text not null check (length(btrim(nombre)) between 1 and 80),
  cargo        text check (cargo is null or length(cargo) <= 60),
  telefono     text check (telefono is null or telefono ~ '^[0-9]{6,20}$'),
  correo       text check (correo is null or (length(correo) <= 120 and correo like '%_@_%')),
  principal    boolean not null default false,
  creado_en    timestamptz not null default now()
);
create index prospectos_contactos_idx on public.prospectos_contactos (prospecto_id);
create unique index prospectos_contactos_principal on public.prospectos_contactos (prospecto_id) where principal;

create table public.prospectos_historial (
  id           bigint generated always as identity primary key,
  prospecto_id uuid not null references public.prospectos (id) on delete cascade,
  momento      timestamptz not null default now(),
  usuario_id   uuid references public.usuarios (id) on delete set null,
  detalle      text not null check (length(detalle) <= 300)
);
create index prospectos_historial_idx on public.prospectos_historial (prospecto_id, momento desc);

-- ── Quién ve ────────────────────────────────────────────────────────────────────────────────
create or replace function public.prospecto_puede_ver(p_comercial uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia')
      or (public.es_comercial() and (p_comercial is null or p_comercial = auth.uid()))
$$;

alter table public.prospectos enable row level security;
alter table public.prospectos_contactos enable row level security;
alter table public.prospectos_historial enable row level security;
create policy prospectos_leer on public.prospectos for select to authenticated
  using (public.prospecto_puede_ver(comercial_id));
create policy prospectos_contactos_leer on public.prospectos_contactos for select to authenticated
  using (exists (select 1 from public.prospectos p where p.id = prospecto_id and public.prospecto_puede_ver(p.comercial_id)));
create policy prospectos_historial_leer on public.prospectos_historial for select to authenticated
  using (exists (select 1 from public.prospectos p where p.id = prospecto_id and public.prospecto_puede_ver(p.comercial_id)));
revoke all on public.prospectos, public.prospectos_contactos, public.prospectos_historial from anon;
revoke insert, update, delete on public.prospectos, public.prospectos_contactos, public.prospectos_historial from authenticated;
grant select on public.prospectos, public.prospectos_contactos, public.prospectos_historial to authenticated;

-- ── Ayudas internas ─────────────────────────────────────────────────────────────────────────
create or replace function public.prospecto_exigir(p_id uuid)
returns public.prospectos language plpgsql stable security definer
set search_path = public as $$
declare
  v public.prospectos;
begin
  select * into v from public.prospectos where id = p_id;
  if v.id is null or not public.prospecto_puede_ver(v.comercial_id) then
    raise exception 'No tiene acceso a este prospecto.' using errcode = '42501';
  end if;
  return v;
end $$;

create or replace function public.prospecto_anotar(p_id uuid, p_detalle text)
returns void language sql security definer
set search_path = public as $$
  insert into public.prospectos_historial (prospecto_id, usuario_id, detalle) values (p_id, auth.uid(), left(p_detalle, 300));
  update public.prospectos set movimiento_en = now(), actualizado_en = now() where id = p_id;
$$;

create or replace function public.prospecto_texto(p_datos jsonb, p_clave text)
returns text language sql immutable as $$
  select nullif(btrim(p_datos ->> p_clave), '')
$$;

-- ── Crear y editar ──────────────────────────────────────────────────────────────────────────
-- p_datos: {empresa, nit, pais, ciudad, origen, producto_id, camiones_mes, incoterm, lugar_id, temperatura, nota,
--           conversacion_id (solo al crear), contacto_nombre, contacto_telefono (solo al crear)}
create or replace function public.prospecto_guardar(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_conv uuid := nullif(p_datos ->> 'conversacion_id', '')::uuid;
  v_tel text;
  v_nombre text;
  v_temp text := coalesce(public.prospecto_texto(p_datos, 'temperatura'), 'por_aclarar');
  v_origen text := coalesce(public.prospecto_texto(p_datos, 'origen'), case when v_conv is not null then 'whatsapp' else 'otro' end);
begin
  if not public.wa_puede_atender() then raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501'; end if;
  if v_temp not in ('caliente', 'calificado', 'por_aclarar') then raise exception 'Temperatura no válida.'; end if;
  if v_origen not in ('whatsapp', 'referido', 'feria', 'web', 'visita', 'otro') then raise exception 'Origen no válido.'; end if;
  if p_id is null then
    if v_conv is not null then
      perform public.wa_exigir(v_conv);
      select id into v_id from public.prospectos where conversacion_id = v_conv;
      if v_id is not null then raise exception 'Esta conversación ya tiene su prospecto.'; end if;
    elsif public.prospecto_texto(p_datos, 'empresa') is null then
      raise exception 'Anote la empresa o el nombre del prospecto.';
    end if;
    insert into public.prospectos (empresa, nit, pais, ciudad, origen, producto_id, camiones_mes, incoterm, lugar_id, temperatura, nota,
                                   comercial_id, conversacion_id, creado_por)
    values (public.prospecto_texto(p_datos, 'empresa'), public.prospecto_texto(p_datos, 'nit'), public.prospecto_texto(p_datos, 'pais'),
            public.prospecto_texto(p_datos, 'ciudad'), v_origen, nullif(p_datos ->> 'producto_id', '')::uuid,
            nullif(p_datos ->> 'camiones_mes', '')::numeric, public.prospecto_texto(p_datos, 'incoterm'),
            nullif(p_datos ->> 'lugar_id', '')::uuid, v_temp, public.prospecto_texto(p_datos, 'nota'),
            case when public.es_comercial() then auth.uid()
                 else (select asignado_a from public.wa_conversaciones where id = v_conv) end,
            v_conv, auth.uid())
    returning id into v_id;
    if v_conv is not null then
      select telefono, nombre_perfil into v_tel, v_nombre from public.wa_conversaciones where id = v_conv;
      update public.wa_conversaciones set tipo_contacto = 'prospecto', actualizado_en = now()
       where id = v_conv and cliente_id is null and tipo_contacto is distinct from 'prospecto';
    end if;
    v_tel := coalesce(nullif(regexp_replace(coalesce(p_datos ->> 'contacto_telefono', ''), '\D', '', 'g'), ''), v_tel);
    v_nombre := coalesce(public.prospecto_texto(p_datos, 'contacto_nombre'), v_nombre);
    if v_nombre is not null or v_tel is not null then
      insert into public.prospectos_contactos (prospecto_id, nombre, telefono, principal)
      values (v_id, left(coalesce(v_nombre, 'Contacto de WhatsApp'), 80), v_tel, true);
    end if;
    perform public.prospecto_anotar(v_id, 'Nuevo' || case when v_conv is not null then ' desde WhatsApp' else '' end);
  else
    perform public.prospecto_exigir(p_id);
    update public.prospectos set
      empresa = public.prospecto_texto(p_datos, 'empresa'), nit = public.prospecto_texto(p_datos, 'nit'),
      pais = public.prospecto_texto(p_datos, 'pais'), ciudad = public.prospecto_texto(p_datos, 'ciudad'), origen = v_origen,
      producto_id = nullif(p_datos ->> 'producto_id', '')::uuid, camiones_mes = nullif(p_datos ->> 'camiones_mes', '')::numeric,
      incoterm = public.prospecto_texto(p_datos, 'incoterm'), lugar_id = nullif(p_datos ->> 'lugar_id', '')::uuid,
      temperatura = v_temp, nota = public.prospecto_texto(p_datos, 'nota')
     where id = p_id;
    perform public.prospecto_anotar(p_id, 'Datos actualizados');
  end if;
  return v_id;
end $$;

-- ── Estado del embudo ───────────────────────────────────────────────────────────────────────
create or replace function public.prospecto_estado(p_id uuid, p_estado text, p_motivo text default null, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v public.prospectos := public.prospecto_exigir(p_id);
  v_nombre text := case p_estado when 'nuevo' then 'Nuevo' when 'contactado' then 'Contactado' when 'calificado' then 'Calificado'
                                 when 'ganado' then 'Ganado' when 'perdido' then 'Perdido' end;
  v_motivo text := case p_motivo when 'precio' then 'precio' when 'plazo' then 'plazo de entrega' when 'calidad' then 'calidad o especificación'
                                 when 'sin_respuesta' then 'sin respuesta' when 'otro_proveedor' then 'compró a otro' when 'otro' then 'otro' end;
begin
  if v_nombre is null then raise exception 'Estado no válido. «Cotizado» se marca con el botón Cotizar.'; end if;
  if p_estado = 'perdido' and v_motivo is null then raise exception 'Elija por qué se perdió.'; end if;
  if p_estado = v.estado and p_estado <> 'perdido' then return; end if;
  update public.prospectos
     set estado = p_estado, estado_desde = now(),
         motivo_perdido = case when p_estado = 'perdido' then p_motivo end,
         nota_perdido = case when p_estado = 'perdido' then nullif(btrim(p_nota), '') end
   where id = p_id;
  perform public.prospecto_anotar(p_id, case when v.estado = 'perdido' and p_estado <> 'perdido' then 'Reabierto: ' else 'Pasó a ' end
    || v_nombre || coalesce(' (' || v_motivo || ')', ''));
end $$;

-- ── Responsable ─────────────────────────────────────────────────────────────────────────────
create or replace function public.prospecto_tomar(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v public.prospectos := public.prospecto_exigir(p_id);
begin
  if v.comercial_id = auth.uid() then return; end if;
  if v.comercial_id is not null and not (public.es_administrador() or public.tiene_perfil('gerencia')) then
    raise exception 'Este prospecto ya tiene responsable.' using errcode = '42501';
  end if;
  update public.prospectos set comercial_id = auth.uid() where id = p_id;
  perform public.prospecto_anotar(p_id, 'Lo tomó ' || coalesce((select nombre from public.usuarios where id = auth.uid()), 'alguien del equipo'));
end $$;

create or replace function public.prospecto_asignar(p_id uuid, p_usuario uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.prospecto_exigir(p_id);
  if not (public.es_administrador() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo administración y gerencia asignan el responsable.' using errcode = '42501';
  end if;
  if p_usuario is not null and not exists (select 1 from public.wa_equipo() e where e.id = p_usuario) then
    raise exception 'Elija a alguien del equipo comercial.';
  end if;
  update public.prospectos set comercial_id = p_usuario where id = p_id;
  perform public.prospecto_anotar(p_id, coalesce('Asignado a ' || (select nombre from public.usuarios where id = p_usuario), 'Sin responsable'));
end $$;

-- ── Contactos ───────────────────────────────────────────────────────────────────────────────
create or replace function public.prospecto_contacto_guardar(
  p_prospecto uuid, p_id uuid, p_nombre text, p_cargo text, p_telefono text, p_correo text, p_principal boolean)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_tel text := nullif(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), '');
begin
  perform public.prospecto_exigir(p_prospecto);
  if nullif(btrim(p_nombre), '') is null then raise exception 'Anote el nombre del contacto.'; end if;
  if v_tel is null and nullif(btrim(p_correo), '') is null then raise exception 'Anote un teléfono o un correo.'; end if;
  if coalesce(p_principal, false) or not exists (select 1 from public.prospectos_contactos where prospecto_id = p_prospecto and principal and id is distinct from p_id) then
    update public.prospectos_contactos set principal = false where prospecto_id = p_prospecto and principal and id is distinct from p_id;
    p_principal := true;
  end if;
  if p_id is null then
    insert into public.prospectos_contactos (prospecto_id, nombre, cargo, telefono, correo, principal)
    values (p_prospecto, btrim(p_nombre), nullif(btrim(p_cargo), ''), v_tel, nullif(btrim(p_correo), ''), p_principal)
    returning id into v_id;
  else
    update public.prospectos_contactos
       set nombre = btrim(p_nombre), cargo = nullif(btrim(p_cargo), ''), telefono = v_tel, correo = nullif(btrim(p_correo), ''), principal = p_principal
     where id = p_id and prospecto_id = p_prospecto;
    if not found then raise exception 'Contacto no encontrado.'; end if;
  end if;
  perform public.prospecto_anotar(p_prospecto, 'Contacto ' || btrim(p_nombre) || case when p_id is null then ' agregado' else ' actualizado' end);
  return v_id;
end $$;

create or replace function public.prospecto_contacto_quitar(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v public.prospectos_contactos;
begin
  select * into v from public.prospectos_contactos where id = p_id;
  if v.id is null then return; end if;
  perform public.prospecto_exigir(v.prospecto_id);
  delete from public.prospectos_contactos where id = p_id;
  if v.principal then
    update public.prospectos_contactos set principal = true
     where id = (select id from public.prospectos_contactos where prospecto_id = v.prospecto_id order by creado_en limit 1);
  end if;
  perform public.prospecto_anotar(v.prospecto_id, 'Contacto ' || v.nombre || ' quitado');
end $$;

-- ── Posibles duplicados (aviso, no bloquea) ─────────────────────────────────────────────────
create or replace function public.prospecto_duplicados(p_excluir uuid, p_empresa text, p_nit text, p_telefono text)
returns table (tipo text, id uuid, nombre text) language sql stable security definer
set search_path = public as $$
  with b as (
    select nullif(lower(btrim(p_empresa)), '') as empresa, nullif(regexp_replace(coalesce(p_nit, ''), '\D', '', 'g'), '') as nit,
           nullif(right(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), 8), '') as tel
  )
  select 'cliente', c.id, c.razon_social from public.clientes c, b
   where public.wa_puede_atender()
     and ((b.nit is not null and regexp_replace(coalesce(c.nit_ruc, ''), '\D', '', 'g') = b.nit)
       or (b.empresa is not null and lower(c.razon_social) = b.empresa)
       or (b.tel is not null and right(regexp_replace(coalesce(c.whatsapp, ''), '\D', '', 'g'), 8) = b.tel))
  union all
  select 'prospecto', p.id, coalesce(p.empresa, 'Prospecto sin empresa') from public.prospectos p, b
   where public.wa_puede_atender() and p.id is distinct from p_excluir and p.estado <> 'perdido'
     and ((b.nit is not null and regexp_replace(coalesce(p.nit, ''), '\D', '', 'g') = b.nit)
       or (b.empresa is not null and lower(p.empresa) = b.empresa)
       or (b.tel is not null and exists (select 1 from public.prospectos_contactos k where k.prospecto_id = p.id and right(k.telefono, 8) = b.tel)))
  limit 5
$$;

-- ── Cotizar: el prospecto pasa a cliente ────────────────────────────────────────────────────
create or replace function public.prospecto_cotizar(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v public.prospectos := public.prospecto_exigir(p_id);
  k public.prospectos_contactos;
  v_cliente uuid := v.cliente_id;
  v_pais text;
  v_nit text := nullif(btrim(v.nit), '');
  v_nuevo boolean := false;
begin
  if v_cliente is null or not exists (select 1 from public.clientes where id = v_cliente) then
    if v.empresa is null then raise exception 'Anote la empresa antes de cotizar.'; end if;
    v_pais := case lower(translate(btrim(coalesce(v.pais, '')), 'úÚ', 'uU')) when 'bolivia' then 'BO' when 'peru' then 'PE' when 'chile' then 'CL' end;
    if v_pais is null then raise exception 'Para cotizar, el país debe ser Bolivia, Perú o Chile.'; end if;
    select * into k from public.prospectos_contactos where prospecto_id = p_id order by principal desc, creado_en limit 1;
    -- Si ya hay un cliente con ese NIT, se usa ese (no se duplica).
    if v_nit is not null then
      select id into v_cliente from public.clientes
       where regexp_replace(coalesce(nit_ruc, ''), '\D', '', 'g') = regexp_replace(v_nit, '\D', '', 'g') limit 1;
    end if;
    if v_cliente is null then
      insert into public.clientes (razon_social, nit_ruc, pais, contacto, whatsapp, correo, comercial_id)
      values (v.empresa, v_nit, v_pais, k.nombre,
              case when k.telefono is not null then public.normalizar_telefono('+' || k.telefono) end, k.correo,
              case when public.es_administrador()
                    and exists (select 1 from public.usuarios u where u.id = v.comercial_id and u.activo and 'comercial' = any(u.perfiles))
                   then v.comercial_id end)
      returning id into v_cliente;
      v_nuevo := true;
    end if;
  end if;
  -- Sus conversaciones de WhatsApp (la del prospecto y las de sus contactos) quedan unidas al cliente.
  update public.wa_conversaciones w set cliente_id = v_cliente, actualizado_en = now()
   where w.cliente_id is null
     and (w.id = v.conversacion_id
          or (w.telefono is not null and exists (select 1 from public.prospectos_contactos c
                                                  where c.prospecto_id = p_id and c.telefono is not null and right(c.telefono, 8) = right(w.telefono, 8))));
  update public.prospectos
     set cliente_id = v_cliente,
         estado = case when estado = 'ganado' then estado else 'cotizado' end,
         estado_desde = case when estado in ('cotizado', 'ganado') then estado_desde else now() end,
         motivo_perdido = case when estado = 'ganado' then motivo_perdido end,
         nota_perdido = case when estado = 'ganado' then nota_perdido end
   where id = p_id;
  if v.estado not in ('cotizado', 'ganado') or v_nuevo then
    perform public.prospecto_anotar(p_id, case when v_nuevo then 'Cotizar: se creó el cliente ' || v.empresa
                                               else 'Cotizar: cliente ' || (select razon_social from public.clientes where id = v_cliente) end);
  end if;
  return v_cliente;
end $$;

-- ── Revisión diaria: ganado al primer pedido; perdido a los 60 días sin movimiento ──────────
create or replace function public.prospectos_revisar()
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_ganados integer;
  v_perdidos integer;
begin
  with g as (
    update public.prospectos p set estado = 'ganado', estado_desde = now(), movimiento_en = now(), actualizado_en = now()
     where p.estado = 'cotizado' and p.cliente_id is not null
       and exists (select 1 from public.pedidos d where d.cliente_id = p.cliente_id and d.creado_en >= p.creado_en)
    returning p.id)
  insert into public.prospectos_historial (prospecto_id, detalle) select id, 'Ganado: primer pedido registrado' from g;
  get diagnostics v_ganados = row_count;
  with q as (
    update public.prospectos p set estado = 'perdido', motivo_perdido = 'sin_respuesta', estado_desde = now(), actualizado_en = now()
     where p.estado in ('nuevo', 'contactado', 'calificado')
       and greatest(p.movimiento_en,
                    coalesce((select greatest(w.ultimo_entrante_en, w.ultimo_saliente_en) from public.wa_conversaciones w where w.id = p.conversacion_id), p.movimiento_en))
           < now() - interval '60 days'
    returning p.id)
  insert into public.prospectos_historial (prospecto_id, detalle) select id, 'Perdido: 60 días sin movimiento (sin respuesta)' from q;
  get diagnostics v_perdidos = row_count;
  return jsonb_build_object('ganados', v_ganados, 'perdidos', v_perdidos);
end $$;

-- ── El prospecto rápido de WhatsApp (W2d) escribe en prospectos ─────────────────────────────
insert into public.prospectos (empresa, pais, camiones_mes, producto_id, temperatura, nota, origen, conversacion_id, comercial_id, creado_por, creado_en)
select w.empresa, w.pais, w.camiones_mes, w.producto_id, w.temperatura, w.nota, 'whatsapp', w.conversacion_id, c.asignado_a, w.creado_por, w.creado_en
  from public.wa_prospectos w join public.wa_conversaciones c on c.id = w.conversacion_id
on conflict (conversacion_id) do nothing;

create or replace function public.wa_guardar_prospecto(
  p_conversacion uuid, p_empresa text, p_pais text, p_camiones_mes numeric, p_producto uuid,
  p_temperatura text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
begin
  perform public.wa_exigir(p_conversacion);
  if p_temperatura not in ('caliente', 'calificado', 'por_aclarar') then raise exception 'Estado del prospecto no válido.'; end if;
  select id into v_id from public.prospectos where conversacion_id = p_conversacion;
  if v_id is null then
    perform public.prospecto_guardar(null, jsonb_build_object(
      'conversacion_id', p_conversacion, 'empresa', p_empresa, 'pais', p_pais, 'camiones_mes', p_camiones_mes,
      'producto_id', p_producto, 'temperatura', p_temperatura, 'nota', p_nota, 'origen', 'whatsapp'));
  else
    perform public.prospecto_exigir(v_id);
    update public.prospectos
       set empresa = coalesce(nullif(btrim(p_empresa), ''), empresa), pais = nullif(btrim(p_pais), ''), camiones_mes = p_camiones_mes,
           producto_id = p_producto, temperatura = p_temperatura, nota = nullif(btrim(p_nota), '')
     where id = v_id;
    perform public.prospecto_anotar(v_id, 'Datos actualizados desde WhatsApp');
  end if;
end $$;

-- ── Permisos de las funciones ───────────────────────────────────────────────────────────────
revoke all on function public.prospecto_puede_ver(uuid), public.prospecto_exigir(uuid), public.prospecto_anotar(uuid, text),
  public.prospecto_guardar(uuid, jsonb), public.prospecto_estado(uuid, text, text, text), public.prospecto_tomar(uuid),
  public.prospecto_asignar(uuid, uuid), public.prospecto_contacto_guardar(uuid, uuid, text, text, text, text, boolean),
  public.prospecto_contacto_quitar(uuid), public.prospecto_duplicados(uuid, text, text, text), public.prospecto_cotizar(uuid),
  public.prospectos_revisar(), public.wa_guardar_prospecto(uuid, text, text, numeric, uuid, text, text) from public, anon;
grant execute on function public.prospecto_puede_ver(uuid), public.prospecto_guardar(uuid, jsonb), public.prospecto_estado(uuid, text, text, text),
  public.prospecto_tomar(uuid), public.prospecto_asignar(uuid, uuid), public.prospecto_contacto_guardar(uuid, uuid, text, text, text, text, boolean),
  public.prospecto_contacto_quitar(uuid), public.prospecto_duplicados(uuid, text, text, text), public.prospecto_cotizar(uuid),
  public.wa_guardar_prospecto(uuid, text, text, numeric, uuid, text, text) to authenticated;
revoke execute on function public.prospecto_exigir(uuid), public.prospecto_anotar(uuid, text), public.prospectos_revisar() from authenticated;
grant execute on function public.prospectos_revisar() to service_role;

-- ── Revisión diaria a las 07:00 La Paz (11:00 UTC), solo donde existe pg_cron ──────────────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'prospectos-revisar-diario';
    perform cron.schedule('prospectos-revisar-diario', '0 11 * * *', $$select public.prospectos_revisar()$$);
  end if;
end
$cron$;
