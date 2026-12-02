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

/**
 * Calidad del lote (Fase B2): rojo fenol (Harina Integral), control físico en planta (soya),
 * certificado del laboratorio, decisión liberar/retener e historial de estados.
 */
export default function CalidadLote({
  loteId, estado, registradoEn, controlRojoFenol, intervaloMin, controlFisico, calidad, puedeRegistrar, hoy,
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

  return (
    <div className="calidad-lote">
      <h2>Calidad</h2>

      <section className="seccion-calidad decision-lote" aria-label="Liberar o retener">
        <h3>¿Se puede cargar?</h3>
        <ul className="requisitos-liberar">
          {requisitos.map((r) => (
            <li key={r.requisito} className={r.cumple ? 'cumple' : r.exige_motivo ? 'aviso' : 'falta'}>
              <span aria-hidden="true">{r.cumple ? '✓' : r.exige_motivo ? '!' : '○'}</span> {r.requisito}
              {!r.cumple && r.exige_motivo && <small> · se puede liberar escribiendo el motivo</small>}
            </li>
          ))}
        </ul>
        {puedeRegistrar && (
          <div className="acciones-ficha-lote no-imprimir">
            {estado !== 'liberado' && (
              <details className="agregar">
                <summary>Liberar lote</summary>
                {puedeLiberar ? (
                  <FormularioAccion accion={decidirLote.bind(null, loteId, 'liberar')} boton="Liberar" cancelar clase="form-ajuste">
                    <label>Motivo {pideMotivo && <Req />}
                      <input name="motivo" maxLength={300} required={pideMotivo} minLength={pideMotivo ? 5 : undefined}
                        placeholder={pideMotivo ? 'Ej. Cliente acepta humedad 13,4 % (correo del 02/12)' : 'Opcional'} />
                    </label>
                  </FormularioAccion>
                ) : (
                  <p className="mensaje-error">Para liberar falta: {faltan.map((r) => r.requisito.toLowerCase()).join('; ')}.</p>
                )}
              </details>
            )}
            {estado !== 'retenido' && (
              <details className="agregar">
                <summary>Retener lote</summary>
                <FormularioAccion accion={decidirLote.bind(null, loteId, 'retener')} boton="Retener" cancelar clase="form-ajuste">
                  <label>Motivo <Req />
                    <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Sacos con humedad visible" />
                  </label>
                </FormularioAccion>
              </details>
            )}
          </div>
        )}
      </section>

      {controlRojoFenol && (
        <section className="seccion-calidad" aria-label="Rojo fenol">
          <h3>Rojo fenol (ureasa)</h3>
          {atrasada && (
            <p className="aviso-fuera" role="alert">
              Van {Math.floor(minutos / 60)} h {minutos % 60} min sin prueba (se pide cada {intervaloMin} min).
            </p>
          )}
          {puedeRegistrar && estado !== 'liberado' && (
            <details className="agregar" open={pruebas.length === 0 || atrasada}>
              <summary>Registrar prueba</summary>
              <FormularioRojoFenol loteId={loteId} registrar={registrarRojoFenol} />
            </details>
          )}
          {pruebas.length === 0 ? <p className="detalle">Todavía no hay pruebas.</p> : (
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
        <section className="seccion-calidad" aria-label="Control en planta">
          <h3>Control físico en planta</h3>
          {puedeRegistrar && planta.length > 0 && estado !== 'liberado' && (
            <details className="agregar" open={!analisis.some((a) => a.tipo === 'planta')}>
              <summary>Registrar control</summary>
              <FormularioAnalisis loteId={loteId} tipo="planta" parametros={planta} hoy={hoy} registrar={registrarAnalisis} />
            </details>
          )}
          {planta.length === 0 && <p className="detalle">El producto no tiene parámetros de planta. Agréguelos en Plantillas de análisis.</p>}
          <ListaAnalisis lista={analisis.filter((a) => a.tipo === 'planta')} parametros={parametros} enlaces={enlaces} />
        </section>
      )}

      <section className="seccion-calidad" aria-label="Laboratorio">
        <h3>Certificado del laboratorio</h3>
        {puedeRegistrar && (
          <details className="agregar" open={!analisis.some((a) => a.tipo === 'laboratorio') && estado !== 'liberado'}>
            <summary>Subir certificado</summary>
            <FormularioAnalisis loteId={loteId} tipo="laboratorio" parametros={laboratorio} hoy={hoy} registrar={registrarAnalisis} />
          </details>
        )}
        <ListaAnalisis lista={analisis.filter((a) => a.tipo === 'laboratorio')} parametros={parametros} enlaces={enlaces} />
      </section>

      {cambios.length > 0 && (
        <section className="seccion-calidad" aria-label="Historial de estados">
          <h3>Historial de estados</h3>
          <ul className="lista-calidad historial-estados">
            {cambios.map((c) => (
              <li key={c.id}>
                <span className="detalle">{formatoHora(c.creado_en)} · {c.automatico ? 'Automático' : c.usuario?.nombre ?? '—'}</span>
                <div>{nombreEstadoLote(c.estado_anterior)} → <strong>{nombreEstadoLote(c.estado_nuevo)}</strong>{c.motivo && <> · {c.motivo}</>}</div>
              </li>
            ))}
          </ul>
        </section>
      )}
    </div>
  );
}
