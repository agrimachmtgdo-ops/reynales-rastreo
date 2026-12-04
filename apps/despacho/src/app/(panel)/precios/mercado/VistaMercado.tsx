import Link from 'next/link';
import AvisoMercado from '@/componentes/AvisoMercado';
import FormularioAccion from '@/componentes/FormularioAccion';
import {
  barrasSemanas, filasMarcas, ordenIncoterm, parrafos, SEMANAS_GRAFICO, SUBPARTIDA_HARINA, TEXTO_CONFIANZA, TEXTO_TENDENCIA, textoPct,
  type AnalisisMercado, type ComparacionMercado, type EstadoMercado, type ResumenMercado,
} from '@/lib/mercado';
import { formatoFecha } from '@/lib/pedidos';
import PestanasPrecios from '../PestanasPrecios';
import { revisarAnalisis } from './acciones';

const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
/** «2026-10-05» → «5 oct». */
const diaMesCorto = (f: string) => `${Number(f.slice(8, 10))} ${MESES[Number(f.slice(5, 7)) - 1]}`;
const ddmm = (f: string | null | undefined) => (f ? `${f.slice(8, 10)}/${f.slice(5, 7)}` : '—');
const t = (x: number | null | undefined) => (x == null ? '—' : Math.round(x).toLocaleString('es-BO'));
const fechaHora = (iso: string | null) => (iso
  ? new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })
  : '—');

/** Próximo martes (lectura de la SUNAT y análisis de la IA), en formato «08/12». */
function proximoMartes(hoy: string): string {
  const d = new Date(`${hoy}T12:00:00Z`);
  const falta = (2 - d.getUTCDay() + 7) % 7 || 7;
  d.setUTCDate(d.getUTCDate() + falta);
  return ddmm(d.toISOString().slice(0, 10));
}

/** Texto de cada tarjeta de comparación según el Incoterm. */
function detalleComparacion(c: ComparacionMercado, umbral: number): string {
  if (c.mercado == null || c.nuestro_precio == null) return 'Sin datos de mercado en la ventana';
  const dif = Math.round(c.nuestro_precio - c.mercado);
  if (!c.aviso) return `Dentro del margen del ${umbral} %`;
  return dif > 0 ? `Aviso: estamos ${t(dif)} por encima del mercado` : `Aviso: estamos ${t(-dif)} por debajo; revisar la lista`;
}
const tituloComparacion: Record<string, string> = {
  CPT: 'CPT Desaguadero frente a CIF',
  FOB: 'FOB frente a FOB',
  FCA: 'FCA El Alto frente a FCA competencia',
};
const etiquetaMercado: Record<string, string> = { CPT: 'Mercado (CIF)', FOB: 'Mercado (FOB)', FCA: 'Competencia (Santa Cruz)' };

/** Pestaña Mercado (diseño «Mercado - v1»): comparación con nuestra lista, semanas, competencia, compradores y análisis de la IA. */
export default function VistaMercado({ resumen, resError, estado, analisisTodos, nombres, rucsClientes, semanas, sp, edita, propone, porAprobar, hoy }: {
  resumen: ResumenMercado | null;
  resError: string | null;
  estado: EstadoMercado | null;
  analisisTodos: AnalisisMercado[];
  /** Nombre de quien revisó cada análisis, por id de usuario. */
  nombres: Record<string, string>;
  /** NIT/RUC de nuestros clientes, solo dígitos. */
  rucsClientes: Set<string>;
  semanas: number;
  sp: Record<string, string | undefined>;
  edita: boolean;
  propone: boolean;
  porAprobar: number;
  hoy: string;
}) {
  const analisis = analisisTodos.find((a) => a.id === sp.analisis) ?? analisisTodos[0] ?? null;
  const subpartidas = resumen?.subpartidas ?? [];
  const sub = subpartidas.some((s) => s.subpartida === sp.sub) ? sp.sub! : SUBPARTIDA_HARINA;
  const productoHarina = subpartidas.find((s) => s.subpartida === SUBPARTIDA_HARINA)?.producto_id ?? null;
  const enlace = (cambios: Record<string, string | null>) => {
    const q = new URLSearchParams();
    const base: Record<string, string | undefined> = { sub: sp.sub, semanas: sp.semanas, analisis: sp.analisis };
    for (const [k, v] of Object.entries({ ...base, ...cambios })) if (v) q.set(k, v);
    const s = q.toString();
    return s ? `/precios/mercado?${s}` : '/precios/mercado';
  };

  const cabecera = (
    <>
      <div className="cabecera-pagina">
        <div>
          <h1>Precios</h1>
          <p className="ayuda">Precios de importación de harina de soya en el Perú (SUNAT, aduana de Desaguadero) frente a nuestra lista, en USD por tonelada.</p>
        </div>
        {resumen && <div className="botones"><a className="boton secundario" href={`/precios/mercado/exportar?semanas=${semanas}`}>Excel</a></div>}
      </div>
      <PestanasPrecios activa="mercado" porAprobar={porAprobar ?? 0} edita={edita} />
      <AvisoMercado estado={estado} />
    </>
  );

  if (!resumen) {
    return (
      <div className="pagina-pedidos pagina-precios pagina-mercado">
        {cabecera}
        <section className="tarjeta">
          {resError
            ? <div className="mensaje-error">No se pudo leer el mercado: {resError.includes('Could not find') ? 'falta aplicar en Supabase la migración de indicadores de mercado (M2).' : resError}</div>
            : <p className="vacio-pedidos">Todavía no hay datos de la SUNAT. La lectura corre cada martes.</p>}
        </section>
      </div>
    );
  }

  const comparaciones = resumen.comparacion.filter((c) => c.subpartida === sub).sort((a, b) => ordenIncoterm(a.incoterm, b.incoterm));
  const comparacionHarina = resumen.comparacion.filter((c) => c.subpartida === SUBPARTIDA_HARINA);
  const listaFob = comparaciones.find((c) => c.incoterm === 'FOB')?.nuestro_precio ?? null;
  const { barras, lineaRef } = barrasSemanas(resumen, sub, listaFob);
  const ventana = resumen.ventana.find((v) => v.subpartida === sub);
  const marcas = filasMarcas(resumen, sub);
  const MARCAS_VISIBLES = 6;
  const importadores = resumen.importadores.filter((i) => i.subpartida === sub).slice(0, 5);
  const maxImport = Math.max(1, ...importadores.map((i) => i.toneladas));
  const tablaMarcas = (filas: typeof marcas, conCabecera: boolean) => (
    <div className="tabla-desplazable">
      <table className="mer-tabla">
        <thead className={conCabecera ? undefined : 'solo-lector'}><tr><th>Marca</th><th>Incoterm y lugar</th><th><span className="mer-ancho">Toneladas</span><span className="mer-corto">t</span></th><th>USD/t</th><th>Última</th></tr></thead>
        <tbody>
          {filas.map((m) => (
            <tr key={m.clave} className={m.propia ? 'mer-fila-propia' : m.vigilar ? 'mer-fila-vigilar' : undefined}>
              <th scope="row">
                <span className="mer-marca">{m.marca}</span>
                {m.propia && <span className="mer-chip mer-chip-nosotros">Nosotros</span>}
                {m.otroDestino && <span className="mer-chip mer-chip-gris" title="Entrega en destino: no se compara con nuestro precio">Otro destino</span>}
                {m.vigilar && <span className="mer-chip mer-chip-oro" title={`Más del ${resumen.umbral} % por debajo del FCA de la competencia`}>Vigilar</span>}
              </th>
              <td>{m.incoterm} {m.lugar}</td>
              <td>{t(m.toneladas)}</td>
              <td className={m.otroDestino ? 'mer-gris' : 'mer-precio'}>{t(m.precio_t)}</td>
              <td className="mer-gris">{ddmm(m.ultima_fecha)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
  const nombreSub = subpartidas.find((s) => s.subpartida === sub)?.nombre ?? sub;
  const ultimaLectura = estado?.ultima_lectura_ok ? formatoFecha(estado.ultima_lectura_ok) : null;

  return (
    <div className="pagina-pedidos pagina-precios pagina-mercado">
      {cabecera}

      <div className="mer-filtros">
        <nav className="segmento-estado" aria-label="Producto">
          {subpartidas.map((s) => (
            <Link key={s.subpartida} href={enlace({ sub: s.subpartida === SUBPARTIDA_HARINA ? null : s.subpartida })}
              className={s.subpartida === sub ? 'activo' : undefined} aria-current={s.subpartida === sub ? 'page' : undefined}>
              {s.subpartida === SUBPARTIDA_HARINA ? s.nombre : `${s.nombre} (referencia)`}
            </Link>
          ))}
        </nav>
        <nav className="segmento-estado" aria-label="Semanas del gráfico">
          {SEMANAS_GRAFICO.map((n) => (
            <Link key={n} href={enlace({ semanas: n === 8 ? null : String(n) })} className={n === semanas ? 'activo' : undefined}>{n} semanas</Link>
          ))}
        </nav>
        <p className="mer-estado-datos">
          <span className="mer-punto" aria-hidden="true" />
          Datos SUNAT hasta el {formatoFecha(resumen.hasta)}{ultimaLectura ? ` · leídos el ${ultimaLectura}` : ''} · próxima lectura mar {proximoMartes(hoy)}
        </p>
      </div>

      {comparaciones.length > 0 ? (
        <div className="mer-comparacion">
          {comparaciones.map((c) => (
            <div key={c.incoterm} className={`mer-tarjeta-comp${c.aviso ? ' mer-aviso' : ''}`}>
              <div className="mer-comp-titulo">
                <span>{tituloComparacion[c.incoterm] ?? `${c.incoterm} frente a ${c.frente_a}`}</span>
                <span className="mer-chip-pct">{textoPct(c.diferencia_pct)}</span>
              </div>
              <div className="mer-comp-cifras">
                <div><span>Nuestra lista</span><strong>{t(c.nuestro_precio)}</strong></div>
                <div><span>{etiquetaMercado[c.incoterm] ?? c.frente_a}</span><b>{t(c.mercado)}</b></div>
              </div>
              <span className="mer-comp-detalle">{detalleComparacion(c, resumen.umbral)}</span>
            </div>
          ))}
        </div>
      ) : (
        <p className="ayuda">{sub === SUBPARTIDA_HARINA
          ? 'No hay precios de lista vigentes de Harina Integral para comparar. Cárguelos en Lista de precios.'
          : `${nombreSub} es referencia de materia prima: no se compara con nuestra lista.`}</p>
      )}

      <div className="mer-cuerpo">
        <div className="mer-datos">
          <section className="tarjeta mer-tarjeta">
            <div className="mer-tarjeta-cabeza">
              <div>
                <h2>FOB de mercado por semana</h2>
                <p className="ayuda">Promedio ponderado por toneladas, sin Reynales. Las últimas {resumen.ventanaSemanas} semanas son la ventana de comparación.</p>
              </div>
              <div className="mer-leyenda" aria-hidden="true">
                <span><i className="mer-ley-ventana" />Ventana</span>
                <span><i className="mer-ley-anterior" />Anteriores</span>
                {lineaRef != null && <span><i className="mer-ley-lista" />Nuestra lista FOB {t(listaFob)}</span>}
              </div>
            </div>
            {barras.length === 0 ? <p className="vacio-pedidos">Sin declaraciones en estas semanas.</p> : (
              <>
                <div className="mer-grafico" role="img"
                  aria-label={`FOB de mercado por semana: ${barras.map((b) => `${diaMesCorto(b.semana)} ${t(b.valor)}`).join(', ')}`}>
                  {barras.map((b) => (
                    <div key={b.semana} className="mer-columna">
                      <span className={`mer-valor${b.atipica ? ' mer-valor-atipico' : ''}`} style={{ bottom: `calc(${b.alto}% + 4px)` }}>
                        {t(b.valor)}{b.atipica && <span className="mer-txt-atipico"> atípico</span>}
                      </span>
                      <div className={`mer-barra${b.enVentana ? ' mer-en-ventana' : ''}${b.atipica ? ' mer-atipica' : ''}`} style={{ height: `${b.alto}%` }} />
                    </div>
                  ))}
                  {lineaRef != null && <div className="mer-linea-lista" style={{ bottom: `${lineaRef}%` }} />}
                </div>
                <div className="mer-ejes">
                  {barras.map((b) => (
                    <div key={b.semana}><strong>{diaMesCorto(b.semana)}</strong><span>{t(b.toneladas)} t</span></div>
                  ))}
                </div>
              </>
            )}
            <p className="mer-nota-ventana">
              <span>Ventana ({ddmm(resumen.ventana_desde)}–{ddmm(resumen.hasta)}): {t(ventana?.toneladas)} t · FOB {t(ventana?.fob_t)} · CIF {t(ventana?.cif_t)}</span>
              {ventana?.propia_toneladas ? <strong>Reynales aparte: {t(ventana.propia_toneladas)} t a {t(ventana.propia_fob_t)}</strong> : null}
              <span className="mer-gris">{resumen.dudosos.series + resumen.dudosos.items} declaraciones dudosas (fuera de USD 150–1.500 por t)</span>
            </p>
          </section>

          <section className="tarjeta mer-tarjeta">
            <h2>Competencia por marca</h2>
            <p className="ayuda">La marca identifica al exportador boliviano. Últimas {resumen.ventanaSemanas} semanas, precio por tonelada según su Incoterm.</p>
            {marcas.length === 0 ? <p className="vacio-pedidos">Sin marcas en la ventana.</p> : tablaMarcas(marcas.slice(0, MARCAS_VISIBLES), true)}
            {marcas.length > MARCAS_VISIBLES && (
              <details className="mer-ver-mas">
                <summary>Ver {marcas.length - MARCAS_VISIBLES} marcas más ({marcas.slice(MARCAS_VISIBLES, MARCAS_VISIBLES + 3).map((m) => m.marca).join(', ')}{marcas.length - MARCAS_VISIBLES > 3 ? '…' : ''})</summary>
                {tablaMarcas(marcas.slice(MARCAS_VISIBLES), false)}
              </details>
            )}
          </section>

          <section className="tarjeta mer-tarjeta">
            <h2>Principales compradores en el Perú</h2>
            <p className="ayuda">Últimas {resumen.ventanaSemanas} semanas, FOB por tonelada. «Cliente» indica que ya nos compra.</p>
            {importadores.length === 0 ? <p className="vacio-pedidos">Sin compradores en la ventana.</p> : (
              <ul className="mer-compradores">
                {importadores.map((i) => {
                  const cliente = !!i.ruc && rucsClientes.has(i.ruc.replace(/\D/g, ''));
                  return (
                    <li key={`${i.importador}|${i.ruc}`}>
                      <span className="mer-comprador">{i.importador}{cliente && <span className="mer-chip mer-chip-nosotros-suave">Cliente</span>}</span>
                      <span className="mer-barra-h" aria-hidden="true"><i className={cliente ? 'mer-cliente' : undefined} style={{ width: `${(i.toneladas / maxImport) * 100}%` }} /></span>
                      <span className="mer-num">{t(i.toneladas)} t</span>
                      <strong className="mer-num">{t(i.fob_t)}</strong>
                    </li>
                  );
                })}
              </ul>
            )}
          </section>
        </div>

        <aside className="tarjeta mer-analisis" aria-labelledby="titulo-analisis">
          <div className="mer-analisis-cabeza">
            <h2 id="titulo-analisis">Análisis de la IA</h2>
            {analisis && (
              <span className={`mer-chip ${analisis.estado === 'revisado' ? 'mer-chip-nosotros-suave' : analisis.estado === 'error' ? 'mer-chip-error' : 'mer-chip-borrador'}`}>
                {analisis.estado === 'revisado' ? 'Revisado' : analisis.estado === 'error' ? 'Sin análisis' : 'Borrador · por revisar'}
              </span>
            )}
          </div>
          {!analisis ? (
            <p className="ayuda">Todavía no hay análisis. La IA lo redacta cada martes a las 19:00, después de la lectura de la SUNAT.</p>
          ) : (
            <>
              <p className="mer-meta">Semana al {ddmm(analisis.semana_hasta)} · redactado el {fechaHora(analisis.actualizado_en)}{analisis.modelo ? ' · Claude' : ''}</p>
              {analisis.estado === 'error' ? (
                <div className="mensaje-error">{analisis.error ?? 'La IA no respondió esta semana.'}</div>
              ) : (
                <>
                  <div className="mer-chips-analisis">
                    {analisis.tendencia && <span>Tendencia <b>{TEXTO_TENDENCIA[analisis.tendencia]}</b></span>}
                    {analisis.confianza && <span>Confianza <b>{TEXTO_CONFIANZA[analisis.confianza]}</b></span>}
                  </div>
                  {(() => {
                    const ps = parrafos(analisis.resumen);
                    return (
                      <div className="mer-resumen">
                        {ps.slice(0, 1).map((p, i) => <p key={i}>{p}</p>)}
                        {(ps.length > 1 || analisis.tendencia_detalle || analisis.competidores.length > 0) && (
                          <details>
                            <summary>Leer análisis completo</summary>
                            {ps.slice(1).map((p, i) => <p key={i}>{p}</p>)}
                            {analisis.tendencia_detalle && <><h3>Tendencia</h3><p>{analisis.tendencia_detalle}</p></>}
                            {analisis.competidores.length > 0 && (
                              <>
                                <h3>Competidores</h3>
                                <ul>{analisis.competidores.map((c, i) => <li key={i}><b>{c.marca}</b> ({c.incoterm} {c.lugar}{c.precio_t != null ? `, ${t(c.precio_t)}` : ''}): {c.comentario}</li>)}</ul>
                              </>
                            )}
                          </details>
                        )}
                      </div>
                    );
                  })()}

                  {analisis.sugerencias.length > 0 && (
                    <div className="mer-bloque">
                      <h3>Rango sugerido por Incoterm</h3>
                      {[...analisis.sugerencias].sort((a, b) => ordenIncoterm(a.incoterm, b.incoterm)).map((s) => {
                        const c = comparacionHarina.find((x) => x.incoterm === s.incoterm);
                        const fuera = c?.nuestro_precio != null && (c.nuestro_precio < s.precio_minimo || c.nuestro_precio > s.precio_maximo);
                        return (
                          <div key={s.incoterm} className={`mer-rango${c?.aviso ? ' mer-rango-aviso' : ''}`} title={s.justificacion}>
                            <span className="mer-rango-inc">{s.incoterm}</span>
                            <div>
                              <strong>{t(s.precio_minimo)} – {t(s.precio_maximo)}</strong>
                              <span>{c?.nuestro_precio != null ? `Lista hoy ${t(c.nuestro_precio)}` : 'Sin precio de lista'}{c?.mercado != null ? ` · mercado ${t(c.mercado)}` : ''}{fuera ? ' · fuera del rango' : ''}</span>
                            </div>
                          </div>
                        );
                      })}
                      <details className="mer-justificacion">
                        <summary>Por qué estos rangos</summary>
                        <ul>{analisis.sugerencias.map((s) => <li key={s.incoterm}><b>{s.incoterm}:</b> {s.justificacion}</li>)}</ul>
                      </details>
                      {(edita || propone) && productoHarina && (
                        <p className="mer-acciones-rango">
                          {[...analisis.sugerencias].sort((a, b) => ordenIncoterm(a.incoterm, b.incoterm)).map((s) => (
                            <Link key={s.incoterm} href={`/precios?p=${productoHarina}&i=${s.incoterm}#panel-precio`}>{edita ? 'Cargar' : 'Proponer'} {s.incoterm}</Link>
                          ))}
                          <span className="mer-gris">{edita ? 'Abre la lista de precios para cargar el nuevo precio.' : 'Abre la lista de precios para enviar su propuesta.'}</span>
                        </p>
                      )}
                    </div>
                  )}

                  {analisis.riesgos.length > 0 && (
                    <div className="mer-bloque">
                      <h3>Riesgos y salvedades</h3>
                      <ul className="mer-riesgos">{analisis.riesgos.slice(0, 3).map((r, i) => <li key={i}>{r}</li>)}</ul>
                      {analisis.riesgos.length > 3 && (
                        <details>
                          <summary>Ver {analisis.riesgos.length - 3} más</summary>
                          <ul className="mer-riesgos">{analisis.riesgos.slice(3).map((r, i) => <li key={i}>{r}</li>)}</ul>
                        </details>
                      )}
                    </div>
                  )}
                </>
              )}

              <div className="mer-bloque">
                <h3>Revisión</h3>
                {analisis.estado === 'borrador' ? (
                  <FormularioAccion accion={revisarAnalisis.bind(null, analisis.id)} boton="✓ Marcar como revisado" clase="mer-form-revision">
                    <label htmlFor="comentario-analisis">Comentario (opcional)</label>
                    <textarea id="comentario-analisis" name="comentario" maxLength={500} rows={2} placeholder="Ej. Revisar FCA El Alto con gerencia" />
                  </FormularioAccion>
                ) : analisis.estado === 'revisado' ? (
                  <p className="mer-revisado">Revisado{analisis.revisado_por && nombres[analisis.revisado_por] ? ` por ${nombres[analisis.revisado_por]}` : ''} el {fechaHora(analisis.revisado_en)}{analisis.comentario ? `: «${analisis.comentario}»` : '.'}</p>
                ) : (
                  <p className="ayuda">No hay nada que revisar esta semana. Se reintenta el próximo martes.</p>
                )}
                <p className="mer-nota-ia">La IA solo sugiere: una persona decide. Ningún precio cambia solo; para cambiar la lista se usa «Cargar precio» o «Proponer precio».</p>
              </div>
            </>
          )}

          {analisisTodos.length > 1 && (
            <div className="mer-bloque">
              <h3>Análisis anteriores</h3>
              <ul className="mer-anteriores">
                {analisisTodos.filter((a) => a.id !== analisis?.id).map((a) => (
                  <li key={a.id}>
                    <div>
                      <strong>Semana al {ddmm(a.semana_hasta)} · {a.estado === 'error' ? 'Sin respuesta de la IA' : TEXTO_TENDENCIA[a.tendencia ?? 'sin_datos']}</strong>
                      <span className={a.estado === 'error' ? 'mer-error' : undefined}>
                        {a.estado === 'error' ? (a.error ?? 'Error') : a.estado === 'revisado' ? `Revisado${a.revisado_por && nombres[a.revisado_por] ? ` por ${nombres[a.revisado_por]}` : ''} · ${ddmm(a.revisado_en)}` : 'Borrador sin revisar'}
                      </span>
                    </div>
                    <Link href={enlace({ analisis: a.id === analisisTodos[0]?.id ? null : a.id })} scroll={false}>Ver</Link>
                  </li>
                ))}
              </ul>
            </div>
          )}
        </aside>
      </div>
    </div>
  );
}
