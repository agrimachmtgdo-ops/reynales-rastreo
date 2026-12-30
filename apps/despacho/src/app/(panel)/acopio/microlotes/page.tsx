import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import { numeroBoleta } from '@/lib/acopio';
import { ESTADOS_MICROLOTE, kg2Texto, ppbTexto } from '@/lib/acopioCalidad';
import { CabeceraAcopio, contextoAcopio, EstadoMicrolote, leerConfiguracionCalidad, SinAcopio, SinCalidad } from '../comun';

export const dynamic = 'force-dynamic';

type Fila = {
  id: string; codigo: string; kg: number; estado: string; aflatoxina_ppb: number | null; requiere_laboratorio: boolean; ubicacion: string | null; creado_en: string;
  clase: { codigo: string } | null; destino: { nombre: string } | null;
  boleta: { id: string; numero: number; fecha: string } | null;
  productor: { id: string; nombre: string; codigo: string } | null;
};

/**
 * Fase 1 · B · Microlotes del acopio con su estado (pendiente de laboratorio, liberado, retenido…). Trazabilidad:
 * cada fila lleva a su boleta y a su productor; con ?productor= se ven los microlotes de un productor.
 */
export default async function PaginaMicrolotes({ searchParams }: { searchParams: Promise<{ estado?: string; q?: string; productor?: string }> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const cabecera = (
    <CabeceraAcopio titulo="Microlotes" seccion="microlotes" permisos={permisos}
      bajada="Cada boleta se divide en microlotes con su calibre y su destino. Con la aflatoxina obligatoria, un microlote no se libera sin resultado de laboratorio." />
  );
  const config = await leerConfiguracionCalidad(supabase);
  if (!config) return <><AvisoLectura /><section className="rp-pagina">{cabecera}<SinCalidad /></section></>;
  const estado = sp.estado && sp.estado in ESTADOS_MICROLOTE ? sp.estado : sp.estado === 'todos' ? 'todos' : 'abiertos';
  const productor = sp.productor && /^[0-9a-f-]{36}$/i.test(sp.productor) ? sp.productor : null;
  const { data, error } = await completas((d, h) => {
    let consulta = supabase.from('microlotes_acopio')
      .select('id, codigo, kg, estado, aflatoxina_ppb, requiere_laboratorio, ubicacion, creado_en, clase:clases_producto(codigo), destino:acopio_destinos(nombre), boleta:boletas_acopio(id, numero, fecha), productor:proveedores(id, nombre, codigo)')
      .order('creado_en', { ascending: false }).order('id').range(d, h);
    if (estado === 'abiertos') consulta = consulta.in('estado', ['pendiente_laboratorio', 'retenido']);
    else if (estado !== 'todos') consulta = consulta.eq('estado', estado);
    return productor ? consulta.eq('proveedor_id', productor) : consulta;
  });
  const q = (sp.q ?? '').trim().toLowerCase();
  const filas = ((data ?? []) as unknown as Fila[]).map((m) => ({ ...m, kg: Number(m.kg), aflatoxina_ppb: m.aflatoxina_ppb == null ? null : Number(m.aflatoxina_ppb) }))
    .filter((m) => !q || m.codigo.toLowerCase().includes(q) || (m.productor?.nombre ?? '').toLowerCase().includes(q)
      || (m.productor?.codigo ?? '').toLowerCase().includes(q) || String(m.boleta?.numero ?? '').includes(q));
  const vivos = filas.filter((m) => m.estado !== 'anulado');
  const kg = (e: string[]) => vivos.filter((m) => e.includes(m.estado)).reduce((a, m) => a + Math.round(m.kg * 100), 0) / 100;
  const nombreProductor = productor ? filas[0]?.productor?.nombre : null;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {error && <div className="mensaje-error" role="alert">No se pudieron leer los microlotes. Vuelva a intentarlo.</div>}
      {productor && <div className="mensaje-ok" role="status">Microlotes de {nombreProductor ?? 'este productor'}. <Link href="/acopio/microlotes?estado=todos">Ver todos</Link></div>}
      <div className="rp-cifras">
        <div><small>Pendientes de laboratorio</small><strong>{vivos.filter((m) => m.estado === 'pendiente_laboratorio').length}</strong><span>{kg2Texto(kg(['pendiente_laboratorio']))}</span></div>
        <div><small>Retenidos</small><strong>{vivos.filter((m) => m.estado === 'retenido').length}</strong><span>{kg2Texto(kg(['retenido']))}</span></div>
        <div><small>Liberados</small><strong className="verde">{vivos.filter((m) => m.estado === 'liberado').length}</strong><span>{kg2Texto(kg(['liberado']))}</span></div>
        <div><small>Aflatoxina</small><strong>{config.aflatoxina_obligatoria ? 'Obligatoria' : 'Opcional'}</strong><span>Acopio → Configuración</span></div>
      </div>
      <form className="rp-filtros" action="/acopio/microlotes">
        {productor && <input type="hidden" name="productor" value={productor} />}
        <div className="rp-filtros-derecha">
          <label className="rp-buscar"><span className="solo-lector">Buscar</span>
            <input name="q" defaultValue={sp.q ?? ''} placeholder="Código, productor o boleta" /></label>
          <label><span className="solo-lector">Estado</span>
            <select name="estado" defaultValue={estado}>
              <option value="abiertos">Pendientes y retenidos</option>
              <option value="todos">Todos</option>
              {Object.entries(ESTADOS_MICROLOTE).map(([c, e]) => <option key={c} value={c}>{e.texto}</option>)}
            </select></label>
          <button className="boton secundario boton-chico">Ver</button>
        </div>
      </form>
      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead><tr><th>Código</th><th>Boleta</th><th>Productor</th><th className="numero">Kg</th><th>Calibre</th><th>Destino</th><th className="numero">Aflatoxina</th><th>Estado</th></tr></thead>
          <tbody>
            {filas.length === 0 && <tr><td colSpan={8}>No hay microlotes con este filtro.</td></tr>}
            {filas.map((m) => (
              <tr key={m.id}>
                <td><Link href={`/acopio/microlotes/${m.id}`}>{m.codigo}</Link></td>
                <td>{m.boleta ? <Link href={`/acopio/${m.boleta.id}`}>{numeroBoleta(m.boleta.numero)}</Link> : '—'}</td>
                <td>{m.productor ? <Link href={`/acopio/microlotes?productor=${m.productor.id}&estado=todos`}>{m.productor.nombre}</Link> : '—'}</td>
                <td className="numero">{kg2Texto(m.kg)}</td>
                <td>{m.clase?.codigo ?? '—'}</td>
                <td>{m.destino?.nombre ?? '—'}</td>
                <td className="numero">{m.aflatoxina_ppb == null ? (m.requiere_laboratorio ? '—' : 'Sin análisis de aflatoxina') : ppbTexto(m.aflatoxina_ppb)}</td>
                <td><EstadoMicrolote estado={m.estado} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
    </>
  );
}
