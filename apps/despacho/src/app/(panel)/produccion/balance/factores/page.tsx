import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo } from '@/lib/fechas';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { resolverFactor } from './acciones';

export const dynamic = 'force-dynamic';

interface FilaFactor {
  id: string; factor: 'kg_h' | 'rendimiento'; fecha: string; silo: string | null; lotes: string | null;
  real: number; en_uso: number; diferencia: number; estado: 'propuesto' | 'aplicado' | 'descartado'; motivo: string | null;
}
interface FilaCorte { id: string; desde: string; hasta: string; factor_actual: number; factor_propuesto: number | null; factor_aprobado: number | null; estado: string }

const nf = (n: number, d = 2) => Number(n).toLocaleString('es-BO', { minimumFractionDigits: d, maximumFractionDigits: d });
const fechaCorta = (f: string) => fechaBo(f);
const ESTADO: Record<FilaFactor['estado'], { texto: string; tono: string }> = {
  propuesto: { texto: 'Por decidir', tono: 'oro' }, aplicado: { texto: 'Aplicado', tono: 'verde' }, descartado: { texto: 'Descartado', tono: '' },
};
const TIPOS = [
  { clave: 'kg_h' as const, titulo: 'Producción de las extrusoras', unidad: 'kg/h', decimales: 0,
    ayuda: 'Harina real del lote (conteo y ajustes) entre las horas de línea con que se estimó.' },
  { clave: 'rendimiento' as const, titulo: 'Rendimiento soya → harina', unidad: '%', decimales: 1,
    ayuda: 'Se calcula al vaciar el silo de soya. Aplique primero el factor de kg/h: este dato depende de la harina estimada.' },
];

/** Línea simple: el valor real de cada cierre (puntos) frente al valor en uso (línea punteada). */
function Grafico({ filas, unidad, decimales }: { filas: FilaFactor[]; unidad: string; decimales: number }) {
  if (filas.length === 0) return <p className="ayuda">Aún no hay cierres de lote con este dato.</p>;
  const W = 640, H = 200, M = { i: 52, d: 12, a: 14, b: 28 };
  const vals = filas.flatMap((f) => [Number(f.real), Number(f.en_uso)]);
  let lo = Math.min(...vals), hi = Math.max(...vals);
  if (hi - lo < 1e-9) { lo -= 1; hi += 1; }
  const pad = (hi - lo) * 0.15; lo -= pad; hi += pad;
  const x = (i: number) => M.i + (filas.length === 1 ? (W - M.i - M.d) / 2 : (i * (W - M.i - M.d)) / (filas.length - 1));
  const y = (v: number) => M.a + ((hi - v) * (H - M.a - M.b)) / (hi - lo);
  const linea = (k: 'real' | 'en_uso') => filas.map((f, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(Number(f[k])).toFixed(1)}`).join(' ');
  return (
    <figure className="hf-grafico">
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={`Evolución del factor en ${unidad}: real frente al valor en uso`}>
        {[lo + pad, (lo + hi) / 2, hi - pad].map((v) => (
          <g key={v}><line x1={M.i} x2={W - M.d} y1={y(v)} y2={y(v)} className="hf-guia" />
            <text x={M.i - 6} y={y(v) + 4} textAnchor="end" className="hf-eje">{nf(v, decimales)}</text></g>
        ))}
        <path d={linea('en_uso')} className="hf-en-uso" />
        <path d={linea('real')} className="hf-real" />
        {filas.map((f, i) => (
          <g key={f.id}>
            <circle cx={x(i)} cy={y(Number(f.real))} r={4} className="hf-punto"><title>{`${fechaCorta(f.fecha)}: real ${nf(f.real, decimales)} ${unidad}, en uso ${nf(f.en_uso, decimales)}`}</title></circle>
            <text x={x(i)} y={H - 8} textAnchor="middle" className="hf-eje">{fechaCorta(f.fecha)}</text>
          </g>
        ))}
      </svg>
      <figcaption><span className="hf-ley hf-ley-real">Real al cierre del lote</span> <span className="hf-ley hf-ley-uso">Valor en uso</span></figcaption>
    </figure>
  );
}

/**
 * Producción → Balance oficial → historial de factores (plan de datos reales aprobado por Ronald, 16-dic).
 * Al cerrar cada lote de silo se calcula la producción real de las extrusoras (kg/h) y, al vaciar la soya, el
 * rendimiento soya → harina. Cada valor queda con fecha, lote y diferencia frente al valor en uso; se aplica solo si
 * producción o el administrador lo aprueban.
 */
export default async function PaginaFactores({ searchParams }: { searchParams: Promise<{ linea?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: lin }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).eq('registro_produccion', 'estimado').order('orden'),
  ]);
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  const lineas = (lin ?? []) as { id: string; nombre: string }[];
  const linea = lineas.find((l) => l.id === sp.linea) ?? lineas[0];
  const [{ data: hf, error }, { data: cq }] = linea ? await Promise.all([
    supabase.from('historial_factores').select('id, factor, fecha, silo, lotes, real, en_uso, diferencia, estado, motivo')
      .eq('linea_id', linea.id).order('fecha').order('creado_en'),
    supabase.from('cortes_quincena').select('id, desde, hasta, factor_actual, factor_propuesto, factor_aprobado, estado')
      .eq('linea_id', linea.id).order('desde', { ascending: false }).limit(12),
  ]) : [{ data: [], error: null }, { data: [] }];
  const filas = (hf ?? []) as FilaFactor[];
  const cortes = (cq ?? []) as FilaCorte[];
  const decide = permisos.apruebaTurnos;

  return (
    <>
    <AvisoLectura />
    <div className="hf-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href={`/produccion/balance${linea ? `?linea=${linea.id}` : ''}`}>Balance oficial</Link> › <span>Historial de factores</span></p>
          <h1>Historial de factores{linea ? <> · {linea.nombre}</> : null}</h1>
          <p className="rp-bajada">Cada cierre de lote calcula el valor real. El valor en uso solo cambia cuando producción lo aplica.</p>
        </div>
        {lineas.length > 1 && (
          <form className="rp-acciones" action="/produccion/balance/factores">
            <label><span className="solo-lector">Línea</span>
              <select name="linea" defaultValue={linea?.id}>{lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select>
            </label>
            <button className="boton secundario boton-chico">Ver</button>
          </form>
        )}
      </div>
      {error ? <div role="alert" className="mensaje-error">No se pudo leer el historial: esta función todavía no está habilitada. Avise al administrador del sistema.</div> : null}
      {TIPOS.map((t) => {
        const propias = filas.filter((f) => f.factor === t.clave);
        return (
          <section key={t.clave} className="tarjeta hf-seccion">
            <h2>{t.titulo} <small>({t.unidad})</small></h2>
            <p className="ayuda">{t.ayuda}</p>
            <Grafico filas={propias} unidad={t.unidad} decimales={t.decimales} />
            {propias.length > 0 && (
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                <thead><tr><th>Fecha</th><th>Silo y lote</th><th className="num">Real</th><th className="num">En uso</th><th className="num">Diferencia</th><th>Estado</th></tr></thead>
                <tbody>
                  {[...propias].reverse().map((f) => (
                    <tr key={f.id}>
                      <td data-etiqueta="Fecha">{fechaCorta(f.fecha)}</td>
                      <td data-etiqueta="Silo y lote">{f.silo ?? '—'}{f.lotes ? <small> · {f.lotes}</small> : null}</td>
                      <td data-etiqueta="Real" className="num"><strong>{nf(f.real, t.decimales)}</strong></td>
                      <td data-etiqueta="En uso" className="num">{nf(f.en_uso, t.decimales)}</td>
                      <td data-etiqueta="Diferencia" className={`num ${Number(f.diferencia) < 0 ? 'rojo' : 'verde'}`}>{Number(f.diferencia) > 0 ? '+' : ''}{nf(f.diferencia, t.decimales)}</td>
                      <td data-etiqueta="Estado">
                        <span className={`rp-pildora ${ESTADO[f.estado].tono}`}>{ESTADO[f.estado].texto}</span>
                        {f.motivo ? <small> {f.motivo}</small> : null}
                        {decide && f.estado === 'propuesto' && (
                          <div className="hf-decidir">
                            <FormularioAccion accion={resolverFactor.bind(null, f.id, true)} boton={`Aplicar ${nf(f.real, t.decimales)}`}
                              confirmar={`¿Aplicar ${nf(f.real, t.decimales)} ${t.unidad}? Rige para los turnos que se cierren desde ahora.`}>{null}</FormularioAccion>
                            <details><summary>Descartar</summary>
                              <FormularioAccion accion={resolverFactor.bind(null, f.id, false)} boton="Descartar" claseBoton="boton secundario">
                                <label>Motivo<input name="motivo" required minLength={5} maxLength={300} /></label>
                              </FormularioAccion>
                            </details>
                          </div>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table></div>
            )}
          </section>
        );
      })}
      {cortes.length > 0 && (
        <section className="tarjeta hf-seccion">
          <h2>Factor de capacidad en los cortes quincenales</h2>
          <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
            <thead><tr><th>Quincena</th><th className="num">En uso</th><th className="num">Propuesto</th><th className="num">Aprobado</th></tr></thead>
            <tbody>{cortes.map((c) => (
              <tr key={c.id}>
                <td data-etiqueta="Quincena"><Link href={`/produccion/balance/corte?linea=${linea!.id}&fecha=${c.hasta}`}>{fechaCorta(c.desde)} a {fechaCorta(c.hasta)}</Link></td>
                <td data-etiqueta="En uso" className="num">{nf(c.factor_actual)}</td>
                <td data-etiqueta="Propuesto" className="num">{c.factor_propuesto != null ? nf(c.factor_propuesto) : '—'}</td>
                <td data-etiqueta="Aprobado" className="num">{c.factor_aprobado != null ? nf(c.factor_aprobado) : c.estado === 'aprobado' ? '—' : 'Por aprobar'}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
    </div>
    </>
  );
}
