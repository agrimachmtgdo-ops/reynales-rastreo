import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarReporte } from '@/lib/reportesServidor';
import { cargarMetas } from '@/lib/metasServidor';
import { leerFiltros, periodoAnterior } from '@/lib/reportes';
import ContenidoReporte from '@/componentes/ContenidoReporte';
import NavReportes from '@/componentes/NavReportes';

export const dynamic = 'force-dynamic';

/** Reporte de operación: misiones entregadas, por fecha de entrega (hora de Bolivia). */
export default async function PaginaOperacion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const filtros = leerFiltros(await searchParams);
  const supabase = await crearClienteServidor();
  const [actual, previo, { metas }, { data: clientes }, { data: transportistas }, { data: productos }, { data: perfil }] = await Promise.all([
    cargarReporte(filtros),
    cargarReporte(periodoAnterior(filtros)),
    cargarMetas(),
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
    supabase.from('productos').select('id, nombre').order('nombre'),
    supabase.rpc('perfil_actual'),
  ]);
  return (
    <>
      <NavReportes activa="operacion" esComercial={perfil === 'comercial'} />
      {actual.error
        ? <div className="tarjeta mensaje-error">No se pudo armar el reporte: {actual.error}</div>
        : <ContenidoReporte filtros={filtros} filas={actual.filas} filasAnteriores={previo.filas} metas={metas}
            clientes={clientes ?? []} transportistas={transportistas ?? []} productos={productos ?? []} />}
    </>
  );
}
