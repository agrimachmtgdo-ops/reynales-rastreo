import { formatoHora } from '@/lib/tipos';
import {
  claseRojoFenol, minutosSinPrueba, nombreRojoFenol, textoLimite, textoValor, type Parametro,
} from '@/lib/calidad';
import type { cargarCalidad, AnalisisLote } from '@/lib/calidadServidor';
import { nombreEstadoLote } from '@/lib/lotesProducidos';
import FormularioAccion from './FormularioAccion';
import FormularioRojoFenol from './FormularioRojoFenol';
import FormularioAnalisis from './FormularioAnalisis';
import { Req } from './Obligatorio';
import { decidirLote, registrarAnalisis, registrarRojoFenol } from '@/app/(panel)/lotes/acciones';

type Calidad = Awaited<ReturnType<typeof cargarCalidad>>;

const esPdf = (ruta: string) => /\.pdf$/i.test(ruta);

function Archivos({ rutas, enlaces, texto }: { rutas: string[]; enlaces: Map<string, string>; texto: string }) {
  if (!rutas.length) return null;
  return (
    <ul className="miniaturas">
      {rutas.map((r, i) => {
        const url = enlaces.get(r);
        return (
          <li key={r}>
            {!url ? <span className="miniatura-pdf">Sin enlace</span>
              : esPdf(r) ? <a href={url} target="_blank" rel="noreferrer" className="miniatura-pdf">PDF {i + 1}</a>
              : <a href={url} target="_blank" rel="noreferrer"><img src={url} alt={`${texto} ${i + 1}`} loading="lazy" /></a>}
          </li>
        );
      })}
    </ul>
  );
}

function TablaValores({ a, parametros }: { a: AnalisisLote; parametros: Parametro[] }) {
  const usados = parametros.filter((p) => p.momento === a.tipo && Object.prototype.hasOwnProperty.call(a.valores, p.nombre));
  const extra = Object.keys(a.valores).filter((n) => !usados.some((p) => p.nombre === n));
  return (
    <table className="tabla-valores">
      <thead><tr><th>Parámetro</th><th className="num">Valor</th><th>Límite</th></tr></thead>
      <tbody>
        {usados.map((p) => {
          const fuera = a.fuera_limite.includes(p.nombre);
          return (
            <tr key={p.id} className={fuera ? 'fuera' : undefined}>
              <td>{p.nombre}</td>
              <td className="num">{textoValor(p, a.valores[p.nombre])}{fuera && <strong> · fuera</strong>}</td>
              <td>{textoLimite(p)}</td>
            </tr>
          );
        })}
        {extra.map((n) => (
          <tr key={n}><td>{n}</td><td className="num">{String(a.valores[n])}</td><td>Ya no está en la plantilla</td></tr>
        ))}
      </tbody>
    </table>
  );
}

function ListaAnalisis({ lista, parametros, enlaces }: { lista: AnalisisLote[]; parametros: Parametro[]; enlaces: Map<string, string> }) {
  if (!lista.length) return <p className="detalle">Todavía no hay registros.</p>;
  return (
    <ul className="lista-calidad">
      {lista.map((a) => (
        <li key={a.id}>
          <div className="fila-calidad">
            <span className={`etiqueta-estado ${a.fuera_limite.length ? 'pendiente' : 'ok'}`}>
              {a.fuera_limite.length ? `${a.fuera_limite.length} fuera de límite` : 'Dentro de límite'}
            </span>
            <span className="detalle">
              {formatoHora(a.creado_en)} · {a.usuario?.nombre ?? '—'}
              {a.laboratorio && <> · {a.laboratorio}</>}{a.numero_informe && <> · informe {a.numero_informe}</>}
            </span>
          </div>
          <TablaValores a={a} parametros={parametros} />
          <Archivos rutas={a.archivos} enlaces={enlaces} texto={a.tipo === 'laboratorio' ? 'Certificado' : 'Foto de la muestra'} />
          {a.nota && <p className="detalle">{a.nota}</p>}
        </li>
      ))}
    </ul>
  );
}

type Requisito = Calidad['requisitos'][number];

/** Ancla de la sección donde se completa cada requisito. */
function anclaRequisito(texto: string): string | null {
  if (/rojo fenol|crudo/i.test(texto)) return '#rojo-fenol';
  if (/laboratorio|certificado/i.test(texto)) return '#certificado';
  if (/planta|f[ií]sico/i.test(texto)) return '#control-fisico';
  return null;
}

/** Veredicto de «¿Se puede cargar?»: tono y texto. */
function veredicto(estado: string, requisitos: Requisito[]): { tono: 'ok' | 'aviso' | 'malo'; texto: string } {
  const faltan = requisitos.filter((r) => !r.cumple && !r.exige_motivo).length;
  const conMotivo = requisitos.some((r) => !r.cumple && r.exige_motivo);
  if (estado === 'liberado') return { tono: 'ok', texto: 'Sí. El lote está liberado y se puede cargar.' };
  if (estado === 'retenido') return { tono: 'malo', texto: 'No. El lote está retenido.' };
  if (faltan > 0) return { tono: 'aviso', texto: `Todavía no. ${faltan === 1 ? 'Falta 1 requisito' : `Faltan ${faltan} requisitos`} para liberar el lote.` };
  if (conMotivo) return { tono: 'aviso', texto: 'Se puede liberar escribiendo el motivo.' };
  return { tono: 'ok', texto: 'Listo para liberar.' };
}

/** Tarjeta «Calidad» del resumen del lote: requisitos cumplidos y lo que falta. */
export function ResumenCalidad({ estado, requisitos }: { estado: string; requisitos: Requisito[] }) {
  const total = requisitos.length;
  const listos = requisitos.filter((r) => r.cumple).length;
  const pendientes = requisitos.filter((r) => !r.cumple);
  const pct = total > 0 ? Math.round((listos / total) * 100) : 0;
  const tono = estado === 'retenido' ? 'rojo' : estado === 'liberado' || pendientes.length === 0 ? 'verde' : 'dorado';
  return (
    <div className={`tarjeta-resumen-lote borde-${tono}`}>
      <span className="etiqueta-tarjeta-lote">Calidad</span>
      <strong>{estado === 'liberado' ? 'Liberado' : estado === 'retenido' ? 'Retenido' : total ? `${listos} de ${total} listos` : 'Sin requisitos'}</strong>
      {total > 0 && <span className={`barra-lote${tono === 'dorado' ? ' barra-ambar' : tono === 'rojo' ? ' barra-roja' : ''}`} aria-hidden="true"><span style={{ width: `${pct}%` }} /></span>}
      <span className={`nota-tarjeta-lote${pendientes.length && estado !== 'liberado' ? ' nota-aviso' : ''}`}>
        {estado === 'liberado' ? 'Se puede cargar'
          : pendientes.length ? `Falta: ${pendientes.map((r) => r.requisito.charAt(0).toLowerCase() + r.requisito.slice(1)).join('; ')}`
          : 'Todos los requisitos cumplidos'}
      </span>
    </div>
  );
}

/**
 * Calidad del lote (Fase B2): rojo fenol (Harina Integral), control físico en planta (soya),
 * certificado del laboratorio, decisión liberar/retener e historial de estados.
 * Columna principal: controles y lo que llegue en children (movimientos). Columna lateral: decisión e historial.
 */
export default function CalidadLote({
  loteId, estado, registradoEn, controlRojoFenol, intervaloMin, controlFisico, calidad, puedeRegistrar, hoy, children,
}: {
  loteId: string;
  estado: string;
  registradoEn: string;
  controlRojoFenol: boolean;
  intervaloMin: number;
  controlFisico: boolean;
  calidad: Calidad;
  puedeRegistrar: boolean;
  hoy: string;
  children?: React.ReactNode;
}) {
  const { parametros, pruebas, analisis, cambios, requisitos, enlaces } = calidad;
  const activos = parametros.filter((p) => p.activo);
  const planta = activos.filter((p) => p.momento === 'planta');
  const laboratorio = activos.filter((p) => p.momento === 'laboratorio');
  const minutos = minutosSinPrueba(pruebas[0]?.creado_en ?? null, registradoEn);
  const atrasada = controlRojoFenol && estado === 'en_produccion' && minutos > intervaloMin;
  const faltan = requisitos.filter((r) => !r.cumple && !r.exige_motivo);
  const pideMotivo = requisitos.some((r) => !r.cumple && r.exige_motivo);
  const puedeLiberar = estado !== 'liberado' && faltan.length === 0;
  const ver = veredicto(estado, requisitos);
  const certificados = analisis.filter((a) => a.tipo === 'laboratorio');
  const controles = analisis.filter((a) => a.tipo === 'planta');
  const ultimoCert = certificados[0];
  const ultimoControl = controles[0];
  const ultimaPrueba = pruebas[0];
  const tonoRojo = !ultimaPrueba || atrasada ? 'dorado' : ultimaPrueba.resultado === 'crudo' ? 'rojo' : ultimaPrueba.resultado === 'revisar' ? 'dorado' : 'verde';

  return (
    <div className="cuerpo-lote">
      <div className="columna-lote">
        {controlRojoFenol && (
          <section id="rojo-fenol" className={`seccion-calidad seccion-lote borde-${atrasada ? 'rojo' : tonoRojo}`} aria-label="Rojo fenol">
            <div className="cabeza-seccion-lote">
              <div>
                <h3>Rojo fenol (ureasa)</h3>
                <p className="detalle">Se pide una prueba cada {intervaloMin} min mientras el lote está en producción.</p>
              </div>
              {atrasada ? <span className="etiqueta-estado pendiente">Atrasada</span>
                : ultimaPrueba ? <span className={`etiqueta-estado ${claseRojoFenol(ultimaPrueba.resultado)}`}>Última: {nombreRojoFenol(ultimaPrueba.resultado)}</span>
                : <span className="etiqueta-estado alerta">Sin pruebas</span>}
            </div>
            {atrasada && (
              <p className="aviso-fuera" role="alert">
                Van {Math.floor(minutos / 60)} h {minutos % 60} min sin prueba (se pide cada {intervaloMin} min).
              </p>
            )}
            {puedeRegistrar && estado !== 'liberado' && (
              <details className="registro-calidad" open={pruebas.length === 0 || atrasada}>
                <summary>Registrar prueba</summary>
                <FormularioRojoFenol loteId={loteId} registrar={registrarRojoFenol} />
              </details>
            )}
            {pruebas.length === 0 ? (!puedeRegistrar || estado === 'liberado') && <p className="detalle">Todavía no hay pruebas.</p> : (
              <ul className="lista-calidad">
                {pruebas.map((p) => (
                  <li key={p.id}>
                    <div className="fila-calidad">
                      <span className={`etiqueta-estado ${claseRojoFenol(p.resultado)}`}>{nombreRojoFenol(p.resultado)}</span>
                      <span className="detalle">{formatoHora(p.creado_en)} · {p.usuario?.nombre ?? '—'}</span>
                    </div>
                    <Archivos rutas={p.fotos} enlaces={enlaces} texto="Placa" />
                    {p.nota && <p className="detalle">{p.nota}</p>}
                  </li>
                ))}
              </ul>
            )}
          </section>
        )}

        {controlFisico && (
          <section id="control-fisico" className={`seccion-calidad seccion-lote borde-${!ultimoControl ? 'dorado' : ultimoControl.fuera_limite.length ? 'rojo' : 'verde'}`} aria-label="Control en planta">
            <div className="cabeza-seccion-lote">
              <h3>Control físico en planta</h3>
              {!ultimoControl ? <span className="etiqueta-estado alerta">Pendiente</span>
                : <span className={`etiqueta-estado ${ultimoControl.fuera_limite.length ? 'pendiente' : 'ok'}`}>{ultimoControl.fuera_limite.length ? `${ultimoControl.fuera_limite.length} fuera de límite` : 'Dentro de límite'}</span>}
            </div>
            {planta.length === 0 && <p className="detalle">El producto no tiene parámetros de planta. Agréguelos en Plantillas de análisis.</p>}
            {controles.length > 0 && <ListaAnalisis lista={controles} parametros={parametros} enlaces={enlaces} />}
            {puedeRegistrar && planta.length > 0 && estado !== 'liberado' && (
              <details className="registro-calidad" open={controles.length === 0}>
                <summary>{controles.length ? 'Registrar otro control' : 'Registrar control'}</summary>
                <FormularioAnalisis loteId={loteId} tipo="planta" parametros={planta} hoy={hoy} registrar={registrarAnalisis} />
              </details>
            )}
            {controles.length === 0 && (!puedeRegistrar || estado === 'liberado') && <p className="detalle">Todavía no hay registros.</p>}
          </section>
        )}

        <section id="certificado" className={`seccion-calidad seccion-lote borde-${!ultimoCert ? 'dorado' : ultimoCert.fuera_limite.length ? 'rojo' : 'verde'}`} aria-label="Laboratorio">
          <div className="cabeza-seccion-lote">
            <h3>Certificado del laboratorio</h3>
            {!ultimoCert ? <span className="etiqueta-estado alerta">Pendiente</span>
              : <span className={`etiqueta-estado ${ultimoCert.fuera_limite.length ? 'pendiente' : 'ok'}`}>{ultimoCert.fuera_limite.length ? `${ultimoCert.fuera_limite.length} fuera de límite` : 'Dentro de límite'}</span>}
          </div>
          {certificados.length > 0 && <ListaAnalisis lista={certificados} parametros={parametros} enlaces={enlaces} />}
          {puedeRegistrar && (
            <details className="registro-calidad" open={certificados.length === 0 && estado !== 'liberado'}>
              <summary>{certificados.length ? 'Subir otro certificado' : 'Subir certificado'}</summary>
              <FormularioAnalisis loteId={loteId} tipo="laboratorio" parametros={laboratorio} hoy={hoy} registrar={registrarAnalisis} />
            </details>
          )}
          {certificados.length === 0 && !puedeRegistrar && <p className="detalle">Todavía no hay certificado.</p>}
        </section>

        {children}
      </div>

      <aside className="lateral-lote">
        <section className="seccion-calidad decision-lote" aria-label="Liberar o retener">
          <h3>¿Se puede cargar?</h3>
          <p className={`veredicto-lote ${ver.tono}`} role="status">
            <span aria-hidden="true">{ver.tono === 'ok' ? '✓' : '!'}</span>{ver.texto}
          </p>
          <ul className="requisitos-liberar">
            {requisitos.map((r) => {
              const orden = r.cumple ? 0 : requisitos.filter((x) => !x.cumple).indexOf(r) + 1;
              const ancla = !r.cumple ? anclaRequisito(r.requisito) : null;
              return (
                <li key={r.requisito} className={r.cumple ? 'cumple' : r.exige_motivo ? 'aviso' : 'falta'}>
                  <span aria-hidden="true">{r.cumple ? '✓' : r.exige_motivo ? '!' : orden}</span>
                  <div className="texto-requisito">
                    {r.requisito}
                    {!r.cumple && r.exige_motivo && <small>Se puede liberar escribiendo el motivo</small>}
                  </div>
                  {ancla && puedeRegistrar && estado !== 'liberado' && <a href={ancla} className="ir-requisito">Registrar ›</a>}
                </li>
              );
            })}
          </ul>
          {puedeRegistrar && (
            <div className="botones-decision no-imprimir">
              {estado !== 'liberado' && (puedeLiberar ? (
                <details className="agregar decision-liberar">
                  <summary>Liberar lote</summary>
                  <FormularioAccion accion={decidirLote.bind(null, loteId, 'liberar')} boton="Liberar" cancelar clase="form-ajuste">
                    <label>Motivo {pideMotivo && <Req />}
                      <input name="motivo" maxLength={300} required={pideMotivo} minLength={pideMotivo ? 5 : undefined}
                        placeholder={pideMotivo ? 'Ej. Cliente acepta humedad 13,4 % (correo del 02/12)' : 'Opcional'} />
                    </label>
                  </FormularioAccion>
                </details>
              ) : (
                <>
                  <button type="button" className="boton boton-ancho" disabled>Liberar lote</button>
                  <p className="detalle">Se habilita cuando se cumplan {requisitos.length === 1 ? 'el requisito' : `los ${requisitos.length} requisitos`}.</p>
                </>
              ))}
              {estado !== 'retenido' && (
                <details className="agregar decision-retener">
                  <summary>Retener lote</summary>
                  <FormularioAccion accion={decidirLote.bind(null, loteId, 'retener')} boton="Retener" claseBoton="boton peligro" cancelar clase="form-ajuste">
                    <label>Motivo <Req />
                      <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Sacos con humedad visible" />
                    </label>
                  </FormularioAccion>
                </details>
              )}
            </div>
          )}
        </section>

        {cambios.length > 0 && (
          <section className="seccion-calidad" aria-label="Historial de estados">
            <h3>Historial de estados</h3>
            <ul className="historial-lote">
              {cambios.map((c, i) => (
                <li key={c.id} className={i === 0 ? 'reciente' : undefined}>
                  <strong>{nombreEstadoLote(c.estado_anterior)} → {nombreEstadoLote(c.estado_nuevo)}</strong>
                  <span className="detalle">{formatoHora(c.creado_en)} · {c.automatico ? 'Automático' : c.usuario?.nombre ?? '—'}</span>
                  {c.motivo && <span className="motivo-historial">{c.motivo}</span>}
                </li>
              ))}
            </ul>
          </section>
        )}
      </aside>
    </div>
  );
}
