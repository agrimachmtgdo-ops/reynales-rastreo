import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarReporte } from '@/lib/reportesServidor';
import { cargarMetas } from '@/lib/metasServidor';
import { aParametros, leerFiltros, mesAnterior, periodoAnterior } from '@/lib/reportes';
import Link from 'next/link';
import BotonImprimir from '@/componentes/BotonImprimir';
import ContenidoReporte from '@/componentes/ContenidoReporte';
import NavReportes from '@/componentes/NavReportes';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

const fechaCorta = (f: string) => fechaBo(f);

/** Reporte de operación: misiones entregadas, por fecha de entrega (hora de Bolivia). */
export default async function PaginaOperacion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const filtros = leerFiltros(await searchParams);
  const supabase = await crearClienteServidor();
  const [actual, previo, { metas }, { data: clientes }, { data: transportistas }, { data: productos }, { data: permisos }] = await Promise.all([
    cargarReporte(filtros),
    cargarReporte(periodoAnterior(filtros)),
    cargarMetas(),
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
    supabase.from('productos').select('id, nombre').eq('tipo_material', 'terminado').order('nombre'),
    consultarPermisos(supabase),
  ]);
  const anterior = periodoAnterior(filtros);
  const mes = mesAnterior();
  return (
    <>
      <AvisoLectura />
      <NavReportes activa="operacion" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos}
        titulo="Reporte de operación"
        descripcion={<>
          Misiones entregadas del {fechaCorta(filtros.desde)} al {fechaCorta(filtros.hasta)} (por fecha de entrega, hora de Bolivia).
          Se compara con el {fechaCorta(anterior.desde)} – {fechaCorta(anterior.hasta)}.
        </>}
        acciones={<>
          <Link className="boton secundario" href={`/reportes/operacion?desde=${mes.desde}&hasta=${mes.hasta}`} title={`Ver ${mes.nombre}`}>Mes anterior</Link>
          <a className="boton secundario" href={`/reportes/exportar?${aParametros(filtros)}`}>Excel</a>
          <BotonImprimir principal texto="Imprimir" />
        </>} />
      {actual.error
        ? <div className="tarjeta mensaje-error">No se pudo armar el reporte: {actual.error}</div>
        : <ContenidoReporte filtros={filtros} filas={actual.filas} filasAnteriores={previo.filas} metas={metas}
            clientes={clientes ?? []} transportistas={transportistas ?? []} productos={productos ?? []} />}
    </>
  );
}
