-- Reversión de 20270507000100_codigo_lote_unico.sql: vuelven los formatos anteriores de los números sugeridos.
set search_path = public, extensions;
create or replace function public.sugerir_codigo_recepcion(p_producto uuid, p_fecha date)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  p record;
  v_prefijo text;
  v_base text;
  n integer := 1;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = p_producto;
  if not found then return null; end if;
  v_prefijo := coalesce(p.prefijo_lote,
                        case when p.tipo_material = 'aditivo' then 'RA' end,
                        (select nullif(upper(left(string_agg(left(w, 1), '' order by o), 6)), '')
                           from unnest(regexp_split_to_array(translate(p.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), '[^A-Za-z]+'))
                                with ordinality as t(w, o) where length(w) > 2),
                        'L');
  v_base := v_prefijo || '-' || to_char(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date), 'DDMMYY') || '-';
  while exists (select 1 from public.lotes_producidos where codigo = v_base || lpad(n::text, 2, '0')) loop
    n := n + 1;
  end loop;
  return v_base || lpad(n::text, 2, '0');
end $$;

create or replace function public.sugerir_codigo_lote(p_producto uuid, p_fecha date)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  v_prefijo text;
  v_base text;
  n integer := 1;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select coalesce(p.prefijo_lote,
           nullif(upper(left(string_agg(left(w, 1), '' order by o), 6)), ''))
    into v_prefijo
    from public.productos p
    left join lateral unnest(regexp_split_to_array(
           translate(p.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), '[^A-Za-z]+')) with ordinality as t(w, o)
      on length(w) > 2
   where p.id = p_producto
   group by p.prefijo_lote;
  v_prefijo := coalesce(v_prefijo, 'L');
  v_base := v_prefijo || '-' || to_char(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date), 'DDMM') || '-';
  while exists (select 1 from public.lotes_producidos where producto_id = p_producto and codigo = v_base || lpad(n::text, 2, '0')) loop
    n := n + 1;
  end loop;
  return v_base || lpad(n::text, 2, '0');
end $$;
