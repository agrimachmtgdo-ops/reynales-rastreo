import Link from 'next/link';
import { Suspense } from 'react';
import AvisoMercado from '@/componentes/AvisoMercado';
import FormularioAccion from '@/componentes/FormularioAccion';
import SelectorProductoMercado from '@/componentes/SelectorProductoMercado';
import {
  barrasSemanas, comparacionDeSugerencia, detalleComparacion, filasMarcas, ordenIncoterm, parrafos, SEMANAS_GRAFICO, SUBPARTIDA_HARINA,
  TEXTO_CONFIANZA, TEXTO_EXCLUSION, TEXTO_TENDENCIA, textoCrudos, textoPct, tituloComparacion,
  type AnalisisMercado, type ComparacionMercado, type EstadoMercado, type ResumenMercado,
} from '@/lib/mercado';
import { lineaBolivia, lineaSeccion, nombrePaisSunat, textoCosto } from '@/lib/mercado';
import { clavePrecio } from '@/lib/precios';
import { formatoFecha } from '@/lib/pedidos';
import PestanasPrecios from '../PestanasPrecios';
import { revisarAnalisis } from './acciones';
import Competencia from './Competencia';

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

/** Rótulo de la cifra de mercado de una tarjeta. */
const etiquetaMercado = (c: ComparacionMercado) => (c.punto_comparacion === 'CIF' ? 'Competencia (CIF)' : 'Competencia (FOB)');
/** Orden de las tarjetas: CPT, FOB, FCA; dentro de cada uno, por lugar; sin comparación al final. */
const ordenComparacion = (a: ComparacionMercado, b: ComparacionMercado) =>
  Number(a.estado === 'no_comparable') - Number(b.estado === 'no_comparable') || ordenIncoterm(a.incoterm, b.incoterm) || a.lugar.localeCompare(b.lugar);
const textoEstado: Record<string, string> = { revisado: 'Revisado', error: 'Sin análisis', prueba: 'Prueba · no publicado', reemplazado: 'Reemplazado', borrador: 'Borrador · por revisar' };
const claseEstado: Record<string, string> = { revisado: 'mer-chip-nosotros-suave', error: 'mer-chip-error', prueba: 'mer-chip-gris', reemplazado: 'mer-chip-gris', borrador: 'mer-chip-borrador' };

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
  const vigentes = analisisTodos.filter((a) => a.estado !== 'prueba' && a.estado !== 'reemplazado');
  const analisis = analisisTodos.find((a) => a.id === sp.analisis) ?? vigentes[0] ?? null;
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

  const comparaciones = resumen.comparacion.filter((c) => c.subpartida === sub).sort(ordenComparacion);
  const comparacionHarina = resumen.comparacion.filter((c) => c.subpartida === SUBPARTIDA_HARINA);
  const filaFob = comparaciones.find((c) => c.punto_comparacion === 'FOB') ?? comparaciones.find((c) => c.incoterm === 'FOB');
  const listaFob = filaFob?.nuestro_precio ?? null;
  const v2 = resumen.version >= 2;
  const exclusiones = resumen.exclusiones.filter((x) => x.subpartida === sub);
  const lectura = resumen.lecturas.find((l) => l.subpartida === sub);
  const tendencia = resumen.tendencia.find((x) => x.subpartida === sub);
  const claveSug = (s: { incoterm: string; lugar?: string }) => `${s.incoterm}@${s.lugar ?? ''}`;
  const sugerencias = [...(analisis?.sugerencias ?? [])].sort((a, b) => ordenIncoterm(a.incoterm, b.incoterm) || (a.lugar ?? '').localeCompare(b.lugar ?? ''));
  const { barras, lineaRef } = barrasSemanas(resumen, sub, listaFob);
  const ventana = resumen.ventana.find((v) => v.subpartida === sub);
  const marcas = filasMarcas(resumen, sub);
  const MARCAS_VISIBLES = 6;
  const importadores = resumen.importadores.filter((i) => i.subpartida === sub).slice(0, 5);
  const maxImport = Math.max(1, ...importadores.map((i) => i.toneladas));
  const tablaMarcas = (filas: typeof marcas, conCabecera: boolean) => (
    <div className="tabla-desplazable">
      <table className="mer-tabla">
        <thead className={conCabecera ? undefined : 'solo-lector'}><tr><th>Marca</th><th>{v2 ? 'Factura (Incoterm y lugar)' : 'Incoterm y lugar'}</th><th><span className="mer-ancho">Toneladas</span><span className="mer-corto">t</span></th><th>{v2 ? <span title="Valor FOB declarado a la SUNAT: puesto en la frontera de Desaguadero, lado boliviano"><span className="mer-ancho">Puesto en frontera (FOB SUNAT)</span><span className="mer-corto">FOB</span></span> : 'USD/t'}</th><th>Última</th></tr></thead>
        <tbody>
          {filas.map((m) => (
            <tr key={m.clave} className={m.propia ? 'mer-fila-propia' : m.vigilar ? 'mer-fila-vigilar' : undefined}>
              <th scope="row">
                <span className="mer-marca">{m.marca}</span>
                {m.propia && <span className="mer-chip mer-chip-nosotros">Nosotros</span>}
                {m.otroDestino && <span className="mer-chip mer-chip-gris" title="Entrega en otra ciudad del Perú: queda fuera del promedio de mercado">Otro destino</span>}
                {m.excluida && <span className="mer-chip mer-chip-gris" title="Queda fuera del promedio de mercado">{m.excluida === 'marca_importador' ? 'Marca del importador' : m.excluida === 'atipico' ? 'Atípico' : 'Fuera del promedio'}</span>}
                {m.vigilar && <span className="mer-chip mer-chip-oro" title={`Más del ${resumen.umbral} % por debajo del ${v2 ? 'FOB' : 'FCA'} de la competencia`}>Vigilar</span>}
              </th>
              <td>{m.incoterm} {m.lugar}</td>
              <td>{t(m.toneladas)}</td>
              <td className={m.otroDestino || m.excluida ? 'mer-gris' : 'mer-precio'}>{t(m.precio_t)}</td>
              <td className="mer-gris">{ddmm(m.ultima_fecha)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
  const nombreSub = subpartidas.find((s) => s.subpartida === sub)?.nombre ?? sub;
  const ultimaLectura = estado?.ultima_lectura_ok ? formatoFecha(estado.ultima_lectura_ok) : null;
  const crudos = textoCrudos(estado?.crudos ?? null);

  return (
    <div className="pagina-pedidos pagina-precios pagina-mercado">
      {cabecera}

      <div className="mer-filtros">
        <SelectorProductoMercado actual={sub} conservar={{ semanas: sp.semanas, analisis: sp.analisis }}
          productos={subpartidas.map((s) => ({ subpartida: s.subpartida, nombre: s.subpartida === SUBPARTIDA_HARINA ? s.nombre : `${s.nombre} (referencia)` }))} />
        <nav className="segmento-estado" aria-label="Semanas del gráfico">
          {SEMANAS_GRAFICO.map((n) => (
            <Link key={n} href={enlace({ semanas: n === 8 ? null : String(n) })} className={n === semanas ? 'activo' : undefined}>{n} semanas</Link>
          ))}
        </nav>
        <p className="mer-estado-datos">
          <span className="mer-punto" aria-hidden="true" />
          Datos SUNAT hasta el {formatoFecha(resumen.hasta)}{ultimaLectura ? ` · leídos el ${ultimaLectura}` : ''} · próxima lectura mar {proximoMartes(hoy)}
        </p>
        {crudos && (
          <p className={`mer-crudos${crudos.aviso ? ' mer-crudos-aviso' : ''}`} title="Archivos semanales de la SUNAT guardados tal como los publica Aduanet. La SUNAT solo deja unas 8 semanas publicadas.">
            <b>{crudos.cifra}</b> semanas SUNAT aseguradas{crudos.detalle ? ` · ${crudos.detalle}` : ''}
          </p>
        )}
      </div>
      {v2 && (
        <p className="ayuda">
          Cada precio de lista se compara con la SUNAT en el mismo punto: CPT Desaguadero (Perú) con el CIF; FOB y FCA (más el flete hasta la frontera) con el FOB, que ya está puesto en la frontera de Desaguadero, lado boliviano. {resumen.desfase ?? 'Las declaraciones reflejan precios pactados 2 a 6 semanas antes.'}
        </p>
      )}

      {comparaciones.length > 0 ? (
        <div className="mer-comparacion">
          {comparaciones.map((c) => (
            <div key={`${c.incoterm}@${c.lugar_id ?? c.lugar}`}
              className={`mer-tarjeta-comp${c.aviso ? ' mer-aviso' : ''}${c.estado !== 'ok' ? ' mer-sin-comp' : ''}`}>
              <div className="mer-comp-titulo">
                <span>{v2 ? tituloComparacion(c) : `${c.incoterm} frente a ${c.frente_a}`}</span>
                {c.estado === 'ok' && <span className="mer-chip-pct">{textoPct(c.diferencia_pct)}</span>}
                {c.estado === 'falta_tarifa' && <span className="mer-chip mer-chip-oro">Falta tarifa</span>}
              </div>
              <div className="mer-comp-cifras">
                <div><span>Nuestra lista</span><strong>{t(c.nuestro_precio)}</strong></div>
                {c.punto_comparacion === 'FOB_FLETE' && (
                  <div><span>+ flete a frontera</span><b>{c.flete ? `${t(c.flete.usd_t)} = ${t(c.comparable)}` : '—'}</b></div>
                )}
                {c.estado !== 'no_comparable' && <div><span>{v2 ? etiquetaMercado(c) : 'Mercado'}</span><b>{t(c.mercado)}</b></div>}
              </div>
              <span className="mer-comp-detalle">
                {detalleComparacion(c, resumen.umbral)}
                {c.estado === 'ok' && c.mercado_mediana != null && ` · mediana ${t(c.mercado_mediana)}`}
                {c.flete?.tarifa != null && ` · tarifa ${c.flete.tarifa.toLocaleString('es-BO')} Bs/${c.flete.tarifa_tipo} a ${c.flete.tipo_cambio?.toLocaleString('es-BO')} Bs/USD${c.flete.vigente_hasta ? `, vence ${ddmm(c.flete.vigente_hasta)}` : ''}`}
              </span>
            </div>
          ))}
        </div>
      ) : (
        <p className="ayuda">{sub === SUBPARTIDA_HARINA
          ? 'No hay precios de lista vigentes de Harina Integral para comparar. Cárguelos en Lista de precios.'
          : `${nombreSub}: solo datos de la SUNAT (referencia); no se compara con nuestra lista.`}</p>
      )}

      {v2 && lectura && (lectura.a.length > 0 || lectura.b) && (
        <section className="tarjeta mer-tarjeta mer-lecturas" aria-label="Dos lecturas del CPT">
          <h2>Dos lecturas del CPT</h2>
          <div className="mer-lecturas-cuerpo">
            <div>
              <h3>(a) Nuestra lista frente al CIF de la competencia</h3>
              {lectura.a.length === 0 ? <p className="ayuda">No hay lista CPT en Desaguadero (Perú).</p> : lectura.a.map((x) => (
                <p key={x.lugar}>CPT {x.lugar} {t(x.lista)} frente a CIF {t(x.cif_competencia)}: <b>{textoPct(x.diferencia_pct)}</b>. El CIF trae unos 4,5 USD/t de seguro que nuestro CPT no incluye.</p>
              ))}
            </div>
            <div>
              <h3>(b) Mismo campo de la SUNAT</h3>
              {!lectura.b ? <p className="ayuda">Sin ventas propias declaradas en la ventana.</p> : (
                <p>
                  Nuestros clientes declararon {t(lectura.b.toneladas_reynales)} t en {lectura.b.declaraciones_reynales} declaraciones:
                  FOB {t(lectura.b.fob_reynales)} frente a {t(lectura.b.fob_competencia)} (<b>{textoPct(lectura.b.fob_diferencia_pct)}</b>) y
                  CIF {t(lectura.b.cif_reynales)} frente a {t(lectura.b.cif_competencia)} (<b>{textoPct(lectura.b.cif_diferencia_pct)}</b>).
                </p>
              )}
            </div>
          </div>
        </section>
      )}

      <div className="mer-cuerpo">
        <div className="mer-datos">
          <section className="tarjeta mer-tarjeta">
            <div className="mer-tarjeta-cabeza">
              <div>
                <h2>{v2 ? 'Puesto en frontera (FOB SUNAT) por semana' : 'FOB de mercado por semana'}</h2>
                <p className="ayuda">{v2
                  ? `Promedio ponderado por toneladas de la competencia: solo entregas en Desaguadero, sin nuestras ventas, sin marcas del propio importador ni atípicos. Las últimas ${resumen.ventanaSemanas} semanas son la ventana de comparación.`
                  : `Promedio ponderado por toneladas, sin nuestras ventas. Las últimas ${resumen.ventanaSemanas} semanas son la ventana de comparación.`}</p>
              </div>
              <div className="mer-leyenda" aria-hidden="true">
                <span><i className="mer-ley-ventana" />Ventana</span>
                <span><i className="mer-ley-anterior" />Anteriores</span>
                {lineaRef != null && <span><i className="mer-ley-lista" />Nuestra lista FOB{v2 && filaFob?.lugar ? ` ${filaFob.lugar}` : ''} {t(listaFob)}</span>}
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
              <span>
                Ventana ({ddmm(resumen.ventana_desde)}–{ddmm(resumen.hasta)}): {t(ventana?.toneladas)} t · FOB {t(ventana?.fob_t)}{ventana?.fob_mediana != null ? ` (mediana ${t(ventana.fob_mediana)})` : ''} · CIF {t(ventana?.cif_t)}{ventana?.cif_mediana != null ? ` (mediana ${t(ventana.cif_mediana)})` : ''}
                {tendencia && tendencia.sugerida !== 'sin_datos' && ` · última semana ${t(tendencia.fob_ultima)} frente a ${t(tendencia.fob_anteriores)} (${textoPct(tendencia.cambio_pct)})`}
              </span>
              {ventana?.propia_toneladas ? <strong>Nuestras ventas aparte: {t(ventana.propia_toneladas)} t a FOB {t(ventana.propia_fob_t)}{ventana.propia_cif_t != null ? ` · CIF ${t(ventana.propia_cif_t)}` : ''}</strong> : null}
              {!v2 && <span className="mer-gris">{resumen.dudosos.series + resumen.dudosos.items} declaraciones dudosas (fuera de USD 150–1.500 por t)</span>}
            </p>
            {v2 && exclusiones.length > 0 && (
              <details className="mer-ver-mas">
                <summary>Fuera del promedio: {exclusiones.reduce((a, x) => a + x.declaraciones, 0)} declaraciones, {t(exclusiones.reduce((a, x) => a + x.toneladas, 0))} t</summary>
                <ul className="mer-riesgos">
                  {exclusiones.map((x) => (
                    <li key={x.motivo}>
                      <b>{TEXTO_EXCLUSION[x.motivo] ?? x.motivo}{x.motivo === 'atipico' && resumen.atipicoPct != null ? ` (más de ${resumen.atipicoPct} % lejos de la mediana)` : ''}:</b>{' '}
                      {x.declaraciones} declaraciones, {t(x.toneladas)} t{x.fob_prom != null ? ` a ${t(x.fob_prom)}` : ''}{x.importadores ? ` · ${x.importadores}` : ''}
                    </li>
                  ))}
                </ul>
              </details>
            )}
          </section>

          <section className="tarjeta mer-tarjeta">
            <h2>Competencia por marca</h2>
            <p className="ayuda">{v2
              ? `La marca identifica al exportador boliviano. Últimas ${resumen.ventanaSemanas} semanas. El precio es el FOB declarado, ya puesto en la frontera: el Incoterm de la factura es solo el término comercial y no se le suma flete.`
              : `La marca identifica al exportador boliviano. Últimas ${resumen.ventanaSemanas} semanas, precio por tonelada según su Incoterm.`}</p>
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

          <Suspense fallback={<section className="tarjeta mer-tarjeta"><h2>Competencia</h2><p className="ayuda">Cargando la participación por exportador…</p></section>}>
            <Competencia subpartida={sub} nombreProducto={nombreSub} hasta={resumen.hasta} edita={edita}
              nombresSubpartidas={Object.fromEntries(subpartidas.map((s) => [s.subpartida, s.nombre]))} />
          </Suspense>
        </div>

        <aside className="tarjeta mer-analisis" aria-labelledby="titulo-analisis">
          <div className="mer-analisis-cabeza">
            <h2 id="titulo-analisis">Análisis de la IA</h2>
            {analisis && (
              <span className={`mer-chip ${claseEstado[analisis.estado] ?? 'mer-chip-borrador'}`}>{textoEstado[analisis.estado] ?? analisis.estado}</span>
            )}
          </div>
          {!analisis ? (
            <p className="ayuda">Todavía no hay análisis. La IA lo redacta cada martes a las 19:00, después de la lectura de la SUNAT.</p>
          ) : (
            <>
              <p className="mer-meta">Semana al {ddmm(analisis.semana_hasta)} · redactado el {fechaHora(analisis.actualizado_en)}{analisis.modelo ? ' · Claude' : ''}{textoCosto(analisis.costo_usd, analisis.costo_completo) ? ` · costo estimado ${textoCosto(analisis.costo_usd, analisis.costo_completo)}` : ''}{analisis.version < 2 && v2 ? ' · versión anterior (promedio con Lima y Arequipa)' : ''}</p>
              {(analisis.estado === 'prueba' || analisis.estado === 'reemplazado') && (
                <p className="ayuda">{analisis.estado === 'prueba' ? 'Análisis de prueba: no se muestra como el de la semana.' : 'Este análisis fue reemplazado por una versión corregida.'}{' '}
                  {vigentes[0] && vigentes[0].id !== analisis.id && <Link href={enlace({ analisis: null })} scroll={false}>Ver el vigente</Link>}</p>
              )}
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
                        {(ps.length > 1 || analisis.tendencia_detalle || analisis.competidores.length > 0 || analisis.lecturas?.a || analisis.lecturas?.b) && (
                          <details>
                            <summary>Leer análisis completo</summary>
                            {ps.slice(1).map((p, i) => <p key={i}>{p}</p>)}
                            {analisis.tendencia_detalle && <><h3>Tendencia</h3><p>{analisis.tendencia_detalle}</p></>}
                            {analisis.lecturas?.a && <><h3>Lectura (a): lista frente al CIF</h3><p>{analisis.lecturas.a}</p></>}
                            {analisis.lecturas?.b && <><h3>Lectura (b): mismo campo de la SUNAT</h3><p>{analisis.lecturas.b}</p></>}
                            {analisis.competidores.length > 0 && (
                              <>
                                <h3>Competidores</h3>
                                <ul>{analisis.competidores.map((c, i) => <li key={i}><b>{c.marca}</b> (factura {c.incoterm} {c.lugar}{c.precio_t != null ? `, ${c.tipo_valor ? `${c.tipo_valor} ` : ''}${t(c.precio_t)}` : ''}): {c.comentario}</li>)}</ul>
                              </>
                            )}
                          </details>
                        )}
                      </div>
                    );
                  })()}

                  {analisis.sugerencias.length > 0 && (
                    <div className="mer-bloque">
                      <h3>{analisis.version >= 2 ? 'Rango sugerido por precio de lista' : 'Rango sugerido por Incoterm'}</h3>
                      {sugerencias.map((s) => {
                        const c = comparacionDeSugerencia(s, comparacionHarina);
                        const fuera = c?.nuestro_precio != null && (c.nuestro_precio < s.precio_minimo || c.nuestro_precio > s.precio_maximo);
                        const referencia = c?.punto_comparacion === 'CIF' ? 'CIF' : c?.punto_comparacion ? 'FOB' : 'mercado';
                        return (
                          <div key={claveSug(s)} className={`mer-rango${c?.aviso ? ' mer-rango-aviso' : ''}`} title={s.justificacion}>
                            <span className="mer-rango-inc">{s.incoterm}</span>
                            <div>
                              <strong>{t(s.precio_minimo)} – {t(s.precio_maximo)}{s.lugar ? <small> · {s.lugar}</small> : null}</strong>
                              <span>{c?.nuestro_precio != null ? `Lista hoy ${t(c.nuestro_precio)}` : 'Sin precio de lista'}{c?.mercado != null ? ` · ${referencia} ${t(c.mercado)}` : ''}{c?.punto_comparacion === 'FOB_FLETE' && c.flete ? ` (con flete ${t(c.flete.usd_t)})` : ''}{fuera ? ' · fuera del rango' : ''}</span>
                            </div>
                          </div>
                        );
                      })}
                      <details className="mer-justificacion">
                        <summary>Por qué estos rangos</summary>
                        <ul>{sugerencias.map((s) => <li key={claveSug(s)}><b>{s.incoterm}{s.lugar ? ` ${s.lugar}` : ''}:</b> {s.justificacion}</li>)}</ul>
                      </details>
                      {(edita || propone) && productoHarina && (
                        <p className="mer-acciones-rango">
                          {sugerencias.map((s) => {
                            const c = comparacionDeSugerencia(s, comparacionHarina);
                            return (
                              <Link key={claveSug(s)} href={`/precios?p=${productoHarina}&i=${encodeURIComponent(c?.lugar_id ? clavePrecio(s.incoterm, c.lugar_id) : s.incoterm)}#panel-precio`}>
                                {edita ? 'Cargar' : 'Proponer'} {s.incoterm}{s.lugar ? ` ${s.lugar}` : ''}
                              </Link>
                            );
                          })}
                          <span className="mer-gris">{edita ? 'Abre la lista de precios para cargar el nuevo precio.' : 'Abre la lista de precios para enviar su propuesta.'}</span>
                        </p>
                      )}
                    </div>
                  )}

                  {(analisis.productos?.length ?? 0) > 0 && (
                    <div className="mer-bloque mer-productos">
                      <h3>Por producto (todas las aduanas del Perú)</h3>
                      <p className="ayuda">
                        {analisis.productos![0]?.desde && analisis.productos![0]?.hasta
                          ? `Del ${ddmm(analisis.productos![0].desde)} al ${ddmm(analisis.productos![0].hasta)}, 4 semanas, todas las aduanas. `
                          : 'Últimas 4 semanas, todas las aduanas. '}
                        La soya de arriba es solo Desaguadero y usa 8 semanas; las dos ventanas terminan el mismo día. Los precios de comparación no cuentan nuestras propias ventas.
                      </p>
                      {analisis.productos!.map((p) => (
                        <details key={p.subpartida} className="mer-producto">
                          <summary><b>{p.producto}</b>{p.planta ? <small> · {p.planta}</small> : null}<span>{lineaSeccion(p)}</span></summary>
                          {p.comentario && <p>{p.comentario}</p>}
                          {p.comentario_bolivia && <p><b>Bolivia:</b> {p.comentario_bolivia}</p>}
                          {lineaBolivia(p) && <p className="mer-gris">{lineaBolivia(p)}</p>}
                          {p.comentario_punto && <p><b>Punto de comparación{p.punto_comparacion ? ` (${p.punto_comparacion.nombre})` : ''}:</b> {p.comentario_punto}</p>}
                          {p.oportunidad && <p><b>Para mirar:</b> {p.oportunidad}</p>}
                          {p.toneladas > 0 && (
                            <p className="mer-gris">
                              {p.declaraciones} declaraciones · CIF {t(p.cif_t)} USD/t
                              {p.toneladas_anterior != null ? ` · antes ${t(p.toneladas_anterior)} t` : ''}
                              {p.importadores.length > 0 ? ` · importadores: ${p.importadores.map((i) => `${i.nombre} (${t(i.toneladas)} t${i.es_cliente ? ', cliente nuestro' : ''})`).join(', ')}` : ''}
                              {p.origenes.length > 0 ? ` · orígenes: ${p.origenes.map((o) => `${nombrePaisSunat(o.pais)} ${t(o.participacion_pct)} %`).join(', ')}` : ''}
                            </p>
                          )}
                        </details>
                      ))}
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
                ) : analisis.estado === 'prueba' ? (
                  <p className="ayuda">Es una prueba: no se revisa ni reemplaza al análisis de la semana.</p>
                ) : analisis.estado === 'reemplazado' ? (
                  <p className="ayuda">Reemplazado por la versión corregida{analisis.revisado_en ? `; se había revisado el ${fechaHora(analisis.revisado_en)}` : ''}.</p>
                ) : (
                  <p className="ayuda">No hay nada que revisar esta semana. Se reintenta el próximo martes.</p>
                )}
                <p className="mer-nota-ia">La IA solo sugiere: una persona decide. Ningún precio cambia solo; para cambiar la lista se usa «Cargar precio» o «Proponer precio».</p>
              </div>
            </>
          )}

          {vigentes.filter((a) => a.id !== analisis?.id).length > 0 && (
            <div className="mer-bloque">
              <h3>Análisis anteriores</h3>
              <ul className="mer-anteriores">
                {vigentes.filter((a) => a.id !== analisis?.id).map((a) => (
                  <li key={a.id}>
                    <div>
                      <strong>Semana al {ddmm(a.semana_hasta)} · {a.estado === 'error' ? 'Sin respuesta de la IA' : TEXTO_TENDENCIA[a.tendencia ?? 'sin_datos']}</strong>
                      <span className={a.estado === 'error' ? 'mer-error' : undefined}>
                        {a.estado === 'error' ? (a.error ?? 'Error') : a.estado === 'revisado' ? `Revisado${a.revisado_por && nombres[a.revisado_por] ? ` por ${nombres[a.revisado_por]}` : ''} · ${ddmm(a.revisado_en)}` : 'Borrador sin revisar'}
                      </span>
                    </div>
                    <Link href={enlace({ analisis: a.id === vigentes[0]?.id ? null : a.id })} scroll={false}>Ver</Link>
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
