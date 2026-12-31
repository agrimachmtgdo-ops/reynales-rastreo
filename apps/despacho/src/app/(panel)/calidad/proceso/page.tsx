import AvisoLectura from '@/componentes/AvisoLectura';
import { cargarProcesoAnalisis } from '@/lib/analisisProceso';
import { contextoAnalisis } from '@/lib/analisisServidor';
import { textoDe, uuidDe } from '@/lib/calidadOperativaServidor';
import Proceso from '../an/Proceso';
import Anterior from './Anterior';

export const dynamic = 'force-dynamic';

/** AN-02 · Control en proceso. Sin la actualización de la base se conserva la pantalla anterior. */
export default async function PaginaProceso({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const c = await contextoAnalisis();
  if (!c.hay) return <Anterior searchParams={searchParams} />;
  const s = await searchParams; const desviacion = uuidDe(s.desviacion);
  const d = await cargarProcesoAnalisis(desviacion);
  return <><AvisoLectura /><Proceso datos={d} vista={textoDe(s.vista)} desviacion={desviacion} turno={uuidDe(s.turno)} equipo={uuidDe(s.equipo)} corregir={uuidDe(s.corregir)} puede={c.p.registra} autoriza={c.p.autoriza} tolerancia={c.tolerancia} funcion={c.funcion} /></>;
}
