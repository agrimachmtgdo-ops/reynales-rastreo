import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError, mensajeLectura } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaCorta, monto, periodoLibro, type Moneda } from '@/lib/tesoreria';
import PestanasTesoreria from '../Pestanas';
import { agregarPartida, anularConciliacion, cerrarPartida, guardarPlazos, registrarPartida, revisarConciliacion } from '../accionesControl';
import ConciliarBanco, { type LineaPrevia, type PartidaPrevia } from './ConciliarBanco';

export const dynamic = 'force-dynamic';

interface Banco { id: string; banco: string; moneda: Moneda; ultimos4: string | null }
interface Control {
  cuenta_id: string; nombre: string; moneda: Moneda; clase: 'banco' | 'caja'; ultimos4: string | null; ultima: string | null; dias: number | null;
  estado: 'al_dia' | 'atencion' | 'atrasada' | 'sin_datos'; detalle: string; por_resolver: number; por_resolver_monto: number;
  por_resolver_vence: string | null; partidas_abiertas: number; partidas_vencidas: number;
}
interface Conciliacion {
  id: string; fecha: string; saldo_extracto: number; saldo_libro: number; en_libro_no_banco: number; en_banco_no_libro: number;
  lineas_abiertas: number; partidas_abiertas: number; estado: 'por_revisar' | 'revisada' | 'anulada'; extracto: boolean;
  registrado_por: string | null; revisado_por: string | null; es_mio: boolean; motivo_anulacion: string | null; moneda: Moneda;
}
interface Concepto { id: string; codigo: string; nombre: string; tipo: string; pide_centro: boolean }
interface Centro { id: string; codigo: string; nombre: string }
interface Persona { id: string; nombre: string }

const fechaValida = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
const corta = (m: Moneda) => (m === 'USD' ? 'USD' : 'Bs');

function tituloControl(c: Control): string {
  if (c.estado === 'sin_datos') return c.detalle;
  if (c.clase === 'banco') {
    if (c.estado === 'atrasada') return `Sin conciliar ${c.dias} días`;
    return c.ultima ? `Conciliada al ${fechaCorta(c.ultima)}` : 'Sin conciliar todavía';
  }
  if (c.estado === 'atrasada') return `Sin arqueo ${c.dias} día${c.dias === 1 ? '' : 's'}`;
  if (c.por_resolver > 0) return `${c.por_resolver_monto < 0 ? 'Faltante' : 'Sobrante'} ${monto(Math.abs(c.por_resolver_monto), c.moneda)} por resolver`;
  return c.ultima ? `Arqueo del ${fechaCorta(c.ultima)}` : 'Sin arqueo todavía';
}

function textoControl(c: Control): string {
  if (c.clase === 'caja' && c.por_resolver > 0 && c.por_resolver_vence) return `Vence ${fechaCorta(c.por_resolver_vence)}`;
  if (c.clase === 'banco' && c.partidas_abiertas > 0) return `${c.detalle} · ${c.partidas_abiertas} partida${c.partidas_abiertas === 1 ? '' : 's'} abierta${c.partidas_abiertas === 1 ? '' : 's'}`;
  return c.detalle;
}

/** ERP · E3 · Conciliación de banco y control (diseño «Tesorería - E3 conciliación de banco y control»). */
export default async function PaginaConciliar({ searchParams }: { searchParams: Promise<{ cuenta?: string; fecha?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const configura = permisos.configuraTesoreria;
  const hoy = hoyLaPaz();
  const [ctas, cor, ctl, pend, con, cen, per, pl] = await Promise.all([
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4').eq('clase', 'banco').eq('activa', true).order('banco'),
    supabase.rpc('tesoreria_fecha_corte'),
    supabase.rpc('tesoreria_control'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
    supabase.from('conceptos_financieros').select('id, codigo, nombre, tipo, pide_centro').eq('activo', true).order('codigo'),
    supabase.from('centros_costo').select('id, codigo, nombre').eq('activo', true).order('orden'),
    supabase.rpc('personas_tesoreria'),
    supabase.rpc('tesoreria_plazos'),
  ]);
  if (ctl.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Conciliación</h1><div className="mensaje-error">{mensajeLectura('esta información', ctl.error)}</div></section></>;
  }
  const bancos = (ctas.data ?? []) as Banco[];
  const corte = (cor.data as string | null) ?? null;
  const { inicio, abierto } = periodoLibro(hoy, corte);
  const control = (ctl.data ?? []) as Control[];
  const banco = bancos.find((b) => b.id === sp.cuenta) ?? bancos[0] ?? null;
  const fecha = fechaValida(sp.fecha) && sp.fecha! <= hoy && (!inicio || sp.fecha! >= inicio) ? sp.fecha! : hoy;
  const conceptos = (con.data ?? []) as Concepto[];
  const centros = (cen.data ?? []) as Centro[];
  const personas = ((per.data ?? []) as Persona[]).map((p) => ({ id: p.id, nombre: p.nombre }));
  const plazos = (pl.data ?? {}) as { dias_conciliacion?: number; dias_arqueo?: number };

  const [prev, hist] = banco && abierto
    ? await Promise.all([
      supabase.rpc('tesoreria_conciliacion_previa', { p_cuenta: banco.id, p_fecha: fecha }),
      supabase.rpc('tesoreria_conciliaciones_lista', { p_cuenta: banco.id, p_limite: 30 }),
    ])
    : [{ data: null, error: null }, { data: [], error: null }];
  const p = prev.data as { saldo_libro: number; lineas: LineaPrevia[]; partidas: PartidaPrevia[]; ultima: { fecha: string } | null } | null;
  const lineas = (p?.lineas ?? []).map((l) => ({ ...l, monto: Number(l.monto) }));
  const partidas = (p?.partidas ?? []).map((x) => ({ ...x, monto: Number(x.monto) }));
  const historial = ((hist.data ?? []) as Conciliacion[]).map((h) => ({
    ...h, saldo_extracto: Number(h.saldo_extracto), saldo_libro: Number(h.saldo_libro),
    en_libro_no_banco: Number(h.en_libro_no_banco), en_banco_no_libro: Number(h.en_banco_no_libro),
  }));
  const ultimaVigente = historial.find((h) => h.estado !== 'anulada');
  const yaConciliada = !!ultimaVigente && fecha <= ultimaVigente.fecha;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Conciliación</p>
          <h1>¿El libro coincide con el banco?</h1>
          <p className="ayuda">Se compara el saldo del extracto con el del libro a la misma fecha. Cada diferencia se explica con una partida que tiene responsable y fecha. Conciliar no es forzar el libro para que dé igual.</p>
        </div>
      </div>
      <PestanasTesoreria activa="conciliar" conteos={{ revisar: pend.count ?? 0 }} />

      {control.length > 0 && (
        <section className="teso-control" aria-label="Estado de cuentas y cajas">
          {control.map((c) => (
            <Link key={c.cuenta_id} className={`teso-control-tarjeta ${c.estado}`}
              href={c.clase === 'banco' ? `/tesoreria/conciliar?cuenta=${c.cuenta_id}` : `/tesoreria/arqueo?cuenta=${c.cuenta_id}`}>
              <span className="teso-control-cuenta">{c.nombre} · {corta(c.moneda)}{c.ultimos4 ? ` ••••${c.ultimos4}` : ''}</span>
              <strong>{tituloControl(c)}</strong>
              <small>{textoControl(c)}</small>
            </Link>
          ))}
        </section>
      )}

      {!bancos.length ? (
        <section className="tarjeta"><p>No hay cuentas de banco activas. Agréguelas en <Link href="/tesoreria?ver=cuentas">Cuentas y cajas</Link>.</p></section>
      ) : !abierto && inicio ? (
        <section className="tarjeta teso-aviso-inicio">
          <h2>Las conciliaciones empiezan el {fechaCorta(inicio)}</h2>
          <p>El saldo de cada banco al corte del {fechaCorta(corte)} se carga como saldo inicial, con el extracto de ese día como soporte.</p>
        </section>
      ) : (
        <>
          <form action="/tesoreria/conciliar" className="tarjeta teso-form-linea teso-libro-filtro">
            <label>Banco
              <select name="cuenta" defaultValue={banco?.id}>
                {bancos.map((b) => <option key={b.id} value={b.id}>{b.banco} · {corta(b.moneda)}{b.ultimos4 ? ` ••••${b.ultimos4}` : ''}</option>)}
              </select>
            </label>
            <label>Fecha del extracto<input type="date" name="fecha" defaultValue={fecha} min={inicio ?? undefined} max={hoy} /></label>
            <button className="boton secundario" type="submit">Ver</button>
            {ultimaVigente && <span className="ayuda">Última conciliación: {fechaCorta(ultimaVigente.fecha)}</span>}
          </form>

          {prev.error ? (
            <section className="tarjeta"><div className="mensaje-error">{detalleError(prev.error)}</div>
              {/saldo inicial/i.test(prev.error.message) && <p><Link href="/tesoreria?ver=cuentas">Cargar el saldo inicial</Link></p>}</section>
          ) : banco && p && (yaConciliada ? (
            <section className="tarjeta"><p>Este banco ya está conciliado al {fechaCorta(ultimaVigente!.fecha)}. Elija una fecha posterior para la siguiente conciliación.</p></section>
          ) : (
            <ConciliarBanco key={`${banco.id}-${fecha}-${lineas.length}-${partidas.length}`} cuentaId={banco.id} cuenta={banco.banco} moneda={banco.moneda} fecha={fecha}
              saldoLibro={Number(p.saldo_libro)} lineas={lineas} partidas={partidas} />
          ))}

          {banco && (
            <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-partidas">
              <div className="teso-tabla-cabeza">
                <div>
                  <h2 id="titulo-partidas">En el banco, todavía no en el libro · {partidas.length}</h2>
                  <p className="ayuda">Comisiones, intereses o depósitos que el banco muestra y nadie registró. Cada una con responsable y fecha.</p>
                </div>
              </div>
              <div className="teso-resolver-lista">
                {partidas.map((x) => {
                  const lado = x.direccion === 'entra' ? 'ingreso' : 'egreso';
                  return (
                    <div key={x.id} className={`teso-resolver${x.vencida ? ' teso-demorada' : ''}`}>
                      <div>
                        <strong>{x.descripcion} <span className={x.direccion === 'sale' ? 'teso-rojo' : 'teso-verde'}>{x.direccion === 'sale' ? '− ' : '+ '}{monto(x.monto, banco.moneda)}</span></strong>
                        <span className="sub-celda">{fechaCorta(x.fecha)} · {x.responsable ?? '—'} · {x.vencida ? 'venció' : 'hasta'} {fechaCorta(x.vence)}</span>
                      </div>
                      <div className="teso-botones-fila">
                        <details className="teso-reclasificar">
                          <summary>Registrar en el libro</summary>
                          <FormularioAccion accion={registrarPartida.bind(null, x.id)} boton="Registrar" clase="teso-form">
                            <label>Concepto
                              <select name="concepto_id" required defaultValue="">
                                <option value="" disabled>Elija…</option>
                                {conceptos.filter((k) => k.tipo === lado).map((k) => <option key={k.id} value={k.id}>{k.codigo} · {k.nombre}</option>)}
                              </select>
                            </label>
                            <label>Centro de costo
                              <select name="centro_id" defaultValue="">
                                <option value="">Sin centro</option>
                                {centros.map((k) => <option key={k.id} value={k.id}>{k.codigo} · {k.nombre}</option>)}
                              </select>
                            </label>
                          </FormularioAccion>
                        </details>
                        <FormularioAccion accion={cerrarPartida.bind(null, x.id)} boton="Cerrar sin registrar" claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: 'Cerrar la partida sin registrarla', texto: 'Úselo si el banco la corrigió o era un error del extracto. El libro no cambia.', accion: 'Cerrar', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                          <span />
                        </FormularioAccion>
                      </div>
                    </div>
                  );
                })}
                {!partidas.length && <p className="ayuda">No hay partidas abiertas hasta esta fecha.</p>}
              </div>
              <details className="teso-editar">
                <summary>+ Agregar partida</summary>
                <FormularioAccion accion={agregarPartida.bind(null, banco.id)} boton="Agregar partida" clase="teso-form">
                  <label>Fecha en el banco<input type="date" name="fecha" required defaultValue={fecha} min={inicio ?? undefined} max={hoy} /></label>
                  <label>Qué es<input name="descripcion" required maxLength={200} placeholder="Comisión por mantenimiento" /></label>
                  <label>El banco muestra
                    <select name="direccion" required defaultValue="sale">
                      <option value="sale">Una salida (cargo)</option>
                      <option value="entra">Una entrada (abono)</option>
                    </select>
                  </label>
                  <label>Monto ({corta(banco.moneda)})<input name="monto" required inputMode="decimal" /></label>
                  <label>Quién la resuelve
                    <select name="responsable_id" required defaultValue="">
                      <option value="" disabled>Elija…</option>
                      {personas.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
                    </select>
                  </label>
                  <label>Hasta cuándo<input type="date" name="vence" required min={fecha} /></label>
                </FormularioAccion>
              </details>
            </section>
          )}

          <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-historial">
            <div className="teso-tabla-cabeza"><h2 id="titulo-historial">Conciliaciones de este banco</h2></div>
            <div className="tabla-desplazable">
              <table className="tabla-tarjetas teso-tabla">
                <thead><tr><th>Al</th><th className="num">Libro</th><th className="num">Partidas</th><th className="num">Extracto</th><th>Estado</th><th><span className="sr-only">Acción</span></th></tr></thead>
                <tbody>
                  {historial.map((h) => (
                    <tr key={h.id} className={h.estado === 'anulada' ? 'teso-inactiva teso-tachada' : undefined}>
                      <td data-etiqueta="Al"><strong>{fechaCorta(h.fecha)}</strong>
                        <span className="sub-celda">{[h.registrado_por ? `concilió ${h.es_mio ? 'usted' : h.registrado_por}` : null, h.revisado_por ? `revisó ${h.revisado_por}` : null, h.motivo_anulacion ? `anulada: ${h.motivo_anulacion}` : null].filter(Boolean).join(' · ')}</span></td>
                      <td className="num" data-etiqueta="Libro">{monto(h.saldo_libro, h.moneda)}</td>
                      <td className="num" data-etiqueta="Partidas">{h.lineas_abiertas + h.partidas_abiertas
                        ? `${h.en_libro_no_banco + h.en_banco_no_libro < 0 ? '− ' : '+ '}${monto(Math.abs(h.en_libro_no_banco + h.en_banco_no_libro), h.moneda)} (${h.lineas_abiertas + h.partidas_abiertas})` : '—'}</td>
                      <td className="num" data-etiqueta="Extracto"><strong>{monto(h.saldo_extracto, h.moneda)}</strong></td>
                      <td data-etiqueta="Estado"><span className={`teso-chip ${h.estado === 'por_revisar' ? 'teso-chip-oro' : h.estado === 'anulada' ? 'teso-chip-gris' : ''}`}>
                        {h.estado === 'por_revisar' ? 'Por revisar' : h.estado === 'revisada' ? 'Revisada' : 'Anulada'}</span></td>
                      <td className="teso-acciones">
                        <div className="teso-botones-fila">
                          {h.estado === 'por_revisar' && !h.es_mio && (
                            <FormularioAccion accion={revisarConciliacion.bind(null, h.id)} boton="Revisada" clase="teso-form-linea"
                              confirmar={`¿Revisó la conciliación al ${fechaCorta(h.fecha)} contra el extracto?`}><span /></FormularioAccion>
                          )}
                          {h.estado === 'por_revisar' && h.es_mio && <span className="ayuda">La revisa otra persona</span>}
                          {configura && h.estado !== 'anulada' && h.id === ultimaVigente?.id && (
                            <FormularioAccion accion={anularConciliacion.bind(null, h.id)} boton="Anular" claseBoton="boton secundario" clase="teso-form-linea"
                              confirmar={{ titulo: `¿Anular la conciliación al ${fechaCorta(h.fecha)}?`, texto: 'Sus líneas y partidas vuelven a pendientes. El libro no cambia.', accion: 'Sí, anular', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                              <span />
                            </FormularioAccion>
                          )}
                        </div>
                      </td>
                    </tr>
                  ))}
                  {!historial.length && <tr><td colSpan={6} className="ayuda">Este banco todavía no se concilió.</td></tr>}
                </tbody>
              </table>
            </div>
          </section>
        </>
      )}

      <details className="tarjeta teso-editar">
        <summary>Plazos de control: conciliar cada {plazos.dias_conciliacion ?? 7} días · arqueo {plazos.dias_arqueo ?? 1} día{(plazos.dias_arqueo ?? 1) === 1 ? '' : 's'} después de un movimiento</summary>
        <p className="ayuda">Un banco sin conciliar por más días que el plazo, o una caja con movimientos sin arqueo, se marca en rojo arriba.</p>
        {configura && (
          <FormularioAccion accion={guardarPlazos} boton="Guardar plazos" clase="teso-form">
            <label>Días para conciliar cada banco<input name="dias_conciliacion" inputMode="numeric" required defaultValue={String(plazos.dias_conciliacion ?? 7)} /></label>
            <label>Días para arquear una caja con movimientos<input name="dias_arqueo" inputMode="numeric" required defaultValue={String(plazos.dias_arqueo ?? 1)} /></label>
          </FormularioAccion>
        )}
      </details>
    </div>
    </>
  );
}
