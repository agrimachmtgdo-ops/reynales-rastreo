import { documentoConNumero, nombrePais } from '@/lib/paises';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { leerEstado } from '@/lib/tipoCambio';
import { leerCuentaCliente } from '@/lib/cobranzasServidor';
import {
  abonoVigente, cartera, CATEGORIAS_DIFERENCIA, cifra, cuadraEstado, diferenciasAlConfirmar, disponibleAbonos, ESTADO_ABONO, estadoCuenta, estadoCuota,
  monedasCliente, monto, nombreCuota, nombreMes, nombreMoneda, pendientesMes, TERMINOS, textoVencimiento, UMBRAL_DIFERENCIA_USD,
  type AbonoCxc, type AplicacionCxc, type CuotaCxc, type MesCxc, type Moneda,
} from '@/lib/cobranzas';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import {
  anularAbono, aplicarSaldoAbono, cargarSaldoFavor, cargarSaldoInicial, cerrarMes, confirmarAbonoBanco, generarCuotas, moverAplicacion,
  proponerAjuste, reabrirMes, rechazarAbono, registrarFactura, resolverAjuste, unirSaldoInicial,
} from './acciones';

export const dynamic = 'force-dynamic';

type Ver = 'estados' | 'abonos' | 'cartera' | 'cierre';
interface Cliente { id: string; razon_social: string; nit_ruc: string | null; pais: string }
interface Cuenta { id: string; banco: string; moneda: 'USD' | 'BOB'; ultimos4: string }

const fechaValida = (v: string | undefined) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null);
/** Día anterior a una fecha AAAA-MM-DD (fila «saldo anterior»). */
const diaAnterior = (f: string) => new Date(Date.parse(`${f}T12:00:00Z`) - 86_400_000).toISOString().slice(0, 10);
/** Primer día del mes anterior: período por defecto del estado de cuenta. */
const inicioMesAnterior = (hoy: string) => { const [a, m] = hoy.split('-').map(Number); const d = new Date(Date.UTC(a!, m! - 2, 1)); return d.toISOString().slice(0, 10); };
const iniciales = (t: string) => t.replace(/[^\p{L}\s]/gu, ' ').split(/\s+/).filter(Boolean).slice(0, 2).map((p) => p[0]!.toUpperCase()).join('');

/** Cobranzas C1b (diseño «Cobranzas - C1 estado de cuenta»): estados de cuenta, abonos y cartera. */
export default async function PaginaCobranzas({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) {
    return <section className="tarjeta"><h1>Cobranzas</h1><p>Cobranzas la ven administración, gerencia, tesorería y comercial (de sus clientes).</p><Link href="/">Volver al tablero</Link></section>;
  }
  const ver: Ver = sp.ver === 'abonos' || sp.ver === 'cartera' || (sp.ver === 'cierre' && permisos.gestionaCobranzas) ? sp.ver : 'estados';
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
    estado: string; despachado?: number | null; motivo?: 'sin_precio' | 'saldo_inicial' | 'sin_cuotas'; gestiona?: boolean;
  }[];
  if (todo.error) {
    return <section className="tarjeta"><h1>Cobranzas</h1><div className="mensaje-error">Falta aplicar en Supabase la migración de Cobranzas (20270723000100_cobranzas_c1a.sql).</div></section>;
  }
  const clientes = (cli ?? []) as Cliente[];
  const nombreCliente = new Map(clientes.map((c) => [c.id, c.razon_social]));
  const cuentas = new Map(((ctas ?? []) as Cuenta[]).map((c) => [c.id, c]));
  const tc = leerEstado(tcData)?.valor_hoy ?? null;
  const declarados = todo.abonos.filter((b) => b.estado === 'declarado').length;
  // R4 · el comercial ve los abonos que Tesorería rechazó (no están en el banco) para revisarlos con el cliente.
  const rechazados = permisos.gestionaCobranzas ? [] : todo.abonos.filter((b) => b.estado === 'rechazado');
  const ajustesPendientes = todo.ajustes.filter((j) => j.estado === 'propuesto');
  const etiquetaAbono = (b: AbonoCxc) => {
    const c = b.cuenta_id ? cuentas.get(b.cuenta_id) : null;
    return ['Abono', c ? `${c.banco} cta. …${c.ultimos4}` : b.medio, b.numero_operacion ? `op. ${b.numero_operacion}` : null].filter(Boolean).join(' · ');
  };

  // Cliente elegido: el de la URL o el primero con saldo.
  const conMovimiento = [...new Set([...todo.cuotas.map((q) => q.cliente_id), ...todo.abonos.map((b) => b.cliente_id)])];
  const filasCartera = cartera(todo.cuotas, hoy);
  const elegido = sp.cliente && nombreCliente.has(sp.cliente) ? sp.cliente : filasCartera[0]?.cliente_id ?? conMovimiento[0] ?? null;
  // R3 · período del estado de cuenta (por defecto: desde el 1.º del mes anterior hasta hoy).
  const hastaP = fechaValida(sp.hasta) && sp.hasta! <= hoy ? sp.hasta! : hoy;
  const desdeP = fechaValida(sp.desde) && sp.desde! <= hastaP ? sp.desde! : inicioMesAnterior(hoy) <= hastaP ? inicioMesAnterior(hoy) : hastaP;

  return (
    <div className="pagina-pedidos pagina-cobranzas">
      <div className="cabecera-pagina cob-cabecera no-imprimir">
        <div>
          <h1>Cobranzas</h1>
          <p className="ayuda">Abonos, estados de cuenta y cartera de clientes. Solo lo confirmado en banco descuenta la deuda; lo que aún no se facturó se muestra aparte.</p>
        </div>
        <div className="botones">
          {ver !== 'estados' && <a className="boton secundario" href="/cobranzas/exportar">Excel de todos</a>}
          <Link className="boton" href={`/cobranzas/abono${elegido && ver === 'estados' ? `?cliente=${elegido}` : ''}`}>Registrar abono</Link>
        </div>
      </div>
      <nav className="pestanas-pedidos no-imprimir" aria-label="Secciones de Cobranzas">
        <Link href="/cobranzas?ver=abonos" aria-current={ver === 'abonos' ? 'page' : undefined}>Abonos{declarados > 0 && <span className="conteo-pestana">{declarados}</span>}</Link>
        <Link href={`/cobranzas${elegido ? `?cliente=${elegido}` : ''}`} aria-current={ver === 'estados' ? 'page' : undefined}>Estados de cuenta</Link>
        <Link href="/cobranzas?ver=cartera" aria-current={ver === 'cartera' ? 'page' : undefined}>Cartera</Link>
        {permisos.gestionaCobranzas && <Link href="/cobranzas?ver=cierre" aria-current={ver === 'cierre' ? 'page' : undefined}>Cierre de mes</Link>}
      </nav>
      {rechazados.length > 0 && ver !== 'cierre' && (
        <div className="mensaje-error cob-rechazados no-imprimir" role="status">
          <strong>{rechazados.length} abono{rechazados.length === 1 ? '' : 's'} rechazado{rechazados.length === 1 ? '' : 's'} por Tesorería: no se encontr{rechazados.length === 1 ? 'ó' : 'aron'} en el banco.</strong>{' '}
          {rechazados.slice(0, 3).map((b) => `${nombreCliente.get(b.cliente_id) ?? 'Cliente'} ${monto(b.monto, b.moneda)} (${formatoFecha(b.fecha_valor)}): ${b.rechazado_motivo ?? ''}`).join(' · ')}.{' '}
          Revíselo con el cliente; si el dinero aparece, regístrelo de nuevo. <Link href="/cobranzas?ver=abonos&estado=rechazado">Ver rechazados</Link>
        </div>
      )}
      {sp.guardado && (
        <p role="status" className="mensaje-ok no-imprimir">
          {sp.guardado === 'confirmado' ? 'Abono guardado y CONFIRMADO en banco: ya descuenta la deuda.' : 'Abono guardado. Queda POR CONFIRMAR: Tesorería debe verlo en el banco para que descuente la deuda.'}
        </p>
      )}

      {sinCuotas.length > 0 && ver === 'estados' && (
        <section className="tarjeta cob-sin-cuotas no-imprimir" aria-labelledby="titulo-sin-cuotas">
          <div className="cob-paso-cabeza">
            <h2 id="titulo-sin-cuotas">{sinCuotas.length} pedido{sinCuotas.length === 1 ? '' : 's'} sin cuotas de cobro</h2>
            {(() => {
              const t = sinCuotas.reduce((s, p) => s + Number(p.despachado ?? 0), 0);
              return t > 0 ? <small>{t.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t ya despachadas sin cargo en Cobranzas</small> : null;
            })()}
          </div>
          <ul>
            {sinCuotas.map((p) => {
              const desp = Number(p.despachado ?? 0);
              const gestiona = p.gestiona ?? permisos.gestionaCobranzas;
              const motivo = p.motivo ?? (p.precio_t == null ? 'sin_precio' : p.saldo_id ? 'saldo_inicial' : 'sin_cuotas');
              return (
                <li key={p.pedido_id}>
                  <div>
                    <Link href={`/pedidos/${p.pedido_id}`}><strong>{p.codigo}</strong></Link>
                    <small>
                      {[p.cliente, `${Number(p.toneladas).toLocaleString('es-BO')} t`,
                        desp > 0 ? `${desp.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t despachadas` : 'sin despachos',
                        p.estado === 'cumplido' ? 'pedido cumplido' : null,
                        p.precio_t != null && p.moneda ? `× ${cifra(p.precio_t)} = ${monto(Number(p.total), p.moneda)}` : 'sin precio',
                        p.saldo_factura ? `factura ${p.saldo_factura} de antes del sistema${p.saldo_monto != null && p.moneda ? ` (${monto(Number(p.saldo_monto), p.moneda)})` : ''}${p.saldo_coincide ? ': vale lo mismo que el pedido' : ''}` : null,
                      ].filter(Boolean).join(' · ')}
                    </small>
                  </div>
                  {motivo === 'sin_precio' ? (
                    <Link className="boton secundario boton-chico" href={`/pedidos/${p.pedido_id}`}>{gestiona ? 'Ver pedido (falta precio del comercial)' : 'Cargar precio'}</Link>
                  ) : !gestiona ? (
                    <span className="cob-falta">Lo resuelve Tesorería</span>
                  ) : motivo === 'saldo_inicial' && p.saldo_id && p.saldo_coincide ? (
                    <FormularioAccion accion={unirSaldoInicial.bind(null, p.saldo_id, p.pedido_id)} boton="Unir saldo inicial" claseBoton="boton boton-chico"
                      confirmar={`¿Unir la factura ${p.saldo_factura} al pedido ${p.codigo}? Se generan sus cuotas y el saldo inicial queda unido a la que vale lo mismo.`}><span /></FormularioAccion>
                  ) : motivo === 'saldo_inicial' ? (
                    <Link className="boton boton-chico" href={`/cobranzas/pedido/${p.pedido_id}`}>Armar cuotas con la factura {p.saldo_factura}</Link>
                  ) : (
                    <FormularioAccion accion={generarCuotas.bind(null, p.pedido_id)} boton="Generar cuotas" claseBoton="boton secundario boton-chico"
                      confirmar={`¿Generar las cuotas de ${p.codigo} según sus términos?`}><span /></FormularioAccion>
                  )}
                </li>
              );
            })}
          </ul>
          {sinCuotas.some((p) => (p.motivo ?? '') === 'saldo_inicial') && (
            <p className="ayuda">Mientras el cliente tenga una factura de antes del sistema sin unir, las cuotas no se crean solas: así esa deuda no se cuenta dos veces.</p>
          )}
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
                  <FormularioAccion accion={resolverAjuste.bind(null, j.id, true)} boton="Aprobar" claseBoton="boton boton-chico"
                    confirmar={`¿Aprobar este ajuste? ${j.tipo === 'credito' ? 'Nota de crédito: baja' : 'Nota de débito: sube'} la deuda de ${q ? nombreCuota(q) : 'la cuota'} en ${q ? monto(j.monto, q.moneda) : cifra(j.monto)}${q ? ` (de ${cifra(q.monto + q.ajustes)} a ${cifra(q.monto + q.ajustes + (j.tipo === 'credito' ? -j.monto : j.monto))})` : ''}. Motivo: ${j.motivo}`}>
                    <input type="hidden" name="nota" value="" />
                  </FormularioAccion>
                  <details>
                    <summary>Rechazar</summary>
                    <FormularioAccion accion={resolverAjuste.bind(null, j.id, false)} boton="Rechazar ajuste" claseBoton="boton peligro boton-chico" confirmar="¿Rechazar este ajuste? La deuda queda como está.">
                      <label>Motivo<Req /><input name="nota" required maxLength={300} /></label>
                    </FormularioAccion>
                  </details>
                </li>
              );
            })}
          </ul>
        </section>
      )}

      {ver === 'cierre' && <VistaCierre supabase={supabase} esAdmin={permisos.esAdmin} aprueba={permisos.apruebaCobranzas} />}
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
            {permisos.gestionaCobranzas && <SaldoFavor clientes={clientes} cliente={null} />}
          </section>
        ) : (
          <EstadoCuenta cliente={clientes.find((c) => c.id === elegido)!} clientes={clientes} hoy={hoy} tc={tc}
            cuotas={todo.cuotas.filter((q) => q.cliente_id === elegido)} abonos={todo.abonos.filter((b) => b.cliente_id === elegido)}
            aplicaciones={todo.aplicaciones} ajustes={todo.ajustes.filter((j) => j.cliente_id === elegido)} etiqueta={etiquetaAbono}
            gestiona={permisos.gestionaCobranzas} editaCuotas={permisos.gestionaCobranzas || permisos.esComercial}
            periodo={{ desde: desdeP, hasta: hastaP }} monedaPedida={sp.moneda} />
        )
      )}
    </div>
  );
}

function Estado({ texto, tono }: { texto: string; tono: string }) {
  return <span className={`cob-estado ${tono}`}>{texto}</span>;
}

function EstadoCuenta({
  cliente, clientes, cuotas, abonos, aplicaciones, ajustes, hoy, tc, etiqueta, gestiona, editaCuotas, periodo, monedaPedida,
}: {
  cliente: Cliente; clientes: Cliente[]; cuotas: CuotaCxc[]; abonos: AbonoCxc[]; aplicaciones: { abono_id: string; cuota_id: string; monto: number }[];
  ajustes: Awaited<ReturnType<typeof leerCuentaCliente>>['ajustes']; hoy: string; tc: number | null; etiqueta: (b: AbonoCxc) => string;
  gestiona: boolean; editaCuotas: boolean; periodo: { desde: string; hasta: string }; monedaPedida: string | undefined;
}) {
  const monedas = monedasCliente(cuotas, abonos);
  const moneda: Moneda = monedaPedida === 'BOB' && monedas.includes('BOB') ? 'BOB' : monedaPedida === 'USD' && monedas.includes('USD') ? 'USD' : monedas[0] ?? 'USD';
  const ec = estadoCuenta(moneda, cuotas, abonos, aplicaciones, ajustes, { ...periodo, hoy }, { formato: formatoFecha, etiquetaAbono: etiqueta });
  const porMoneda = new Map(monedas.map((m) => [m, estadoCuenta(m, cuotas, abonos, aplicaciones, ajustes, { ...periodo, hoy }, { formato: formatoFecha }).porCobrar]));
  const pedidos = [...new Set(cuotas.filter((q) => q.pedido_id && q.moneda === moneda).map((q) => q.pedido_id!))];
  const cuotasMoneda = cuotas.filter((q) => q.moneda === moneda);
  const mon = nombreMoneda(moneda);
  const hastaHoy = periodo.hasta >= hoy;
  const filtro = (extra: Record<string, string>) => {
    const q = new URLSearchParams({ cliente: cliente.id, desde: periodo.desde, hasta: periodo.hasta, moneda, ...extra });
    return `/cobranzas?${q.toString()}`;
  };
  const consulta = new URLSearchParams({ cliente: cliente.id, desde: periodo.desde, hasta: periodo.hasta, moneda }).toString();
  return (
    <>
      <section className="tarjeta cob-cliente">
        <div className="cob-cliente-cabeza">
          <div className="cob-cliente-id">
            <span className="cob-avatar" aria-hidden="true">{iniciales(cliente.razon_social)}</span>
            <div>
              <h2>{cliente.razon_social}</h2>
              <p className="ayuda">{[documentoConNumero(cliente.pais, cliente.nit_ruc), nombrePais(cliente.pais)].filter(Boolean).join(' · ')}</p>
            </div>
          </div>
          <div className="botones">
            <a className="boton secundario" href={`/cobranzas/exportar?${consulta}`}>Excel de este cliente</a>
            <Link className="boton secundario cob-boton-cliente" href={`/cobranzas/estado?${consulta}`}>Estado de cuenta para el cliente</Link>
          </div>
        </div>
        <form className="cob-filtros" action="/cobranzas">
          <label>Cliente
            <select name="cliente" defaultValue={cliente.id}>
              {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
          </label>
          <label>Desde<input type="date" name="desde" defaultValue={periodo.desde} max={hoy} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={periodo.hasta} max={hoy} /></label>
          <input type="hidden" name="moneda" value={moneda} />
          <button className="boton secundario" type="submit">Ver</button>
        </form>
        {monedas.length > 1 && (
          <>
            <nav className="segmento-estado cob-monedas" aria-label="Moneda">
              {monedas.map((m) => (
                <Link key={m} href={filtro({ moneda: m })} className={m === moneda ? 'activo' : undefined} aria-current={m === moneda ? 'page' : undefined}>
                  {nombreMoneda(m)} · debe {cifra(porMoneda.get(m) ?? 0)}
                </Link>
              ))}
            </nav>
            <p className="ayuda">El cliente tiene deudas en dos monedas: cada una se muestra por separado y nunca se suman.</p>
          </>
        )}
      </section>

      <div className="franja-cifras cob-cifras">
        <div className="destacada">
          <span>Saldo por cobrar ({mon})</span><strong>{cifra(ec.porCobrar)}</strong>
          <small>{hastaHoy ? (ec.aFavor > 0 ? `Saldo de la tabla ${cifra(ec.final)} = por cobrar − a favor` : 'Igual al saldo final de la tabla') : `Al ${formatoFecha(hoy)} (la tabla llega al ${formatoFecha(periodo.hasta)})`}{moneda === 'USD' && tc ? ` · Ref. ${monto(ec.porCobrar * tc, 'BOB', 0)}` : ''}</small>
        </div>
        <div className={ec.porConfirmar > 0 ? 'alerta' : undefined}>
          <span>Por confirmar en banco</span><strong>{cifra(ec.porConfirmar)}</strong>
          <small>{ec.porConfirmar > 0 ? 'Abonos avisados · aún no descuentan' : 'Nada pendiente de confirmar'}</small>
        </div>
        <div className={ec.vencido > 0 ? 'alerta' : undefined}>
          <span>Vencido</span><strong>{cifra(ec.vencido)}</strong>
          <small>{ec.vencido > 0 ? 'Aviso en el piloto: no bloquea' : ec.proximaCuota ? `${nombreCuota(ec.proximaCuota)} vence el ${formatoFecha(ec.proximaCuota.vence_el)}` : 'Ninguna cuota vencida'}</small>
        </div>
        <div>
          <span>A favor del cliente</span><strong>{cifra(ec.aFavor)}</strong>
          <small>{ec.aFavor > 0 ? 'Dinero confirmado sin aplicar: aplíquelo en Abonos' : 'Dinero confirmado sin aplicar a cuotas'}</small>
        </div>
      </div>

      <div className="cob-rejilla">
        <section className="tarjeta cob-movimientos" aria-labelledby="titulo-movimientos">
          <div className="cob-paso-cabeza">
            <h2 id="titulo-movimientos">Movimientos en {mon} del {formatoFecha(periodo.desde)} al {formatoFecha(periodo.hasta)}</h2>
            <small>Cada fila lleva la fecha del documento, no la de hoy</small>
          </div>
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas cob-tabla">
              <thead><tr><th>Fecha</th><th>Documento y detalle</th><th className="num">Cargo</th><th className="num">Abono</th><th className="num">Saldo</th><th>Estado</th></tr></thead>
              <tbody>
                <tr className="cob-fila-anterior">
                  <td data-etiqueta="Fecha">{formatoFecha(diaAnterior(periodo.desde))}</td>
                  <td><strong>Saldo anterior al período</strong></td>
                  <td className="num" data-etiqueta="Cargo">—</td><td className="num" data-etiqueta="Abono">—</td>
                  <td className="num" data-etiqueta="Saldo"><strong>{cifra(ec.anterior)}</strong></td>
                  <td><span className="ayuda">Arrastre</span></td>
                </tr>
                {ec.filas.map((m) => (
                  <tr key={`${m.tipo}-${m.id}`} className={m.porConfirmar ? 'cob-fila-por-confirmar' : undefined}>
                    <td data-etiqueta="Fecha">{formatoFecha(m.fecha)}</td>
                    <td><strong>{m.porConfirmar ? m.titulo.replace(/^Abono/, 'Abono avisado') : m.titulo}</strong>{m.detalle && <span className="sub-celda">{m.detalle}</span>}</td>
                    <td className="num" data-etiqueta="Cargo">{m.cargo ? cifra(m.cargo) : '—'}</td>
                    <td className={`num ${m.porConfirmar ? 'cob-tenue' : 'cob-verde'}`} data-etiqueta="Abono">{m.porConfirmar ? `(${cifra(m.porConfirmar)})` : m.abono ? cifra(m.abono) : '—'}</td>
                    <td className="num" data-etiqueta="Saldo"><strong>{cifra(m.saldo)}</strong></td>
                    <td><Estado texto={m.estado} tono={m.tono} /></td>
                  </tr>
                ))}
                {!ec.filas.length && <tr><td colSpan={6} className="ayuda">Sin movimientos en el período.</td></tr>}
              </tbody>
              <tfoot><tr>
                <th>Totales</th>
                <td className="ayuda">{hastaHoy ? (cuadraEstado(ec) ? `Saldo final = por cobrar${ec.aFavor > 0 ? ' − a favor' : ''} ✓ cuadra` : `No cuadra con el saldo por cobrar (${cifra(ec.porCobrar - ec.aFavor)}): avise a sistemas`) : `${ec.filas.length} movimientos`}</td>
                <td className="num"><strong>{cifra(ec.cargos)}</strong></td>
                <td className="num cob-verde"><strong>{cifra(ec.abonos)}</strong></td>
                <td className="num"><strong>{cifra(ec.final)}</strong></td>
                <td className="ayuda">Saldo al {formatoFecha(periodo.hasta)}</td>
              </tr></tfoot>
            </table>
          </div>

          <h3 className="cob-subtitulo">Cuotas en {mon}</h3>
          <ul className="cob-lista-cuotas">
            {cuotasMoneda.map((q) => {
              const e = estadoCuota(q, hoy);
              const conf = q.saldo_confirmado ?? q.saldo;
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
                      <small>Debe {monto(Math.max(conf, 0), q.moneda)}{conf > q.saldo ? ` · ${monto(conf - Math.max(q.saldo, 0), q.moneda)} por confirmar` : ''}</small>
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
                            <label>Monto ({mon})<Req /><input name="monto" required inputMode="decimal" autoComplete="off" /></label>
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
            {!cuotasMoneda.length && <li className="ayuda">Sin cuotas en {mon}.</li>}
          </ul>
          {gestiona && <SaldoInicial clientes={clientes} cliente={cliente.id} />}
          {gestiona && <SaldoFavor clientes={clientes} cliente={cliente.id} />}
        </section>

        <aside className="cob-lateral">
          {pedidos.map((pid) => {
            const qs = cuotasMoneda.filter((q) => q.pedido_id === pid);
            const total = qs.reduce((s, q) => s + q.monto + q.ajustes, 0);
            const pagado = qs.reduce((s, q) => s + q.pagado_confirmado, 0);
            const pct = total > 0 ? Math.min(Math.round((pagado / total) * 100), 100) : 0;
            const toneladas = qs.reduce((s, q) => s + (q.toneladas ?? 0), 0);
            return (
              <section key={pid} className="tarjeta cob-pedido">
                <div className="cob-paso-cabeza">
                  <h3><Link href={`/pedidos/${pid}`}>{qs[0]!.pedido_codigo}</Link></h3>
                  <small>{[toneladas ? `${toneladas.toLocaleString('es-BO')} t` : null, qs[0]!.precio_t ? `${monto(qs[0]!.precio_t, qs[0]!.moneda, 0)}/t` : null].filter(Boolean).join(' · ')}</small>
                </div>
                <div className="cob-barra" role="img" aria-label={`Pagado ${pct} %`}><span style={{ width: `${pct}%` }} /></div>
                <small className="ayuda">Pagado y confirmado {pct} % · por cobrar {100 - pct} %</small>
                {qs.map((q) => {
                  const e = estadoCuota(q, hoy);
                  const conf = q.saldo_confirmado ?? q.saldo;
                  return (
                    <div key={q.id} className={`cob-mini-cuota ${e.tono}`}>
                      <div><strong>Cuota {q.numero}{q.toneladas ? ` · ${q.toneladas.toLocaleString('es-BO')} t` : ''}</strong><strong>{conf <= 0 ? 'Pagada' : monto(conf, q.moneda, 0)}</strong></div>
                      <small>{[TERMINOS[q.termino], q.vence_hecho, q.factura_numero ? `Factura ${q.factura_numero}` : null, q.vence_el ? `vence ${formatoFecha(q.vence_el)}` : null].filter(Boolean).join(' · ')}</small>
                    </div>
                  );
                })}
              </section>
            );
          })}
          {ec.cuotasPorFacturar.length > 0 && (
            <section className="tarjeta cob-por-facturar">
              <h3>Por facturar ({mon}) · {cifra(ec.porFacturar)}</h3>
              <p className="ayuda">Pedidos confirmados que aún no tienen factura. No suman a la deuda ni salen en el estado de cuenta del cliente hasta anotar la factura.</p>
              {ec.cuotasPorFacturar.map((q) => (
                <div key={q.id}>
                  <span>{nombreCuota(q)}{q.toneladas ? ` · ${q.toneladas.toLocaleString('es-BO')} t` : ''}</span>
                  <span>{cifra(q.saldo_confirmado ?? q.saldo)}</span>
                </div>
              ))}
            </section>
          )}
          <section className="tarjeta cob-antiguedad">
            <h3>Antigüedad del saldo ({mon})</h3>
            {([
              ['Por vencer', ec.antiguedad.porVencer], ['Vencido 1 a 30 días', ec.antiguedad.d1a30], ['31 a 60 días', ec.antiguedad.d31a60],
              ['61 a 90 días', ec.antiguedad.d61a90], ['Más de 90 días', ec.antiguedad.mas90],
            ] as const).map(([t, v], i) => (
              <div key={t} className={i === 0 || v > 0 ? 'fuerte' : undefined}><span>{t}</span><span>{cifra(v)}</span></div>
            ))}
          </section>
          <p className="cob-nota"><strong>Logística y almacén</strong> ven solo el semáforo del pedido (Pago al día / Por confirmar / Pendiente), sin montos.</p>
        </aside>
      </div>
    </>
  );
}

function SaldoInicial({ clientes, cliente }: { clientes: Cliente[]; cliente: string | null }) {
  return (
    <details className="ayuda-plegable no-imprimir">
      <summary>Cargar saldo inicial{cliente ? ` de ${clientes.find((c) => c.id === cliente)?.razon_social ?? 'este cliente'}` : ''} (factura de antes del sistema)</summary>
      <FormularioAccion accion={cargarSaldoInicial} boton="Cargar saldo inicial" cancelar>
        <div className="rejilla rejilla-3">
          {cliente ? <input type="hidden" name="cliente_id" value={cliente} /> : (
            <label>Cliente<Req />
              <select name="cliente_id" required defaultValue="">
                <option value="">Elija…</option>
                {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
              </select>
            </label>
          )}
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
  abonos: AbonoCxc[]; cuotas: CuotaCxc[]; aplicaciones: AplicacionCxc[]; nombres: Map<string, string>;
  etiqueta: (b: AbonoCxc) => string; estado?: string; gestiona: boolean; aprueba: boolean;
}) {
  const disp = disponibleAbonos(abonos, aplicaciones, cuotas);
  const filtro = estado === 'declarado' || estado === 'confirmado' || estado === 'rechazado' || estado === 'anulado' ? estado : null;
  const lista = filtro ? abonos.filter((b) => b.estado === filtro) : abonos;
  const cuotaPorId = new Map(cuotas.map((q) => [q.id, q]));
  return (
    <section className="tarjeta">
      <div className="cob-paso-cabeza">
        <h2>Abonos</h2>
        <nav className="segmento-estado" aria-label="Filtrar por estado">
          <Link href="/cobranzas?ver=abonos" className={!filtro ? 'activo' : undefined} aria-current={!filtro ? 'page' : undefined}>Todos</Link>
          {(['declarado', 'confirmado', 'rechazado', 'anulado'] as const).map((e) => (
            <Link key={e} href={`/cobranzas?ver=abonos&estado=${e}`} className={filtro === e ? 'activo' : undefined} aria-current={filtro === e ? 'page' : undefined}>{ESTADO_ABONO[e]}</Link>
          ))}
        </nav>
      </div>
      {!lista.length ? <p className="ayuda">Sin abonos{filtro ? ` en estado «${ESTADO_ABONO[filtro].toLowerCase()}»` : ''}.</p> : (
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas cob-tabla">
            <thead><tr><th>Fecha del depósito</th><th>Cliente y depósito</th><th className="num">Monto</th><th>Aplicado a</th><th>Estado</th><th>Acciones</th></tr></thead>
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
                      {b.rechazado_motivo && <span className="sub-celda cob-falta">Rechazado: {b.rechazado_motivo}</span>}
                      {b.monto_declarado != null && <span className="sub-celda">Avisado {monto(b.monto_declarado, b.moneda)}; entró {monto(b.monto, b.moneda)}</span>}
                    </td>
                    <td className="num" data-etiqueta="Monto">{monto(b.monto, b.moneda)}</td>
                    <td data-etiqueta="Aplicado a">
                      {aps.map((a, i) => {
                        const q = cuotaPorId.get(a.cuota_id);
                        const destinos = q ? cuotas.filter((x) => x.cliente_id === b.cliente_id && x.id !== q.id && x.moneda === q.moneda && x.saldo > 0) : [];
                        return (
                          <span key={a.id ?? i} className="sub-celda">
                            {q ? nombreCuota(q) : 'Cuota'} · {q ? monto(a.monto, q.moneda) : cifra(a.monto)}
                            {gestiona && a.id && abonoVigente(b) && q && (
                              <details className="cob-mover">
                                <summary>Quitar o pasar…</summary>
                                <FormularioAccion accion={moverAplicacion.bind(null, a.id)} boton="Guardar" claseBoton="boton boton-chico"
                                  confirmar="Queda en la bitácora con su nombre y el motivo. ¿Continuar?">
                                  <label>Llevar a
                                    <select name="destino" defaultValue="">
                                      <option value="">Quitar: queda a favor del cliente</option>
                                      {destinos.map((x) => <option key={x.id} value={x.id}>Pasar a {nombreCuota(x)} · debe {monto(x.saldo, x.moneda)}</option>)}
                                    </select>
                                  </label>
                                  <label>Monto ({nombreMoneda(q.moneda)})<Req /><input name="monto" required inputMode="decimal" defaultValue={cifra(a.monto)} /></label>
                                  <label>Motivo<Req /><input name="motivo" required minLength={10} maxLength={300} placeholder="Ej. se aplicó a la factura equivocada" /></label>
                                </FormularioAccion>
                              </details>
                            )}
                          </span>
                        );
                      })}
                      {abonoVigente(b) && libre > 0 && <span className="sub-celda cob-a-cuenta">A favor del cliente: {monto(libre, b.moneda)}</span>}
                    </td>
                    <td><Estado texto={ESTADO_ABONO[b.estado]} tono={b.estado === 'confirmado' ? 'ok' : b.estado === 'anulado' ? 'neutro' : b.estado === 'rechazado' ? 'alerta' : 'aviso'} /></td>
                    <td className="cob-acciones">
                      {gestiona && b.estado === 'declarado' && (
                        <RevisarEnBanco abono={b} aplicaciones={aplicaciones} cuotas={cuotas} cliente={nombres.get(b.cliente_id) ?? 'Cliente'} etiqueta={etiqueta(b)} />
                      )}
                      {abonoVigente(b) && libre > 0 && abiertas.length > 0 && (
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
                      {aprueba && b.estado !== 'anulado' && b.estado !== 'rechazado' && (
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
  const totales = (m: Moneda) => {
    const f = filas.filter((x) => x.moneda === m);
    return { n: f.length, saldo: f.reduce((s, x) => s + x.saldo, 0), vencido: f.reduce((s, x) => s + x.vencido, 0), proximo: f.reduce((s, x) => s + x.proximo7, 0), porFacturar: f.reduce((s, x) => s + x.porFacturar, 0) };
  };
  const usd = totales('USD');
  const bs = totales('BOB');
  return (
    <>
      <div className="franja-cifras cob-cifras">
        <div className="destacada"><span>Cartera exigible en USD</span><strong>{monto(usd.saldo, 'USD', 0)}</strong><small>{[tc && usd.saldo ? `Ref. ${monto(usd.saldo * tc, 'BOB', 0)} al T/C de hoy` : null, usd.porFacturar ? `+ ${monto(usd.porFacturar, 'USD', 0)} por facturar` : null].filter(Boolean).join(' · ') || `${usd.n} clientes`}</small></div>
        <div><span>Cartera exigible en Bs</span><strong>{monto(bs.saldo, 'BOB', 0)}</strong><small>{bs.porFacturar ? `+ ${monto(bs.porFacturar, 'BOB', 0)} por facturar · ` : ''}no se suma a USD</small></div>
        <div className={usd.vencido + bs.vencido > 0 ? 'alerta' : undefined}><span>Vencido</span><strong>{monto(usd.vencido, 'USD', 0)}</strong><small>{bs.vencido ? `y ${monto(bs.vencido, 'BOB', 0)}` : usd.saldo > 0 ? `${Math.round((usd.vencido / usd.saldo) * 100)} % de la cartera en USD` : '—'}</small></div>
        <div className={usd.proximo + bs.proximo > 0 ? 'alerta' : undefined}><span>Vence en 7 días</span><strong>{monto(usd.proximo, 'USD', 0)}</strong><small>{bs.proximo ? `y ${monto(bs.proximo, 'BOB', 0)}` : 'Para llamar esta semana'}</small></div>
      </div>
      <section className="tarjeta">
        {!filas.length ? <p className="ayuda">Ningún cliente con saldo por cobrar.</p> : (<>
          <p className="ayuda">Saldo exigible = cuotas facturadas, anticipos y saldos de antes del sistema. «Por facturar» es lo confirmado en pedidos que aún no tiene factura.</p>
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas cob-tabla">
              <thead><tr><th>Cliente</th><th>Moneda</th><th className="num">Saldo exigible</th><th className="num">Vencido</th><th className="num">Vence en 7 días</th><th className="num">Por facturar</th><th className="num">Cuotas abiertas</th><th>Más antigua</th></tr></thead>
              <tbody>
                {filas.map((f) => (
                  <tr key={`${f.cliente_id}-${f.moneda}`}>
                    <td><Link href={`/cobranzas?cliente=${f.cliente_id}&moneda=${f.moneda}`}><strong>{nombres.get(f.cliente_id) ?? 'Cliente'}</strong></Link></td>
                    <td data-etiqueta="Moneda">{nombreMoneda(f.moneda)}</td>
                    <td className="num" data-etiqueta="Saldo"><strong>{cifra(f.saldo)}</strong></td>
                    <td className="num" data-etiqueta="Vencido">{f.vencido ? cifra(f.vencido) : '—'}</td>
                    <td className="num" data-etiqueta="Vence en 7 días">{f.proximo7 ? cifra(f.proximo7) : '—'}</td>
                    <td className="num cob-tenue" data-etiqueta="Por facturar">{f.porFacturar ? cifra(f.porFacturar) : '—'}</td>
                    <td className="num" data-etiqueta="Cuotas abiertas">{f.cuotas}</td>
                    <td data-etiqueta="Más antigua">{f.masAntigua ? <Estado texto={`Vencida hace ${f.masAntigua} d`} tono="alerta" /> : <Estado texto="Al día" tono="ok" />}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>)}
      </section>
    </>
  );
}

/** R4 · «¿Lo ve en el banco?»: confirma con el monto que entró y cierra las diferencias pequeñas, o rechaza. */
function RevisarEnBanco({ abono: b, aplicaciones, cuotas, cliente, etiqueta }: {
  abono: AbonoCxc; aplicaciones: AplicacionCxc[]; cuotas: CuotaCxc[]; cliente: string; etiqueta: string;
}) {
  const difs = diferenciasAlConfirmar(b, aplicaciones, cuotas, b.monto);
  return (
    <>
      <details className="cob-revisar" open>
        <summary>¿Lo ve en el banco?</summary>
        <FormularioAccion accion={confirmarAbonoBanco.bind(null, b.id)} boton="Confirmar en banco" claseBoton="boton boton-chico"
          confirmar={`Confirmar ${cliente} · ${etiqueta.replace(/^Abono · /, '')} · depósito del ${formatoFecha(b.fecha_valor)}. Al confirmar, el abono descuenta la deuda y entra al libro de tesorería con el monto que entró. ¿Continuar?`}>
          <label>Monto que entró al banco ({nombreMoneda(b.moneda)})<Req />
            <input name="monto_banco" required inputMode="decimal" defaultValue={cifra(b.monto)} />
          </label>
          <p className="ayuda">Si el extracto muestra otro monto, corríjalo: se confirma lo que entró y, si es menos de lo aplicado, se descuenta de las últimas cuotas.</p>
          {difs.map((d) => (
            <div key={d.cuota.id} className="cob-diferencia">
              <strong>{nombreCuota(d.cuota)} queda debiendo {monto(d.debe, d.cuota.moneda)}</strong>
              <label>Diferencia
                <select name={`dif_${d.cuota.id}`} defaultValue="">
                  <option value="">Dejarla: el cliente aún debe {monto(d.debe, d.cuota.moneda)}</option>
                  {CATEGORIAS_DIFERENCIA.map((c) => <option key={c.id} value={c.id}>Cerrar · {c.nombre}</option>)}
                </select>
              </label>
              <small>{d.cierraTesoreria
                ? `Hasta USD ${UMBRAL_DIFERENCIA_USD}: Tesorería la cierra sola con una nota de crédito.`
                : `Es más de USD ${UMBRAL_DIFERENCIA_USD}: al cerrarla queda como ajuste para que gerencia lo apruebe.`}</small>
            </div>
          ))}
        </FormularioAccion>
      </details>
      <details>
        <summary>No está en el banco…</summary>
        <FormularioAccion accion={rechazarAbono.bind(null, b.id)} boton="Rechazar abono" claseBoton="boton peligro boton-chico"
          confirmar="El abono queda RECHAZADO, deja de pagar sus cuotas y el comercial ve el aviso. Se puede volver a registrar si el dinero aparece después. ¿Continuar?">
          <label>Motivo<Req /><input name="motivo" required minLength={10} maxLength={300} placeholder="Ej. no figura en el extracto al 11-dic" /></label>
        </FormularioAccion>
      </details>
    </>
  );
}

/** R4 · Saldo a favor inicial: anticipos o pagos de más de antes del sistema, aún no usados. */
function SaldoFavor({ clientes, cliente }: { clientes: Cliente[]; cliente: string | null }) {
  return (
    <details className="ayuda-plegable no-imprimir">
      <summary>Cargar saldo a favor inicial{cliente ? ` de ${clientes.find((c) => c.id === cliente)?.razon_social ?? 'este cliente'}` : ''} (pagos de antes del sistema)</summary>
      <FormularioAccion accion={cargarSaldoFavor} boton="Cargar saldo a favor" cancelar
        confirmar="Entra como abono «Saldo inicial» ya confirmado (sin cuenta ni comprobante) y aparece en «A favor del cliente». ¿Continuar?">
        <div className="rejilla rejilla-3">
          {cliente ? <input type="hidden" name="cliente_id" value={cliente} /> : (
            <label>Cliente<Req />
              <select name="cliente_id" required defaultValue="">
                <option value="">Elija…</option>
                {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
              </select>
            </label>
          )}
          <label>Moneda<select name="moneda" defaultValue="USD"><option value="USD">USD</option><option value="BOB">Bs</option></select></label>
          <label>Monto a favor<Req /><input name="monto" required inputMode="decimal" autoComplete="off" placeholder="Ej. 5.000" /></label>
          <label>Fecha del saldo<Req /><input type="date" name="fecha" required /></label>
          <label>Referencia<Req /><input name="referencia" required minLength={3} maxLength={300} placeholder="Ej. anticipo oct-2026 (Excel)" /></label>
        </div>
        <p className="ayuda">Solo Tesorería, gerencia o el administrador. Luego se aplica a las cuotas como cualquier abono.</p>
      </FormularioAccion>
    </details>
  );
}

/** R4 · Cierre de mes (diseño «Cobranzas - R4 cierre de mes»). */
async function VistaCierre({ supabase, esAdmin, aprueba }: {
  supabase: Awaited<ReturnType<typeof crearClienteServidor>>; esAdmin: boolean; aprueba: boolean;
}) {
  const { data, error } = await supabase.rpc('meses_cxc');
  if (error) return <section className="tarjeta"><div className="mensaje-error">Falta aplicar en Supabase la migración de Cobranzas R4 (20270803000100_cobranzas_r4.sql).</div></section>;
  const meses = ((data ?? []) as MesCxc[]).map((m) => ({ ...m, mes: String(m.mes).slice(0, 10) }));
  const porCerrar = [...meses].reverse().find((m) => m.estado === 'listo' || m.estado === 'con_pendientes') ?? null;
  const cerrados = meses.filter((m) => m.estado === 'cerrado');
  const ESTADO: Record<MesCxc['estado'], { texto: string; tono: string }> = {
    cerrado: { texto: 'Cerrado', tono: 'neutro' }, en_curso: { texto: 'Abierto (en curso)', tono: 'ok' },
    con_pendientes: { texto: 'Con pendientes', tono: 'alerta' }, listo: { texto: 'Listo para cerrar', tono: 'aviso' },
  };
  return (
    <div className="cob-cierre">
      <section className="tarjeta">
        <h2>Meses</h2>
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas cob-tabla">
            <thead><tr><th>Mes</th><th>Estado</th><th>Pendientes</th><th>Cerrado por</th></tr></thead>
            <tbody>
              {meses.map((m) => (
                <tr key={m.mes} className={porCerrar?.mes === m.mes ? 'cob-mes-elegido' : undefined}>
                  <td><strong>{nombreMes(m.mes).replace(/^./, (c) => c.toUpperCase())}</strong></td>
                  <td data-etiqueta="Estado"><Estado texto={ESTADO[m.estado].texto} tono={ESTADO[m.estado].tono} /></td>
                  <td data-etiqueta="Pendientes">
                    {m.estado === 'en_curso' ? 'Se cierra desde el 1.º del mes siguiente'
                      : pendientesMes(m) ?? (m.movimientos ? `${m.movimientos} movimiento${m.movimientos === 1 ? '' : 's'} · 0 pendientes` : 'Sin movimientos · 0 pendientes')}
                    {m.reabierto_motivo && m.estado !== 'cerrado' && <span className="sub-celda">Reabierto: {m.reabierto_motivo}</span>}
                  </td>
                  <td data-etiqueta="Cerrado por">{m.estado === 'cerrado' && m.cerrado_en ? `${m.cerrado_por ?? '—'} · ${formatoFecha(m.cerrado_en.slice(0, 10))}` : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {cerrados.map((m) => m.saldos && m.saldos.length > 0 && (
          <details key={m.mes} className="ayuda-plegable">
            <summary>Saldos al cierre de {nombreMes(m.mes)}</summary>
            <table className="cob-tabla">
              <thead><tr><th>Cliente</th><th>Moneda</th><th className="num">Cargos</th><th className="num">Abonos</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {m.saldos.map((x) => (
                  <tr key={`${x.cliente_id}-${x.moneda}`}><td>{x.cliente}</td><td>{nombreMoneda(x.moneda)}</td>
                    <td className="num">{cifra(Number(x.cargos))}</td><td className="num">{cifra(Number(x.abonos))}</td><td className="num"><strong>{cifra(Number(x.saldo))}</strong></td></tr>
                ))}
              </tbody>
            </table>
          </details>
        ))}
      </section>

      <aside className="tarjeta cob-cerrar-mes">
        {porCerrar ? (
          <>
            <h2>Cerrar {nombreMes(porCerrar.mes)}</h2>
            <ul className="cob-checks">
              <li className={porCerrar.abonos_por_confirmar ? 'falta' : 'ok'}>{porCerrar.abonos_por_confirmar ? `Quedan ${porCerrar.abonos_por_confirmar} abono(s) por confirmar en banco` : 'No quedan abonos por confirmar en banco'}</li>
              <li className={porCerrar.ajustes_por_aprobar ? 'falta' : 'ok'}>{porCerrar.ajustes_por_aprobar ? `Quedan ${porCerrar.ajustes_por_aprobar} ajuste(s) por aprobar` : 'No quedan ajustes por aprobar'}</li>
            </ul>
            <div className="cob-aviso-cierre">
              <strong>Al cerrar, el mes queda bloqueado</strong>
              <p>Nadie podrá registrar, confirmar, rechazar, mover ni quitar abonos con fecha de {nombreMes(porCerrar.mes)}. Una corrección se hace en el mes abierto con un ajuste.</p>
            </div>
            <p className="ayuda">Se guarda el saldo de cada cliente (USD y Bs) al último día del mes, y queda en la bitácora quién cerró y cuándo.</p>
            {!aprueba ? <p className="ayuda">El cierre lo hacen gerencia o el administrador.</p>
              : porCerrar.estado === 'con_pendientes' ? <button type="button" className="boton" disabled>Falta: {pendientesMes(porCerrar)}</button>
              : (
                <FormularioAccion accion={cerrarMes.bind(null, porCerrar.mes)} boton={`Cerrar ${nombreMes(porCerrar.mes)}`} claseBoton="boton"
                  confirmar={`¿Cerrar ${nombreMes(porCerrar.mes)}? Quedan bloqueados los abonos y aplicaciones con fecha de ese mes. Solo el administrador puede reabrirlo.`}><span hidden /></FormularioAccion>
              )}
          </>
        ) : <p className="ayuda">No hay meses terminados por cerrar.</p>}
        {esAdmin && cerrados.length > 0 && (
          <div className="cob-reabrir">
            <h3>Reabrir un mes cerrado (solo administrador)</h3>
            <p className="ayuda">Pide un motivo de al menos 10 letras y queda en la bitácora. Al volver a cerrar se guarda un saldo nuevo.</p>
            <FormularioAccion accion={reabrirMes.bind(null, cerrados[0]!.mes)} boton={`Reabrir ${nombreMes(cerrados[0]!.mes)}…`} claseBoton="boton secundario"
              confirmar={`¿Reabrir ${nombreMes(cerrados[0]!.mes)}? Se podrán volver a cambiar sus abonos.`}>
              <label>Motivo<Req /><input name="motivo" required minLength={10} maxLength={300} placeholder="Ej. se registró un depósito con fecha equivocada" /></label>
            </FormularioAccion>
          </div>
        )}
      </aside>
    </div>
  );
}
