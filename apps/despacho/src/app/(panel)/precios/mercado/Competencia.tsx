import { detalleError } from '@/lib/errores';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { nombreEmpresa } from '@/lib/compradores';
import { clasificarMarca } from './acciones';

/** Fila de mercado_participacion (una por grupo y exportador). */
type FilaParticipacion = {
  grupo: string; grupo_nombre: string | null; exportador: string; tipo: string; propia: boolean;
  toneladas: number; participacion: number | null; fob_t: number | null; toneladas_fob: number;
  total_grupo: number; fob_grupo: number | null; puesto: number;
};
type MarcaPorClasificar = { marca: string; marca_norm: string; subpartidas: string[]; toneladas: number; declaraciones: number; ultima: string };

const MESES = ['Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio', 'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre'];
const t = (x: number | null | undefined) => (x == null ? '—' : Math.round(x).toLocaleString('es-BO'));
const pct = (x: number | null | undefined) => (x == null ? '—' : `${x.toLocaleString('es-BO', { maximumFractionDigits: x < 10 ? 1 : 0 })} %`);
const ddmm = (f: string | null | undefined) => (f ? `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}` : '—');
const num = (x: unknown) => (x == null ? null : Number(x));

/** Lunes de la semana de una fecha «AAAA-MM-DD», menos n semanas. */
function lunesMenos(fecha: string, semanas: number): string {
  const d = new Date(`${fecha}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7) - 7 * semanas);
  return d.toISOString().slice(0, 10);
}

/** «2026-10» → «Octubre (desde el 5)» si el periodo empieza o termina dentro del mes. */
function nombreMes(grupo: string, desde: string, hasta: string): string {
  const a = Number(grupo.slice(0, 4));
  const m = Number(grupo.slice(5, 7));
  const base = MESES[m - 1] ?? grupo;
  const ultimoDia = new Date(Date.UTC(a, m, 0)).getUTCDate();
  const empieza = desde.slice(0, 7) === grupo && Number(desde.slice(8, 10)) > 1 ? Number(desde.slice(8, 10)) : null;
  const termina = hasta.slice(0, 7) === grupo && Number(hasta.slice(8, 10)) < ultimoDia ? Number(hasta.slice(8, 10)) : null;
  if (empieza && termina) return `${base} (${empieza} al ${termina})`;
  if (empieza) return `${base} (desde el ${empieza})`;
  if (termina) return `${base} (1 al ${termina})`;
  return base;
}

const leerFilas = (data: unknown): FilaParticipacion[] => ((Array.isArray(data) ? data : []) as Record<string, unknown>[]).map((r) => ({
  grupo: String(r.grupo), grupo_nombre: (r.grupo_nombre as string | null) ?? null, exportador: String(r.exportador), tipo: String(r.tipo),
  propia: !!r.propia, toneladas: Number(r.toneladas ?? 0), participacion: num(r.participacion), fob_t: num(r.fob_t),
  toneladas_fob: Number(r.toneladas_fob ?? 0), total_grupo: Number(r.total_grupo ?? 0), fob_grupo: num(r.fob_grupo), puesto: Number(r.puesto ?? 0),
}));

const TIPOS: Record<string, string> = { exportador: 'Exportador', propia: 'Propia', marca_producto: 'Marca de producto', por_confirmar: 'Por confirmar' };

/**
 * Precios → Mercado · Competencia (Etapa 1): participación de cada exportador boliviano por mes y por comprador,
 * con las marcas ya unidas según la tabla de equivalencias, y la lista de marcas por clasificar.
 * Se carga aparte (Suspense) para no frenar el resto de la página.
 */
export default async function Competencia({ subpartida, nombreProducto, hasta, nombresSubpartidas, edita }: {
  subpartida: string;
  nombreProducto: string;
  /** Última fecha leída de la SUNAT. */
  hasta: string;
  nombresSubpartidas: Record<string, string>;
  /** Administración y gerencia: pueden clasificar marcas. */
  edita: boolean;
}) {
  const desde = lunesMenos(hasta, 8); // 9 semanas completas, igual que Compradores
  const supabase = await crearClienteServidor();
  const [mes, comprador, porClasificar] = await Promise.all([
    supabase.rpc('mercado_participacion', { p_subpartida: subpartida, p_desde: desde, p_hasta: hasta, p_agrupar: 'mes' }),
    supabase.rpc('mercado_participacion', { p_subpartida: subpartida, p_desde: desde, p_hasta: hasta, p_agrupar: 'comprador' }),
    supabase.rpc('mercado_marcas_por_clasificar', { p_desde: desde, p_hasta: hasta }),
  ]);
  const error = mes.error ?? comprador.error;
  if (error) {
    const falta = error.message.includes('Could not find') || error.message.includes('does not exist');
    return (
      <section className="tarjeta mer-tarjeta" id="competencia">
        <h2>Competencia</h2>
        <div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer la competencia: ${detalleError(error)}`}</div>
      </section>
    );
  }
  const filasMes = leerFilas(mes.data);
  const filasComprador = leerFilas(comprador.data);
  const marcasNuevas = ((porClasificar.data ?? []) as MarcaPorClasificar[]);

  // Columnas de la tabla por mes: los 4 exportadores con más toneladas en el periodo + el nuestro + «Otros».
  const totalPorExportador = new Map<string, number>();
  for (const f of filasMes) totalPorExportador.set(f.exportador, (totalPorExportador.get(f.exportador) ?? 0) + f.toneladas);
  const propio = filasMes.find((f) => f.propia)?.exportador ?? null;
  const principales = [...totalPorExportador.entries()]
    .filter(([e]) => e !== propio && e !== 'Sin marca')
    .sort((a, b) => b[1] - a[1]).slice(0, 4).map(([e]) => e);
  const columnas = propio ? [...principales, propio] : principales;
  const meses = [...new Set(filasMes.map((f) => f.grupo))].sort();
  const totalPeriodo = [...totalPorExportador.values()].reduce((a, b) => a + b, 0);

  // Por comprador: importadores con más toneladas; cada uno con sus exportadores.
  const compradores = [...new Set(filasComprador.map((f) => f.grupo))]
    .map((g) => {
      const filas = filasComprador.filter((f) => f.grupo === g);
      return { ruc: g, nombre: filas[0]?.grupo_nombre ?? g, total: filas[0]?.total_grupo ?? 0, filas, propia: filas.find((f) => f.propia) ?? null };
    })
    .sort((a, b) => b.total - a.total);
  const COMPRADORES_VISIBLES = 10;
  const filaComprador = (c: (typeof compradores)[number]) => (
    <tr key={c.ruc} className={c.propia ? 'mer-fila-propia' : undefined}>
      <th scope="row"><a href={`/comercial/compradores/${c.ruc}?sub=${subpartida}`}>{nombreEmpresa(c.nombre)}</a></th>
      <td>{t(c.total)}</td>
      <td className="mer-competidores">
        {c.filas.map((f) => (
          <span key={f.exportador} className={f.propia ? 'mer-chip mer-chip-nosotros' : 'mer-chip mer-chip-gris'}
            title={f.fob_t != null ? `FOB frontera ${t(f.fob_t)} USD/t` : 'Sin FOB comparable con frontera'}>
            {f.exportador} {pct(f.participacion)}{f.fob_t != null ? ` · ${t(f.fob_t)}` : ' · *'}
          </span>
        ))}
      </td>
      <td>{c.propia ? pct(c.propia.participacion) : '—'}</td>
    </tr>
  );

  return (
    <section className="tarjeta mer-tarjeta" id="competencia" aria-labelledby="titulo-competencia">
      <h2 id="titulo-competencia">Competencia</h2>
      <p className="ayuda">
        {nombreProducto}, aduana de Desaguadero, del {ddmm(desde)} al {ddmm(hasta)}. Las marcas de la SUNAT se unen por exportador según la
        tabla de equivalencias. Toneladas por peso neto de cada serie; FOB por tonelada puesto en frontera, solo de las declaraciones
        comparables (* = entregado lejos de la frontera, sin FOB comparable).
      </p>

      {meses.length === 0 ? <p className="vacio-pedidos">Sin importaciones de este producto en el periodo.</p> : (
        <>
          <h3>Por mes</h3>
          <div className="tabla-desplazable">
            <table className="mer-tabla">
              <thead>
                <tr>
                  <th>Mes</th><th>Total</th>
                  {columnas.map((c) => <th key={c}>{c}</th>)}
                  <th>Otros</th>
                  <th title="FOB promedio del mercado puesto en frontera / FOB de nuestra marca">FOB prom.{propio ? ` / ${propio}` : ''}</th>
                </tr>
              </thead>
              <tbody>
                {meses.map((g) => {
                  const filas = filasMes.filter((f) => f.grupo === g);
                  const enColumnas = filas.filter((f) => columnas.includes(f.exportador));
                  const otros = filas.filter((f) => !columnas.includes(f.exportador)).reduce((a, f) => a + (f.participacion ?? 0), 0);
                  const nuestro = propio ? filas.find((f) => f.exportador === propio) : null;
                  return (
                    <tr key={g}>
                      <th scope="row">{nombreMes(g, desde, hasta)}</th>
                      <td>{t(filas[0]?.total_grupo)} t</td>
                      {columnas.map((c) => {
                        const f = enColumnas.find((x) => x.exportador === c);
                        return <td key={c} className={c === propio ? 'mer-precio' : undefined}>{f ? pct(f.participacion) : '—'}</td>;
                      })}
                      <td className="mer-gris">{pct(Math.round(otros * 10) / 10)}</td>
                      <td>{t(filas[0]?.fob_grupo)}{propio ? ` / ${nuestro?.fob_t != null ? t(nuestro.fob_t) : '—'}` : ''}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>

          <h3>Exportadores en el periodo</h3>
          <div className="tabla-desplazable">
            <table className="mer-tabla">
              <thead><tr><th>Exportador</th><th>Toneladas</th><th>Participación</th></tr></thead>
              <tbody>
                {[...totalPorExportador.entries()].sort((a, b) => b[1] - a[1]).map(([e, ton], i) => (
                  <tr key={e} className={e === propio ? 'mer-fila-propia' : undefined}>
                    <th scope="row">{i + 1}. {e}{e === propio && <span className="mer-chip mer-chip-nosotros">Nosotros</span>}</th>
                    <td>{t(ton)}</td>
                    <td>{pct(totalPeriodo > 0 ? Math.round((ton / totalPeriodo) * 1000) / 10 : null)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          <h3>Por comprador</h3>
          <p className="ayuda">Cuánto le compra cada importador a cada exportador (participación y FOB frontera en USD/t).</p>
          <div className="tabla-desplazable">
            <table className="mer-tabla">
              <thead><tr><th>Importador</th><th>Toneladas</th><th>Exportadores</th><th>{propio ?? 'Nuestra'} parte</th></tr></thead>
              <tbody>{compradores.slice(0, COMPRADORES_VISIBLES).map(filaComprador)}</tbody>
            </table>
          </div>
          {compradores.length > COMPRADORES_VISIBLES && (
            <details className="mer-ver-mas">
              <summary>Ver {compradores.length - COMPRADORES_VISIBLES} importadores más</summary>
              <div className="tabla-desplazable">
                <table className="mer-tabla"><tbody>{compradores.slice(COMPRADORES_VISIBLES).map(filaComprador)}</tbody></table>
              </div>
            </details>
          )}
        </>
      )}

      <h3>Marcas por clasificar</h3>
      {porClasificar.error ? <p className="mensaje-error">No se pudo leer la lista: {detalleError(porClasificar.error)}</p>
        : marcasNuevas.length === 0 ? <p className="ayuda">Todas las marcas de origen Bolivia de las últimas 9 semanas están en la tabla de equivalencias.</p> : (
          <>
            <p className="ayuda">Marcas de origen Bolivia (todos los productos vigilados) que no están en la tabla. Mientras tanto se muestran tal cual.{edita ? '' : ' Las clasifica gerencia.'}</p>
            <ul className="mer-por-clasificar">
              {marcasNuevas.map((m) => (
                <li key={m.marca_norm}>
                  <div>
                    <strong>{m.marca}</strong>
                    <span className="mer-gris"> · {(m.subpartidas ?? []).map((s) => nombresSubpartidas[s] ?? s).join(', ')} · {t(Number(m.toneladas))} t · {m.declaraciones} decl. · última {ddmm(m.ultima)}</span>
                  </div>
                  {edita && (
                    <FormularioAccion accion={clasificarMarca.bind(null, m.marca)} boton="Guardar" clase="mer-form-clasificar">
                      <label>Exportador
                        <input name="exportador" required maxLength={80} defaultValue={nombreEmpresa(m.marca)} />
                      </label>
                      <label>Tipo
                        <select name="tipo" defaultValue="exportador">
                          {Object.entries(TIPOS).map(([v, n]) => <option key={v} value={v}>{n}</option>)}
                        </select>
                      </label>
                    </FormularioAccion>
                  )}
                </li>
              ))}
            </ul>
          </>
        )}
    </section>
  );
}
