-- Reversión de E3 (20270818000100_firma_identidad): la firma en el celular vuelve a no pedir código, nombre,
-- documento ni declaración. Se quitan las columnas nuevas (se pierden el nombre y documento escritos de las
-- firmas hechas con E3; la constancia de cada contrato los conserva en su evento «firmado_cliente»).
set search_path = public, extensions;

drop function if exists public.firmar_contrato_cliente(text, text, text, text, text, text, boolean);
drop function if exists public.contrato_codigo_generar(text);
drop function if exists public.contrato_codigo_resultado(uuid, text, text);
drop function if exists public.contrato_codigo_verificar(text, text);

create or replace function public.firmar_contrato_cliente(p_token text, p_png_base64 text, p_ip text default null, p_agente text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  e public.contrato_enlaces;
  k public.contratos;
  v_png bytea;
begin
  e := public.contrato_enlace_de(p_token);
  if e.id is null then return jsonb_build_object('estado', 'no_existe'); end if;
  select * into k from public.contratos where id = e.contrato_id for update;
  if e.firmado_en is not null or k.estado = 'firmado' then return jsonb_build_object('estado', 'firmado'); end if;
  if k.estado <> 'firmado_reynales' or e.enviado_en is null then return jsonb_build_object('estado', 'no_disponible'); end if;
  if e.vence_en < now() then return jsonb_build_object('estado', 'vencido'); end if;
  begin
    v_png := decode(p_png_base64, 'base64');
  exception when others then
    raise exception 'La firma no es válida. Vuelva a firmar.';
  end;
  if v_png is null or octet_length(v_png) < 200 or substr(v_png, 1, 8) <> '\x89504e470d0a1a0a'::bytea then
    raise exception 'La firma no es válida. Vuelva a firmar.';
  end if;
  if octet_length(v_png) > 307200 then raise exception 'La firma es demasiado grande. Borre y firme de nuevo.'; end if;

  insert into public.contrato_firmas_cliente (contrato_id, enlace_id, modo, firma_png, nombre, cargo, telefono, ip, agente)
  values (k.id, e.id, 'celular', v_png, e.contacto_nombre, e.contacto_cargo, e.telefono, left(p_ip, 60), left(p_agente, 300));
  update public.contratos
     set estado = 'firmado', firma_cliente_en = now(), firma_cliente_nombre = e.contacto_nombre,
         firma_cliente_cargo = e.contacto_cargo, firma_cliente_modo = 'celular'
   where id = k.id;
  update public.contrato_enlaces set firmado_en = now(), abierto_en = coalesce(abierto_en, now()), copia_estado = 'pendiente'
   where id = e.id;
  insert into public.contrato_eventos (contrato_id, tipo, detalle)
  values (k.id, 'firmado_cliente', jsonb_build_object('nombre', e.contacto_nombre, 'cargo', e.contacto_cargo, 'telefono', e.telefono,
                                                       'modo', 'celular', 'ip', left(p_ip, 60), 'agente', left(p_agente, 200)));
  return jsonb_build_object('estado', 'ok');
end $$;
revoke all on function public.firmar_contrato_cliente(text, text, text, text) from public, anon, authenticated;
grant execute on function public.firmar_contrato_cliente(text, text, text, text) to anon, authenticated;

delete from public.configuracion where clave = 'whatsapp_plantilla_codigo_firma';
alter table public.contrato_firmas_cliente
  drop column if exists nombre_escrito, drop column if exists documento,
  drop column if exists declara_facultad, drop column if exists codigo_verificado_en;
alter table public.contrato_enlaces
  drop column if exists codigo_hash, drop column if exists codigo_creado_en, drop column if exists codigo_vence_en,
  drop column if exists codigo_intentos, drop column if exists codigos_enviados, drop column if exists codigo_wa_id,
  drop column if exists codigo_error, drop column if exists codigo_verificado_en;
