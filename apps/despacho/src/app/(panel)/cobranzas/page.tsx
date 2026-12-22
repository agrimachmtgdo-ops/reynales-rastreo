import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import { documentoConNumero, nombrePais } from '@/lib/paises';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { leerEstado } from '@/lib/tipoCambio';
import { leerCuentaCliente } from '@/lib/cobranzasServidor';
import {
  abonoVigente, agendaCobranza, cartera, CATEGORIAS_DIFERENCIA, cifra, esExigible, filtrarCartera, totalesCartera, type FiltroCartera, type FilaAgenda, cuadraEstado, diferenciasAlConfirmar, disponibleAbonos, ESTADO_ABONO, estadoCuenta, estadoCuota,
  monedasCliente, monto, nombreCuota, nombreMes, nombreMoneda, pendientesMes, TERMINOS, textoVencimiento, UMBRAL_DIFERENCIA_USD,
  type AbonoCxc, type AplicacionCxc, type CuotaCxc, type MesCxc, type Moneda,
} from '@/lib/cobranzas';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import AjusteConVistaPrevia from './AjusteConVistaPrevia';
import {
  anularAbono, aplicarSaldoAbono, cargarSaldoFavor, cargarSaldoInicial, cerrarMes, confirmarAbonoBanco, generarCuotas, moverAplicacion,
  proponerAjuste, reabrirMes, rechazarAbono, registrarFactura, resolverAjuste, unirSaldoInicial,
} from './acciones';

export const dynamic = 'force-dynamic';

type Ver = 'inicio' | 'clientes' | 'estados' | 'abonos' | 'cierre';
interface Cliente { id: string; razon_social: string; nit_ruc: string | null; pais: string; comercial_id?: string | null }
type PedidoSinCuotas = {
  pedido_id: string; codigo: string; cliente: string; toneladas: number; precio_t: number | null; moneda: 'USD' | 'BOB' | null;
  terminos_pago: string | null; total: number | null; saldo_id: string | null; saldo_factura: string | null; saldo_monto: number | null; saldo_coincide: boolean;
  estado: string; despachado?: number | null; motivo?: 'sin_precio' | 'saldo_inicial' | 'sin_cuotas'; gestiona?: boolean;
};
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
    return <><AvisoLectura /><section className="tarjeta"><h1>Cobranzas</h1><p>Cobranzas la ven administración, gerencia, tesorería y comercial (de sus clientes).</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const [{ data: cli }, { data: ctas }, { data: tcData }, todo, { data: sinCuotasData }, { data: comData }, { data: tesData }] = await Promise.all([
    supabase.from('clientes').select('id, razon_social, nit_ruc, pais, comercial_id').order('razon_social'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4, activa, clase'),
    supabase.rpc('estado_tipo_cambio'),
    leerCuentaCliente(supabase, null),
    supabase.rpc('pedidos_sin_cuotas'),
    supabase.rpc('comerciales'),
    // K2 · quién confirma abonos en el banco (solo lo puede consultar quien lleva las cuentas).
    permisos.gestionaCobranzas ? supabase.rpc('personas_tesoreria') : Promise.resolve({ data: null }),
  ]);
  // R2 · pedidos activos sin cuotas (solo quien lleva las cuentas; sin la migración R2 queda vacío).
  const sinCuotas = (sinCuotasData ?? []) as PedidoSinCuotas[];
  const comerciales = new Map(((comData ?? []) as { id: string; nombre: string }[]).map((c) => [c.id, c.nombre]));
  const hayTesoreria = tesData == null ? null : ((tesData as { perfiles: string[] | null }[]).some((u) => (u.perfiles ?? []).includes('tesoreria')));
  if (todo.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Cobranzas</h1><div className="mensaje-error">{mensajeLectura('esta información', todo.error)}</div></section></>;
  }
  const clientes = (cli ?? []) as Cliente[];
  // K2 · Inicio por defecto; «Clientes» es la cartera y, con un cliente elegido, su estado de cuenta.
  const clienteUrl = sp.cliente && clientes.some((c) => c.id === sp.cliente) ? sp.cliente : null;
  const ver: Ver = sp.ver === 'abonos' ? 'abonos'
    : sp.ver === 'cierre' && permisos.gestionaCobranzas ? 'cierre'
    : clienteUrl ? 'estados'
    : sp.ver === 'cartera' || sp.ver === 'clientes' || sp.ver === 'estados' ? 'clientes'
    : 'inicio';
  const nombreCliente = new Map(clientes.map((c) => [c.id, c.razon_social]));
  const listaCuentas = (ctas ?? []) as (Cuenta & { activa?: boolean; clase?: string })[];
  const cuentas = new Map(listaCuentas.map((c) => [c.id, c]));
  const monedasConCuenta = new Set(listaCuentas.filter((c) => c.activa !== false && (c.clase ?? 'banco') === 'banco').map((c) => c.moneda));
  const tc = leerEstado(tcData)?.valor_hoy ?? null;
  const declarados = todo.abonos.filter((b) => b.estado === 'declarado').length;
  // R4 · el comercial ve los abonos que Tesorería rechazó (no están en el banco) para revisarlos con el cliente.
  const rechazados = permisos.gestionaCobranzas ? [] : todo.abonos.filter((b) => b.estado === 'rechazado');
  // E4a · las notas de crédito con documento se aprueban en Facturas (libro de ventas), no aquí.
  const ajustesPendientes = todo.ajustes.filter((j) => j.estado === 'propuesto' && !j.documento_id);
  const etiquetaAbono = (b: AbonoCxc) => {
    const c = b.cuenta_id ? cuentas.get(b.cuenta_id) : null;
    return ['Abono', c ? `${c.banco} cta. …${c.ultimos4}` : b.medio, b.numero_operacion ? `op. ${b.numero_operacion}` : null].filter(Boolean).join(' · ');
  };

  const filasCartera = cartera(todo.cuotas, hoy);
  const elegido = clienteUrl;
  // R3 · período del estado de cuenta (por defecto: desde el 1.º del mes anterior hasta hoy).
  const hastaP = fechaValida(sp.hasta) && sp.hasta! <= hoy ? sp.hasta! : hoy;
  const desdeP = fechaValida(sp.desde) && sp.desde! <= hastaP ? sp.desde! : inicioMesAnterior(hoy) <= hastaP ? inicioMesAnterior(hoy) : hastaP;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-cobranzas">
      <div className="cabecera-pagina cob-cabecera no-imprimir">
        <div>
          <h1>Cobranzas</h1>
          <p className="ayuda">A quién cobrar hoy, qué falta confirmar y cómo está la cartera. Solo lo confirmado en banco descuenta la deuda.</p>
        </div>
        <div className="botones">
          {ver !== 'estados' && <a className="boton secundario" href="/cobranzas/exportar">Excel</a>}
          <Link className="boton" href={`/cobranzas/abono${elegido && ver === 'estados' ? `?cliente=${elegido}` : ''}`}>Registrar abono</Link>
        </div>
      </div>
      <nav className="pestanas-pedidos no-imprimir" aria-label="Secciones de Cobranzas">
        <Link href="/cobranzas" aria-current={ver === 'inicio' ? 'page' : undefined}>Inicio</Link>
        <Link href="/cobranzas?ver=clientes" aria-current={ver === 'clientes' || ver === 'estados' ? 'page' : undefined}>Clientes</Link>
        <Link href="/cobranzas?ver=abonos" aria-current={ver === 'abonos' ? 'page' : undefined}>Abonos{declarados > 0 && <span className="conteo-pestana" aria-label={`${declarados} por confirmar`}>{declarados}</span>}</Link>
        <Link href="/cobranzas/facturas">Facturas</Link>
        <Link href={`/cobranzas/gestion${elegido ? `?cliente=${elegido}` : ''}`}>Gestión y crédito</Link>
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
      {ver === 'inicio' && (
        <VistaInicio filas={filasCartera} cuotas={todo.cuotas} hoy={hoy} tc={tc} nombres={nombreCliente} declarados={declarados}
          sinCuotas={<PedidosSinCuotas lista={sinCuotas} gestiona={permisos.gestionaCobranzas} />} haySinCuotas={sinCuotas.length > 0}
          gestiona={permisos.gestionaCobranzas} faltaUsd={!monedasConCuenta.has('USD')} faltaBs={!monedasConCuenta.has('BOB')} hayTesoreria={hayTesoreria} />
      )}
      {ver === 'clientes' && (
        <VistaCartera filas={filasCartera} clientes={clientes} comerciales={comerciales} tc={tc} filtro={sp.filtro} buscar={sp.q} comercial={sp.comercial}
          sinCuotas={sinCuotas.length} gestiona={permisos.gestionaCobranzas} />
      )}
      {ver === 'abonos' && (
        <VistaAbonos abonos={todo.abonos} cuotas={todo.cuotas} aplicaciones={todo.aplicaciones} nombres={nombreCliente} etiqueta={etiquetaAbono}
          estado={sp.estado} gestiona={permisos.gestionaCobranzas} aprueba={permisos.apruebaCobranzas} />
      )}
      {ver === 'estados' && elegido && (
          <EstadoCuenta cliente={clientes.find((c) => c.id === elegido)!} clientes={clientes} hoy={hoy} tc={tc}
            cuotas={todo.cuotas.filter((q) => q.cliente_id === elegido)} abonos={todo.abonos.filter((b) => b.cliente_id === elegido)}
            aplicaciones={todo.aplicaciones} ajustes={todo.ajustes.filter((j) => j.cliente_id === elegido)} etiqueta={etiquetaAbono}
            gestiona={permisos.gestionaCobranzas} editaCuotas={permisos.gestionaCobranzas || permisos.esComercial}
            periodo={{ desde: desdeP, hasta: hastaP }} monedaPedida={sp.moneda} cuotaElegida={sp.cuota}
            bitacora={sp.cuota ? await leerHistorialCuota(supabase, sp.cuota) : []} />
      )}
    </div>
    </>
  );
}

/** R2/K1 · Pedidos activos sin cuotas de cobro, con la acción que corresponde a cada uno (K2: en el Inicio). */
function PedidosSinCuotas({ lista, gestiona: gestionaTodo }: { lista: PedidoSinCuotas[]; gestiona: boolean }) {
  if (!lista.length) return null;
  return (
    <section className="tarjeta cob-sin-cuotas no-imprimir" aria-labelledby="titulo-sin-cuotas">
      <div className="cob-paso-cabeza">
        <h2 id="titulo-sin-cuotas">{lista.length} pedido{lista.length === 1 ? '' : 's'} sin cuotas de cobro</h2>
        {(() => {
          const t = lista.reduce((s, p) => s + Number(p.despachado ?? 0), 0);
          return t > 0 ? <small>{t.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t ya despachadas sin cargo en Cobranzas</small> : null;
        })()}
      </div>
      <ul>
        {lista.map((p) => {
          const desp = Number(p.despachado ?? 0);
          const gestiona = p.gestiona ?? gestionaTodo;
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
      {lista.some((p) => (p.motivo ?? '') === 'saldo_inicial') && (
        <p className="ayuda">Mientras el cliente tenga una factura de antes del sistema sin unir, las cuotas no se crean solas: así esa deuda no se cuenta dos veces.</p>
      )}
    </section>
  );
}

function Estado({ texto, tono }: { texto: string; tono: string }) {
  return <span className={`cob-estado ${tono}`}>{texto}</span>;
}

function EstadoCuenta({
  cliente, clientes, cuotas, abonos, aplicaciones, ajustes, hoy, tc, etiqueta, gestiona, editaCuotas, periodo, monedaPedida: monedaUrl, cuotaElegida, bitacora,
}: {
  cliente: Cliente; clientes: Cliente[]; cuotas: CuotaCxc[]; abonos: AbonoCxc[]; aplicaciones: { abono_id: string; cuota_id: string; monto: number }[];
  ajustes: Awaited<ReturnType<typeof leerCuentaCliente>>['ajustes']; hoy: string; tc: number | null; etiqueta: (b: AbonoCxc) => string;
  gestiona: boolean; editaCuotas: boolean; periodo: { desde: string; hasta: string }; monedaPedida: string | undefined;
  cuotaElegida: string | undefined; bitacora: HistorialCuota[];
}) {
  const monedas = monedasCliente(cuotas, abonos);
  const ficha = cuotaElegida ? cuotas.find((q) => q.id === cuotaElegida) ?? null : null;
  const monedaPedida = monedaUrl ?? ficha?.moneda;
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
            <Link className="cob-volver no-imprimir" href="/cobranzas?ver=clientes" aria-label="Volver a la lista de clientes">←</Link>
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
                <li key={q.id} id={`cuota-${q.id}`} className={ficha?.id === q.id ? 'cob-cuota-elegida' : undefined}>
                  <div className="cob-cuota-cabeza">
                    <div>
                      <Link href={`${filtro({ cuota: q.id })}#ficha-cuota`}><strong>{nombreCuota(q)}</strong></Link>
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
                          <AjusteConVistaPrevia moneda={q.moneda} toneladas={q.toneladas} precioT={q.precio_t} monto={q.monto} ajustes={q.ajustes} pagadoConfirmado={q.pagado_confirmado} />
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
          {ficha && ficha.moneda === moneda && <FichaCuota q={ficha} hoy={hoy} bitacora={bitacora} cerrar={filtro({})} />}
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

interface HistorialCuota { accion: string; en: string; detalle: Record<string, unknown> | null }

const ACCIONES_CUOTA: Record<string, string> = {
  crear: 'Cuota creada', guardar: 'Cuotas del pedido guardadas', factura: 'Factura anotada', anular: 'Cuota anulada',
  saldo_inicial: 'Saldo de antes del sistema cargado', unir_saldo_inicial: 'Unida a la factura de antes del sistema',
  armar_con_saldo_inicial: 'Armada con la factura de antes del sistema',
};

/** K2 · Historial de una cuota (bitácora de Cobranzas, más reciente primero). */
async function leerHistorialCuota(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, cuota: string): Promise<HistorialCuota[]> {
  if (!/^[0-9a-f-]{36}$/i.test(cuota)) return [];
  const { data } = await supabase.from('cxc_bitacora').select('accion, en, detalle').eq('entidad', 'cuota').eq('entidad_id', cuota)
    .order('en', { ascending: false }).limit(12);
  return (data ?? []) as HistorialCuota[];
}

/** K2 · Ficha de la cuota elegida (diseño «Cobranzas - K2 cliente y cuota»). */
function FichaCuota({ q, hoy, bitacora, cerrar }: { q: CuotaCxc; hoy: string; bitacora: HistorialCuota[]; cerrar: string }) {
  const e = estadoCuota(q, hoy);
  const conf = Math.max(q.saldo_confirmado ?? q.saldo, 0);
  const porConfirmar = Math.max(conf - Math.max(q.saldo, 0), 0);
  return (
    <section id="ficha-cuota" className="tarjeta cob-ficha-cuota" aria-labelledby="titulo-ficha-cuota">
      <div className="cob-paso-cabeza">
        <h3 id="titulo-ficha-cuota">{nombreCuota(q)}</h3>
        <Estado texto={e.texto} tono={e.tono} />
      </div>
      <p className="ayuda">{[TERMINOS[q.termino] ?? q.termino, q.toneladas != null && q.precio_t != null ? `${q.toneladas.toLocaleString('es-BO')} t × ${monto(q.precio_t, q.moneda, 0)}` : null,
        q.factura_numero ? `factura ${q.factura_numero}${q.factura_fecha ? ` del ${formatoFecha(q.factura_fecha)}` : ''}` : 'sin factura', textoVencimiento(q, formatoFecha)].filter(Boolean).join(' · ')}</p>
      {!esExigible(q) && <p className="cob-aviso-chico">Por facturar: no es deuda exigible ni sale en el estado de cuenta del cliente hasta anotar la factura.</p>}
      <dl className="cob-ficha-cifras">
        <div><dt>Monto</dt><dd>{monto(q.monto, q.moneda)}</dd></div>
        {q.ajustes !== 0 && <div><dt>Ajustes aprobados</dt><dd>{monto(q.ajustes, q.moneda)}</dd></div>}
        <div><dt>Pagado confirmado</dt><dd className="cob-verde">{cifra(q.pagado_confirmado)}</dd></div>
        <div><dt>Avisado, por confirmar</dt><dd className={porConfirmar ? 'cob-ambar' : undefined}>{cifra(porConfirmar)}</dd></div>
        <div className="total"><dt>Saldo</dt><dd>{monto(conf, q.moneda)}</dd></div>
      </dl>
      <div className="botones">
        {conf > 0 && <Link className="boton boton-chico" href={`/cobranzas/abono?cliente=${q.cliente_id}`}>Registrar abono</Link>}
        <a className="boton secundario boton-chico" href={`#cuota-${q.id}`}>Factura o ajuste</a>
        <Link className="boton secundario boton-chico" href={cerrar}>Cerrar</Link>
      </div>
      {bitacora.length > 0 && (
        <div className="cob-historial">
          <h4>Historial de la cuota</h4>
          <ul>{bitacora.map((h, i) => <li key={i}>{formatoFecha(h.en.slice(0, 10))} · {ACCIONES_CUOTA[h.accion] ?? h.accion.replace(/_/g, ' ')}</li>)}</ul>
        </div>
      )}
    </section>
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

/** K2 · Inicio (diseño «Cobranzas - K2 inicio»): cifras del día, agenda de cobranza y lo que falta preparar. */
function VistaInicio({
  filas, cuotas, hoy, tc, nombres, declarados, sinCuotas, haySinCuotas, gestiona, faltaUsd, faltaBs, hayTesoreria,
}: {
  filas: ReturnType<typeof cartera>; cuotas: CuotaCxc[]; hoy: string; tc: number | null; nombres: Map<string, string>; declarados: number;
  sinCuotas: React.ReactNode; haySinCuotas: boolean; gestiona: boolean; faltaUsd: boolean; faltaBs: boolean; hayTesoreria: boolean | null;
}) {
  const usd = totalesCartera(filas, 'USD');
  const bs = totalesCartera(filas, 'BOB');
  const agenda = agendaCobranza(cuotas, hoy);
  const usaUsd = cuotas.some((q) => q.moneda === 'USD');
  const usaBs = cuotas.some((q) => q.moneda === 'BOB');
  const avisos = [
    faltaUsd && usaUsd ? 'Falta una cuenta bancaria en USD: no se pueden registrar transferencias en dólares.' : null,
    faltaBs && usaBs ? 'Falta una cuenta bancaria en Bs: no se pueden registrar depósitos en bolivianos.' : null,
    hayTesoreria === false ? 'Nadie tiene el perfil Tesorería: los abonos avisados quedan sin confirmar en el banco.' : null,
  ].filter(Boolean) as string[];
  const dosMonedas = (u: number, b: number, dec = 0) => [u || !b ? monto(u, 'USD', dec) : null, b ? monto(b, 'BOB', dec) : null].filter(Boolean).join(' · ');
  const grupo = (titulo: string, tono: 'alerta' | 'aviso' | 'neutro', lista: FilaAgenda[], vacio: string) => (
    <div className={`cob-agenda-grupo ${tono}`}>
      <h3>{titulo} ({lista.length})</h3>
      {!lista.length ? <p className="ayuda">{vacio}</p> : (
        <ul>
          {lista.map(({ cuota: q, saldo, porConfirmar, dias }) => (
            <li key={q.id}>
              <div>
                <Link href={`/cobranzas?cliente=${q.cliente_id}&moneda=${q.moneda}&cuota=${q.id}`}><strong>{nombres.get(q.cliente_id) ?? 'Cliente'} · {q.pedido_codigo ?? (q.factura_numero ? `fac. ${q.factura_numero}` : 'saldo inicial')}{q.pedido_codigo && q.factura_numero ? ` · fac. ${q.factura_numero}` : ''}</strong></Link>
                <small>{[
                  TERMINOS[q.termino] ?? q.termino,
                  q.toneladas ? `${q.toneladas.toLocaleString('es-BO')} t` : null,
                  dias == null ? textoVencimiento(q, formatoFecha) : dias < 0 ? `venció el ${formatoFecha(q.vence_el)} (hace ${-dias} día${dias === -1 ? '' : 's'})` : dias === 0 ? 'vence hoy' : `vence el ${formatoFecha(q.vence_el)} (en ${dias} día${dias === 1 ? '' : 's'})`,
                  q.vence_hecho && dias != null ? q.vence_hecho : null,
                  !esExigible(q) ? 'por facturar: no es deuda aún' : null,
                  porConfirmar > 0 ? `${monto(porConfirmar, q.moneda, 0)} avisados por confirmar` : null,
                ].filter(Boolean).join(' · ')}</small>
              </div>
              <strong className="cob-agenda-monto">{monto(saldo, q.moneda, 0)}</strong>
              {esExigible(q)
                ? <Link className="boton secundario boton-chico" href={`/cobranzas/abono?cliente=${q.cliente_id}`}>Registrar abono</Link>
                : <Link className="boton secundario boton-chico" href={`/cobranzas?cliente=${q.cliente_id}&moneda=${q.moneda}&cuota=${q.id}`}>Ver cuota</Link>}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
  return (
    <>
      <div className="franja-cifras cob-cifras cob-cifras-inicio">
        <div className="destacada">
          <span>Exigible en USD</span><strong>{cifra(usd.saldo, 0)}</strong>
          <small>{[`Facturado, anticipos y saldos de antes · ${usd.clientes} cliente${usd.clientes === 1 ? '' : 's'}`, bs.saldo ? `y ${monto(bs.saldo, 'BOB', 0)}` : null, tc && usd.saldo ? `Ref. ${monto(usd.saldo * tc, 'BOB', 0)}` : null].filter(Boolean).join(' · ')}</small>
        </div>
        <div className={usd.vencido + bs.vencido > 0 ? 'alerta' : undefined}>
          <span>Vencido</span><strong>{dosMonedas(usd.vencido, bs.vencido)}</strong>
          <small>{usd.conVencido + bs.conVencido > 0 ? `${usd.conVencido + bs.conVencido} cliente${usd.conVencido + bs.conVencido === 1 ? '' : 's'} · el más antiguo hace ${Math.max(usd.masAntigua, bs.masAntigua)} días` : 'Nada vencido'}</small>
        </div>
        <div className={usd.proximo7 + bs.proximo7 > 0 ? 'aviso' : undefined}>
          <span>Vence en 7 días</span><strong>{dosMonedas(usd.proximo7, bs.proximo7)}</strong>
          <small>{agenda.semana.length ? `${agenda.semana.length} cuota${agenda.semana.length === 1 ? '' : 's'} para llamar esta semana` : 'Nada vence esta semana'}</small>
        </div>
        <div>
          <span>Por confirmar en banco</span><strong>{dosMonedas(usd.porConfirmar, bs.porConfirmar)}</strong>
          <small>{declarados ? `${declarados} abono${declarados === 1 ? '' : 's'} avisado${declarados === 1 ? '' : 's'} · aún no descuentan` : 'Abonos avisados que aún no descuentan'}</small>
        </div>
        <div className="cob-cifra-tenue">
          <span>Por facturar</span><strong>{dosMonedas(usd.porFacturar, bs.porFacturar)}</strong>
          <small>Pedidos confirmados sin factura · no es deuda aún</small>
        </div>
      </div>
      <div className="cob-inicio">
        <section className="tarjeta cob-agenda" aria-labelledby="titulo-agenda">
          <div className="cob-paso-cabeza">
            <h2 id="titulo-agenda">Agenda de cobranza de hoy</h2>
            <small>Ordenada por urgencia. Toque un cliente para ver la cuota.</small>
          </div>
          {grupo('Vencidas', 'alerta', agenda.vencidas, 'Ninguna cuota vencida.')}
          {grupo('Vencen en los próximos 7 días', 'aviso', agenda.semana, 'Nada vence esta semana.')}
          {agenda.sinFecha.length > 0 && grupo('Sin fecha de cobro', 'neutro', agenda.sinFecha, '')}
          {agenda.sinFecha.some((f) => !esExigible(f.cuota)) && <p className="ayuda">Lo que está «por facturar» no suma a la deuda exigible hasta que tenga factura o pago.</p>}
        </section>
        <aside className="cob-lateral">
          {sinCuotas}
          {!haySinCuotas && <section className="tarjeta"><h3>Pedidos sin cuotas</h3><p className="ayuda">Todos los pedidos activos tienen sus cuotas de cobro.</p></section>}
          <section className="tarjeta cob-inicio-caja">
            <h3>Abonos por confirmar en el banco</h3>
            <p className="ayuda">{declarados ? `${declarados} abono${declarados === 1 ? '' : 's'} avisado${declarados === 1 ? '' : 's'} esperando a Tesorería.` : 'No hay abonos avisados esperando a Tesorería.'}</p>
            <Link href="/cobranzas?ver=abonos&estado=declarado">Ir a la bandeja</Link>
          </section>
          {gestiona && avisos.length > 0 && (
            <section className="tarjeta cob-inicio-caja cob-preparar">
              <h3>Antes de empezar</h3>
              <ul>{avisos.map((t) => <li key={t}>{t}</li>)}</ul>
              <Link href="/catalogos/cuentas-bancarias">Agregar cuenta bancaria</Link>
            </section>
          )}
        </aside>
      </div>
    </>
  );
}

/** K2 · Clientes y cartera (diseño «Cobranzas - K2 clientes y cartera»): filtros, comercial, por confirmar y próximo cobro. */
function VistaCartera({ filas, clientes, comerciales, tc, filtro: filtroUrl, buscar, comercial, sinCuotas, gestiona }: {
  filas: ReturnType<typeof cartera>; clientes: Cliente[]; comerciales: Map<string, string>; tc: number | null;
  filtro: string | undefined; buscar: string | undefined; comercial: string | undefined; sinCuotas: number; gestiona: boolean;
}) {
  const cli = new Map(clientes.map((c) => [c.id, c]));
  const filtro: FiltroCartera = filtroUrl === 'vencido' || filtroUrl === 'semana' || filtroUrl === 'confirmar' ? filtroUrl : 'todos';
  const texto = (buscar ?? '').trim().toLowerCase();
  const base = filas.filter((f) => (!comercial || cli.get(f.cliente_id)?.comercial_id === comercial)
    && (!texto || (cli.get(f.cliente_id)?.razon_social ?? '').toLowerCase().includes(texto)));
  const vista = filtrarCartera(base, filtro);
  const contar = (x: FiltroCartera) => new Set(filtrarCartera(base, x).map((f) => f.cliente_id)).size;
  const enlace = (extra: Record<string, string | undefined>) => {
    const q = new URLSearchParams({ ver: 'clientes' });
    for (const [k, v] of Object.entries({ filtro, q: buscar, comercial, ...extra })) if (v && !(k === 'filtro' && v === 'todos')) q.set(k, v);
    return `/cobranzas?${q.toString()}`;
  };
  const usd = totalesCartera(vista, 'USD');
  const bs = totalesCartera(vista, 'BOB');
  const comercialesUsados = [...new Set(clientes.map((c) => c.comercial_id).filter(Boolean) as string[])];
  const chips: [FiltroCartera, string, string][] = [['todos', 'Todos', ''], ['vencido', 'Con vencido', 'alerta'], ['semana', 'Vence en 7 días', 'aviso'], ['confirmar', 'Por confirmar', '']];
  const total = (u: number, b: number) => [u ? monto(u, 'USD', 0) : null, b ? monto(b, 'BOB', 0) : null].filter(Boolean).join(' · ') || '—';
  return (
    <>
      <section className="tarjeta cob-filtros-cartera no-imprimir">
        <form action="/cobranzas" className="cob-buscar">
          <input type="hidden" name="ver" value="clientes" />
          {filtro !== 'todos' && <input type="hidden" name="filtro" value={filtro} />}
          <label className="sr-only" htmlFor="cob-buscar">Buscar cliente</label>
          <input id="cob-buscar" type="search" name="q" defaultValue={buscar ?? ''} placeholder="Buscar cliente" />
          {comercialesUsados.length > 0 && (
            <select name="comercial" defaultValue={comercial ?? ''} aria-label="Comercial">
              <option value="">Comercial: todos</option>
              {comercialesUsados.map((id) => <option key={id} value={id}>{comerciales.get(id) ?? 'Comercial'}</option>)}
            </select>
          )}
          <button className="boton secundario" type="submit">Ver</button>
        </form>
        <nav className="cob-chips" aria-label="Filtrar clientes">
          {chips.map(([k, t, tono]) => (
            <Link key={k} href={enlace({ filtro: k })} className={`cob-chip ${tono} ${filtro === k ? 'activo' : ''}`} aria-current={filtro === k ? 'page' : undefined}>{t} ({contar(k)})</Link>
          ))}
        </nav>
      </section>
      <section className="tarjeta">
        {!vista.length ? <p className="ayuda">{filas.length ? 'Ningún cliente con ese filtro.' : 'Ningún cliente con saldo por cobrar.'}</p> : (
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas cob-tabla cob-tabla-cartera">
              <thead><tr><th>Cliente</th><th>Comercial</th><th className="num">Exigible</th><th className="num">Vencido</th><th className="num">Por confirmar</th><th className="num">Por facturar</th><th className="num">Próximo cobro</th></tr></thead>
              <tbody>
                {vista.map((f) => {
                  const c = cli.get(f.cliente_id);
                  const nota = f.vencido > 0 ? `${f.cuotas} cuota${f.cuotas === 1 ? '' : 's'} · la más antigua vencida hace ${f.masAntigua} d` : f.saldo > 0 ? `${f.cuotas} cuota${f.cuotas === 1 ? '' : 's'} abierta${f.cuotas === 1 ? '' : 's'}` : 'Sin deuda exigible';
                  return (
                    <tr key={`${f.cliente_id}-${f.moneda}`} className={f.vencido > 0 ? 'cob-fila-vencida' : undefined}>
                      <td>
                        <Link href={`/cobranzas?cliente=${f.cliente_id}&moneda=${f.moneda}`}><strong>{c?.razon_social ?? 'Cliente'}</strong></Link>
                        <span className={`sub-celda ${f.vencido > 0 ? 'cob-rojo' : ''}`}>{nombreMoneda(f.moneda)} · {nota}</span>
                      </td>
                      <td data-etiqueta="Comercial">{c?.comercial_id ? comerciales.get(c.comercial_id) ?? 'Asignado' : 'Sin comercial'}</td>
                      <td className="num" data-etiqueta="Exigible"><strong>{f.saldo ? monto(f.saldo, f.moneda, 0) : '—'}</strong></td>
                      <td className={`num ${f.vencido ? 'cob-rojo' : ''}`} data-etiqueta="Vencido">{f.vencido ? cifra(f.vencido, 0) : '—'}</td>
                      <td className="num" data-etiqueta="Por confirmar">{f.porConfirmar ? cifra(f.porConfirmar, 0) : '—'}</td>
                      <td className="num cob-tenue" data-etiqueta="Por facturar">{f.porFacturar ? monto(f.porFacturar, f.moneda, 0) : '—'}</td>
                      <td className="num" data-etiqueta="Próximo cobro">{f.vencido ? <Estado texto={`Venció hace ${f.masAntigua} d`} tono="alerta" /> : f.proximoCobro ? formatoFecha(f.proximoCobro) : f.saldo ? 'Sin fecha' : '—'}</td>
                    </tr>
                  );
                })}
              </tbody>
              <tfoot><tr>
                <th>Totales</th><td />
                <td className="num"><strong>{total(usd.saldo, bs.saldo)}</strong>{tc && usd.saldo ? <span className="sub-celda">Ref. {monto(usd.saldo * tc, 'BOB', 0)}</span> : null}</td>
                <td className="num cob-rojo"><strong>{total(usd.vencido, bs.vencido)}</strong></td>
                <td className="num"><strong>{total(usd.porConfirmar, bs.porConfirmar)}</strong></td>
                <td className="num cob-tenue"><strong>{total(usd.porFacturar, bs.porFacturar)}</strong></td>
                <td />
              </tr></tfoot>
            </table>
          </div>
        )}
        <p className="ayuda">Cada moneda se suma por separado. «Por facturar» no se imprime al cliente ni cuenta como deuda.{sinCuotas > 0 ? ` Hay ${sinCuotas} pedido${sinCuotas === 1 ? '' : 's'} sin cuotas: resuélvalos en Inicio.` : ''}</p>
      </section>
      {gestiona && (
        <details className="tarjeta cob-cargar-saldos no-imprimir">
          <summary>Cargar saldos de antes del sistema</summary>
          <SaldoInicial clientes={clientes} cliente={null} />
          <SaldoFavor clientes={clientes} cliente={null} />
        </details>
      )}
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
  if (error) return <section className="tarjeta"><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section>;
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
