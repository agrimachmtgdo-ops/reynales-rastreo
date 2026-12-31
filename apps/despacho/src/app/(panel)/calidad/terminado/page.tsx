import AvisoLectura from '@/componentes/AvisoLectura';
import { contextoAnalisis } from '@/lib/analisisServidor';
import { cargarTerminado } from '@/lib/analisisTerminado';
import { textoDe, uuidDe } from '@/lib/calidadOperativaServidor';
import Terminado from '../an/Terminado';
import Anterior from './Anterior';

export const dynamic = 'force-dynamic';

/** AN-03 · Producto terminado. Sin la actualización de la base se conserva la pantalla anterior. */
export default async function PaginaTerminado({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const c = await contextoAnalisis();
  if (!c.hay) return <Anterior searchParams={searchParams} />;
  const s = await searchParams;
  const d = await cargarTerminado(uuidDe(s.lote), textoDe(s.vista));
  return <><AvisoLectura /><Terminado {...d} q={textoDe(s.q)} corregir={uuidDe(s.corregir)} puede={c.p.registra} autoriza={c.p.autoriza} tolerancia={c.tolerancia} usuario={c.usuario} /></>;
}
