import { formatoHora } from '@/lib/tipos';
import {
  claseRojoFenol, minutosSinPrueba, nombreRojoFenol, textoLimite, textoValor, type Parametro,
} from '@/lib/calidad';
import type { cargarCalidad, AnalisisLote } from '@/lib/calidadServidor';
import Link from 'next/link';
import { textoRequisito } from '@/lib/calidadOperativa';
import { textoPropio } from '@/lib/calidadSalidas';
import { claseEstadoLote, nombreEstadoLote } from '@/lib/lotesProducidos';
import FormularioAccion from './FormularioAccion';
import FormularioRojoFenol from './FormularioRojoFenol';
import FormularioAnalisis from './FormularioAnalisis';
import { Req } from './Obligatorio';
import { decidirLote, reclasificarLote, registrarAnalisis, registrarRojoFenol } from '@/app/(panel)/lotes/acciones';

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

/** Los valores se guardan con el id del parámetro; los registros antiguos pueden traer el nombre. */
function valorDe(a: AnalisisLote, p: Parametro): unknown {
  if (Object.prototype.hasOwnProperty.call(a.valores, p.id)) return a.valores[p.id];
  if (Object.prototype.hasOwnProperty.call(a.valores, p.nombre)) return a.valores[p.nombre];
  return undefined;
}

const NOMBRE_ETAPA: Record<string, string> = { inicio: 'Inicio', medio: 'Medio', final: 'Final' };
const ETAPAS = ['inicio', 'medio', 'final'] as const;

function TablaValores({ a, parametros }: { a: AnalisisLote; parametros: Parametro[] }) {
  const usados = parametros.filter((p) => p.momento === a.tipo && valorDe(a, p) !== undefined);
  const extra = Object.keys(a.valores).filter((k) => !usados.some((p) => p.id === k || p.nombre === k));
  const rechazo = a.fuera_rechazo ?? [];
  return (
    <table className="tabla-valores">
      <thead><tr><th>Parámetro</th><th className="num">Valor</th><th>Límite</th></tr></thead>
      <tbody>
        {usados.map((p) => {
          const fuera = a.fuera_limite.includes(p.nombre);
          const esRechazo = fuera && rechazo.includes(p.nombre);
          return (
            <tr key={p.id} className={fuera ? (esRechazo ? 'fuera' : 'fuera-evaluacion') : undefined}>
              <td>{p.nombre}</td>
              <td className="num">{textoValor(p, valorDe(a, p))}{fuera && <strong> · {esRechazo ? 'rechazo' : 'evaluación'}</strong>}</td>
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

/** Etiqueta del resultado de un análisis: rechazo (rojo), evaluación (ámbar) o dentro de límite. */
function EtiquetaResultado({ a }: { a: AnalisisLote }) {
  const rechazo = (a.fuera_rechazo ?? []).length;
  const evaluacion = a.fuera_limite.length - rechazo;
  if (!a.fuera_limite.length) return <span className="etiqueta-estado ok">Sin valores fuera de límite</span>;
  return (
    <>
      {rechazo > 0 && <span className="etiqueta-estado pendiente">{rechazo} en rechazo</span>}
      {evaluacion > 0 && <span className="etiqueta-estado alerta">{evaluacion} en evaluación</span>}
    </>
  );
}

/** Aflatoxinas en 3 muestras (inicio, medio y final del lote): la última de cada etapa. */
function MuestrasAflatoxinas({ certificados, parametros }: { certificados: AnalisisLote[]; parametros: Parametro[] }) {
  const aflatoxinas = parametros.filter((p) => p.momento === 'laboratorio' && /aflatoxina/i.test(p.nombre));
  const hechas = ETAPAS.filter((e) => certificados.some((a) => a.etapa === e)).length;
  return (
    <div className="muestras-aflatoxinas" aria-label="Aflatoxinas por etapa">
      <p className="detalle"><strong>Aflatoxinas: {hechas} de 3 muestras.</strong> La ficha pide una muestra al inicio, al medio y al final del lote; sin las 3 no se libera.</p>
      <ul>
        {ETAPAS.map((e) => {
          const a = certificados.find((x) => x.etapa === e);
          const fuera = a ? aflatoxinas.some((p) => a.fuera_limite.includes(p.nombre)) : false;
          return (
            <li key={e} className={!a ? 'pendiente' : fuera ? 'fuera' : 'ok'}>
              <span className="nombre-etapa">{NOMBRE_ETAPA[e]}</span>
              {!a ? <span className="detalle">Pendiente</span> : (
                <>
                  {aflatoxinas.map((p) => (
                    <span key={p.id} className="valor-etapa">{p.nombre}: <strong>{valorDe(a, p) === undefined ? '—' : textoValor(p, valorDe(a, p))}</strong></span>
                  ))}
                  <span className="detalle">{formatoHora(a.creado_en)}</span>
                </>
              )}
            </li>
          );
        })}
      </ul>
    </div>
  );
}

function ListaAnalisis({ lista, parametros, enlaces }: { lista: AnalisisLote[]; parametros: Parametro[]; enlaces: Map<string, string> }) {
  if (!lista.length) return <p className="detalle">Todavía no hay registros.</p>;
  return (
    <ul className="lista-calidad">
      {lista.map((a) => (
        <li key={a.id}>
          <div className="fila-calidad">
            {a.origen && <span className="etiqueta-estado gris">Del lote de silo {a.origen}</span>}
            {a.etapa && <span className="etiqueta-estado gris">Muestra {(NOMBRE_ETAPA[a.etapa] ?? a.etapa).toLowerCase()}</span>}
            <EtiquetaResultado a={a} />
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

/** Borde de la sección: dorado sin registro, rojo con rechazo, ámbar con solo evaluación, verde dentro de límite. */
function tonoAnalisis(a: AnalisisLote | undefined): 'dorado' | 'rojo' | 'verde' {
  if (!a) return 'dorado';
  if ((a.fuera_rechazo ?? []).length) return 'rojo';
  return a.fuera_limite.length ? 'dorado' : 'verde';
}

/** Ancla de la sección donde se completa cada requisito. */
function anclaRequisito(texto: string): string | null {
  if (/silo de origen/i.test(texto)) return '#origen-silo';
  if (/composici[oó]n/i.test(texto)) return '#composicion';
  if (/rojo fenol|crudo/i.test(texto)) return '#rojo-fenol';
  if (/laboratorio|certificado|aflatoxina|informe externo/i.test(texto)) return '#certificado';
  if (/planta|f[ií]sico/i.test(texto)) return '#control-fisico';
  return null;
}

/** Al reclasificar se cumple la composición; el motivo solo hace falta si queda otro requisito con motivo. */
const pideOtroMotivo = (requisitos: Requisito[]) =>
  requisitos.some((r) => !r.cumple && r.exige_motivo && !r.requisito.startsWith('Composición por tamaño'));

type Revision = { texto: string; impide: boolean } | null;
/** Veredicto de «¿Se puede cargar?»: tono y texto. */
function veredicto(estado: string, requisitos: Requisito[], revision: Revision): { tono: 'ok' | 'aviso' | 'malo'; texto: string } {
  const faltan = requisitos.filter((r) => !r.cumple && !r.exige_motivo).length;
  const conMotivo = requisitos.some((r) => !r.cumple && r.exige_motivo);
  if (estado === 'liberado' && revision) return { tono: revision.impide ? 'malo' : 'aviso', texto: `${revision.impide ? 'No hasta que Calidad lo revise' : 'Revisión requerida antes de un nuevo despacho'}. ${revision.texto}. La liberación registrada se conserva.` };
  if (estado === 'liberado') return { tono: 'ok', texto: 'Sí. El lote está liberado y se puede cargar.' };
  if (estado === 'retenido') return { tono: 'malo', texto: 'No. El lote está retenido.' };
  if (estado === 'rechazado') return { tono: 'malo', texto: 'No. El lote está rechazado.' };
  if (estado === 'en_reproceso') return { tono: 'malo', texto: 'No. El lote está en reproceso.' };
  if (faltan > 0) return { tono: 'aviso', texto: `Todavía no. ${faltan === 1 ? 'Falta 1 requisito' : `Faltan ${faltan} requisitos`} para liberar el lote.` };
  if (conMotivo) return { tono: 'aviso', texto: 'Se puede liberar escribiendo el motivo.' };
  return { tono: 'ok', texto: 'Listo para liberar.' };
}

/** Tarjeta «Calidad» del resumen del lote: requisitos cumplidos y lo que falta. */
export function ResumenCalidad({ estado, requisitos, revision = null }: { estado: string; requisitos: Requisito[]; revision?: Revision }) {
  const total = requisitos.length;
  const listos = requisitos.filter((r) => r.cumple).length;
  const pendientes = requisitos.filter((r) => !r.cumple);
  const pct = total > 0 ? Math.round((listos / total) * 100) : 0;
  const malo = estado === 'retenido' || estado === 'rechazado' || estado === 'en_reproceso';
  const tono = malo ? 'rojo' : revision ? 'dorado' : estado === 'liberado' || pendientes.length === 0 ? 'verde' : 'dorado';
  return (
    <div className={`tarjeta-resumen-lote borde-${tono}`}>
      <span className="etiqueta-tarjeta-lote">Calidad</span>
      <strong>{estado === 'liberado' ? (revision ? 'Revisión requerida' : 'Liberado') : malo ? nombreEstadoLote(estado) : total ? `${listos} de ${total} listos` : 'Sin requisitos'}</strong>
      {total > 0 && <span className={`barra-lote${tono === 'dorado' ? ' barra-ambar' : tono === 'rojo' ? ' barra-roja' : ''}`} aria-hidden="true"><span style={{ width: `${pct}%` }} /></span>}
      <span className={`nota-tarjeta-lote${pendientes.length && estado !== 'liberado' ? ' nota-aviso' : ''}`}>
        {estado === 'liberado' ? (revision ? `Estado registrado: liberado. ${revision.texto}` : 'Se puede cargar')
          : estado === 'rechazado' || estado === 'en_reproceso' ? 'No se puede cargar ni consumir'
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
  loteId, estado, registradoEn, controlRojoFenol, intervaloMin, controlFisico, muestreoEtapas = false, calidad, puedeRegistrar, hoy,
  composicion, claseRegistrada = null, reclasificar = null, faltaNave = false, children, noConforme, separado = false,
}: {
  loteId: string;
  estado: string;
  registradoEn: string;
  controlRojoFenol: boolean;
  intervaloMin: number;
  controlFisico: boolean;
  /** Aflatoxinas con 3 muestras (inicio, medio, final): cada certificado lleva su etapa. */
  muestreoEtapas?: boolean;
  calidad: Calidad;
  puedeRegistrar: boolean;
  hoy: string;
  /** Fase 2b: tarjeta de composición por tamaño (va después del control en planta). */
  composicion?: React.ReactNode;
  /** Clase registrada del lote, para el formulario del control en planta. */
  claseRegistrada?: string | null;
  /** Fase 2b: la muestra corresponde a otra clase; se ofrece «Reclasificar y liberar». */
  reclasificar?: { productoId: string; clase: string; registrada: string } | null;
  /** Lote en sacos sin nave: la registra Almacenes; aquí solo se avisa. */
  faltaNave?: boolean;
  children?: React.ReactNode;
  /** Rechazo y reproceso; ausente si la base todavía no lo tiene. */
  noConforme?: React.ReactNode;
  /** Parte separada por Calidad: decide con su propio análisis, no con el del lote del que salió. */
  separado?: boolean;
}) {
  const { parametros, pruebas, analisis, cambios, requisitos, enlaces, propio, modulo, externo } = calidad;
  // Sacos envasados desde silo: la calidad es la de su lote de silo; un análisis propio es opcional.
  const origenes = calidad.origenes ?? [];
  const heredado = origenes.length > 0 && !separado;
  const activos = parametros.filter((p) => p.activo);
  const planta = activos.filter((p) => p.momento === 'planta');
  const laboratorio = activos.filter((p) => p.momento === 'laboratorio');
  const minutos = minutosSinPrueba(pruebas[0]?.creado_en ?? null, registradoEn);
  const atrasada = controlRojoFenol && estado === 'en_produccion' && minutos > intervaloMin;
  const faltan = requisitos.filter((r) => !r.cumple && !r.exige_motivo);
  const pideMotivo = requisitos.some((r) => !r.cumple && r.exige_motivo);
  const puedeLiberar = estado !== 'liberado' && faltan.length === 0;
  const ver = veredicto(estado, requisitos, calidad.revision ?? null);
  const certificados = analisis.filter((a) => a.tipo === 'laboratorio');
  const controles = analisis.filter((a) => a.tipo === 'planta');
  // La harina no lleva control físico, pero su humedad se mide en planta.
  const conPlanta = controlFisico || (controlRojoFenol && planta.length > 0);
  const ultimoCert = certificados[0];
  const ultimoControl = controles[0];
  const ultimaPrueba = pruebas[0];
  const tonoRojo = !ultimaPrueba || atrasada ? 'dorado' : ultimaPrueba.resultado === 'crudo' ? 'rojo' : ultimaPrueba.resultado === 'revisar' ? 'dorado' : 'verde';

  return (
    <div className="cuerpo-lote">
      <div className="columna-lote">
        {heredado && (
          <section id="origen-silo" className={`seccion-calidad seccion-lote borde-${origenes.every((o) => o.estado === 'liberado') ? 'verde' : origenes.some((o) => o.estado === 'retenido') ? 'rojo' : 'dorado'}`} aria-label="Lote de silo de origen">
            <div className="cabeza-seccion-lote">
              <div>
                <h3>Calidad del lote de silo</h3>
                <p className="detalle">
                  Estos sacos salieron del silo: los análisis se cargan una sola vez, en el lote de silo, y valen para los sacos.
                  Cuando el silo se libera, los sacos se liberan solos (si tienen nave); si el silo se retiene, los sacos también.
                </p>
              </div>
            </div>
            <ul className="lista-calidad">
              {origenes.map((o) => (
                <li key={o.id}>
                  <div className="fila-calidad">
                    <Link href={`/lotes/${o.id}`}><strong>{o.codigo}</strong></Link>
                    <span className={`etiqueta-estado ${claseEstadoLote(o.estado)}`}>{nombreEstadoLote(o.estado)}</span>
                    {o.estado !== 'liberado' && <Link href={`/lotes/${o.id}#certificado`} className="detalle">Cargar el análisis en el silo ›</Link>}
                  </div>
                </li>
              ))}
            </ul>
          </section>
        )}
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
            {puedeRegistrar && estado !== 'liberado' && modulo && <p><Link className="boton secundario" href="/calidad/proceso">Registrar en Control en proceso</Link></p>}
            {puedeRegistrar && estado !== 'liberado' && !modulo && (
              <details className="registro-calidad" open={!heredado && (pruebas.length === 0 || atrasada)}>
                <summary>{heredado ? 'Registrar una prueba en los sacos (opcional)' : 'Registrar prueba'}</summary>
                <FormularioRojoFenol loteId={loteId} registrar={registrarRojoFenol} />
              </details>
            )}
            {pruebas.length === 0 ? (!puedeRegistrar || estado === 'liberado') && <p className="detalle">Todavía no hay pruebas.</p> : (
              <ul className="lista-calidad">
                {pruebas.map((p) => (
                  <li key={p.id}>
                    <div className="fila-calidad">
                      <span className={`etiqueta-estado ${claseRojoFenol(p.resultado)}`}>{nombreRojoFenol(p.resultado)}</span>
                      {p.origen && <span className="etiqueta-estado gris">Del lote de silo {p.origen}</span>}
                      <span className="detalle">{p.tomada_en === undefined ? formatoHora(p.creado_en) : `${p.tomada_en ? `Tomada ${formatoHora(p.tomada_en)}` : 'Hora de toma sin registrar'} · Registrada ${formatoHora(p.creado_en)} · ${p.equipo?.nombre ?? 'Extrusora sin anotar'}`} · {p.usuario?.nombre ?? '—'}</span>
                    </div>
                    <Archivos rutas={p.fotos} enlaces={enlaces} texto="Placa" />
                    {p.nota && <p className="detalle">{p.nota}</p>}
                  </li>
                ))}
              </ul>
            )}
          </section>
        )}

        {conPlanta && (
          <section id="control-fisico" className={`seccion-calidad seccion-lote borde-${tonoAnalisis(ultimoControl)}`} aria-label="Control en planta">
            <div className="cabeza-seccion-lote">
              <h3>{controlFisico ? 'Control físico en planta' : 'Control en planta'}</h3>
              {!ultimoControl ? <span className="etiqueta-estado alerta">Pendiente</span> : <span className="etiquetas-calidad"><EtiquetaResultado a={ultimoControl} /></span>}
            </div>
            {planta.length === 0 && <p className="detalle">El producto no tiene parámetros de planta. Agréguelos en Plantillas de análisis.</p>}
            {controles.length > 0 && <ListaAnalisis lista={controles} parametros={parametros} enlaces={enlaces} />}
            {puedeRegistrar && planta.length > 0 && estado !== 'liberado' && modulo && <p><Link className="boton secundario" href={`/calidad/terminado?lote=${loteId}`}>Registrar en Calidad</Link></p>}
            {puedeRegistrar && planta.length > 0 && estado !== 'liberado' && !modulo && (
              <details className="registro-calidad" open={!heredado && controles.length === 0}>
                <summary>{heredado ? 'Registrar un control de los sacos (opcional)' : controles.length ? 'Registrar otro control' : 'Registrar control'}</summary>
                <FormularioAnalisis loteId={loteId} tipo="planta" parametros={planta} hoy={hoy} claseRegistrada={claseRegistrada} registrar={registrarAnalisis} />
              </details>
            )}
            {controles.length === 0 && (!puedeRegistrar || estado === 'liberado') && <p className="detalle">Todavía no hay registros.</p>}
          </section>
        )}

        {composicion}

        <section id="certificado" className={`seccion-calidad seccion-lote borde-${tonoAnalisis(ultimoCert)}`} aria-label="Laboratorio">
          <div className="cabeza-seccion-lote">
            <h3>Certificado del laboratorio</h3>
            {!ultimoCert ? <span className={`etiqueta-estado ${externo ? 'alerta' : 'gris'}`}>{externo ? 'Pendiente' : 'No se exige'}</span> : <span className="etiquetas-calidad"><EtiquetaResultado a={ultimoCert} /></span>}
          </div>
          {muestreoEtapas && <MuestrasAflatoxinas certificados={certificados} parametros={parametros} />}
          {certificados.length > 0 && <ListaAnalisis lista={certificados} parametros={parametros} enlaces={enlaces} />}
          {puedeRegistrar && modulo && <p><Link className="boton secundario" href={`/calidad/terminado?lote=${loteId}`}>Cargar o corregir en Calidad</Link></p>}
          {puedeRegistrar && !modulo && (
            <details className="registro-calidad" open={!heredado && certificados.length === 0 && estado !== 'liberado'}>
              <summary>{heredado ? 'Cargar un análisis propio de los sacos (opcional)' : certificados.length ? 'Subir otro certificado' : 'Subir certificado'}</summary>
              <FormularioAnalisis loteId={loteId} tipo="laboratorio" parametros={laboratorio} hoy={hoy} etapas={muestreoEtapas}
                hechas={muestreoEtapas ? ETAPAS.filter((e) => certificados.some((a) => a.etapa === e)) : []} registrar={registrarAnalisis} />
            </details>
          )}
          {!externo && certificados.length === 0 && <p className="detalle">La plantilla autorizada de este producto no exige informe externo: lo respalda su control de planta.</p>}
          {externo && certificados.length === 0 && !puedeRegistrar && <p className="detalle">Todavía no hay certificado.</p>}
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
                    {textoRequisito(r.requisito)}
                    {!r.cumple && r.exige_motivo && <small>Se puede liberar escribiendo el motivo</small>}
                  </div>
                  {ancla && puedeRegistrar && estado !== 'liberado' && <a href={ancla} className="ir-requisito">Registrar ›</a>}
                </li>
              );
            })}
          </ul>
          {puedeRegistrar && estado !== 'rechazado' && estado !== 'en_reproceso' && (
            <div className="botones-decision no-imprimir">
              {estado !== 'liberado' && propio && <p className="mensaje-aviso">{textoPropio(propio)}</p>}
              {estado !== 'liberado' && faltaNave && <p className="mensaje-aviso">Falta la nave del lote. La registra Almacenes en <a href="#corregir-datos">Corregir datos</a>; mientras tanto no se libera.</p>}
              {estado !== 'liberado' && !propio && puedeLiberar && reclasificar && (
                <details className="agregar decision-liberar decision-reclasificar" open>
                  <summary>Reclasificar a {reclasificar.clase} y liberar</summary>
                  <p className="detalle">Recomendado: la muestra cumple {reclasificar.clase}. El lote conserva su número.</p>
                  <FormularioAccion accion={reclasificarLote.bind(null, loteId, true)} boton="Reclasificar y liberar" cancelar clase="form-ajuste">
                    <input type="hidden" name="producto_id" value={reclasificar.productoId} />
                    <label>Motivo {pideOtroMotivo(requisitos) && <Req />}
                      <input name="motivo" maxLength={300} required={pideOtroMotivo(requisitos)} minLength={pideOtroMotivo(requisitos) ? 5 : undefined}
                        placeholder={pideOtroMotivo(requisitos) ? 'Hay otros valores fuera de límite: escriba el motivo' : 'Opcional'} />
                    </label>
                  </FormularioAccion>
                </details>
              )}
              {estado !== 'liberado' && !propio && (puedeLiberar ? (
                <details className="agregar decision-liberar">
                  <summary>{reclasificar ? `Liberar como ${reclasificar.registrada}` : 'Liberar lote'}</summary>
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

        {noConforme}

        {cambios.length > 0 && (
          <section className="seccion-calidad" aria-label="Historial de estados">
            <h3>Historial de estados</h3>
            <ul className="historial-lote">
              {cambios.map((c, i) => (
                <li key={c.id} className={i === 0 ? 'reciente' : undefined}>
                  <strong>{c.tipo === 'reclasificacion'
                    ? `Reclasificado: ${c.producto_anterior?.nombre ?? '—'} → ${c.producto_nuevo?.nombre ?? '—'}`
                    : `${nombreEstadoLote(c.estado_anterior)} → ${nombreEstadoLote(c.estado_nuevo)}`}</strong>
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
