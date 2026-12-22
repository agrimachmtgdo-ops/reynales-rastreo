import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import { NOMBRE_RUBRO, RUBROS, fechaHora } from '@/lib/recepciones';
import {
  baseProveedores, condicionesYRechazos, humedadPorTramo, kgEntero, leerFiltros, pct1, problemasTexto, textoDecision, textoPeriodo, totales,
  type RecepcionReporte,
} from '@/lib/recepcionesReportes';
import { cargarRecepciones, opcionesFiltro } from '@/lib/recepcionesReportesServidor';
import NavReportes from '@/componentes/NavReportes';
import { AccionesRecepcionesReporte, BarraRecepcionesReporte, SinAccesoPlanta } from '@/componentes/BarraRecepcionesReporte';

export const dynamic = 'force-dynamic';

const RUTA = '/reportes/recepciones/calidad';
/** Rubros menores que se agrupan en una sola fila (como en el diseño). */
const MENORES = ['calor', 'otros_colores', 'enfermedades'] as const;

/** Planta · Calidad y castigos (RR3): kg descontados por rubro, humedad al llegar, condiciones y rechazos. */
export default async function PaginaCalidadRecepcion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltros(p, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const nav = (acciones?: React.ReactNode) => (
    <NavReportes activa="calidad-planta" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos} vePlanta={permisos.veReportesPlanta}
      titulo="Calidad y castigos" descripcion="Qué rubros nos cuestan más kilos y dónde se aplicaron condiciones o rechazos." acciones={acciones} />
  );
  if (!permisos.veReportesPlanta) return <><AvisoLectura />{nav()}<SinAccesoPlanta /></>;

  const [{ filas, error }, opciones] = await Promise.all([cargarRecepciones(supabase, f), opcionesFiltro(supabase, f)]);
  const soya = baseProveedores(filas, { productos: [] }, opciones.productos) as RecepcionReporte[];
  const t = totales(soya);
  const hum = humedadPorTramo(soya);
  const cr = condicionesYRechazos(soya);
  const filasRubro = [
    ...RUBROS.filter((r) => !(MENORES as readonly string[]).includes(r)).map((r) => ({ id: r, nombre: NOMBRE_RUBRO[r], kg: t.rubros[r] ?? 0, menor: false })),
    { id: 'menores', nombre: 'Calor, otros colores, enfermedades', kg: MENORES.reduce((s, r) => s + (t.rubros[r] ?? 0), 0), menor: true },
    ...(t.sinDetalleKg > 0 ? [{ id: 'sin', nombre: 'Sin detalle por rubro', kg: t.sinDetalleKg, menor: true }] : []),
  ].sort((a, b) => Number(a.menor) - Number(b.menor) || b.kg - a.kg);
  const mayor = Math.max(1, ...filasRubro.map((x) => x.kg));
  const mayorTramo = Math.max(1, ...hum.tramos.map((x) => x.camiones));

  return (
    <>
      <AvisoLectura />
      {nav(<AccionesRecepcionesReporte base={RUTA} f={f} />)}
      <BarraRecepcionesReporte ruta={RUTA} f={f} opciones={opciones} hoy={hoy} />
      {error && <p className="mensaje-error tarjeta">No se pudieron leer las recepciones: {error}</p>}
      {t.camiones > 0 && t.camiones < MINIMO_REPRESENTATIVO && (
        <p className="clave-aviso rr-aviso">Pocos datos todavía ({t.camiones} camión{t.camiones === 1 ? '' : 'es'}): los porcentajes pueden cambiar mucho con cada recepción.</p>
      )}

      <div className="rr-dos">
        <section className="rr-tarjeta">
          <div className="rr-tarjeta-cabeza"><div>
            <h2>Kilos descontados por rubro</h2>
            <p>Soya · total {kgEntero(t.descuentoKg)} kg{t.netoKg > 0 ? ` (${pct1(t.descuentoKg / t.netoKg)} del neto)` : ''} · {textoPeriodo(f)}</p>
          </div></div>
          {t.descuentoKg <= 0 ? <p className="rr-sin-datos">Sin descuentos con estos filtros.</p> : (
            <ul className="rr-barras">
              {filasRubro.map((x) => (
                <li key={x.id} className={x.menor ? 'menor' : undefined}>
                  <span className="rr-barras-nombre">{x.nombre}</span>
                  <span className="rr-barras-pista" aria-hidden="true"><span style={{ width: `${(100 * x.kg) / mayor}%` }} /></span>
                  <span className="rr-barras-valor"><strong>{kgEntero(x.kg)} kg</strong> · {pct1(x.kg / t.descuentoKg)}</span>
                </li>
              ))}
            </ul>
          )}
        </section>

        <section className="rr-tarjeta">
          <div className="rr-tarjeta-cabeza"><div>
            <h2>Humedad al llegar</h2>
            <p>Camiones por tramo · tolerancia 13 % · máximo 25 %</p>
          </div></div>
          <ul className="rr-barras rr-barras-humedad">
            {hum.tramos.map((x, i) => (
              <li key={x.id} className={`tramo-${i}`}>
                <span className="rr-barras-nombre">{x.texto}</span>
                <span className="rr-barras-pista" aria-hidden="true"><span style={{ width: `${(100 * x.camiones) / mayorTramo}%` }} /></span>
                <span className="rr-barras-valor"><strong>{x.camiones}</strong></span>
              </li>
            ))}
          </ul>
          {hum.sinSecadora > 0 && <p className="rr-nota-oro">⚠ {hum.sinSecadora} camión{hum.sinSecadora === 1 ? '' : 'es'} con aviso «Sin secadora» (más de 13 %)</p>}
        </section>
      </div>

      <section className="rr-tarjeta rr-detalle">
        <div className="rr-tarjeta-cabeza">
          <div>
            <h2>Condiciones y rechazos</h2>
            <p>Camiones con algún valor sobre el máximo de la tabla, olor o insectos: quién decidió y por qué</p>
          </div>
          <div className="rr-chips-resumen">
            <span className="rp-pildora oro">{cr.condicion} con condición</span>
            <span className="rp-pildora rojo">{cr.rechazados} rechazado{cr.rechazados === 1 ? '' : 's'}</span>
            <span className="rp-pildora gris">Olor a moho {cr.moho} · insectos vivos {cr.insectos}</span>
          </div>
        </div>
        <div className="tabla-desplazable">
          <table className="rr-tabla">
            <thead><tr><th>Fecha</th><th>Proveedor</th><th>Sobre el máximo</th><th>Decisión</th><th>Autorizó</th><th>Motivo</th></tr></thead>
            <tbody>
              {cr.filas.map((r) => {
                const d = textoDecision(r);
                const pr = problemasTexto(r);
                return (
                  <tr key={r.id}>
                    <td><Link href={`/produccion/recepciones/${r.id}`}>{fechaHora(r.fecha)}</Link></td>
                    <td>{r.proveedor?.nombre ?? '—'}</td>
                    <td>{pr.length ? pr.map((x) => <span key={x.texto} className={x.grave ? 'rr-rojo' : 'rr-oro'}>{x.texto}<br /></span>) : '—'}</td>
                    <td><span className={`rp-pildora ${d.clase === 'verde' ? '' : d.clase}`}>{d.texto}</span></td>
                    <td>{r.autorizo?.nombre ?? '—'}</td>
                    <td>{r.decision_motivo ?? '—'}</td>
                  </tr>
                );
              })}
              {!cr.filas.length && <tr><td colSpan={6} className="rr-sin-datos">Ningún camión aceptado con condición ni rechazado en {textoPeriodo(f)}.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>
      <p className="ayuda">
        El descuento de cada camión se reparte entre los rubros según sus puntos de castigo. Las recepciones registradas antes de la tabla de Santa Cruz
        reparten entre humedad e impurezas; si no tienen ese dato, se cuentan aparte como «sin detalle». Solo soya (los aditivos no tienen castigos).
      </p>
    </>
  );
}
