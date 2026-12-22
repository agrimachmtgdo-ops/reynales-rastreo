import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { calcularTiempos, consultaTiempos, leerFiltrosTiempos, periodoAnterior } from '@/lib/alarmasTiempos';
import { cargarTiempos } from '@/lib/alarmasTiemposServidor';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import VistaTiempos, { icono } from './VistaTiempos';

export const dynamic = 'force-dynamic';

/** Gerencia · Tiempo de respuesta por área (Centro de alarmas E3). */
export default async function PaginaTiemposAlarmas({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltrosTiempos(p, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const q = consultaTiempos(f);
  const nav = (acciones?: React.ReactNode) => (
    <NavReportes activa="alarmas" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta} vePendientes={permisos.vePendientes}
      titulo="Tiempo de respuesta por área"
      descripcion="Cuánto tarda cada área en resolver sus alarmas, contando solo el horario laboral (L–V 8–18, sáb 8–12)." acciones={acciones} />
  );
  if (!permisos.vePendientes) return <><AvisoLectura />{nav()}<p className="aviso-alerta tarjeta">Este reporte es solo para gerencia y administración.</p></>;

  const { filas, anteriores, avisos, error } = await cargarTiempos(supabase, f);
  return (
    <>
      <AvisoLectura />
      {nav(<>
        <a className="boton secundario" href={`/reportes/alarmas/exportar?${q}`}>
          {icono(<><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" /><path d="M14 2v6h6M8 13l4 5M12 13l-4 5" /></>)}Excel
        </a>
        <a className="boton secundario rr-boton-pdf" href={`/reportes/alarmas/pdf?${q}`} target="_blank" rel="noopener">
          {icono(<><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" /><path d="M14 2v6h6M9 15h6M9 18h4" /></>)}PDF
        </a>
        <BotonImprimir principal texto="Imprimir" />
      </>)}
      <VistaTiempos f={f} hoy={hoy} t={calcularTiempos(filas)} previo={calcularTiempos(anteriores)} ant={periodoAnterior(f)} avisos={avisos} error={error} />
    </>
  );
}
