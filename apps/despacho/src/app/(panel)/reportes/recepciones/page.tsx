import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import { esMateriaPrima, fechaHora, textoGrado, type Recepcion } from '@/lib/recepciones';
import {
  consultaFiltros, dec1, kgEntero, leerFiltros, liquidoDe, pct1, porGrupo, recibida, resumenAditivos, serie, textoDecision,
  textoPeriodo, toneladas, totales, variacionRel,
} from '@/lib/recepcionesReportes';
import { cargarConAnterior, cargarMetasRecepcion, opcionesFiltro } from '@/lib/recepcionesReportesServidor';
import NavReportes from '@/componentes/NavReportes';
import GraficoRecepciones from '@/componentes/GraficoRecepciones';
import { AccionesRecepcionesReporte, BarraRecepcionesReporte, SinAccesoPlanta } from '@/componentes/BarraRecepcionesReporte';

export const dynamic = 'force-dynamic';

const RUTA = '/reportes/recepciones';
const DETALLE = 30;

/** Planta · Recepciones (RR1): resumen de soya y aditivos recibidos (diseño Subframe «Recepciones - v1 Resumen»). */
export default async function PaginaReporteRecepciones({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltros(p, hoy);
  const verTodo = p.ver === 'todo';
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const nav = (acciones?: React.ReactNode) => (
    <NavReportes activa="recepciones" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta}
      titulo="Resumen de recepciones" descripcion="Soya y aditivos recibidos en planta, con su calidad y descuentos. Cifras en kg." acciones={acciones} />
  );
  if (!permisos.veReportesPlanta) return <><AvisoLectura />{nav()}<SinAccesoPlanta /></>;

  const [{ filas, anteriores, error }, opciones, { metas }] = await Promise.all([
    cargarConAnterior(supabase, f), opcionesFiltro(supabase, f), cargarMetasRecepcion(supabase),
  ]);
  // Si se eligieron solo aditivos, las cifras de arriba son de esos productos; si no, de la soya.
  const soloAditivos = f.productos.length > 0 && f.productos.every((id) => opciones.productos.find((x) => x.id === id)?.tipo === 'aditivo');
  const principal = (rs: Recepcion[]) => rs.filter((r) => (soloAditivos ? r.tipo === 'aditivo' : esMateriaPrima(r.tipo)));
  const t = totales(principal(filas));
  const ta = totales(principal(anteriores));
  const cambioNeto = variacionRel(t.netoKg, ta.netoKg);
  const proveedores = new Set(principal(filas).filter((r) => recibida(r)).map((r) => r.proveedor_id)).size;
  const productos = porGrupo(principal(filas), 'producto');
  const aditivos = resumenAditivos(filas);
  const datos = serie(principal(filas), f);
  const detalle = [...filas].filter((r) => r.estado !== 'en_planta').reverse();
  const nombre = soloAditivos ? 'Aditivos recibidos' : 'Soya recibida';

  const gradoOk = t.grado == null ? null : t.grado >= metas.grado;
  const rechOk = t.pctRechazos == null ? null : t.pctRechazos * 100 <= metas.rechazos_pct;
  const condOk = t.pctCondicion == null ? null : t.pctCondicion * 100 <= metas.condicion_pct;
  const sobreMeta = Math.max(0, t.rechazados - Math.floor((metas.rechazos_pct / 100) * t.camiones));
  const enlace = (cambios: Parameters<typeof consultaFiltros>[1]) => `${RUTA}?${consultaFiltros(f, cambios)}`;
  const n = (x: number) => x.toLocaleString('es-BO', { maximumFractionDigits: 1 });

  return (
    <>
      <AvisoLectura />
      {nav(<AccionesRecepcionesReporte base={RUTA} f={f} />)}
      <BarraRecepcionesReporte ruta={RUTA} f={f} opciones={opciones} hoy={hoy} />
      {error && <p className="mensaje-error tarjeta">No se pudieron leer las recepciones: {error}</p>}
      {t.camiones > 0 && t.camiones < MINIMO_REPRESENTATIVO && (
        <p className="clave-aviso rr-aviso">Pocos datos todavía ({t.camiones} camión{t.camiones === 1 ? '' : 'es'} en el período): los porcentajes pueden cambiar mucho con cada recepción.</p>
      )}

      <section className="rr-cifras" aria-label="Cifras del período">
        <article className="rr-cifra rr-cifra-verde">
          <h3>{nombre} · neto físico</h3>
          <p className="rr-cifra-valor">{toneladas(t.netoKg)}<small>t</small></p>
          {cambioNeto != null && (
            <p className={`rr-cambio ${cambioNeto >= 0 ? 'sube' : 'baja'}`}>{cambioNeto >= 0 ? '↑' : '↓'} {pct1(Math.abs(cambioNeto))} frente al período anterior</p>
          )}
          <p className="rr-cifra-pie">{t.recibidos} camión{t.recibidos === 1 ? '' : 'es'} · {proveedores} proveedor{proveedores === 1 ? '' : 'es'}{t.enPlanta ? ` · ${t.enPlanta} en planta` : ''}</p>
        </article>
        <article className="rr-cifra">
          <h3>Peso líquido</h3>
          <p className="rr-cifra-valor">{toneladas(t.liquidoKg)}<small>t</small></p>
          <p className="rr-cifra-oro">Descuento {kgEntero(t.descuentoKg)} kg{t.netoKg > 0 ? ` (${pct1(t.descuentoKg / t.netoKg)})` : ''}</p>
          <p className="rr-cifra-pie">Neto × grado ÷ 100 · base de pago</p>
        </article>
        <article className={`rr-cifra ${gradoOk == null ? '' : gradoOk ? 'cumple' : 'bajo'}`}>
          <h3>Grado promedio</h3>
          <p className="rr-cifra-valor">{t.grado == null ? '—' : textoGrado(Math.round(t.grado * 100) / 100)}</p>
          <div className="rr-barra" aria-hidden="true"><span style={{ width: `${Math.min(100, Math.max(0, t.grado ?? 0))}%` }} /></div>
          <p className="rr-meta"><strong>{gradoOk == null ? 'Sin datos' : gradoOk ? 'Cumple la meta' : 'Bajo la meta'}</strong><span>Meta ≥ {n(metas.grado)}</span></p>
        </article>
        <article className={`rr-cifra ${rechOk == null ? '' : rechOk ? 'cumple' : 'bajo'}`}>
          <h3>Rechazos</h3>
          <p className="rr-cifra-valor">{pct1(t.pctRechazos)}</p>
          <div className="rr-barra" aria-hidden="true"><span style={{ width: `${Math.min(100, ((t.pctRechazos ?? 0) * 100) / Math.max(metas.rechazos_pct * 2, 1) * 100)}%` }} /></div>
          <p className="rr-meta">
            <strong>{rechOk == null ? 'Sin datos' : rechOk ? `${t.rechazados} de ${t.camiones} camiones` : `${sobreMeta} camión${sobreMeta === 1 ? '' : 'es'} sobre la meta`}</strong>
            <span>Meta ≤ {n(metas.rechazos_pct)} %</span>
          </p>
        </article>
        <article className="rr-cifra informativo">
          <h3>Humedad media</h3>
          <p className="rr-cifra-valor">{t.humedad == null ? '—' : `${dec1(t.humedad)} %`}</p>
          <p className={condOk === false ? 'rr-cifra-rojo' : 'rr-cifra-oro'}>{t.condicion} aceptado{t.condicion === 1 ? '' : 's'} con condición{t.pctCondicion != null ? ` (${pct1(t.pctCondicion)}, meta ≤ ${n(metas.condicion_pct)} %)` : ''}</p>
          <p className="rr-cifra-pie">Ponderada por kg{t.impurezas != null ? ` · impurezas ${dec1(t.impurezas)} %` : ''}</p>
        </article>
      </section>

      <div className="rr-dos">
        <section className="rr-tarjeta rr-tarjeta-grafico">
          <div className="rr-tarjeta-cabeza">
            <div>
              <h2>Toneladas recibidas por {f.agrupar === 'dia' ? 'día' : f.agrupar}</h2>
              <p>Neto físico: verde el peso líquido y dorado el descuento. Al pasar el cursor: camiones y grado.</p>
            </div>
            <nav className="rr-segmento no-imprimir" aria-label="Agrupar por">
              {(['dia', 'semana', 'mes'] as const).map((a) => (
                <Link key={a} href={enlace({ agrupar: a })} className={f.agrupar === a ? 'activo' : undefined} aria-current={f.agrupar === a ? 'true' : undefined}>
                  {a === 'dia' ? 'Día' : a === 'semana' ? 'Semana' : 'Mes'}
                </Link>
              ))}
            </nav>
          </div>
          {t.recibidos ? <GraficoRecepciones datos={datos} /> : <p className="rr-sin-datos">No hay recepciones con estos filtros en {textoPeriodo(f)}.</p>}
        </section>

        <section className="rr-tarjeta">
          <h2>Por producto</h2>
          {productos.length === 0 && <p className="rr-sin-datos">Sin recepciones.</p>}
          <ul className="rr-productos">
            {productos.map((g) => (
              <li key={g.id}>
                <div><strong>{g.nombre}</strong><strong>{toneladas(g.netoKg)} t</strong></div>
                <small>{g.recibidos} camión{g.recibidos === 1 ? '' : 'es'} · grado {g.grado == null ? '—' : textoGrado(Math.round(g.grado * 100) / 100)} · líquido {toneladas(g.liquidoKg)} t{g.rechazados ? ` · ${g.rechazados} rechazado${g.rechazados === 1 ? '' : 's'}` : ''}</small>
              </li>
            ))}
          </ul>
          {!soloAditivos && (
            <div className="rr-aditivos">
              <h3>Aditivos</h3>
              <p><span>Recibidos</span><strong>{aditivos.recibidos} · {kgEntero(aditivos.kg)} kg</strong></p>
              <p><span>En cuarentena</span><strong className={aditivos.cuarentena ? 'oro' : undefined}>{aditivos.cuarentena} · {kgEntero(aditivos.cuarentenaKg)} kg</strong></p>
              <p><span>Rechazados</span><strong className={aditivos.rechazados ? 'rojo' : undefined}>{aditivos.rechazados}</strong></p>
            </div>
          )}
        </section>
      </div>

      <section className="rr-tarjeta rr-detalle">
        <div className="rr-tarjeta-cabeza">
          <div>
            <h2>Detalle por camión</h2>
            <p>{detalle.length} recepcion{detalle.length === 1 ? '' : 'es'} con los filtros elegidos · de la más reciente a la más antigua{t.anuladas ? ` · ${t.anuladas} anulada${t.anuladas === 1 ? '' : 's'} (no suman)` : ''}</p>
          </div>
          {detalle.length > DETALLE && !verTodo && <Link className="no-imprimir" href={`${enlace({})}&ver=todo`}>Ver las {detalle.length} ›</Link>}
        </div>
        <div className="tabla-desplazable">
          <table className="rr-tabla">
            <thead><tr><th>Fecha</th><th>Lote</th><th>Guía</th><th>Proveedor · producto</th><th className="numero">Neto (kg)</th><th className="numero">Grado</th><th className="numero">Líquido (kg)</th><th>Decisión</th></tr></thead>
            <tbody>
              {(verTodo ? detalle : detalle.slice(0, DETALLE)).map((r) => {
                const d = textoDecision(r);
                const ok = recibida(r);
                const grado = ok && Number(r.neto_kg) > 0 ? (r.grado != null ? Number(r.grado) : (100 * liquidoDe(r)) / Number(r.neto_kg)) : null;
                return (
                  <tr key={r.id} className={r.anulada_en ? 'rr-anulada' : undefined}>
                    <td><Link href={`/produccion/recepciones/${r.id}`}>{fechaHora(r.fecha)}</Link></td>
                    <td><strong>{r.lote?.codigo ?? '—'}</strong></td>
                    <td>{r.guia ?? '—'}</td>
                    <td>{r.proveedor?.nombre ?? '—'} · {r.producto?.nombre ?? '—'}</td>
                    <td className="numero">{ok ? kgEntero(Number(r.neto_kg)) : r.estado === 'rechazada' ? '0' : '—'}</td>
                    <td className={`numero${grado != null && grado < metas.grado ? ' rr-oro' : ''}`}>{grado == null ? '—' : textoGrado(Math.round(grado * 100) / 100)}</td>
                    <td className="numero"><strong>{ok ? kgEntero(liquidoDe(r)) : r.estado === 'rechazada' ? '0' : '—'}</strong></td>
                    <td><span className={`rp-pildora ${d.clase === 'verde' ? '' : d.clase}`}>{d.texto}</span></td>
                  </tr>
                );
              })}
              {!detalle.length && <tr><td colSpan={8} className="rr-sin-datos">No hay recepciones con estos filtros.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>
      <p className="ayuda no-imprimir">
        Las metas (grado ≥ {n(metas.grado)}, rechazos ≤ {n(metas.rechazos_pct)} %, con condición ≤ {n(metas.condicion_pct)} %) las fija el administrador en <Link href="/reportes/indicadores#metas-recepcion">Indicadores y metas</Link>.
        El Excel trae dos hojas (Resumen y Detalle con los 8 rubros); el PDF y la impresión llevan los filtros, la fecha y quién lo generó.
      </p>
    </>
  );
}
