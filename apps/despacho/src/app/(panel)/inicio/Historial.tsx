import Link from 'next/link';
import { conFiltros } from '@/lib/carteras';
import { fechaHoraBo } from '@/lib/fechas';
import type { crearClienteServidor } from '@/lib/supabase/server';

const POR_PAGINA = 100;
type Fila = { id: string; titulo: string; detalle: string | null; estado: string; creada_en: string; resuelta_en: string | null; resuelta_como: string | null; pospuesta_hasta: string | null; enlace: string | null };
const COMO: Record<string, string> = { origen: 'Se resolvió en su pantalla', vencida: 'Se cerró sola por tiempo', tipo_apagado: 'Se apagó ese tipo de aviso' };
/** Un filtro de texto no puede llevar comodines de la base. */
const literal = (q: string) => q.replace(/[%_\\*,()]/g, ' ').trim().slice(0, 80);

/** Avisos que ya no están abiertos, sin límite de fecha: los resueltos y los pospuestos. Solo lee. Los abiertos están en la otra pestaña. */
export default async function Historial({ supabase, sinDetalle, fijos, q, pagina }: { supabase: Awaited<ReturnType<typeof crearClienteServidor>>; /** Conteo a ciegas: el detalle puede decir un saldo. */ sinDetalle: boolean; fijos: Record<string, string>; q?: string; pagina: number }) {
  const pag = Number.isInteger(pagina) && pagina > 1 ? Math.min(pagina, 10_000) : 1, texto = literal(q ?? ''), desde = (pag - 1) * POR_PAGINA;
  let consulta = supabase.from('alarmas').select('id, titulo, detalle, estado, creada_en, resuelta_en, resuelta_como, pospuesta_hasta, enlace', { count: 'exact' }).in('estado', ['resuelta', 'pospuesta']);
  if (texto) consulta = consulta.ilike('titulo', `%${texto}%`);
  const { data, error, count } = await consulta.order('creada_en', { ascending: false }).order('id').range(desde, desde + POR_PAGINA - 1);
  const filas = (data ?? []) as Fila[], total = count ?? filas.length, ir = (n: number) => conFiltros('/inicio', { ...fijos, q: texto || undefined, pag: n > 1 ? String(n) : undefined });
  return (
    <div className="tra-pagina">
      <header className="tra-cabecera">
        <div><h2>Historial de avisos</h2><p>{error ? 'No se pudo leer' : `${total.toLocaleString('es-BO')} ${total === 1 ? 'aviso' : 'avisos'} que ya no están abiertos, desde el primero`}</p></div>
        <form action="/inicio" role="search">
          {Object.entries(fijos).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
          <input type="search" name="q" defaultValue={texto} placeholder="Buscar en el historial" aria-label="Buscar en el historial" />
          <button className="boton secundario">Buscar</button>
        </form>
      </header>
      {error && <p className="aviso-alerta" role="alert">No se pudo leer el historial. Actualice la página en un momento.</p>}
      {!error && filas.length === 0 && <p className="tra-vacio">{texto ? 'Ningún aviso del historial coincide con la búsqueda.' : 'Todavía no hay avisos cerrados.'}</p>}
      {filas.length > 0 && (
        <section className="tra-tarjeta"><div className="tra-envoltura"><table className="tra-tabla">
          <thead><tr><th>Pendiente</th><th>Se abrió</th><th>Se cerró</th><th>Cómo</th><th>Acción</th></tr></thead>
          <tbody>{filas.map((a) => (
            <tr key={a.id}>
              <td data-t="Pendiente"><strong>{a.titulo}</strong>{a.detalle && !sinDetalle ? <span className="tra-detalle">{a.detalle}</span> : null}</td>
              <td data-t="Se abrió">{fechaHoraBo(a.creada_en)}</td>
              <td data-t="Se cerró">{a.resuelta_en ? fechaHoraBo(a.resuelta_en) : a.pospuesta_hasta ? `Pospuesto hasta el ${fechaHoraBo(a.pospuesta_hasta)}` : 'Pospuesto'}</td>
              <td data-t="Cómo">{a.estado === 'pospuesta' ? 'Sigue pendiente, pospuesto' : COMO[a.resuelta_como ?? ''] ?? 'Marcado como visto'}</td>
              <td data-t="Acción">{a.enlace ? <Link href={a.enlace}>Ver</Link> : '—'}</td>
            </tr>
          ))}</tbody>
        </table></div></section>
      )}
      <p className="tra-pie">
        {total > POR_PAGINA && <>Página {pag} de {Math.ceil(total / POR_PAGINA)}. {pag > 1 && <Link href={ir(pag - 1)}>Más recientes</Link>} {pag * POR_PAGINA < total && <Link href={ir(pag + 1)}>Más antiguos</Link>} </>}
        Las firmas, tareas, facturas y pagos ya cerrados se consultan en sus pantallas. <Link href="/reportes/alarmas">Abrir tiempos de respuesta</Link>
      </p>
    </div>
  );
}
