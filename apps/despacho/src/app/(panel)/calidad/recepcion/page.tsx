import AvisoLectura from '@/componentes/AvisoLectura';
import { cargarRecepcionAnalisis } from '@/lib/analisisRecepcion';
import { contextoAnalisis } from '@/lib/analisisServidor';
import { textoDe, uuidDe } from '@/lib/calidadOperativaServidor';
import Recepcion from '../an/Recepcion';
import Anterior from './Anterior';

export const dynamic = 'force-dynamic';

/** AN-01 · Recepción. Sin la actualización de la base se conserva la pantalla anterior. */
export default async function PaginaRecepcion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const c = await contextoAnalisis();
  if (!c.hay) return <Anterior searchParams={searchParams} />;
  const s = await searchParams;
  const d = await cargarRecepcionAnalisis(uuidDe(s.r));
  return <><AvisoLectura /><Recepcion {...d} vista={textoDe(s.vista)} puede={c.p.recepcion} tolerancia={c.tolerancia} usuario={c.usuario} funcion={c.funcion} /></>;
}
