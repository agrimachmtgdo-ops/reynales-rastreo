import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import { NOMBRE_RUBRO, RUBROS, fechaHora, placaTexto, textoGrado } from '@/lib/recepciones';
import {
  baseProveedores, consultaFiltros, dec1, kgEntero, leerFiltros, liquidoDe, pct1, porGrupo, recibida, rubroPrincipal, textoDecision, textoPeriodo,
  toneladas, totales,
} from '@/lib/recepcionesReportes';
import { cargarRecepciones, cargarMetasRecepcion, opcionesFiltro } from '@/lib/recepcionesReportesServidor';
import NavReportes from '@/componentes/NavReportes';
import { AccionesRecepcionesReporte, BarraRecepcionesReporte, SinAccesoPlanta } from '@/componentes/BarraRecepcionesReporte';

export const dynamic = 'force-dynamic';

const RUTA = '/reportes/recepciones/proveedores';
const g2 = (g: number | null) => (g == null ? '—' : textoGrado(Math.round(g * 100) / 100));

/** Planta · Proveedores (RR2): ranking por peso líquido y ficha del proveedor con su PDF (diseño «Recepciones - v1 Proveedores»). */
export default async function PaginaProveedoresRecepcion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltros(p, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const uno = f.proveedores.length === 1;
  const nav = (titulo: string, acciones?: React.ReactNode, descripcion = 'Quién entrega más y quién entrega mejor. Ordenado por peso líquido (neto × grado ÷ 100).') => (
    <NavReportes activa="proveedores-planta" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta}
      titulo={titulo} descripcion={descripcion} acciones={acciones} />
  );
  if (!permisos.veReportesPlanta) return <><AvisoLectura />{nav('Proveedores')}<SinAccesoPlanta /></>;

  const [{ filas, error }, opciones, { metas }] = await Promise.all([cargarRecepciones(supabase, f), opcionesFiltro(supabase, f), cargarMetasRecepcion(supabase)]);
  const base = baseProveedores(filas, f, opciones.productos);
  const deAditivos = base.some((r) => r.tipo === 'aditivo');
  const ranking = porGrupo(base, 'proveedor');
  const t = totales(base);
  const proveedor = uno ? opciones.proveedores.find((x) => x.id === f.proveedores[0]) : undefined;
  const enlaceProv = (id: string) => `${RUTA}?${consultaFiltros(f, { proveedores: [id] })}`;
  const titulo = uno ? `Resumen de ${proveedor?.nombre ?? 'proveedor'}` : `Proveedores de ${deAditivos ? 'aditivos' : 'soya'}`;
  const camiones = [...base].filter((r) => r.estado !== 'en_planta').reverse();

  return (
    <>
      <AvisoLectura />
      {nav(titulo, <AccionesRecepcionesReporte base={RUTA} f={f} pdfTexto={uno ? 'PDF del proveedor' : 'PDF'} />,
        uno ? 'Camiones, calidad y descuentos del proveedor en el período, con su resumen imprimible para entregarle.' : undefined)}
      <BarraRecepcionesReporte ruta={RUTA} f={f} opciones={opciones} hoy={hoy} />
      {error && <p className="mensaje-error tarjeta">No se pudieron leer las recepciones: {error}</p>}
      {t.camiones > 0 && t.camiones < MINIMO_REPRESENTATIVO && (
        <p className="clave-aviso rr-aviso">Pocos datos todavía ({t.camiones} camión{t.camiones === 1 ? '' : 'es'}): el grado promedio y los porcentajes pueden cambiar mucho con cada recepción.</p>
      )}

      {!uno && (
        <section className="rr-tarjeta rr-detalle">
          <div className="rr-tarjeta-cabeza">
            <div>
              <h2>Ranking de proveedores · {textoPeriodo(f)}</h2>
              <p>Toque un proveedor para ver su ficha y descargar su resumen en PDF (hoja carta con firmas).</p>
            </div>
          </div>
          <div className="tabla-desplazable">
            <table className="rr-tabla">
              <thead><tr>
                <th>#</th><th>Proveedor</th><th className="numero">Camiones</th><th className="numero">Neto (t)</th><th className="numero">Líquido (t)</th>
                <th>Grado promedio</th><th>Con castigo</th><th>Rubro que más castiga</th><th className="numero">Rechazos</th>
              </tr></thead>
              <tbody>
                {ranking.map((g, i) => {
                  const rp = rubroPrincipal(g);
                  const bajo = g.grado != null && g.grado < metas.grado;
                  return (
                    <tr key={g.id}>
                      <td className="rr-puesto">{i + 1}</td>
                      <td><Link href={enlaceProv(g.id)} className="rr-proveedor"><strong>{g.nombre}</strong><small>{[g.codigo, g.zona].filter(Boolean).join(' · ')}</small></Link></td>
                      <td className="numero">{g.recibidos}</td>
                      <td className="numero">{toneladas(g.netoKg)}</td>
                      <td className="numero"><strong>{toneladas(g.liquidoKg)}</strong></td>
                      <td>
                        <span className={`rr-grado${bajo ? ' bajo' : ''}`}>
                          <span className="rr-barra" aria-hidden="true"><span style={{ width: `${Math.max(0, Math.min(100, ((g.grado ?? 0) - 80) * 5))}%` }} /></span>
                          <strong>{g2(g.grado)}</strong>
                        </span>
                      </td>
                      <td>{g.recibidos ? `${g.conCastigo} de ${g.recibidos} (${pct1(g.conCastigo / g.recibidos)})` : '—'}</td>
                      <td>{rp ? rp.nombre : '—'}</td>
                      <td className="numero">{g.rechazados ? <span className="rp-pildora rojo">{g.rechazados}</span> : '0'}</td>
                    </tr>
                  );
                })}
                {!ranking.length && <tr><td colSpan={9} className="rr-sin-datos">No hay recepciones con estos filtros en {textoPeriodo(f)}.</td></tr>}
              </tbody>
              {ranking.length > 1 && (
                <tfoot><tr>
                  <td /><td><strong>Total</strong></td><td className="numero">{t.recibidos}</td><td className="numero">{toneladas(t.netoKg)}</td>
                  <td className="numero"><strong>{toneladas(t.liquidoKg)}</strong></td><td><strong>{g2(t.grado)}</strong></td>
                  <td>{t.recibidos ? `${t.conCastigo} de ${t.recibidos}` : '—'}</td><td>{rubroPrincipal(t)?.nombre ?? '—'}</td><td className="numero">{t.rechazados}</td>
                </tr></tfoot>
              )}
            </table>
          </div>
        </section>
      )}

      {uno && (
        <>
          <p className="no-imprimir"><Link href={`${RUTA}?${consultaFiltros(f, { proveedores: [] })}`}>‹ Volver al ranking de proveedores</Link></p>
          <section className="rr-ficha">
            <div className="rr-ficha-nombre">
              <h2>{proveedor?.nombre ?? 'Proveedor'}</h2>
              <p>{[proveedor?.codigo, proveedor?.zona].filter(Boolean).join(' · ')} · {textoPeriodo(f)}</p>
            </div>
            <dl className="rr-ficha-datos">
              <div><dt>Camiones</dt><dd>{t.recibidos}{t.rechazados ? <small> + {t.rechazados} rechazado{t.rechazados === 1 ? '' : 's'}</small> : null}</dd></div>
              <div><dt>Neto físico</dt><dd>{kgEntero(t.netoKg)} kg</dd></div>
              <div><dt>Descuento</dt><dd className="rr-oro">{kgEntero(t.descuentoKg)} kg</dd></div>
              <div><dt>Peso líquido</dt><dd className="rr-verde">{kgEntero(t.liquidoKg)} kg</dd></div>
              <div><dt>Grado</dt><dd>{g2(t.grado)}</dd></div>
            </dl>
          </section>
          <div className="rr-dos">
            <section className="rr-tarjeta rr-detalle">
              <div className="rr-tarjeta-cabeza"><div><h2>Camiones del período</h2><p>De la más reciente a la más antigua</p></div></div>
              <div className="tabla-desplazable">
                <table className="rr-tabla">
                  <thead><tr><th>Fecha</th><th>Placa · guía</th><th className="numero">Neto kg</th><th className="numero">Hum. %</th><th className="numero">Imp. %</th><th className="numero">Grado</th><th className="numero">Líquido kg</th><th>Decisión</th></tr></thead>
                  <tbody>
                    {camiones.map((r) => {
                      const ok = recibida(r);
                      const d = textoDecision(r);
                      const gr = ok && Number(r.neto_kg) > 0 ? (r.grado != null ? Number(r.grado) : (100 * liquidoDe(r)) / Number(r.neto_kg)) : null;
                      return (
                        <tr key={r.id} className={r.anulada_en ? 'rr-anulada' : undefined}>
                          <td><Link href={`/produccion/recepciones/${r.id}`}>{fechaHora(r.fecha)}</Link></td>
                          <td>{placaTexto(r.placa)}{r.guia ? ` · ${r.guia}` : ''}</td>
                          <td className="numero">{ok ? kgEntero(Number(r.neto_kg)) : '0'}</td>
                          <td className="numero">{dec1(Number(r.humedad_pct))}</td>
                          <td className="numero">{r.impurezas_pct == null ? '—' : dec1(Number(r.impurezas_pct))}</td>
                          <td className={`numero${gr != null && gr < metas.grado ? ' rr-oro' : ''}`}>{g2(gr)}</td>
                          <td className="numero"><strong>{ok ? kgEntero(liquidoDe(r)) : '0'}</strong></td>
                          <td><span className={`rp-pildora ${d.clase === 'verde' ? '' : d.clase}`}>{d.texto}</span></td>
                        </tr>
                      );
                    })}
                    {!camiones.length && <tr><td colSpan={8} className="rr-sin-datos">Este proveedor no tiene recepciones con estos filtros.</td></tr>}
                  </tbody>
                </table>
              </div>
            </section>
            <section className="rr-tarjeta">
              <h2>Descuento por rubro</h2>
              <ul className="rr-productos">
                {RUBROS.filter((r) => (t.rubros[r] ?? 0) > 0).map((r) => (
                  <li key={r}><div><strong>{NOMBRE_RUBRO[r]}</strong><strong>{kgEntero(t.rubros[r]!)} kg</strong></div>
                    <small>{t.descuentoKg > 0 ? `${pct1(t.rubros[r]! / t.descuentoKg)} del descuento` : ''}</small></li>
                ))}
                {t.sinDetalleKg > 0 && <li><div><strong>Sin detalle por rubro</strong><strong>{kgEntero(t.sinDetalleKg)} kg</strong></div></li>}
                {t.descuentoKg <= 0 && <li className="rr-sin-datos">Sin descuentos en el período.</li>}
              </ul>
              <a className="boton rr-ancho no-imprimir" href={`${RUTA}/pdf?${consultaFiltros(f)}`} target="_blank" rel="noopener">Resumen del proveedor (PDF carta)</a>
              <p className="ayuda">Con la tabla aplicada y firmas de recepción y del proveedor. Documento informativo en kg; no es una liquidación de pago.</p>
            </section>
          </div>
        </>
      )}
      {!uno && f.proveedores.length > 1 && <p className="ayuda">Comparando {f.proveedores.length} proveedores. Elija uno solo para ver su ficha y su resumen en PDF.</p>}
    </>
  );
}
