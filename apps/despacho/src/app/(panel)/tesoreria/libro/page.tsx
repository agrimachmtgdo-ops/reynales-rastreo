import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError, mensajeLectura } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import {
  ESTADO_OPERACION, FILTROS_LIBRO, ORIGEN_OPERACION, VER_EN_MODULO, enTransito, fechaCorta, filtrarLibro, filtroLibroValido, monto, periodoLibro, sumarDias,
  resumenLibro, type FilaLibro, type Moneda,
} from '@/lib/tesoreria';
import PestanasTesoreria from '../Pestanas';
import { anularOperacion } from '../accionesLibro';

export const dynamic = 'force-dynamic';

interface Cuenta { id: string; banco: string; moneda: Moneda; ultimos4: string | null; clase: 'banco' | 'caja'; activa: boolean }
interface Saldo { cuenta_id: string; saldo: number; pendiente_entra: number; pendiente_sale: number; transito_entra: number; saldo_inicial: number | null }

const fechaValida = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
const MONEDA_CORTA: Record<Moneda, string> = { USD: 'USD', BOB: 'Bs' };
const nombreCuenta = (c: Cuenta) => `${c.banco} · ${MONEDA_CORTA[c.moneda]}${c.ultimos4 ? ` ••••${c.ultimos4}` : ''}`;
const cifra = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

/** ERP · E2a · Libro de una cuenta (diseño «Tesorería - E2 libro de una cuenta»). */
export default async function PaginaLibro({ searchParams }: {
  searchParams: Promise<{ cuenta?: string; desde?: string; hasta?: string; ver?: string }>;
}) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const configura = permisos.configuraTesoreria;
  const hoy = hoyLaPaz();
  const filtro = filtroLibroValido(sp.ver);

  const [ctas, sal, pend, cor] = await Promise.all([
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4, clase, activa').order('clase').order('banco'),
    supabase.rpc('tesoreria_saldos'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
    supabase.rpc('tesoreria_fecha_corte'),
  ]);
  const corte = (cor.data as string | null) ?? null;
  const { inicio, abierto, desde, hasta } = periodoLibro(hoy, corte, fechaValida(sp.desde), fechaValida(sp.hasta));
  if (sal.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Libro de tesorería</h1><div className="mensaje-error">{mensajeLectura('esta información', sal.error)}</div></section></>;
  }
  const cuentas = ((ctas.data ?? []) as Cuenta[]);
  const saldos = ((sal.data ?? []) as Saldo[]).map((s) => ({
    ...s, saldo: Number(s.saldo), pendiente_entra: Number(s.pendiente_entra), pendiente_sale: Number(s.pendiente_sale), transito_entra: Number(s.transito_entra),
  }));
  const cuenta = cuentas.find((c) => c.id === sp.cuenta) ?? cuentas.find((c) => c.activa) ?? null;
  const { data: lib, error: errLib } = cuenta
    ? await supabase.rpc('libro_cuenta', { p_cuenta: cuenta.id, p_desde: desde, p_hasta: hasta })
    : { data: [], error: null };
  const filas = ((lib ?? []) as FilaLibro[]).map((f) => ({ ...f, monto: Number(f.monto), saldo_anterior: Number(f.saldo_anterior) }));
  // E2b: enlace al módulo de donde vino cada hecho (Cobranzas, Acopio, Estiba).
  const deModulo = [...new Set(filas.filter((f) => f.origen !== 'manual').map((f) => f.operacion_id))];
  const ori = deModulo.length ? await supabase.rpc('tesoreria_origenes', { p_operaciones: deModulo }) : { data: [] };
  const rutas = new Map(((ori.data ?? []) as { operacion_id: string; origen: string; ruta: string | null }[]).filter((o) => o.ruta).map((o) => [o.operacion_id, o]));
  const anterior = filas[0]?.saldo_anterior ?? (cuenta ? await saldoAnterior(cuenta.id, desde) : 0);
  const resumen = resumenLibro(filas, anterior);
  const visibles = new Set(filtrarLibro(filas, filtro).map((f) => f.movimiento_id));
  const moneda = cuenta?.moneda ?? 'BOB';
  const total = cuenta ? saldos.find((s) => s.cuenta_id === cuenta.id) : undefined;
  const pendientes = pend.count ?? 0;
  // Sin saldo inicial vigente el saldo no se puede calcular: se muestra «Falta», nunca cero.
  const faltaInicial = !!total && total.saldo_inicial === null;
  const enlace = (extra: Record<string, string | undefined>) => {
    const p = new URLSearchParams();
    for (const [k, v] of Object.entries({ cuenta: cuenta?.id, desde, hasta, ver: filtro === 'todos' ? undefined : filtro, ...extra })) if (v) p.set(k, v);
    return `/tesoreria/libro?${p}`;
  };

  async function saldoAnterior(id: string, d: string) {
    // Sin líneas en el período: el saldo del día anterior es el confirmado hasta entonces (lo calcula la base).
    const { data } = await supabase.rpc('libro_cuenta', { p_cuenta: id, p_desde: d, p_hasta: '2999-12-31' });
    const primera = ((data ?? []) as FilaLibro[])[0];
    return primera ? Number(primera.saldo_anterior) : Number(saldos.find((s) => s.cuenta_id === id)?.saldo ?? 0);
  }

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería</p>
          <h1>Libro</h1>
          <p className="ayuda">Cada entrada y salida real de una cuenta o caja. El saldo se calcula: saldo inicial + entradas − salidas confirmadas.</p>
        </div>
        <div className="botones">
          <Link className="boton secundario" href="/tesoreria/registrar?tipo=transferencia">Transferencia entre cuentas</Link>
          <Link className="boton" href="/tesoreria/registrar">+ Registrar movimiento</Link>
        </div>
      </div>
      <PestanasTesoreria activa="libro" conteos={{ revisar: pendientes }} />

      {!cuenta ? (
        <section className="tarjeta"><p>Todavía no hay cuentas ni cajas. Agréguelas en <Link href="/tesoreria?ver=cuentas">Cuentas y cajas</Link>.</p></section>
      ) : (
        <>
          {!abierto && inicio && (
            <div className="teso-aviso" role="note"><p>
              El libro empieza el <strong>{fechaCorta(inicio)}</strong>, el día siguiente al corte del {fechaCorta(corte)}. Hasta entonces no se registran
              movimientos: el dinero de esa fecha entra como saldo inicial en <Link href="/tesoreria?ver=cuentas">Cuentas y cajas</Link>.
            </p></div>
          )}
          <div className="teso-filtros">
            <form action="/tesoreria/libro" className="teso-form-linea teso-libro-filtro">
              <label>Cuenta o caja
                <select name="cuenta" defaultValue={cuenta.id}>
                  {cuentas.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)}{c.activa ? '' : ' (inactiva)'}</option>)}
                </select>
              </label>
              <label>Desde<input type="date" name="desde" defaultValue={desde} /></label>
              <label>Hasta<input type="date" name="hasta" defaultValue={hasta} /></label>
              {filtro !== 'todos' && <input type="hidden" name="ver" value={filtro} />}
              <button className="boton secundario" type="submit">Ver</button>
            </form>
            <nav className="segmento-estado" aria-label="Estado">
              {FILTROS_LIBRO.map((f) => (
                <Link key={f.clave} href={enlace({ ver: f.clave === 'todos' ? undefined : f.clave })} aria-current={filtro === f.clave ? 'page' : undefined}
                  className={filtro === f.clave ? 'activo' : undefined}>{f.texto}</Link>
              ))}
            </nav>
            <a className="boton secundario teso-excel" href={`/tesoreria/libro/exportar?cuenta=${cuenta.id}&desde=${desde}&hasta=${hasta}`}>Excel</a>
          </div>

          <div className="franja-cifras teso-cifras teso-cifras-4">
            <div><span>Saldo al {fechaCorta(sumarDias(desde, -1))}</span>
              {faltaInicial
                ? <><strong>Falta</strong><small>Sin saldo inicial al {fechaCorta(corte)}: <Link href="/tesoreria?ver=cuentas">cargarlo</Link></small></>
                : <><strong>{monto(resumen.anterior, moneda)}</strong><small>Inicial del período</small></>}</div>
            <div><span>Entradas</span><strong className="teso-verde">+{cifra(resumen.entradas)}</strong><small>Confirmadas en el período</small></div>
            <div><span>Salidas</span><strong className="teso-rojo">−{cifra(resumen.salidas)}</strong><small>Confirmadas en el período</small></div>
            <div className="destacada"><span>Saldo del libro al {fechaCorta(hasta)}</span><strong>{faltaInicial ? 'Falta' : monto(resumen.final, moneda)}</strong>
              <small>{faltaInicial ? 'Se calcula al cargar el saldo inicial' : [
                resumen.pendienteEntra ? `Por confirmar +${cifra(resumen.pendienteEntra)}` : null,
                resumen.pendienteSale ? `Por revisar −${cifra(resumen.pendienteSale)}` : null,
                resumen.transito ? `En tránsito +${cifra(resumen.transito)}` : null,
              ].filter(Boolean).join(' · ') || 'Nada pendiente en el período'}</small></div>
          </div>
          {total && hasta === hoy && Math.abs(total.saldo - resumen.final) > 0.004 && (
            <p className="ayuda">El saldo confirmado de esta cuenta con todo lo registrado es {monto(total.saldo, moneda)}.</p>
          )}
          <section className="tarjeta teso-tabla-tarjeta">
            {errLib && <div className="mensaje-error">{detalleError(errLib)}</div>}
            <div className="tabla-desplazable">
              <table className="tabla-tarjetas teso-tabla teso-libro">
                <thead><tr><th>Fecha</th><th>N.º</th><th>Detalle</th><th>Centro</th><th className="num">Entra</th><th className="num">Sale</th><th className="num">Saldo</th><th>Estado</th><th><span className="sr-only">Acciones</span></th></tr></thead>
                <tbody>
                  <tr className="teso-grupo"><td>{fechaCorta(sumarDias(desde, -1))}</td><td colSpan={5}>Saldo anterior</td><td className="num">{faltaInicial ? 'Falta' : cifra(resumen.anterior)}</td><td colSpan={2} /></tr>
                  {filas.map((f, i) => !visibles.has(f.movimiento_id) ? null : (
                    <tr key={f.movimiento_id} className={f.estado === 'anulado' || f.anulado || f.estado === 'rechazado' ? 'teso-inactiva teso-tachada' : !f.cuenta ? 'teso-falta' : undefined}>
                      <td data-etiqueta="Fecha">{fechaCorta(f.fecha_valor ?? f.fecha_esperada)}{enTransito(f) && <span className="sub-celda">esperada</span>}</td>
                      <td data-etiqueta="N.º"><strong className="teso-codigo">{f.numero}</strong></td>
                      <td data-etiqueta="Detalle">
                        <strong>{detalle(f)}</strong>
                        <span className="sub-celda">{[
                          `${f.concepto_codigo} ${f.concepto_nombre}`,
                          f.tercero, f.referencia, f.tipo !== 'reversa' && f.tc && f.contraparte && f.tipo === 'transferencia' ? `T/C ${Number(f.tc).toLocaleString('es-BO')}` : null,
                          ORIGEN_OPERACION[f.origen] ?? f.origen,
                          f.reversa_numero ? `revertido por ${f.reversa_numero}` : null,
                          f.motivo ? `motivo: ${f.motivo}` : null,
                        ].filter(Boolean).join(' · ')}</span>
                      </td>
                      <td data-etiqueta="Centro">{f.centro_codigo ?? '—'}</td>
                      <td className="num teso-verde" data-etiqueta="Entra">{f.direccion === 'entra' ? cifra(f.monto) : ''}</td>
                      <td className="num teso-rojo" data-etiqueta="Sale">{f.direccion === 'sale' ? cifra(f.monto) : ''}</td>
                      <td className="num" data-etiqueta="Saldo">{resumen.saldos[i] === null ? <span className="ayuda">no suma</span> : cifra(resumen.saldos[i] as number)}</td>
                      <td data-etiqueta="Estado">
                        <span className={`teso-estado${f.estado === 'confirmado' && !enTransito(f) ? '' : f.estado === 'anulado' || f.estado === 'rechazado' ? ' inactivo' : ' espera'}`}>
                          {enTransito(f) && f.estado === 'confirmado' ? 'En tránsito' : f.anulado ? 'Sin efecto' : ESTADO_OPERACION[f.estado]}
                        </span>
                      </td>
                      <td className="teso-acciones">
                        {f.comprobante && <a href={`/tesoreria/comprobante/${f.operacion_id}`} target="_blank" rel="noreferrer">Comprobante</a>}
                        {rutas.get(f.operacion_id) && <Link href={rutas.get(f.operacion_id)!.ruta!}>{VER_EN_MODULO[rutas.get(f.operacion_id)!.origen] ?? 'Ver origen'}</Link>}
                        {(f.estado === 'por_aprobar' || f.estado === 'por_revisar' || (enTransito(f) && f.estado === 'confirmado')) && <Link href="/tesoreria/revisar">Ir a revisar</Link>}
                        {configura && f.estado === 'confirmado' && f.tipo !== 'reversa' && f.origen === 'manual' && (
                          <details className="teso-editar">
                            <summary>Anular</summary>
                            <FormularioAccion accion={anularOperacion.bind(null, f.operacion_id, false)} boton="Anular con reversa" claseBoton="boton peligro" clase="teso-form"
                              confirmar={{ titulo: `¿Anular ${f.numero}?`, texto: 'Se registra una reversa unida al original con la fecha indicada. Nada se borra.', accion: 'Sí, anular', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                              <label>Fecha de la reversa<input type="date" name="fecha" defaultValue={hoy} max={hoy} /></label>
                            </FormularioAccion>
                          </details>
                        )}
                      </td>
                    </tr>
                  ))}
                  {!filas.some((f) => visibles.has(f.movimiento_id)) && <tr><td colSpan={9} className="ayuda">Sin movimientos en este período{filtro !== 'todos' ? ' con ese filtro' : ''}.</td></tr>}
                </tbody>
              </table>
            </div>
          </section>
          <p className="ayuda">Solo suma lo confirmado: lo que otra persona revisó contra el comprobante o lo que se aprobó. Un error no se borra: se anula con una reversa unida al original. Una transferencia propia no es ingreso ni gasto; su comisión sí, en su propia línea. Lo que llega otro día queda «En tránsito» y no suma en ninguna cuenta hasta marcar «Llegó» en Por revisar.</p>
        </>
      )}
    </div>
    </>
  );
}

function detalle(f: FilaLibro) {
  if (f.tipo === 'reversa') return `Reversa de ${f.reversa_de_numero ?? 'otro movimiento'}`;
  if (f.tipo === 'transferencia') {
    if (!f.contraparte) return 'Comisión de la transferencia';
    return f.direccion === 'sale' ? `Transferencia a ${f.contraparte}` : `Transferencia desde ${f.contraparte}`;
  }
  return f.nota ?? f.concepto_nombre;
}
