import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { FORMAS_PAGO_VENTA, TIPOS_NC, hoyLaPaz, leerYoVentas, num, origenFactura } from '@/lib/erp';
import {
  ESTADOS_CARTERA, MONEDAS_CARTERA, NOMBRE_MONEDA, carteraClientes, conFiltros, filtrarCartera, totalCartera, volverSeguro, type FacturaAbierta, type FilaErpCartera,
} from '@/lib/carteras';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import FiltrosCartera from '../FiltrosCartera';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import SelectTercero from '../SelectTercero';
import { TablaCobros, type Cobro } from './Cobros';
import { anularFactura, documentosFactura, proponerNotaCredito, registrarCxcInicial } from '../acciones';

export const dynamic = 'force-dynamic';

type M = 'BOB' | 'USD';
type Cartera = FilaErpCartera & {
  pendiente: number; vencido: number; cheques_cartera: number; limite: number | null; limite_moneda: M | null; plazo_dias: number | null;
};
type Factura = FacturaAbierta & {
  id: string; numero: string; tipo: string | null; venta_numero: number | null; fecha: string; tc: number; total: number; cobrado: number;
  notas_credito: number; dias_vencida: number | null; camiones: string | null; dex: string | null; certificados: string | null;
};
type Movimiento = { fecha: string; tipo: string; documento: string; detalle: string | null; moneda: M; cargo: number; abono: number; saldo: number };
type Venta = {
  id: string; numero: number; tercero_id: string; producto: string | null; toneladas: number | null; facturado_t: number; moneda: M; precio_t: number;
  forma_pago: string; estado: string; referencia: string | null; documento: string;
};
type PorFacturar = { asignacion_id: string; tercero_id: string | null };
type Inicial = {
  id: string; numero: number; tercero_id: string; cliente: string; documento: string; fecha: string; vence: string | null; moneda: M; monto: number; nota: string | null;
  estado: string; motivo: string | null; registrado_por: string | null; aprueba: string; puedo_aprobar: boolean;
};

const NADA = Promise.resolve({ data: [], error: null });

/** Finanzas › Cuentas por cobrar: la cartera consolidada de clientes y, al abrir una fila (?cliente=), la ficha del cliente. */
export default async function PaginaCuentasPorCobrar({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; cliente?: string; nuevo?: string; factura?: string; q?: string; moneda?: string; estado?: string }>;
}) {
  const { ok, error, cliente, nuevo, factura: facturaElegida, q, moneda, estado } = await searchParams;
  const filtros = { q, moneda, estado };
  const volver = volverSeguro(conFiltros('/erp/cobros', { cliente, ...filtros }), '/erp/cobros');
  const lista = conFiltros('/erp/cobros', filtros);
  // El formulario de cobro es uno solo y vive en Tesorería; los enlaces anteriores (?nuevo=cobro) siguen sirviendo.
  const cobrar = conFiltros('/erp/tesoreria/cobros', { nuevo: 'cobro', cliente, volver });
  if (nuevo === 'cobro') redirect(conFiltros('/erp/tesoreria/cobros', { nuevo: 'cobro', cliente, volver, ok, error }));
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Cuentas por cobrar" /></>;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Cuentas por cobrar" /></>;
  const hoy = hoyLaPaz();
  const [carteraR, facturasR, cobrosR, estadoR, tercerosR, ventasR, porFacturarR, inicialesR] = await Promise.all([
    supabase.rpc('erp_cartera'),
    completasRpc(supabase, 'erp_facturas_lista', { p_tercero: cliente ?? null, p_abiertas: !cliente }, { orden: ['fecha', 'numero_int'] }),
    cliente ? completasRpc(supabase, 'erp_cobros_lista', { p_tercero: cliente }, { orden: ['fecha', 'numero'], primero: ['en_cartera', 'registrado'] }) : NADA,
    cliente ? supabase.rpc('erp_estado_cuenta', { p_tercero: cliente }) : NADA,
    yo.factura && (cliente || nuevo) ? supabase.rpc('erp_terceros', { p_buscar: null }) : NADA,
    cliente ? completasRpc(supabase, 'erp_ventas_lista', { p_estado: 'aprobada' }) : NADA,
    supabase.rpc('erp_camiones_por_facturar'),
    // Saldo inicial por cobrar: sin su migración la lista llega vacía y la tarjeta no aparece.
    supabase.rpc('erp_cxc_iniciales_lista'),
  ]);
  const erpCartera = (carteraR.data ?? []) as Cartera[];
  const facturas = (facturasR.data ?? []) as Factura[];
  const hayIniciales = !inicialesR.error;
  const iniciales = ((inicialesR.data ?? []) as Inicial[])
    .filter((s) => s.estado === 'registrado' || s.estado === 'rechazado')
    .filter((s) => !cliente || s.tercero_id === cliente);
  const porFacturar = ((porFacturarR.data ?? []) as PorFacturar[]).filter((p) => !cliente || p.tercero_id === cliente);
  const suya = erpCartera.filter((c) => c.tercero_id === cliente);
  const nombreCliente = cliente
    ? suya[0]?.cliente ?? facturas[0]?.cliente ?? ((tercerosR.data ?? []) as { id: string; nombre: string }[]).find((t) => t.id === cliente)?.nombre ?? 'Cliente' : null;
  const ruta = (extra: Record<string, string>) => conFiltros('/erp/cobros', { cliente, ...filtros, ...extra });

  // Formulario: saldo inicial por cobrar (deuda de un cliente anterior al ERP) ---------------------------------------
  if (nuevo === 'inicial' && yo.factura && hayIniciales) {
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <PaginaFormulario volver={volver} origen={nombreCliente ? `Cuentas por cobrar · ${nombreCliente}` : 'Cuentas por cobrar'} titulo="Saldo inicial por cobrar" action={registrarCxcInicial}
          ayuda="Una deuda de un cliente que viene de antes del ERP. Entra a la cartera cuando se aprueba y se cobra como cualquier factura."
          resumen={<>
            <h2>Monto que debe</h2>
            <CifraViva modo="campo" campo="monto" campoMoneda="moneda" moneda="USD" grande />
            <Fila k="Tipo de cambio" v="Oficial del día de la aprobación" />
            <p className="ayuda">Se registra una sola vez por documento del cliente.</p>
            <NotaFirma>Lo aprueba el Gerente General. Si él lo registra, lo aprueba la Jefa administrativa financiera.</NotaFirma>
            <BotonesResumen texto="Registrar saldo inicial" volver={volver} />
          </>}>
          <input type="hidden" name="volver" value={volver} />
          <Seccion n={1} titulo="Cliente y documento">
            <div className="erp-rejilla">
              <SelectTercero terceros={(tercerosR.data ?? []) as never[]} etiqueta="Cliente" rol="cliente" valor={cliente} />
              <label className="erp-campo">Documento<input name="documento" required maxLength={40} placeholder="N° de factura o contrato" /></label>
              <label className="erp-campo">Fecha del documento<input type="date" name="fecha" required max={hoy} /></label>
              <label className="erp-campo">Vencimiento <span className="erp-obligatorio">opcional</span><input type="date" name="vence" /></label>
            </div>
          </Seccion>
          <Seccion n={2} titulo="Monto">
            <div className="erp-rejilla">
              <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['USD', 'Dólares'], ['BOB', 'Bolivianos']]} />
              <label className="erp-campo">Saldo que debe<input name="monto" required inputMode="decimal" /></label>
              <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><input name="nota" maxLength={300} placeholder="De dónde viene la deuda" /></label>
            </div>
          </Seccion>
        </PaginaFormulario>
      </>
    );
  }

  // Formulario: proponer nota de crédito sobre una factura -----------------------------------------------------
  const fNc = nuevo === 'nc' && yo.factura ? facturas.find((f) => f.id === facturaElegida && f.estado !== 'anulada') : undefined;
  if (fNc) {
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <PaginaFormulario volver={volver} origen={nombreCliente ? `Cuentas por cobrar · ${nombreCliente}` : 'Cuentas por cobrar'} titulo={`Nota de crédito · ${fNc.numero}`} action={proponerNotaCredito}
          ayuda="Para una diferencia en destino o una devolución. Se descuenta del saldo de la factura cuando la aprueba el Gerente General."
          resumen={<>
            <h2>Monto de la nota</h2>
            <CifraViva modo="campo" campo="monto" moneda={fNc.moneda} grande />
            <Fila k="Factura" v={fNc.numero} />
            <Fila k="Total" v={monto(num(fNc.total), fNc.moneda)} />
            <Fila k="Saldo" v={monto(num(fNc.saldo), fNc.moneda)} />
            <NotaFirma>Lo aprueba el Gerente General.</NotaFirma>
            <BotonesResumen texto="Proponer nota de crédito" volver={volver} />
          </>}>
          <input type="hidden" name="factura" value={fNc.id} /><input type="hidden" name="volver" value={volver} />
          <Seccion n={1} titulo="Motivo">
            <div className="erp-rejilla">
              <label className="erp-campo">Tipo de nota<select name="tipo">{Object.entries(TIPOS_NC).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              <label className="erp-campo ancho">Motivo<textarea name="motivo" required maxLength={300} rows={2} /></label>
            </div>
          </Seccion>
          <Seccion n={2} titulo="Monto">
            <div className="erp-rejilla">
              <label className="erp-campo">Monto, {fNc.moneda === 'USD' ? 'USD' : 'Bs'}<input name="monto" required inputMode="decimal" /></label>
              <label className="erp-campo">Sacos devueltos <span className="erp-obligatorio">opcional</span><input name="sacos" inputMode="numeric" /></label>
            </div>
          </Seccion>
        </PaginaFormulario>
      </>
    );
  }

  const corte = new Date().toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false });
  const tablaIniciales = (
    <>
      {iniciales.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Saldos iniciales por aprobar</h2><span className="ayuda">Entran a la cartera cuando se aprueban.</span></div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Documento</th><th>Cliente</th><th>Vence</th><th className="num">Saldo</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {iniciales.map((s) => (
                  <tr key={s.id}>
                    <td><strong>{s.documento}</strong><span className="erp-secundario">{fechaCorta(s.fecha)}{s.nota ? ` · ${s.nota}` : ''}</span></td>
                    <td>{s.cliente}</td>
                    <td>{s.vence ? fechaCorta(s.vence) : '—'}</td>
                    <td className="num"><strong>{monto(num(s.monto), s.moneda)}</strong></td>
                    <td><Chip tono={tonoEstado(s.estado)}>{s.estado === 'registrado' ? `Aprueba ${s.aprueba}` : 'Rechazado'}</Chip>
                      {s.registrado_por ? <span className="erp-secundario">Registró {s.registrado_por}</span> : null}
                      {s.motivo ? <span className="erp-secundario">{s.motivo}</span> : null}</td>
                    <td><div className="erp-acciones-fila">{s.puedo_aprobar ? <Decidir clase="cxc_inicial" id={s.id} volver={volver} que={`el saldo inicial ${s.documento}`} /> : null}</div></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </>
  );

  // Ficha del cliente ------------------------------------------------------------------------------------------------
  if (cliente) {
    const filas = carteraClientes(facturas, suya, hoy);
    const cifra = (f: (t: ReturnType<typeof totalCartera>) => number) => MONEDAS_CARTERA.map((m) => [m, f(totalCartera(filas, m))] as const)
      .filter(([, v]) => v !== 0).map(([m, v]) => monto(v, m)).join(' · ') || '0,00';
    const vencido = filas.some((f) => f.vencido > 0);
    const cobros = (cobrosR.data ?? []) as Cobro[];
    const movimientos = (estadoR.data ?? []) as Movimiento[];
    const ventas = ((ventasR.data ?? []) as Venta[]).filter((v) => v.tercero_id === cliente);
    const porEntregar = MONEDAS_CARTERA.map((m) => [m, ventas.filter((v) => v.moneda === m).reduce((a, v) => a + Math.max(num(v.toneladas) - num(v.facturado_t), 0) * num(v.precio_t), 0)] as const)
      .filter(([, v]) => v > 0).map(([m, v]) => monto(v, m)).join(' · ') || '0,00';
    const credito = suya.find((c) => c.limite !== null);
    return (
      <>
        <AvisoLectura />
        <Encabezado titulo={nombreCliente ?? 'Cliente'} ayuda={<Link href={lista}>← Volver a la cartera</Link>}>
          {yo.factura && hayIniciales && <Link className="boton secundario" href={ruta({ nuevo: 'inicial' })}>Saldo inicial</Link>}
          {yo.factura && <Link className="boton" href={cobrar}>Registrar cobro</Link>}
        </Encabezado>
        <Resultado ok={ok} error={error} />
        <p className="erp-corte">Corte {corte} · Las monedas no se suman.</p>
        <div className="erp-cifras">
          <div className="erp-cifra"><span>Saldo por cobrar</span><strong>{cifra((t) => t.saldo)}</strong></div>
          <div className={`erp-cifra${vencido ? ' alerta' : ''}`}><span>Vencido</span><strong>{cifra((t) => t.vencido)}</strong></div>
          <div className="erp-cifra"><span>Por vencer</span><strong>{cifra((t) => t.porVencer)}</strong><small>Sin fecha {cifra((t) => t.sinFecha)}</small></div>
          <div className="erp-cifra"><span>Anticipo sin aplicar</span><strong>{cifra((t) => t.anticipo)}</strong><small>No está descontado del saldo</small></div>
          <div className="erp-cifra"><span>Vendido sin facturar, no es deuda</span><strong>{porEntregar}</strong></div>
        </div>
        <nav className="erp-indice" aria-label="Partes de la ficha">
          <a href="#documentos">Documentos {facturas.length}</a><a href="#por-facturar">Por facturar {porFacturar.length}</a><a href="#cobros">Cobros y anticipos {cobros.length}</a>
          <a href="#credito">Crédito</a><a href="#movimientos">Estado de cuenta</a><Link href="/cobranzas">Histórico anterior</Link>
        </nav>
        {tablaIniciales}
        <div id="documentos">
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza">
          <h2>Documentos</h2>
          <span className="ayuda">Las notas de crédito las aprueba el Gerente General en <Link href="/erp/firmas">Aprobaciones</Link>.</span>
        </div>
        {facturas.length === 0 ? <p className="erp-vacio">No hay facturas pendientes.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Factura</th><th>Origen</th><th className="num">Total</th><th className="num">Cobrado y notas</th><th className="num">Saldo</th><th>Vence</th><th>Documentos</th>{yo.factura ? <th></th> : null}</tr></thead>
              <tbody>
                {facturas.map((f) => (
                  <tr key={f.id}>
                    <td><strong>{f.numero}</strong><span className="erp-secundario">{fechaCorta(f.fecha)}{f.moneda === 'USD' ? ` · TC ${num(f.tc)}` : ''}{f.camiones ? ` · ${f.camiones}` : ''}</span></td>
                    <td>{origenFactura(f)}</td>
                    <td className="num">{monto(num(f.total), f.moneda)}</td>
                    <td className="num">{monto(num(f.cobrado), f.moneda)}{num(f.notas_credito) > 0 ? <span className="erp-secundario">NC {monto(num(f.notas_credito), f.moneda)}</span> : null}</td>
                    <td className="num">{f.estado === 'anulada' ? <Chip>Anulada</Chip> : <strong>{monto(num(f.saldo), f.moneda)}</strong>}
                      {f.estado !== 'anulada' && (
                        <details className="erp-origen-saldo"><summary>De dónde sale</summary>
                          <dl>
                            <div><dt>Facturado</dt><dd>{monto(num(f.total), f.moneda)}</dd></div>
                            <div><dt>Cobrado y aplicado</dt><dd>− {monto(num(f.cobrado), f.moneda)}</dd></div>
                            <div><dt>Notas de crédito</dt><dd>− {monto(num(f.notas_credito), f.moneda)}</dd></div>
                            <div><dt>Saldo pendiente</dt><dd>{monto(num(f.saldo), f.moneda)}</dd></div>
                          </dl>
                        </details>
                      )}</td>
                    <td>{f.vence ? fechaCorta(f.vence) : '—'}{num(f.dias_vencida) > 0 && num(f.saldo) > 0.005 ? <><br /><Chip tono="error">{f.dias_vencida} días vencida</Chip></> : null}</td>
                    <td>{f.dex ? `DEX ${f.dex}` : <span className="ayuda">Sin DEX</span>}{f.certificados ? <span className="erp-secundario">{f.certificados}</span> : null}</td>
                    {yo.factura ? (
                      <td>
                        {f.estado !== 'anulada' && (
                          <div className="erp-acciones-fila">
                            <Menu>
                              <Link href={ruta({ nuevo: 'nc', factura: f.id })}>Proponer nota de crédito</Link>
                              <form action={documentosFactura}>
                                <input type="hidden" name="id" value={f.id} /><input type="hidden" name="volver" value={volver} />
                                <span className="ayuda">DEX y certificados</span>
                                <input name="dex" defaultValue={f.dex ?? ''} placeholder="DEX" aria-label="DEX" maxLength={60} />
                                <input name="certificados" defaultValue={f.certificados ?? ''} placeholder="Certificados" aria-label="Certificados" maxLength={300} />
                                <button className="boton boton-chico secundario">Guardar documentos</button>
                              </form>
                              {num(f.cobrado) === 0 && (
                                <form action={anularFactura}>
                                  <input type="hidden" name="id" value={f.id} /><input type="hidden" name="volver" value={volver} />
                                  <Confirmar texto="Anular factura" titulo={`Anular la factura ${f.numero}`} detalle="Sus camiones vuelven a «por facturar»." confirmar="Anular" peligro motivo />
                                </form>
                              )}
                            </Menu>
                          </div>
                        )}
                      </td>
                    ) : null}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
        </div>
        <section className="erp-tarjeta erp-tarjeta-tabla" id="por-facturar">
          <div className="erp-tarjeta-cabeza"><h2>Por facturar</h2><span className="ayuda">Camiones entregados sin factura: todavía no son deuda.</span></div>
          {porFacturar.length === 0 && ventas.length === 0 ? <p className="erp-vacio">Nada por facturar.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Venta</th><th>Producto</th><th className="num">Vendido</th><th className="num">Facturado</th><th className="num">Falta</th><th>Forma de pago</th><th></th></tr></thead>
                <tbody>
                  {ventas.map((v) => (
                    <tr key={v.id}>
                      <td><strong>V-{v.numero}</strong><span className="erp-secundario">{v.referencia ?? v.documento}</span></td>
                      <td>{v.producto ?? '—'}</td>
                      <td className="num">{v.toneladas === null ? 'Sin cantidad fija' : `${num(v.toneladas).toLocaleString('es-BO')} t`}</td><td className="num">{num(v.facturado_t).toLocaleString('es-BO')} t</td>
                      <td className="num">{v.toneladas === null ? '—' : `${Math.max(num(v.toneladas) - num(v.facturado_t), 0).toLocaleString('es-BO')} t`}</td>
                      <td>{FORMAS_PAGO_VENTA[v.forma_pago] ?? v.forma_pago}</td>
                      <td><Link href="/erp/ventas">Ver ventas</Link></td>
                    </tr>
                  ))}
                  {porFacturar.length > 0 && <tr><td colSpan={6}>{porFacturar.length} {porFacturar.length === 1 ? 'camión entregado' : 'camiones entregados'} sin factura</td><td><Link href="/erp/cobros/por-facturar">Ver camiones</Link></td></tr>}
                </tbody>
              </table>
            </div>
          )}
        </section>
        <TablaCobros cobros={cobros.slice(0, 200)} volver={volver} anula={yo.factura} titulo={cobros.length > 200 ? `Últimos 200 cobros y anticipos de ${cobros.length}` : 'Cobros y anticipos'} />
        <section className="erp-tarjeta" id="credito">
          <h2>Crédito</h2>
          <p>{credito ? <>Límite {monto(num(credito.limite), credito.limite_moneda ?? 'BOB')} a {credito.plazo_dias ?? 0} días.</> : 'Sin límite de crédito: cualquier deuda pide autorización para cargar.'}{' '}
            <Link href="/erp/cobros/credito">Ver límites</Link></p>
        </section>
        <div id="movimientos">
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Movimientos</h2></div>
          {movimientos.length === 0 ? <p className="erp-vacio">Sin movimientos.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Fecha</th><th>Documento</th><th>Detalle</th><th className="num">Cargo</th><th className="num">Abono</th><th className="num">Saldo</th></tr></thead>
                <tbody>
                  {movimientos.map((m, i) => (
                    <tr key={i}>
                      <td>{fechaCorta(m.fecha)}</td><td>{m.documento}</td><td>{m.detalle ?? m.tipo}</td>
                      <td className="num">{num(m.cargo) ? monto(num(m.cargo), m.moneda) : ''}</td>
                      <td className="num">{num(m.abono) ? monto(num(m.abono), m.moneda) : ''}</td>
                      <td className="num"><strong>{monto(num(m.saldo), m.moneda)}</strong></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
        </div>
      </>
    );
  }

  // Cartera consolidada ----------------------------------------------------------------------------------------------
  const filas = filtrarCartera(carteraClientes(facturas, erpCartera, hoy), filtros);
  const cheques = erpCartera.filter((c) => num(c.cheques_cartera) > 0);
  const conFiltro = !!(q || moneda || estado);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Cuentas por cobrar" ayuda={`Corte ${corte}`}>
        {yo.factura && hayIniciales && <Link className="boton secundario" href={ruta({ nuevo: 'inicial' })}>Saldo inicial</Link>}
        {yo.factura && <Link className="boton" href={cobrar}>Registrar cobro</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>El saldo es lo que falta cobrar de las facturas emitidas. Vencido, por vencer y sin fecha suman el saldo. Las monedas no se suman entre sí.</p>
        <p>Los anticipos sin aplicar se muestran aparte y no están descontados. Un cheque en cartera no baja la deuda hasta que se acredita.</p>
        <p>«Registrar cobro» abre el formulario único de Tesorería y vuelve a esta misma vista.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />
      <FiltrosCartera accion="/erp/cobros" valores={filtros} buscar="Buscar cliente" estados={ESTADOS_CARTERA} />

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{conFiltro ? 'Ningún cliente coincide con el filtro.' : 'Ningún cliente debe ni tiene anticipos.'}</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla erp-cartera">
              <thead><tr><th>Cliente</th><th className="num">Doc.</th><th className="num">Saldo</th><th className="num">Vencido</th><th className="num">Por vencer</th><th className="num">Sin fecha</th><th className="num">Anticipo sin aplicar</th><th>Próximo</th></tr></thead>
              {MONEDAS_CARTERA.filter((m) => filas.some((f) => f.moneda === m)).map((m) => {
                const t = totalCartera(filas, m);
                return (
                  <tbody key={m}>
                    <tr className="erp-cartera-moneda"><th colSpan={8} scope="rowgroup">{NOMBRE_MONEDA[m]}</th></tr>
                    {filas.filter((f) => f.moneda === m).map((f) => (
                      <tr key={f.tercero_id}>
                        <td><Link href={conFiltros('/erp/cobros', { cliente: f.tercero_id, ...filtros })}><strong>{f.nombre}</strong></Link></td>
                        <td className="num">{f.documentos}</td>
                        <td className="num"><strong>{monto(f.saldo, m)}</strong></td>
                        <td className={`num${f.vencido > 0 ? ' erp-vencido' : ''}`}>{monto(f.vencido, m)}</td>
                        <td className="num">{monto(f.porVencer, m)}</td>
                        <td className="num">{monto(f.sinFecha, m)}</td>
                        <td className="num">{monto(f.anticipo, m)}</td>
                        <td>{f.proximo ? fechaCorta(f.proximo) : f.saldo === 0 ? <span className="ayuda">Sin deuda</span> : f.sinFecha > 0 ? <span className="erp-falta">Falta fecha</span> : '—'}</td>
                      </tr>
                    ))}
                    <tr className="erp-cartera-total">
                      <td>Total {m === 'USD' ? 'USD' : 'Bs'}</td><td className="num">{t.documentos}</td><td className="num">{monto(t.saldo, m)}</td><td className="num">{monto(t.vencido, m)}</td>
                      <td className="num">{monto(t.porVencer, m)}</td><td className="num">{monto(t.sinFecha, m)}</td><td className="num">{monto(t.anticipo, m)}</td>
                      <td>{t.terceros} {t.terceros === 1 ? 'cliente' : 'clientes'}</td>
                    </tr>
                  </tbody>
                );
              })}
            </table>
          </div>
        )}
      </section>

      {tablaIniciales}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Pendientes de validación</h2><span className="ayuda">Aparte del saldo hasta que Contabilidad apruebe la regla de deuda.</span></div>
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr><th>Qué</th><th>Motivo</th><th className="num">Cantidad</th><th>Se resuelve en</th></tr></thead>
            <tbody>
              <tr><td><strong>Camiones por facturar</strong></td><td>Entregados sin factura</td><td className="num">{porFacturar.length}</td><td><Link href="/erp/cobros/por-facturar">Comercial, facturar</Link></td></tr>
              <tr><td><strong>Cheques en cartera</strong></td><td>Recibidos, sin acreditar</td><td className="num">{cheques.length}</td><td><Link href="/erp/tesoreria/cobros?estado=en_cartera">Tesorería, cobros</Link></td></tr>
              <tr><td><strong>Cobranzas anteriores</strong></td><td>Incluye pedidos sin entregar; no está sumado aquí</td><td className="num">—</td><td><Link href="/cobranzas">Histórico, solo consulta</Link></td></tr>
            </tbody>
          </table>
        </div>
      </section>
    </>
  );
}
