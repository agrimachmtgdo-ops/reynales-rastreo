-- =============================================================================
-- Clientes de cualquier país (pedido de Ronald, 2026-12-11: CERECOL SAS, Colombia)
--
--  * clientes.pais acepta cualquier código de país de 2 letras en mayúsculas
--    (norma ISO 3166-1, por ejemplo 'CO' Colombia, 'AR' Argentina). Antes solo
--    'BO', 'PE' y 'CL'.
--  * ubicaciones.pais NO cambia: los lugares de carga, frontera y destino de los
--    camiones siguen siendo de Bolivia, Perú o Chile. La aduana, el DEX, el
--    transbordo y los avisos dependen del destino, no del país del cliente.
--  * No borra ni modifica datos. Los clientes existentes ya cumplen la nueva regla.
-- Reversión: supabase/revertir/20270802000100_cliente_cualquier_pais.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.clientes drop constraint clientes_pais_check;
alter table public.clientes add constraint clientes_pais_check check (pais ~ '^[A-Z]{2}$');

comment on column public.clientes.pais is
  'País del cliente: código ISO 3166-1 de 2 letras (BO, PE, CL, CO, AR…). Solo para documentos y datos de contacto; la logística depende del país del lugar de destino.';
