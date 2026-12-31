import AvisoLectura from '@/componentes/AvisoLectura';
import { cargarLaboratorio } from '@/lib/analisisLaboratorio';
import { contextoAnalisis } from '@/lib/analisisServidor';
import { textoDe, uuidDe } from '@/lib/calidadOperativaServidor';
import Laboratorio from '../an/Laboratorio';
import SinBase from '../an/SinBase';

export const dynamic = 'force-dynamic';

/** AN-04 · Laboratorio y certificados. */
export default async function PaginaLaboratorio({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const c = await contextoAnalisis();
  if (!c.hay) return <SinBase vista={4} titulo="Laboratorio y certificados" />;
  const s = await searchParams; const lote = uuidDe(s.lote);
  const d = await cargarLaboratorio(lote);
  return <><AvisoLectura /><Laboratorio key={JSON.stringify([s.lote, s.muestra, s.informe, s.certificado])} {...d} vista={textoDe(s.vista)} lote={lote} muestra={uuidDe(s.muestra)} informe={uuidDe(s.informe)} certificado={uuidDe(s.certificado)} puede={c.p.registra} autoriza={c.p.autoriza} tolerancia={c.tolerancia} /></>;
}
