import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { consultaFiltros, leerFiltros } from '@/lib/despachos';
import { cargarReporteDespachos, nombreAutor } from '@/lib/despachosServidor';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import VistaDespachos from '@/componentes/VistaDespachos';

export const dynamic = 'force-dynamic';

const RUTA = '/reportes/despachos';

const icono = (d: React.ReactNode) => (
  <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{d}</svg>
);

/** Operación · Despachos de planta: cada camión que salió de planta, con producto, cantidad, cliente y destino. */
export default async function PaginaDespachos({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltros(p, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const q = consultaFiltros(f);
  const acciones = (
    <>
      <a className="boton secundario" href={`${RUTA}/exportar?${q}`}>
        {icono(<><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" /><path d="M14 2v6h6M8 13l4 5M12 13l-4 5" /></>)}Excel
      </a>
      <a className="boton secundario rr-boton-pdf" href={`${RUTA}/pdf?${q}`} target="_blank" rel="noopener">
        {icono(<><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" /><path d="M14 2v6h6M9 15h6M9 18h4" /></>)}PDF
      </a>
      <BotonImprimir texto="Imprimir" />
    </>
  );
  const ve = permisos.veReportesPlanta || permisos.esComercial;
  const nav = (a?: React.ReactNode) => (
    <NavReportes activa="despachos" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta} vePendientes={permisos.vePendientes}
      titulo="Despachos de planta" acciones={a}
      descripcion="Cada camión que salió de planta (la llegada al cliente está en «Entregas»). Toneladas de balanza; lo que no se pesó se marca como previsto." />
  );
  if (!ve) return <><AvisoLectura />{nav()}<p className="mensaje-error tarjeta">Este reporte es para administración, gerencia, logística, almacén, producción y comercial. <Link href="/reportes">Volver al Centro de reportes</Link>.</p></>;

  const [r, autor] = await Promise.all([cargarReporteDespachos(supabase, f), nombreAutor(supabase)]);
  return <><AvisoLectura /><VistaDespachos f={f} {...r} autor={autor} hoy={hoy} nav={nav(acciones)} /></>;
}
