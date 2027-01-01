import AvisoLectura from '@/componentes/AvisoLectura';
import { cargarFichas } from '@/lib/analisisFichas';
import { contextoAnalisis } from '@/lib/analisisServidor';
import { textoDe, uuidDe } from '@/lib/calidadOperativaServidor';
import Fichas from '../an/Fichas';
import SinBase from '../an/SinBase';

export const dynamic = 'force-dynamic';

/** AN-06 · Fichas técnicas y parámetros. */
export default async function PaginaFichas({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const c = await contextoAnalisis();
  if (!c.hay) return <SinBase vista={6} titulo="Fichas técnicas y parámetros" />;
  const s = await searchParams; const d = await cargarFichas(uuidDe(s.producto));
  return <><AvisoLectura /><Fichas {...d} vista={textoDe(s.vista)} etapa={textoDe(s.etapa)} puede={c.p.registra || c.p.autoriza} autoriza={c.p.autoriza} gerencia={c.p.gerencia} /></>;
}
