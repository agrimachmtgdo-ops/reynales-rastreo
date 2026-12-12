-- Fase 0 · Parte B · Datos de la empresa por base (encargo «Fase 0, preparación técnica», aprobado el 12-dic-2026).
-- Cada base de Supabase es de una sola empresa (Planta Yacuiba, Planta Monteagudo, AGRIMACH S.R.L.). Hasta hoy el
-- nombre estaba escrito en el código; desde ahora sale de esta tabla de una sola fila.
--   empresa                      razón social, nombre corto, NIT, dirección, ciudad, país, teléfono, correo, sitio web,
--                                logo, tipo (planta o comercial) y dos colores opcionales.
--   empresa_publica()            lo único que se ve antes de iniciar sesión (login, manifest, firma y verificación
--                                de contratos, seguimiento): nombre corto, razón social y logo. Es la ÚNICA función
--                                nueva ejecutable por anon, a propósito: no devuelve NIT, teléfono, correo ni dirección.
--   guardar_empresa(jsonb)       solo el administrador; valida y responde en español. Cambia solo las claves que manda.
--                                Razón social, NIT, dirección, ciudad, país, teléfono y correo se copian también a los
--                                datos del exportador (Configuración comercial), para que proformas y contratos nuevos
--                                no salgan con datos distintos. Los documentos ya emitidos no cambian (guardan su copia).
--   almacenamiento «empresa»     público (el logo se ve sin sesión); solo el administrador sube o cambia archivos.
--                                logo_url guarda solo el nombre del archivo (logo-….png/jpg) o /logo.png (el del sitio):
--                                la dirección completa la arma la app con la dirección de Supabase de esta base.
-- Datos: la fila se llena con lo que ya existe en el sistema (los datos del exportador de Configuración comercial,
-- el logo del sitio /logo.png y los colores de la marca). Lo que no existe queda vacío; no se inventa nada.
-- Las dos funciones de la base que tenían el nombre escrito (verificar_contrato y wa_fuera_horario_texto) pasan a
-- leerlo de la tabla; en la base actual devuelven exactamente lo mismo que antes.
-- Reversión: supabase/revertir/20271001000100_empresa.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Tabla de una sola fila
-- ---------------------------------------------------------------------------
create table public.empresa (
  unica            boolean primary key default true constraint empresa_una_sola_fila check (unica),
  razon_social     text not null,
  nombre_corto     text not null,
  nit              text,
  direccion        text,
  ciudad           text,
  pais             text,
  telefono         text,
  correo           text,
  sitio_web        text,
  logo_url         text,
  tipo             text not null default 'planta' constraint empresa_tipo_check check (tipo in ('planta', 'comercial')),
  color_primario   text constraint empresa_color_primario_check check (color_primario ~ '^#[0-9A-Fa-f]{6}$'),
  color_secundario text constraint empresa_color_secundario_check check (color_secundario ~ '^#[0-9A-Fa-f]{6}$'),
  actualizado_en   timestamptz not null default now(),
  actualizado_por  uuid references public.usuarios (id) on delete set null
);
comment on table public.empresa is 'Fase 0 B: datos de la empresa dueña de esta base (una sola fila). Se cambia con guardar_empresa().';
comment on column public.empresa.nombre_corto is 'Nombre que sale en títulos, mensajes de WhatsApp, PDFs y la app del chofer.';
comment on column public.empresa.logo_url is 'Logo: /logo.png (archivo del sitio) o el nombre del archivo subido al almacenamiento «empresa» (logo-….png/jpg). La app arma la dirección.';
comment on column public.empresa.tipo is 'planta (produce) o comercial (AGRIMACH: compra y vende).';

alter table public.empresa enable row level security;
-- Lee el personal con sesión propia. Las sesiones anónimas (el chofer) no leen la tabla (NIT, teléfono, correo…):
-- la app del chofer usa solo empresa_publica(). Nadie escribe directo: solo por guardar_empresa().
-- service_role (funciones de Supabase: whatsapp-enviar, comprador-ia, mercado-analisis, wa-analizar) lee el nombre corto.
revoke all on public.empresa from public, anon, authenticated;
grant select on public.empresa to authenticated;
grant select on public.empresa to service_role;
create policy empresa_leer on public.empresa for select to authenticated
  using (auth.uid() is not null and coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) = false);

-- Valor inicial: lo que ya está en el sistema. El nombre corto es el que hoy muestran las pantallas.
insert into public.empresa (razon_social, nombre_corto, nit, direccion, ciudad, pais, telefono, correo, logo_url, tipo,
                            color_primario, color_secundario)
select coalesce(nullif(btrim(x.e ->> 'razon_social'), ''), 'Industrias Reynales'),
       'Industrias Reynales',
       nullif(btrim(x.e ->> 'nit'), ''),
       nullif(btrim(x.e ->> 'direccion'), ''),
       nullif(btrim(x.e ->> 'ciudad'), ''),
       nullif(btrim(x.e ->> 'pais'), ''),
       nullif(btrim(x.e ->> 'telefono'), ''),
       nullif(btrim(x.e ->> 'correo'), ''),
       '/logo.png',
       'planta',
       '#5A371B',   -- café de la marca (barra del celular)
       '#00963F'    -- verde de la marca
  from (select (select valor from public.configuracion where clave = 'exportador') as e) x
on conflict (unica) do nothing;

-- ---------------------------------------------------------------------------
-- Lectura pública (antes de iniciar sesión)
-- ---------------------------------------------------------------------------
-- PÚBLICA A PROPÓSITO (anon puede ejecutarla): la usan el login, el manifest, las páginas de firma y verificación
-- de contratos y el seguimiento del cliente, que se arman sin sesión. Devuelve solo nombre corto, razón social y logo.
create or replace function public.empresa_publica()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object('nombre_corto', e.nombre_corto, 'razon_social', e.razon_social, 'logo_url', e.logo_url)
    from public.empresa e
$$;
comment on function public.empresa_publica() is
  'Fase 0 B · PÚBLICA a propósito (anon): solo nombre_corto, razon_social y logo_url, para lo que se arma antes de iniciar sesión.';
revoke all on function public.empresa_publica() from public;
grant execute on function public.empresa_publica() to anon, authenticated;

-- Nombre corto y razón social para otras funciones de la base (internas, no ejecutables por anon).
create or replace function public.empresa_nombre()
returns text language sql stable security definer
set search_path = public as $$
  select nombre_corto from public.empresa
$$;
create or replace function public.empresa_razon_social()
returns text language sql stable security definer
set search_path = public as $$
  select razon_social from public.empresa
$$;
revoke all on function public.empresa_nombre(), public.empresa_razon_social() from public, anon;
grant execute on function public.empresa_nombre(), public.empresa_razon_social() to authenticated;

-- ---------------------------------------------------------------------------
-- Escritura: solo el administrador, con validación
-- ---------------------------------------------------------------------------
create or replace function public.guardar_empresa(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v public.empresa;
  v_nombre_antes text;
  v_txt text;
  v_exportador jsonb;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia los datos de la empresa.';
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
    raise exception 'No llegaron los datos de la empresa.';
  end if;
  -- Bloquea la fila (y los datos del exportador) hasta terminar: dos administradores guardando a la vez no se pisan
  -- a medias ni dejan la empresa y el exportador con datos distintos.
  select * into v from public.empresa where unica for update;
  if not found then
    raise exception 'Falta la fila de la empresa: vuelva a aplicar la migración de datos de la empresa.';
  end if;
  select valor into v_exportador from public.configuracion where clave = 'exportador' for update;
  v_nombre_antes := v.nombre_corto;

  if p_datos ? 'razon_social' then
    v_txt := btrim(coalesce(p_datos ->> 'razon_social', ''));
    if length(v_txt) < 3 or length(v_txt) > 150 then raise exception 'Anote la razón social (de 3 a 150 letras).'; end if;
    v.razon_social := v_txt;
  end if;
  if p_datos ? 'nombre_corto' then
    v_txt := btrim(coalesce(p_datos ->> 'nombre_corto', ''));
    if length(v_txt) < 2 or length(v_txt) > 40 then
      raise exception 'Anote el nombre corto (de 2 a 40 letras): sale en los títulos, los mensajes y la app del chofer.';
    end if;
    v.nombre_corto := v_txt;
  end if;
  if p_datos ? 'nit' then
    v.nit := nullif(regexp_replace(coalesce(p_datos ->> 'nit', ''), '\s', '', 'g'), '');
    if v.nit is not null and v.nit !~ '^[0-9]{5,15}$' then raise exception 'El NIT lleva solo números (de 5 a 15).'; end if;
  end if;
  if p_datos ? 'direccion' then
    v.direccion := nullif(btrim(coalesce(p_datos ->> 'direccion', '')), '');
    if length(v.direccion) > 200 then raise exception 'La dirección es muy larga (hasta 200 letras).'; end if;
  end if;
  if p_datos ? 'ciudad' then
    v.ciudad := nullif(btrim(coalesce(p_datos ->> 'ciudad', '')), '');
    if length(v.ciudad) > 80 then raise exception 'La ciudad es muy larga (hasta 80 letras).'; end if;
  end if;
  if p_datos ? 'pais' then
    v.pais := nullif(btrim(coalesce(p_datos ->> 'pais', '')), '');
    if length(v.pais) > 60 then raise exception 'El país es muy largo (hasta 60 letras).'; end if;
  end if;
  if p_datos ? 'telefono' then
    v.telefono := nullif(btrim(coalesce(p_datos ->> 'telefono', '')), '');
    if v.telefono is not null and v.telefono !~ '^\+?[0-9 ()-]{6,20}$' then
      raise exception 'El teléfono lleva solo números, espacios y el + del país (por ejemplo +591 4 6112345).';
    end if;
  end if;
  if p_datos ? 'correo' then
    v.correo := nullif(lower(btrim(coalesce(p_datos ->> 'correo', ''))), '');
    if v.correo is not null and v.correo !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'El correo no es válido.'; end if;
  end if;
  if p_datos ? 'sitio_web' then
    v.sitio_web := nullif(btrim(coalesce(p_datos ->> 'sitio_web', '')), '');
    if v.sitio_web is not null and v.sitio_web !~ '^https?://[^\s/]+\.[^\s]+$' then
      raise exception 'El sitio web empieza con https:// (por ejemplo https://www.empresa.com).';
    end if;
  end if;
  if p_datos ? 'logo_url' then
    v.logo_url := nullif(btrim(coalesce(p_datos ->> 'logo_url', '')), '');
    -- Solo el nombre del archivo subido (la app arma la dirección con la de esta base) o el logo del sitio:
    -- así no puede apuntar a otro sitio.
    if v.logo_url is not null and v.logo_url !~ '^(/logo\.png|logo-[A-Za-z0-9_-]+\.(png|jpg|jpeg))$' then
      raise exception 'El logo debe ser un archivo subido desde esta pantalla o un archivo del sitio (/logo.png).';
    end if;
  end if;
  if p_datos ? 'tipo' then
    if coalesce(p_datos ->> 'tipo', '') not in ('planta', 'comercial') then raise exception 'El tipo es «planta» o «comercial».'; end if;
    v.tipo := p_datos ->> 'tipo';
  end if;
  if p_datos ? 'color_primario' then
    v.color_primario := nullif(btrim(coalesce(p_datos ->> 'color_primario', '')), '');
    if v.color_primario is not null and v.color_primario !~ '^#[0-9A-Fa-f]{6}$' then
      raise exception 'Los colores van como #RRGGBB (por ejemplo #5A371B).';
    end if;
  end if;
  if p_datos ? 'color_secundario' then
    v.color_secundario := nullif(btrim(coalesce(p_datos ->> 'color_secundario', '')), '');
    if v.color_secundario is not null and v.color_secundario !~ '^#[0-9A-Fa-f]{6}$' then
      raise exception 'Los colores van como #RRGGBB (por ejemplo #00963F).';
    end if;
  end if;

  update public.empresa
     set razon_social = v.razon_social, nombre_corto = v.nombre_corto, nit = v.nit, direccion = v.direccion,
         ciudad = v.ciudad, pais = v.pais, telefono = v.telefono, correo = v.correo, sitio_web = v.sitio_web,
         logo_url = v.logo_url, tipo = v.tipo, color_primario = v.color_primario, color_secundario = v.color_secundario,
         actualizado_en = now(), actualizado_por = auth.uid()
   where unica;

  -- Los datos que la empresa comparte con el exportador (Configuración comercial) se copian allá, para que las
  -- proformas y los contratos que se emitan desde ahora salgan con los mismos datos. Los ya emitidos no cambian.
  if v_exportador is not null and jsonb_typeof(v_exportador) = 'object'
     and p_datos ?| array['razon_social', 'nit', 'direccion', 'ciudad', 'pais', 'telefono', 'correo'] then
    update public.configuracion
       set valor = v_exportador || jsonb_build_object(
             'razon_social', v.razon_social, 'nit', coalesce(v.nit, ''), 'direccion', coalesce(v.direccion, ''),
             'ciudad', coalesce(v.ciudad, ''), 'pais', coalesce(v.pais, ''), 'telefono', coalesce(v.telefono, ''),
             'correo', coalesce(v.correo, '')),
           actualizado_en = now()
     where clave = 'exportador';
  end if;

  -- El aviso automático de WhatsApp fuera de horario lleva el nombre: se vuelve a escribir con el nuevo.
  if v.nombre_corto is distinct from v_nombre_antes and to_regprocedure('public.wa_fuera_horario_sincronizar()') is not null then
    perform public.wa_fuera_horario_sincronizar();
  end if;

  return (select to_jsonb(e) - 'unica' from public.empresa e);
end $$;
revoke all on function public.guardar_empresa(jsonb) from public, anon;
grant execute on function public.guardar_empresa(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Logo en almacenamiento público «empresa» (se ve sin sesión; solo el administrador sube). PNG o JPG: los PDF no
-- aceptan otros formatos.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('empresa', 'empresa', true, 2097152, array['image/png', 'image/jpeg'])
on conflict (id) do nothing;
create policy empresa_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'empresa' and (public.es_administrador() or public.tiene_perfil('administrador')));
create policy empresa_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'empresa' and (public.es_administrador() or public.tiene_perfil('administrador'))
              and name ~ '^logo-[A-Za-z0-9_-]+\.(png|jpg|jpeg)$');
create policy empresa_archivo_cambiar on storage.objects for update to authenticated
  using (bucket_id = 'empresa' and (public.es_administrador() or public.tiene_perfil('administrador')))
  with check (bucket_id = 'empresa' and (public.es_administrador() or public.tiene_perfil('administrador'))
              and name ~ '^logo-[A-Za-z0-9_-]+\.(png|jpg|jpeg)$');
create policy empresa_archivo_borrar on storage.objects for delete to authenticated
  using (bucket_id = 'empresa' and (public.es_administrador() or public.tiene_perfil('administrador')));

-- ---------------------------------------------------------------------------
-- Funciones de la base que tenían el nombre escrito: ahora lo leen de la tabla (mismo resultado en esta base)
-- ---------------------------------------------------------------------------
do $$
declare
  v_src text;
  v_viejo text := 'coalesce(k.contenido #>> ''{partes,vendedor}'', ''Industrias Reynales'')';
  v_nuevo text := 'coalesce(k.contenido #>> ''{partes,vendedor}'', public.empresa_razon_social())';
begin
  if to_regprocedure('public.verificar_contrato(text)') is not null then
    v_src := pg_get_functiondef('public.verificar_contrato(text)'::regprocedure);
    if position(v_viejo in v_src) = 0 then
      raise exception 'verificar_contrato cambió: revise la migración de datos de la empresa.';
    end if;
    execute replace(v_src, v_viejo, v_nuevo);
  end if;

  v_viejo := '''Gracias por escribir a Industrias Reynales. ''';
  v_nuevo := '''Gracias por escribir a '' || coalesce(public.empresa_nombre(), ''nosotros'') || ''. ''';
  if to_regprocedure('public.wa_fuera_horario_texto(jsonb)') is not null then
    v_src := pg_get_functiondef('public.wa_fuera_horario_texto(jsonb)'::regprocedure);
    if position(v_viejo in v_src) = 0 then
      raise exception 'wa_fuera_horario_texto cambió: revise la migración de datos de la empresa.';
    end if;
    execute replace(v_src, v_viejo, v_nuevo);
  end if;
end $$;
