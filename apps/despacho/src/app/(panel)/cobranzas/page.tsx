import { documentoConNumero, nombrePais } from '@/lib/paises';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { leerEstado } from '@/lib/tipoCambio';
import { leerCuentaCliente } from '@/lib/cobranzasServidor';
import {
  cartera, cifra, disponibleAbonos, ESTADO_ABONO, estadoCuota, monto, movimientos, nombreCuota, resumenCliente, TERMINOS, textoVencimiento,
  type AbonoCxc, type CuotaCxc,
} from '@/lib/cobranzas';
import FormularioAccion from '@/componentes/FormularioAccion';
import BotonImprimir from '@/componentes/BotonImprimir';
import { Req } from '@/componentes/Obligatorio';
import {
  anularAbono, aplicarSaldoAbono, cargarSaldoInicial, confirmarAbono, generarCuotas, proponerAjuste, registrarFactura, resolverAjuste,
  unirSaldoInicial,
} from './acciones';

export const dynamic = 'force-dynamic';

type Ver = 'estados' | 'abonos' | 'cartera';
interface Cliente { id: string; razon_social: string; nit_ruc: string | null; pais: string }
interface Cuenta { id: string; banco: string; moneda: 'USD' | 'BOB'; ultimos4: string }

const iniciales = (t: string) => t.replace(/[^\p{L}\s]/gu, ' ').split(/\s+/).filter(Boolean).slice(0, 2).map((p) => p[0]!.toUpperCase()).join('');

/** Cobranzas C1b (diseño «Cobranzas - C1 estado de cuenta»): estados de cuenta, abonos y cartera. */
export default async function PaginaCobranzas({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) {
    return <section className="tarjeta"><h1>Cobranzas</h1><p>Cobranzas la ven administración, gerencia, tesorería y comercial (de sus clientes).</p><Link href="/">Volver al tablero</Link></section>;
  }
  const ver: Ver = sp.ver === 'abonos' || sp.ver === 'cartera' ? sp.ver : 'estados';
  const hoy = hoyLaPaz();
  const [{ data: cli }, { data: ctas }, { data: tcData }, todo, { data: sinCuotasData }] = await Promise.all([
    supabase.from('clientes').select('id, razon_social, nit_ruc, pais').order('razon_social'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4'),
    supabase.rpc('estado_tipo_cambio'),
    leerCuentaCliente(supabase, null),
    supabase.rpc('pedidos_sin_cuotas'),
  ]);
  // R2 · pedidos activos sin cuotas (solo quien lleva las cuentas; sin la migración R2 queda vacío).
  const sinCuotas = (sinCuotasData ?? []) as {
    pedido_id: string; codigo: string; cliente: string; toneladas: number; precio_t: number | null; moneda: 'USD' | 'BOB' | null;
    terminos_pago: string | null; total: number | null; saldo_id: string | null; saldo_factura: string | null; saldo_monto: number | null; saldo_coincide: boolean;
  }[];
  if (todo.error) {
    return <section className="tarjeta"><h1>Cobranzas</h1><div className="mensaje-error">Falta aplicar en Supabase la migración de Cobranzas (20270723000100_cobranzas_c1a.sql).</div></section>;
  }
  const clientes = (cli ?? []) as Cliente[];
  const nombreCliente = new Map(clientes.map((c) => [c.id, c.razon_social]));
  const cuentas = new Map(((ctas ?? []) as Cuenta[]).map((c) => [c.id, c]));
  const tc = leerEstado(tcData)?.valor_hoy ?? null;
  const declarados = todo.abonos.filter((b) => b.estado === 'declarado').length;
  const ajustesPendientes = todo.ajustes.filter((j) => j.estado === 'propuesto');
  const etiquetaAbono = (b: AbonoCxc) => {
    const c = b.cuenta_id ? cuentas.get(b.cuenta_id) : null;
    return ['Abono', c ? `${c.banco} cta. …${c.ultimos4}` : b.medio, b.numero_operacion ? `op. ${b.numero_operacion}` : null].filter(Boolean).join(' · ');
  };

  // Cliente elegido: el de la URL o el primero con saldo.
  const conMovimiento = [...new Set([...todo.cuotas.map((q) => q.cliente_id), ...todo.abonos.map((b) => b.cliente_id)])];
  const filasCartera = cartera(todo.cuotas, hoy);
  const elegido = sp.cliente && nombreCliente.has(sp.cliente) ? sp.cliente : filasCartera[0]?.cliente_id ?? conMovimiento[0] ?? null;

  return (
    <div className="pagina-pedidos pagina-cobranzas">
      <div className="cabecera-pagina cob-cabecera no-imprimir">
        <div>
          <h1>Cobranzas</h1>
          <p className="ayuda">Abonos de clientes y estados de cuenta. Montos en la moneda del pedido; los cargos salen del pedido confirmado, no de la balanza.</p>
        </div>
        <div className="botones">
          <a className="boton secundario" href="/cobranzas/exportar">Excel</a>
          {ver === 'estados' && elegido && <BotonImprimir texto="Estado de cuenta PDF" />}
          <Link className="boton" href={`/cobranzas/abono${elegido && ver === 'estados' ? `?cliente=${elegido}` : ''}`}>Registrar abono</Link>
        </div>
      </div>
      <nav className="pestanas-pedidos no-imprimir" aria-label="Secciones de Cobranzas">
        <span className="pestana-apagada" title="Llega en C2: comprobantes leídos desde WhatsApp">Por validar <small>(llega en C2)</small></span>
        <Link href="/cobranzas?ver=abonos" aria-current={ver === 'abonos' ? 'page' : undefined}>Abonos{declarados > 0 && <span className="conteo-pestana">{declarados}</span>}</Link>
        <Link href={`/cobranzas${elegido ? `?cliente=${elegido}` : ''}`} aria-current={ver === 'estados' ? 'page' : undefined}>Estados de cuenta</Link>
        <Link href="/cobranzas?ver=cartera" aria-current={ver === 'cartera' ? 'page' : undefined}>Cartera</Link>
      </nav>
      {sp.guardado && <p role="status" className="mensaje-ok no-imprimir">Abono guardado.</p>}

      {sinCuotas.length > 0 && (
        <section className="tarjeta cob-sin-cuotas no-imprimir" aria-labelledby="titulo-sin-cuotas">
          <h2 id="titulo-sin-cuotas">{sinCuotas.length} pedido{sinCuotas.length === 1 ? '' : 's'} activo{sinCuotas.length === 1 ? '' : 's'} sin cuotas de cobro</h2>
          <ul>
            {sinCuotas.map((p) => (
              <li key={p.pedido_id}>
                <div>
                  <Link href={`/pedidos/${p.pedido_id}`}><strong>{p.codigo}</strong></Link>
                  <small>
                    {[p.cliente, `${Number(p.toneladas).toLocaleString('es-BO')} t`,
                      p.precio_t != null && p.moneda ? `× ${cifra(p.precio_t)} = ${monto(Number(p.total), p.moneda)}` : 'sin precio',
                      p.terminos_pago ? ({ anticipado: 'Anticipado', anticipo_y_saldo: 'Anticipo y saldo', credito: 'Crédito', contra_documentos: 'Contra documentos' } as Record<string, string>)[p.terminos_pago] ?? p.terminos_pago : null,
                      p.saldo_factura ? `saldo inicial fac. ${p.saldo_factura}${p.saldo_coincide ? ' (coincide)' : ''}` : null].filter(Boolean).join(' · ')}
                  </small>
                </div>
                {p.precio_t == null ? (
                  <span className="cob-falta">Falta precio (comercial)</span>
                ) : p.saldo_id && p.saldo_coincide ? (
                  <FormularioAccion accion={unirSaldoInicial.bind(null, p.saldo_id, p.pedido_id)} boton="Unir saldo inicial" claseBoton="boton boton-chico"
                    confirmar={`¿Unir la factura ${p.saldo_factura} al pedido ${p.codigo}? Se generan sus cuotas y el saldo inicial queda unido a la que vale lo mismo.`}><span /></FormularioAccion>
                ) : (
                  <FormularioAccion accion={generarCuotas.bind(null, p.pedido_id)} boton="Generar cuotas" claseBoton="boton secundario boton-chico"
                    confirmar={`¿Generar las cuotas de ${p.codigo} según sus términos?`}><span /></FormularioAccion>
                )}
              </li>
            ))}
          </ul>
        </section>
      )}

      {permisos.apruebaCobranzas && ajustesPendientes.length > 0 && (
        <section className="tarjeta cob-ajustes-pendientes no-imprimir" aria-labelledby="titulo-ajustes">
          <h2 id="titulo-ajustes">Ajustes por aprobar ({ajustesPendientes.length})</h2>
          <ul>
            {ajustesPendientes.map((j) => {
              const q = todo.cuotas.find((x) => x.id === j.cuota_id);
              return (
                <li key={j.id}>
                  <div>
                    <strong>{j.tipo === 'credito' ? 'Nota de crédito' : 'Nota de débito'} · {q ? monto(j.monto, q.moneda) : cifra(j.monto)}</strong>
                    <small>{nombreCliente.get(j.cliente_id)} · {q ? nombreCuota(q) : ''} · {j.motivo}</small>
                  </div>
                  <FormularioAccion accion={resolverAjuste.bind(null, j.id, true)} boton="Aprobar" claseBoton="boton boton-chico"><input type="hidden" name="nota" value="" /></FormularioAccion>
                  <details>
                    <summary>Rechazar</summary>
                    <FormularioAccion accion={resolverAjuste.bind(null, j.id, false)} boton="Rechazar ajuste" claseBoton="boton peligro boton-chico">
                      <label>Motivo<Req /><input name="nota" required maxLength={300} /></label>
                    </FormularioAccion>
                  </details>
                </li>
              );
            })}
          </ul>
        </section>
      )}

      {ver === 'cartera' && <VistaCartera filas={filasCartera} nombres={nombreCliente} tc={tc} />}
      {ver === 'abonos' && (
        <VistaAbonos abonos={todo.abonos} cuotas={todo.cuotas} aplicaciones={todo.aplicaciones} nombres={nombreCliente} etiqueta={etiquetaAbono}
          estado={sp.estado} gestiona={permisos.gestionaCobranzas} aprueba={permisos.apruebaCobranzas} />
      )}
      {ver === 'estados' && (
        !elegido ? (
          <section className="tarjeta">
            <p className="ayuda">Todavía no hay cuotas ni abonos. Las cuotas se crean al confirmar un pedido con sus condiciones comerciales; las facturas de antes del sistema se cargan como saldo inicial.</p>
            {permisos.gestionaCobranzas && <SaldoInicial clientes={clientes} cliente={null} />}
          </section>
        ) : (
          <EstadoCuenta cliente={clientes.find((c) => c.id === elegido)!} clientes={clientes} hoy={hoy} tc={tc}
            cuotas={todo.cuotas.filter((q) => q.cliente_id === elegido)} abonos={todo.abonos.filter((b) => b.cliente_id === elegido)}
            aplicaciones={todo.aplicaciones} ajustes={todo.ajustes.filter((j) => j.cliente_id === elegido)} etiqueta={etiquetaAbono}
            gestiona={permisos.gestionaCobranzas} editaCuotas={permisos.gestionaCobranzas || permisos.esComercial} />
        )
      )}
    </div>
  );
}

function Estado({ texto, tono }: { texto: string; tono: string }) {
  return <span className={`cob-estado ${tono}`}>{texto}</span>;
}

function EstadoCuenta({
  cliente, clientes, cuotas, abonos, aplicaciones, ajustes, hoy, tc, etiqueta, gestiona, editaCuotas,
}: {
  cliente: Cliente; clientes: Cliente[]; cuotas: CuotaCxc[]; abonos: AbonoCxc[]; aplicaciones: { abono_id: string; cuota_id: string; monto: number }[];
  ajustes: Awaited<ReturnType<typeof leerCuentaCliente>>['ajustes']; hoy: string; tc: number | null; etiqueta: (b: AbonoCxc) => string;
  gestiona: boolean; editaCuotas: boolean;
}) {
  const r = resumenCliente(cuotas, abonos, aplicaciones, hoy);
  const movs = movimientos(r.moneda, cuotas, abonos, ajustes, hoy, { formato: formatoFecha, etiquetaAbono: etiqueta });
  const pedidos = [...new Set(cuotas.filter((q) => q.pedido_id).map((q) => q.pedido_id!))];
  const otras = cuotas.filter((q) => q.moneda !== r.moneda);
  const desde = movs[0]?.fecha;
  return (
    <>
      <section className="tarjeta cob-cliente">
        <div className="cob-cliente-id">
          <span className="cob-avatar" aria-hidden="true">{iniciales(cliente.razon_social)}</span>
          <div>
            <h2>{cliente.razon_social}</h2>
            <p className="ayuda">{[documentoConNumero(cliente.pais, cliente.nit_ruc), nombrePais(cliente.pais), `Cuenta en ${r.moneda === 'USD' ? 'USD' : 'Bs'}`].filter(Boolean).join(' · ')}</p>
          </div>
        </div>
        <form className="cob-cambiar no-imprimir" action="/cobranzas">
          <label>Cliente
            <select name="cliente" defaultValue={cliente.id}>
              {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
          </label>
          <button className="boton secundario boton-chico" type="submit">Ver</button>
        </form>
        <p className="solo-imprimir">Estado de cuenta al {formatoFecha(hoy)}{desde ? ` · desde ${formatoFecha(desde)}` : ''}</p>
      </section>

      <div className="franja-cifras cob-cifras">
        <div className="destacada">
          <span>Saldo por cobrar</span><strong>{monto(r.saldo, r.moneda, 0)}</strong>
          <small>{r.moneda === 'USD' && tc ? `Ref. ${monto(r.saldo * tc, 'BOB', 0)} al T/C BCB de hoy (${tc.toLocaleString('es-BO')})` : r.declarado > 0 ? `Incluye ${monto(r.declarado, r.moneda, 0)} declarados sin confirmar` : 'Declarado y confirmado'}</small>
        </div>
        <div className={r.vencido > 0 ? 'alerta' : undefined}>
          <span>Vencido</span><strong>{monto(r.vencido, r.moneda, 0)}</strong>
          <small>{r.vencido > 0 ? 'Aviso en el piloto: no bloquea' : 'Ninguna cuota vencida'}</small>
        </div>
        <div className={r.proximo7 > 0 ? 'alerta' : undefined}>
          <span>Vence en 7 días</span><strong>{monto(r.proximo7, r.moneda, 0)}</strong>
          <small>{r.proximaCuota ? `${nombreCuota(r.proximaCuota)} · vence ${formatoFecha(r.proximaCuota.vence_el)}` : 'Nada por vencer'}</small>
        </div>
        <div>
          <span>A favor del cliente</span><strong>{monto(r.aFavor, r.moneda, 0)}</strong>
          <small>{r.aFavor > 0 ? 'Abonos sin aplicar: aplíquelos en Abonos' : 'Sin abonos sin aplicar'}</small>
        </div>
      </div>

      <div className="cob-rejilla">
        <section className="tarjeta cob-movimientos" aria-labelledby="titulo-movimientos">
          <div className="cob-paso-cabeza">
            <h2 id="titulo-movimientos">Movimientos</h2>
            <small>Cargos desde el pedido confirmado · la balanza no genera cargos</small>
          </div>
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas cob-tabla">
              <thead><tr><th>Fecha</th><th>Documento y detalle</th><th className="num">Cargo {r.moneda === 'USD' ? 'USD' : 'Bs'}</th><th className="num">Abono {r.moneda === 'USD' ? 'USD' : 'Bs'}</th><th className="num">Saldo</th><th>Estado</th></tr></thead>
              <tbody>
                {movs.map((m) => (
                  <tr key={`${m.tipo}-${m.id}`}>
                    <td data-etiqueta="Fecha">{formatoFecha(m.fecha)}</td>
                    <td><strong>{m.titulo}</strong><span className="sub-celda">{m.detalle}</span></td>
                    <td className="num" data-etiqueta="Cargo">{m.cargo ? cifra(m.cargo) : '—'}</td>
                    <td className="num cob-verde" data-etiqueta="Abono">{m.abono ? cifra(m.abono) : '—'}</td>
                    <td className="num" data-etiqueta="Saldo"><strong>{cifra(m.saldo)}</strong></td>
                    <td><Estado texto={m.estado} tono={m.tono} /></td>
                  </tr>
                ))}
                {!movs.length && <tr><td colSpan={6} className="ayuda">Sin movimientos.</td></tr>}
              </tbody>
              {movs.length > 0 && (
                <tfoot><tr>
                  <th>Totales</th><td className="ayuda">{movs.length} movimientos</td>
                  <td className="num"><strong>{cifra(movs.reduce((s, m) => s + m.cargo, 0))}</strong></td>
                  <td className="num cob-verde"><strong>{cifra(movs.reduce((s, m) => s + m.abono, 0))}</strong></td>
                  <td className="num"><strong>{cifra(movs.at(-1)!.saldo)}</strong></td>
                  <td className="ayuda">Saldo al {formatoFecha(hoy)}</td>
                </tr></tfoot>
              )}
            </table>
          </div>
          {otras.length > 0 && <p className="ayuda">Además hay {otras.length} cuota(s) en {otras[0]!.moneda === 'USD' ? 'USD' : 'Bs'}: se ven en la lista de cuotas.</p>}

          <h3 className="cob-subtitulo">Cuotas</h3>
          <ul className="cob-lista-cuotas">
            {cuotas.map((q) => {
              const e = estadoCuota(q, hoy);
              return (
                <li key={q.id}>
                  <div className="cob-cuota-cabeza">
                    <div>
                      <strong>{nombreCuota(q)}</strong>
                      <small>{TERMINOS[q.termino] ?? q.termino} · {textoVencimiento(q, formatoFecha)}</small>
                    </div>
                    <div className="cob-cuota-cifras">
                      <span>{monto(q.monto, q.moneda)}</span>
                      {q.ajustes !== 0 && <small>Ajustes {monto(q.ajustes, q.moneda)}</small>}
                      <small>Saldo {monto(q.saldo, q.moneda)}{q.pagado > q.pagado_confirmado ? ` · ${monto(q.pagado - q.pagado_confirmado, q.moneda)} declarado` : ''}</small>
                    </div>
                    <Estado texto={e.texto} tono={e.tono} />
                  </div>
                  {editaCuotas && (
                    <div className="cob-cuota-acciones no-imprimir">
                      <details>
                        <summary>{q.factura_numero ? 'Cambiar factura' : 'Anotar factura'}</summary>
                        <FormularioAccion accion={registrarFactura.bind(null, q.id)} boton="Guardar factura">
                          <div className="rejilla rejilla-3">
                            <label>N.º de factura<Req /><input name="factura_numero" required maxLength={40} defaultValue={q.factura_numero ?? ''} /></label>
                            <label>Fecha de la factura<Req /><input type="date" name="factura_fecha" required defaultValue={q.factura_fecha ?? ''} /></label>
                            {q.vence_regla !== 'dias_factura' && (
                              <label>{q.vence_regla === 'hecho' ? 'Fecha del hecho (o plazo)' : 'Vence el'}<input type="date" name="vence_el" defaultValue={q.vence_el ?? ''} /></label>
                            )}
                          </div>
                          {q.vence_regla === 'dias_factura' && <p className="ayuda">Vence {q.vence_dias} días después de la fecha de la factura.</p>}
                        </FormularioAccion>
                      </details>
                      <details>
                        <summary>Proponer ajuste</summary>
                        <FormularioAccion accion={proponerAjuste.bind(null, q.id)} boton="Proponer ajuste">
                          <div className="rejilla rejilla-3">
                            <label>Tipo
                              <select name="tipo" defaultValue="credito"><option value="credito">Nota de crédito (baja la deuda)</option><option value="debito">Nota de débito (sube la deuda)</option></select>
                            </label>
                            <label>Monto ({q.moneda === 'USD' ? 'USD' : 'Bs'})<Req /><input name="monto" required inputMode="decimal" autoComplete="off" /></label>
                          </div>
                          <label>Motivo<Req /><input name="motivo" required maxLength={300} placeholder="Ej. pedido cerrado con 2 t menos" /></label>
                          <p className="ayuda">Lo aprueba gerencia o el administrador.</p>
                        </FormularioAccion>
                      </details>
                    </div>
                  )}
                </li>
              );
            })}
          </ul>
          {gestiona && <SaldoInicial clientes={clientes} cliente={cliente.id} />}
        </section>

        <aside className="cob-lateral">
          {pedidos.map((pid) => {
            const qs = cuotas.filter((q) => q.pedido_id === pid);
            const total = qs.reduce((s, q) => s + q.monto + q.ajustes, 0);
            const pagado = qs.reduce((s, q) => s + q.pagado, 0);
            const pct = total > 0 ? Math.min(Math.round((pagado / total) * 100), 100) : 0;
            const toneladas = qs.reduce((s, q) => s + (q.toneladas ?? 0), 0);
            return (
              <section key={pid} className="tarjeta cob-pedido">
                <div className="cob-paso-cabeza">
                  <h3><Link href={`/pedidos/${pid}`}>{qs[0]!.pedido_codigo}</Link></h3>
                  <small>{[toneladas ? `${toneladas.toLocaleString('es-BO')} t` : null, qs[0]!.precio_t ? `${monto(qs[0]!.precio_t, qs[0]!.moneda, 0)}/t` : null].filter(Boolean).join(' · ')}</small>
                </div>
                <div className="cob-barra" role="img" aria-label={`Pagado ${pct} %`}><span style={{ width: `${pct}%` }} /></div>
                <small className="ayuda">Pagado {pct} % · por cobrar {100 - pct} %</small>
                {qs.map((q) => {
                  const e = estadoCuota(q, hoy);
                  return (
                    <div key={q.id} className={`cob-mini-cuota ${e.tono}`}>
                      <div><strong>Cuota {q.numero}{q.toneladas ? ` · ${q.toneladas.toLocaleString('es-BO')} t` : ''}</strong><strong>{q.saldo <= 0 ? 'Pagada' : monto(q.saldo, q.moneda, 0)}</strong></div>
                      <small>{[TERMINOS[q.termino], q.vence_hecho, q.factura_numero ? `Factura ${q.factura_numero}` : null, q.vence_el ? `vence ${formatoFecha(q.vence_el)}` : null].filter(Boolean).join(' · ')}</small>
                    </div>
                  );
                })}
              </section>
            );
          })}
          <section className="tarjeta cob-antiguedad">
            <h3>Antigüedad del saldo</h3>
            {([
              ['Por vencer', r.antiguedad.porVencer], ['Vencido 1 a 30 días', r.antiguedad.d1a30], ['31 a 60 días', r.antiguedad.d31a60],
              ['61 a 90 días', r.antiguedad.d61a90], ['Más de 90 días', r.antiguedad.mas90],
            ] as const).map(([t, v], i) => (
              <div key={t} className={i === 0 || v > 0 ? 'fuerte' : undefined}><span>{t}</span><span>{cifra(v)}</span></div>
            ))}
          </section>
          <p className="cob-nota no-imprimir"><strong>Logística y almacén</strong> ven solo el semáforo del pedido (Pago al día / Pendiente), sin montos.</p>
        </aside>
      </div>
    </>
  );
}

function SaldoInicial({ clientes, cliente }: { clientes: Cliente[]; cliente: string | null }) {
  return (
    <details className="ayuda-plegable no-imprimir">
      <summary>Cargar saldo inicial (factura de antes del sistema)</summary>
      <FormularioAccion accion={cargarSaldoInicial} boton="Cargar saldo inicial" cancelar>
        <div className="rejilla rejilla-3">
          <label>Cliente<Req />
            <select name="cliente_id" required defaultValue={cliente ?? ''}>
              <option value="">Elija…</option>
              {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
          </label>
          <label>N.º de factura<Req /><input name="factura_numero" required maxLength={40} placeholder="Ej. 136/26" /></label>
          <label>Fecha de la factura<Req /><input type="date" name="factura_fecha" required /></label>
          <label>Moneda<select name="moneda" defaultValue="USD"><option value="USD">USD</option><option value="BOB">Bs</option></select></label>
          <label>Saldo por cobrar<Req /><input name="monto" required inputMode="decimal" autoComplete="off" placeholder="Ej. 72.500" /></label>
          <label>Vence el<input type="date" name="vence_el" /></label>
          <label>Término
            <select name="termino" defaultValue="credito">
              {Object.entries(TERMINOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
            </select>
          </label>
        </div>
        <label>Nota<input name="nota" maxLength={300} placeholder="Ej. PED-N6UWMR, anticipado; envío aún sin cargar" /></label>
        <p className="ayuda">Anote solo lo que falta cobrar. Sin fecha de vencimiento, la cuota queda «sin vencimiento aún».</p>
      </FormularioAccion>
    </details>
  );
}

function VistaAbonos({
  abonos, cuotas, aplicaciones, nombres, etiqueta, estado, gestiona, aprueba,
}: {
  abonos: AbonoCxc[]; cuotas: CuotaCxc[]; aplicaciones: { abono_id: string; cuota_id: string; monto: number }[]; nombres: Map<string, string>;
  etiqueta: (b: AbonoCxc) => string; estado?: string; gestiona: boolean; aprueba: boolean;
}) {
  const disp = disponibleAbonos(abonos, aplicaciones, cuotas);
  const filtro = estado === 'declarado' || estado === 'confirmado' || estado === 'anulado' ? estado : null;
  const lista = filtro ? abonos.filter((b) => b.estado === filtro) : abonos;
  const cuotaPorId = new Map(cuotas.map((q) => [q.id, q]));
  return (
    <section className="tarjeta">
      <div className="cob-paso-cabeza">
        <h2>Abonos</h2>
        <nav className="segmento-estado" aria-label="Filtrar por estado">
          <Link href="/cobranzas?ver=abonos" className={!filtro ? 'activo' : undefined} aria-current={!filtro ? 'page' : undefined}>Todos</Link>
          {(['declarado', 'confirmado', 'anulado'] as const).map((e) => (
            <Link key={e} href={`/cobranzas?ver=abonos&estado=${e}`} className={filtro === e ? 'activo' : undefined} aria-current={filtro === e ? 'page' : undefined}>{ESTADO_ABONO[e]}</Link>
          ))}
        </nav>
      </div>
      {!lista.length ? <p className="ayuda">Sin abonos{filtro ? ` en estado «${ESTADO_ABONO[filtro].toLowerCase()}»` : ''}.</p> : (
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas cob-tabla">
            <thead><tr><th>Fecha valor</th><th>Cliente y depósito</th><th className="num">Monto</th><th>Aplicado a</th><th>Estado</th><th>Acciones</th></tr></thead>
            <tbody>
              {lista.map((b) => {
                const aps = aplicaciones.filter((a) => a.abono_id === b.id);
                const libre = disp.get(b.id) ?? 0;
                const abiertas = cuotas.filter((q) => q.cliente_id === b.cliente_id && q.saldo > 0);
                return (
                  <tr key={b.id}>
                    <td data-etiqueta="Fecha">{formatoFecha(b.fecha_valor)}</td>
                    <td>
                      <strong><Link href={`/cobranzas?cliente=${b.cliente_id}`}>{nombres.get(b.cliente_id) ?? 'Cliente'}</Link></strong>
                      <span className="sub-celda">{etiqueta(b)}{b.glosa ? ` · ${b.glosa}` : ''}</span>
                      {b.comprobante_ruta && <a className="sub-celda" href={`/cobranzas/comprobante/${b.id}`} target="_blank" rel="noopener noreferrer">Ver comprobante</a>}
                      {b.anulado_motivo && <span className="sub-celda">Anulado: {b.anulado_motivo}</span>}
                    </td>
                    <td className="num" data-etiqueta="Monto">{monto(b.monto, b.moneda)}</td>
                    <td data-etiqueta="Aplicado a">
                      {aps.map((a, i) => { const q = cuotaPorId.get(a.cuota_id); return <span key={i} className="sub-celda">{q ? nombreCuota(q) : 'Cuota'} · {q ? monto(a.monto, q.moneda) : cifra(a.monto)}</span>; })}
                      {b.estado !== 'anulado' && libre > 0 && <span className="sub-celda cob-a-cuenta">A cuenta: {monto(libre, b.moneda)}</span>}
                    </td>
                    <td><Estado texto={ESTADO_ABONO[b.estado]} tono={b.estado === 'confirmado' ? 'ok' : b.estado === 'anulado' ? 'neutro' : 'aviso'} /></td>
                    <td className="cob-acciones">
                      {gestiona && b.estado === 'declarado' && (
                        <FormularioAccion accion={confirmarAbono.bind(null, b.id)} boton="Confirmar en banco" claseBoton="boton boton-chico"
                          confirmar="¿Vio este depósito en el extracto del banco?"><span hidden /></FormularioAccion>
                      )}
                      {b.estado !== 'anulado' && libre > 0 && abiertas.length > 0 && (
                        <details>
                          <summary>Aplicar a una cuota</summary>
                          <FormularioAccion accion={aplicarSaldoAbono.bind(null, b.id)} boton="Aplicar">
                            <label>Cuota<Req />
                              <select name="cuota_id" required defaultValue={abiertas[0]!.id}>
                                {abiertas.map((q) => <option key={q.id} value={q.id}>{nombreCuota(q)} · saldo {monto(q.saldo, q.moneda)}</option>)}
                              </select>
                            </label>
                            <label>Monto (en la moneda de la cuota)<Req /><input name="monto" required inputMode="decimal" defaultValue={cifra(Math.min(libre, abiertas[0]!.saldo))} /></label>
                          </FormularioAccion>
                        </details>
                      )}
                      {aprueba && b.estado !== 'anulado' && (
                        <details>
                          <summary>Anular</summary>
                          <FormularioAccion accion={anularAbono.bind(null, b.id)} boton="Anular abono" claseBoton="boton peligro boton-chico"
                            confirmar="El abono queda anulado y sus aplicaciones dejan de contar. ¿Continuar?">
                            <label>Motivo<Req /><input name="motivo" required maxLength={300} placeholder="Ej. registrado dos veces" /></label>
                          </FormularioAccion>
                        </details>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function VistaCartera({ filas, nombres, tc }: { filas: ReturnType<typeof cartera>; nombres: Map<string, string>; tc: number | null }) {
  const usd = filas.filter((f) => f.moneda === 'USD');
  const total = usd.reduce((s, f) => s + f.saldo, 0);
  const vencido = usd.reduce((s, f) => s + f.vencido, 0);
  const proximo = usd.reduce((s, f) => s + f.proximo7, 0);
  return (
    <>
      <div className="franja-cifras cob-cifras">
        <div className="destacada"><span>Cartera en USD</span><strong>{monto(total, 'USD', 0)}</strong><small>{tc ? `Ref. ${monto(total * tc, 'BOB', 0)} al T/C de hoy` : `${usd.length} clientes`}</small></div>
        <div className={vencido > 0 ? 'alerta' : undefined}><span>Vencido</span><strong>{monto(vencido, 'USD', 0)}</strong><small>{total > 0 ? `${Math.round((vencido / total) * 100)} % de la cartera` : '—'}</small></div>
        <div className={proximo > 0 ? 'alerta' : undefined}><span>Vence en 7 días</span><strong>{monto(proximo, 'USD', 0)}</strong><small>Para llamar esta semana</small></div>
        <div><span>Clientes con saldo</span><strong>{new Set(filas.map((f) => f.cliente_id)).size}</strong><small>En USD y Bs</small></div>
      </div>
      <section className="tarjeta">
        {!filas.length ? <p className="ayuda">Ningún cliente con saldo por cobrar.</p> : (
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas cob-tabla">
              <thead><tr><th>Cliente</th><th className="num">Saldo</th><th className="num">Vencido</th><th className="num">Vence en 7 días</th><th className="num">Cuotas abiertas</th><th>Más antigua</th></tr></thead>
              <tbody>
                {filas.map((f) => (
                  <tr key={`${f.cliente_id}-${f.moneda}`}>
                    <td><Link href={`/cobranzas?cliente=${f.cliente_id}`}><strong>{nombres.get(f.cliente_id) ?? 'Cliente'}</strong></Link></td>
                    <td className="num" data-etiqueta="Saldo"><strong>{monto(f.saldo, f.moneda)}</strong></td>
                    <td className="num" data-etiqueta="Vencido">{f.vencido ? monto(f.vencido, f.moneda) : '—'}</td>
                    <td className="num" data-etiqueta="Vence en 7 días">{f.proximo7 ? monto(f.proximo7, f.moneda) : '—'}</td>
                    <td className="num" data-etiqueta="Cuotas abiertas">{f.cuotas}</td>
                    <td data-etiqueta="Más antigua">{f.masAntigua ? <Estado texto={`Vencida hace ${f.masAntigua} d`} tono="alerta" /> : <Estado texto="Al día" tono="ok" />}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
