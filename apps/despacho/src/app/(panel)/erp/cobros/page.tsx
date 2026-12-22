import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS_COBRO, MEDIOS, TIPOS_NC, leerYoVentas, num, origenFactura } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import Condicional from '../Condicional';
import { sumaPorMoneda } from '../totales';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import SelectTercero from '../SelectTercero';
import { anularCobro, anularFactura, documentosFactura, proponerNotaCredito, registrarCobro, registrarCxcInicial } from '../acciones';

export const dynamic = 'force-dynamic';

type M = 'BOB' | 'USD';
type Cartera = {
  tercero_id: string; cliente: string; moneda: M; pendiente: number; vencido: number; a_favor: number; cheques_cartera: number;
  limite: number | null; limite_moneda: M | null; plazo_dias: number | null; facturas_abiertas: number; vence_proxima: string | null;
};
type Factura = {
  id: string; numero: string; tipo: string | null; venta_numero: number | null; cliente: string; fecha: string; moneda: M; tc: number; total: number; cobrado: number;
  notas_credito: number; saldo: number; vence: string | null; dias_vencida: number | null; camiones: string | null; dex: string | null;
  certificados: string | null; estado: string;
};
type Cobro = {
  id: string; numero: number; tipo: string; cliente: string; venta_numero: number | null; fecha: string; moneda: M; recibido: number;
  comision: number; importe: number; aplicado: number; disponible: number; medio: string; cuenta: string | null; referencia: string | null;
  cheque_numero: string | null; cheque_fecha: string | null; estado: string; motivo: string | null; registrado_por_nombre: string | null;
  confirmado_por: string | null; puedo_confirmar: boolean;
};
type Movimiento = { fecha: string; tipo: string; documento: string; detalle: string | null; moneda: M; cargo: number; abono: number; saldo: number };
type Cheque = { id: string; numero: number; cliente: string; cheque_numero: string | null; cheque_banco: string | null; cheque_fecha: string | null; moneda: M; importe: number; cuenta: string | null; puedo_confirmar: boolean };
type Inicial = {
  id: string; numero: number; tercero_id: string; cliente: string; documento: string; fecha: string; vence: string | null; moneda: M; monto: number; nota: string | null;
  estado: string; motivo: string | null; registrado_por: string | null; aprueba: string; puedo_aprobar: boolean;
};
type Dif = { fecha: string; cliente: string; factura: string; cobro: number; monto_usd: number; tc_factura: number; tc_cobro: number; dif_bs: number };

/** Suma por moneda, para las cifras de arriba: «Bs 10.000 · USD 2.500». */
function porMoneda(filas: { moneda: M; v: number }[]): string {
  const bob = filas.filter((f) => f.moneda === 'BOB').reduce((s, f) => s + f.v, 0);
  const usd = filas.filter((f) => f.moneda === 'USD').reduce((s, f) => s + f.v, 0);
  const partes = [bob ? monto(bob, 'BOB') : null, usd ? monto(usd, 'USD') : null].filter(Boolean);
  return partes.length ? partes.join(' · ') : '—';
}

/** ERP › Cobros y cartera: cada cobro aplica a las facturas más antiguas del cliente y cuenta solo cuando el Gerente General lo confirma. */
export default async function PaginaCobros({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; cliente?: string; nuevo?: string; factura?: string }> }) {
  const { ok, error, cliente, nuevo, factura: facturaElegida } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Cobros y cartera" /></>;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Cobros y cartera" /></>;
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const inicioMes = `${hoy.slice(0, 8)}01`;
  const volver = cliente ? `/erp/cobros?cliente=${cliente}` : '/erp/cobros';
  const [carteraR, facturasR, cobrosR, estadoR, chequesR, difR, cuentasR, tercerosR, ventasR, inicialesR] = await Promise.all([
    supabase.rpc('erp_cartera'),
    supabase.rpc('erp_facturas_lista', { p_tercero: cliente ?? null, p_abiertas: !cliente }),
    supabase.rpc('erp_cobros_lista', { p_tercero: cliente ?? null }),
    cliente ? supabase.rpc('erp_estado_cuenta', { p_tercero: cliente }) : Promise.resolve({ data: [] }),
    supabase.rpc('erp_cheques_cartera'),
    supabase.rpc('erp_dif_cambio', { p_desde: inicioMes, p_hasta: hoy }),
    yo.factura ? supabase.rpc('erp_cuentas_cobro') : Promise.resolve({ data: [] }),
    yo.factura ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    yo.factura ? supabase.rpc('erp_ventas_lista', { p_estado: 'aprobada' }) : Promise.resolve({ data: [] }),
    // Saldo inicial por cobrar: sin su migración la lista llega vacía y la tarjeta no aparece.
    supabase.rpc('erp_cxc_iniciales_lista'),
  ]);
  const cartera = (carteraR.data ?? []) as Cartera[];
  const facturas = (facturasR.data ?? []) as Factura[];
  const cobros = ((cobrosR.data ?? []) as Cobro[]).slice(0, cliente ? 200 : 40);
  const movimientos = (estadoR.data ?? []) as Movimiento[];
  const cheques = (chequesR.data ?? []) as Cheque[];
  const difs = (difR.data ?? []) as Dif[];
  const hayIniciales = !inicialesR.error;
  const iniciales = ((inicialesR.data ?? []) as Inicial[])
    .filter((s) => s.estado === 'registrado' || s.estado === 'rechazado')
    .filter((s) => !cliente || s.tercero_id === cliente);
  const cuentas = (cuentasR.data ?? []) as { id: string; nombre: string; moneda: M; clase: string }[];
  const ventas = (ventasR.data ?? []) as { id: string; numero: number; cliente: string; moneda: M; referencia: string | null; documento: string }[];
  const nombreCliente = cliente ? cartera.find((c) => c.tercero_id === cliente)?.cliente ?? facturas[0]?.cliente ?? 'Cliente' : null;
  const totalDif = difs.reduce((s, d) => s + num(d.dif_bs), 0);
  const deCartera = cliente ? cartera.filter((c) => c.tercero_id === cliente) : cartera;
  const ruta = (extra: string) => (cliente ? `/erp/cobros?cliente=${cliente}&${extra}` : `/erp/cobros?${extra}`);

  // Formulario: registrar cobro o anticipo ---------------------------------------------------------------------
  if (nuevo === 'cobro' && yo.factura) {
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <PaginaFormulario volver={volver} origen={nombreCliente ? `Estado de cuenta · ${nombreCliente}` : 'Cobros y cartera'} titulo="Registrar cobro" action={registrarCobro}
          ayuda="Un cobro se aplica a las facturas más antiguas del cliente; un anticipo queda a favor y se descuenta en cada factura de su venta."
          resumen={<>
            <h2>Monto que entró</h2>
            <CifraViva modo="campo" campo="recibido" campoMoneda="moneda" moneda="BOB" grande />
            <Fila k="Comisión del banco" v={<CifraViva modo="campo" campo="comision" campoMoneda="moneda" moneda="BOB" />} />
            <Fila k="Neto en cuenta" v={<CifraViva modo="campo" campo="recibido" menos="comision" campoMoneda="moneda" moneda="BOB" />} />
            <Fila k="Tipo de cambio" v="Oficial del día del ingreso" />
            <p className="ayuda">La comisión es gasto: la factura se da por cobrada en el monto completo.</p>
            <NotaFirma>El Gerente General confirma el cobro. Si él lo registra, lo confirma la Jefa administrativa financiera.</NotaFirma>
            <BotonesResumen texto="Registrar cobro" volver={volver} />
          </>}>
          <input type="hidden" name="volver" value={volver} />
          <Seccion n={1} titulo="Cliente">
            <Segmentado nombre="tipo" etiqueta="Tipo" opciones={[['cobro', 'Cobro de facturas'], ['anticipo', 'Anticipo de una venta']]} />
            <div className="erp-rejilla">
              <SelectTercero terceros={(tercerosR.data ?? []) as never[]} etiqueta="Cliente" rol="cliente" valor={cliente} />
              <Condicional campo="tipo" valores={['anticipo']}>
                <label className="erp-campo">Venta del anticipo
                  <select name="venta" defaultValue="" required>
                    <option value="">Elija…</option>
                    {ventas.map((v) => <option key={v.id} value={v.id}>V-{v.numero} · {v.cliente} · {v.referencia ?? v.documento}</option>)}
                  </select>
                </label>
              </Condicional>
            </div>
          </Seccion>
          <Seccion n={2} titulo="Monto">
            <div className="erp-rejilla">
              <label className="erp-campo">Fecha del ingreso<input type="date" name="fecha" defaultValue={hoy} required /></label>
              <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} />
              <label className="erp-campo">Monto que entró<input name="recibido" required inputMode="decimal" /></label>
              <label className="erp-campo">Comisión del banco <span className="erp-obligatorio">opcional</span><input name="comision" inputMode="decimal" placeholder="0" /></label>
            </div>
          </Seccion>
          <Seccion n={3} titulo="Medio y cuenta">
            <div className="erp-rejilla">
              <label className="erp-campo">Medio<select name="medio">{Object.entries(MEDIOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              <label className="erp-campo">Cuenta donde entró
                <select name="cuenta" defaultValue="">
                  <option value="">— (efectivo)</option>
                  {cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                </select>
              </label>
              <label className="erp-campo ancho">Referencia <span className="erp-obligatorio">opcional</span><input name="referencia" maxLength={80} placeholder="N° de transferencia o depósito" /></label>
            </div>
            <Condicional campo="medio" valores={['cheque']}>
              <div className="erp-rejilla tres">
                <label className="erp-campo">N° de cheque<input name="cheque_numero" required maxLength={30} /></label>
                <label className="erp-campo">Banco del cheque<input name="cheque_banco" required minLength={2} maxLength={60} /></label>
                <label className="erp-campo">Fecha de cobro<input type="date" name="cheque_fecha" required /></label>
              </div>
              <p className="ayuda">El cheque queda en cartera hasta que se acredita; si lo rechazan, la deuda vuelve.</p>
            </Condicional>
          </Seccion>
        </PaginaFormulario>
      </>
    );
  }

  // Formulario: saldo inicial por cobrar (deuda de un cliente anterior al ERP) ---------------------------------------
  if (nuevo === 'inicial' && yo.factura && hayIniciales) {
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <PaginaFormulario volver={volver} origen={nombreCliente ? `Estado de cuenta · ${nombreCliente}` : 'Cobros y cartera'} titulo="Saldo inicial por cobrar" action={registrarCxcInicial}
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
        <PaginaFormulario volver={volver} origen={nombreCliente ? `Estado de cuenta · ${nombreCliente}` : 'Cobros y cartera'} titulo={`Nota de crédito · ${fNc.numero}`} action={proponerNotaCredito}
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

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={nombreCliente ? `Estado de cuenta · ${nombreCliente}` : 'Cobros y cartera'}
        ayuda={nombreCliente ? <Link href="/erp/cobros">← Volver a la cartera</Link> : 'Lo que deben los clientes, los cheques en cartera y los cobros por confirmar.'}>
        {yo.factura && hayIniciales && <Link className="boton secundario" href={ruta('nuevo=inicial')}>Saldo inicial</Link>}
        {yo.factura && <Link className="boton" href={ruta('nuevo=cobro')}>Registrar cobro</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Un cobro se aplica a las facturas más antiguas del cliente; un anticipo queda a favor y se descuenta en cada factura de su venta.</p>
        <p>La comisión del banco es gasto: la factura se da por cobrada en el monto completo.</p>
        <p>El cobro cuenta cuando lo confirma el Gerente General (si él lo registró, lo confirma la Jefa administrativa financiera). Un cheque queda en cartera hasta que se acredita; si lo rechazan, la deuda vuelve.</p>
        <p>En dólares, la diferencia entre el tipo de cambio de la factura y el del cobro queda en bolivianos.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <div className="erp-cifras">
        <div className="erp-cifra"><span>Por cobrar</span><strong>{porMoneda(deCartera.map((c) => ({ moneda: c.moneda, v: num(c.pendiente) })))}</strong>
          {!cliente ? <small>{deCartera.length} clientes con saldo</small> : null}</div>
        <div className={`erp-cifra${deCartera.some((c) => num(c.vencido) > 0) ? ' alerta' : ''}`}><span>Vencido</span>
          <strong>{porMoneda(deCartera.map((c) => ({ moneda: c.moneda, v: num(c.vencido) })))}</strong></div>
        <div className="erp-cifra"><span>Cheques en cartera</span><strong>{porMoneda(deCartera.map((c) => ({ moneda: c.moneda, v: num(c.cheques_cartera) })))}</strong></div>
        <div className="erp-cifra"><span>A favor de clientes</span><strong>{porMoneda(deCartera.map((c) => ({ moneda: c.moneda, v: num(c.a_favor) })))}</strong></div>
        {!cliente && <div className="erp-cifra"><span>Diferencia de cambio del mes</span><strong>{monto(totalDif, 'BOB')}</strong></div>}
      </div>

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

      {!cliente && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Cartera por cliente</h2></div>
          {cartera.length === 0 ? <p className="erp-vacio">Ningún cliente debe ni tiene saldo a favor.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Cliente</th><th className="num">Por cobrar</th><th className="num">Vencido</th><th className="num">A favor</th><th className="num">Cheques en cartera</th><th>Límite de crédito</th><th>Próximo vencimiento</th></tr></thead>
                <tbody>
                  {cartera.map((c) => (
                    <tr key={`${c.tercero_id}-${c.moneda}`}>
                      <td><Link href={`/erp/cobros?cliente=${c.tercero_id}`}><strong>{c.cliente}</strong></Link><span className="erp-secundario">{c.facturas_abiertas} facturas abiertas</span></td>
                      <td className="num">{monto(num(c.pendiente), c.moneda)}</td>
                      <td className="num">{num(c.vencido) > 0 ? <Chip tono="error">{monto(num(c.vencido), c.moneda)}</Chip> : '—'}</td>
                      <td className="num">{num(c.a_favor) > 0 ? monto(num(c.a_favor), c.moneda) : '—'}</td>
                      <td className="num">{num(c.cheques_cartera) > 0 ? monto(num(c.cheques_cartera), c.moneda) : '—'}</td>
                      <td>{c.limite !== null ? `${monto(num(c.limite), c.limite_moneda ?? 'BOB')} · ${c.plazo_dias ?? 0} días` : '—'}</td>
                      <td>{c.vence_proxima ? fechaCorta(c.vence_proxima) : '—'}</td>
                    </tr>
                  ))}
                </tbody>
                <tfoot>
                  <tr>
                    <td>{cartera.length} {cartera.length === 1 ? 'cliente' : 'clientes'}</td>
                    <td className="num">{sumaPorMoneda(cartera, (c) => c.moneda, (c) => num(c.pendiente))}</td>
                    <td className="num">{sumaPorMoneda(cartera, (c) => c.moneda, (c) => num(c.vencido))}</td>
                    <td className="num">{sumaPorMoneda(cartera, (c) => c.moneda, (c) => num(c.a_favor))}</td>
                    <td className="num">{sumaPorMoneda(cartera, (c) => c.moneda, (c) => num(c.cheques_cartera))}</td>
                    <td colSpan={2}></td>
                  </tr>
                </tfoot>
              </table>
            </div>
          )}
        </section>
      )}

      {cliente && (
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
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza">
          <h2>{cliente ? 'Facturas del cliente' : 'Facturas por cobrar'}</h2>
          <span className="ayuda">Las notas de crédito las aprueba el Gerente General en <Link href="/erp/firmas">Por aprobar</Link>.</span>
        </div>
        {facturas.length === 0 ? <p className="erp-vacio">No hay facturas pendientes.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Factura</th><th>Cliente</th><th className="num">Total</th><th className="num">Cobrado y notas</th><th className="num">Saldo</th><th>Vence</th><th>Documentos</th>{cliente && yo.factura ? <th></th> : null}</tr></thead>
              <tbody>
                {facturas.map((f) => (
                  <tr key={f.id}>
                    <td><strong>{f.numero}</strong><span className="erp-secundario">{fechaCorta(f.fecha)} · {origenFactura(f)}{f.moneda === 'USD' ? ` · TC ${num(f.tc)}` : ''}{f.camiones ? ` · ${f.camiones}` : ''}</span></td>
                    <td>{f.cliente}</td>
                    <td className="num">{monto(num(f.total), f.moneda)}</td>
                    <td className="num">{monto(num(f.cobrado), f.moneda)}{num(f.notas_credito) > 0 ? <span className="erp-secundario">NC {monto(num(f.notas_credito), f.moneda)}</span> : null}</td>
                    <td className="num">{f.estado === 'anulada' ? <Chip>Anulada</Chip> : <strong>{monto(num(f.saldo), f.moneda)}</strong>}</td>
                    <td>{f.vence ? fechaCorta(f.vence) : '—'}{num(f.dias_vencida) > 0 ? <><br /><Chip tono="error">{f.dias_vencida} días vencida</Chip></> : null}</td>
                    <td>{f.dex ? `DEX ${f.dex}` : <span className="ayuda">Sin DEX</span>}{f.certificados ? <span className="erp-secundario">{f.certificados}</span> : null}</td>
                    {cliente && yo.factura ? (
                      <td>
                        {f.estado !== 'anulada' && (
                          <div className="erp-acciones-fila">
                            <Menu>
                              <Link href={ruta(`nuevo=nc&factura=${f.id}`)}>Proponer nota de crédito</Link>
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

      {cheques.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Cheques en cartera</h2></div>
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Cobro</th><th>Cliente</th><th>Cheque</th><th>Fecha de cobro</th><th className="num">Importe</th><th></th></tr></thead>
              <tbody>
                {cheques.map((c) => (
                  <tr key={c.id}>
                    <td>C-{c.numero}</td><td>{c.cliente}</td><td>{c.cheque_numero ?? '—'}{c.cheque_banco ? <span className="erp-secundario">{c.cheque_banco}</span> : null}</td>
                    <td>{c.cheque_fecha ? fechaCorta(c.cheque_fecha) : '—'}</td>
                    <td className="num">{monto(num(c.importe), c.moneda)}</td>
                    <td><div className="erp-acciones-fila">{c.puedo_confirmar ? <Decidir clase="cobro" id={c.id} volver={volver} textoAprobar="Acreditado" que={`el cheque del cobro C-${c.numero}`} /> : null}</div></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>{cliente ? 'Cobros del cliente' : 'Últimos cobros'}</h2></div>
        {cobros.length === 0 ? <p className="erp-vacio">Todavía no hay cobros.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>Cliente</th><th>Medio y cuenta</th><th className="num">Recibido</th><th className="num">Aplicado</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {cobros.map((c) => {
                  const anular = ['registrado', 'en_cartera'].includes(c.estado) && yo.factura;
                  return (
                    <tr key={c.id}>
                      <td><strong>C-{c.numero}</strong><span className="erp-secundario">{c.tipo === 'anticipo' ? `Anticipo${c.venta_numero ? ` V-${c.venta_numero}` : ''}` : 'Cobro'}</span></td>
                      <td>{fechaCorta(c.fecha)}</td><td>{c.cliente}</td>
                      <td>{MEDIOS[c.medio] ?? c.medio}{c.cuenta ? ` · ${c.cuenta}` : ''}{c.referencia ? <span className="erp-secundario">{c.referencia}</span> : null}
                        {c.cheque_numero ? <span className="erp-secundario">Cheque {c.cheque_numero}{c.cheque_fecha ? ` del ${fechaCorta(c.cheque_fecha)}` : ''}</span> : null}</td>
                      <td className="num">{monto(num(c.recibido), c.moneda)}{num(c.comision) > 0 ? <span className="erp-secundario">+ comisión {monto(num(c.comision), c.moneda)}</span> : null}</td>
                      <td className="num">{monto(num(c.aplicado), c.moneda)}{num(c.disponible) > 0 ? <span className="erp-secundario">a favor {monto(num(c.disponible), c.moneda)}</span> : null}</td>
                      <td><Chip tono={tonoEstado(c.estado)}>{ESTADOS_COBRO[c.estado] ?? c.estado}</Chip>
                        {c.registrado_por_nombre ? <span className="erp-secundario">Registró {c.registrado_por_nombre}</span> : null}
                        {c.confirmado_por ? <span className="erp-secundario">Confirmó {c.confirmado_por}</span> : null}
                        {c.motivo ? <span className="erp-secundario">{c.motivo}</span> : null}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {c.estado === 'registrado' && c.puedo_confirmar && <Decidir clase="cobro" id={c.id} volver={volver} textoAprobar="Confirmar" que={`el cobro C-${c.numero}`} />}
                          {anular && (
                            <Menu>
                              <form action={anularCobro}>
                                <input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value={volver} />
                                <Confirmar texto="Anular cobro" titulo={`Anular el cobro C-${c.numero}`} detalle="El cobro deja de aplicarse a las facturas del cliente." confirmar="Anular" peligro motivo />
                              </form>
                            </Menu>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
              <tfoot>
                <tr>
                  <td colSpan={4}>{cobros.length} {cobros.length === 1 ? 'cobro' : 'cobros'} (sin anulados ni rechazados)</td>
                  <td className="num">{sumaPorMoneda(cobros.filter((c) => !['anulado', 'rechazado'].includes(c.estado)), (c) => c.moneda, (c) => num(c.recibido))}</td>
                  <td className="num">{sumaPorMoneda(cobros.filter((c) => !['anulado', 'rechazado'].includes(c.estado)), (c) => c.moneda, (c) => num(c.aplicado))}</td>
                  <td colSpan={2}></td>
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>

      {!cliente && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Diferencia de cambio del mes</h2><strong>{monto(totalDif, 'BOB')}</strong></div>
          {difs.length === 0 ? <p className="erp-vacio">Sin cobros en dólares este mes.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Fecha</th><th>Cliente</th><th>Factura</th><th className="num">USD</th><th className="num">TC factura</th><th className="num">TC cobro</th><th className="num">Diferencia</th></tr></thead>
                <tbody>
                  {difs.map((d, i) => (
                    <tr key={i}>
                      <td>{fechaCorta(d.fecha)}</td><td>{d.cliente}</td><td>{d.factura} · C-{d.cobro}</td>
                      <td className="num">{monto(num(d.monto_usd), 'USD')}</td><td className="num">{num(d.tc_factura)}</td><td className="num">{num(d.tc_cobro)}</td>
                      <td className="num">{monto(num(d.dif_bs), 'BOB')}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      )}
    </>
  );
}
