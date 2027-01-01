import AvisoLectura from '@/componentes/AvisoLectura';
import { cargarHistorialAnalisis } from '@/lib/analisisHistorial';
import { contextoAnalisis } from '@/lib/analisisServidor';
import { textoDe, uuidDe } from '@/lib/calidadOperativaServidor';
import Historial from '../an/Historial';
import Anterior from './Anterior';

export const dynamic = 'force-dynamic';
const fecha = (v: string) => (/^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v)) ? v : '');

/** AN-05 · Historial y trazabilidad. Sin la actualización de la base se conserva la pantalla anterior. */
export default async function PaginaHistorial({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const c = await contextoAnalisis();
  if (!c.hay) return <Anterior searchParams={searchParams} />;
  const s = await searchParams; const de = (v: string, a: string[]) => (a.includes(v) ? v : '');
  const d = await cargarHistorialAnalisis(uuidDe(s.lote), { q: textoDe(s.q).slice(0, 80), producto: uuidDe(s.producto) ?? '', saldo: de(textoDe(s.saldo), ['con', 'agotado']), calidad: de(textoDe(s.calidad), ['liberado', 'pendiente', 'retenido', 'salida', 'revision', 'documental']), desde: fecha(textoDe(s.desde)), hasta: fecha(textoDe(s.hasta)) });
  return <><AvisoLectura /><Historial {...d} vista={textoDe(s.vista)} pedido={uuidDe(s.lote)} puede={c.p.registra} /></>;
}
