import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { FIRMAS_INICIALES, type Firmas } from '@/lib/compras';
import PestanasFinanzas from '../../Pestanas';
import NuevaOrden, { type Opcion } from './NuevaOrden';

export const dynamic = 'force-dynamic';

/** Finanzas › Compras › Nueva orden de compra (F2). */
export default async function PaginaNuevaOrden() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Compras</h1><p>Las compras las registran administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const [ter, con, cen, tc, fir] = await Promise.all([
    supabase.rpc('terceros_lista'),
    supabase.from('conceptos_financieros').select('id, codigo, nombre, pide_centro, clave_sistema').eq('activo', true).eq('tipo', 'egreso').order('codigo'),
    supabase.from('centros_costo').select('id, codigo, nombre').eq('activo', true).order('orden'),
    supabase.from('tipos_cambio').select('bs_por_usd').lte('fecha', hoy).order('fecha', { ascending: false }).limit(1).maybeSingle(),
    supabase.rpc('fin_firmas'),
  ]);
  const proveedores = ((ter.data ?? []) as { id: string; nombre: string; activo?: boolean; sistema?: string | null }[])
    .filter((t) => t.activo !== false && !t.sistema).map((t) => ({ id: t.id, nombre: t.nombre })).sort((a, b) => a.nombre.localeCompare(b.nombre));
  const conceptos = ((con.data ?? []) as (Opcion & { clave_sistema: string | null })[])
    .filter((c) => c.clave_sistema !== 'materia_prima_mani' && c.clave_sistema !== 'estiba');
  const f = (fir.data ?? {}) as Partial<Firmas>;
  const firmas: Firmas = { gerente: Number(f.gerente ?? FIRMAS_INICIALES.gerente), propietario: Number(f.propietario ?? FIRMAS_INICIALES.propietario) };
  const tcHoy = tc.data ? Number((tc.data as { bs_por_usd: number }).bs_por_usd) : null;
  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo"><Link href="/finanzas/compras">Finanzas · Compras</Link></p>
          <h1>Nueva orden de compra</h1>
          <p className="ayuda">Desde Bs {firmas.gerente.toLocaleString('es-BO')} la firma gerencia; desde Bs {firmas.propietario.toLocaleString('es-BO')}, además el propietario. Después no se vuelve a firmar la factura si cuadra.</p>
        </div>
      </div>
      <PestanasFinanzas activa="compras" />
      <NuevaOrden proveedores={proveedores} conceptos={conceptos.map((c) => ({ id: c.id, nombre: c.nombre, codigo: c.codigo }))}
        centros={((cen.data ?? []) as Opcion[])} hoy={hoy} tcHoy={tcHoy} firmas={firmas} />
    </div>
    </>
  );
}
