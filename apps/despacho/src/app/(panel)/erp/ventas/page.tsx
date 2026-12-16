import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS_VENTA, FLETES_VENTA, FORMAS_PAGO_VENTA, kilos, leerYoVentas, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';
import SelectTercero from '../SelectTercero';
import { anularVenta, cerrarVenta, emitirFactura, registrarVenta } from '../acciones';

export const dynamic = 'force-dynamic';

type Venta = {
  id: string; numero: number; tipo: 'exportacion' | 'nacional'; documento: string; referencia: string | null; tercero_id: string; cliente: string;
  producto: string | null; toneladas: number | null; facturado_t: number; moneda: 'BOB' | 'USD'; precio_t: number; incoterm: string | null;
  forma_pago: string; anticipo_aplicacion: string; anticipo_pct: number | null; plazo_dias: number; plazo_desde: string; facturacion: string;
  flete: string; estado: string; motivo: string | null; nota: string | null; anticipo_saldo: number; registrado_por: string | null;
};
type Camion = {
  asignacion_id: string; fecha: string; placa: string | null; mision: string | null; tercero_id: string | null; cliente: string | null;
  etapa: string; sacos: number | null; peso_saco: number | null; kg_nominal: number | null; neto_kg: number | null;
};
type Factura = {
  id: string; numero: string; venta_numero: number; cliente: string; fecha: string; moneda: 'BOB' | 'USD'; sacos: number | null;
  kg: number; total: number; saldo: number; camiones: string | null; estado: string;
};

/** ERP › Ventas y facturas: la venta fija las condiciones; cada camión despachado se factura y queda como cuenta por cobrar. */
export default async function PaginaVentas({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; ver?: string }> }) {
  const { ok, error, ver } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <FaltaMigracion titulo="Ventas y facturas" fase={2} />;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <SinAcceso titulo="Ventas y facturas" />;
  const [{ data: vData }, camionesR, facturasR, tercerosR, productosR] = await Promise.all([
    supabase.rpc('erp_ventas_lista', { p_estado: null }),
    yo.factura ? supabase.rpc('erp_camiones_por_facturar') : Promise.resolve({ data: [] }),
    supabase.rpc('erp_facturas_lista', { p_tercero: null, p_abiertas: false }),
    yo.vende ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    yo.vende ? supabase.from('productos').select('id, nombre').eq('tipo_material', 'terminado').eq('activo', true).order('nombre') : Promise.resolve({ data: [] }),
  ]);
  const todas = (vData ?? []) as Venta[];
  const ventas = ver === 'todas' ? todas : todas.filter((v) => ['registrada', 'aprobada'].includes(v.estado));
  const vigentes = todas.filter((v) => v.estado === 'aprobada');
  const camiones = (camionesR.data ?? []) as Camion[];
  const facturas = ((facturasR.data ?? []) as Factura[]).slice(0, 30);
  const productos = (productosR.data ?? []) as { id: string; nombre: string }[];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Ventas</p>
          <h1>Ventas y facturas</h1>
          <p className="ayuda">Comercial registra la proforma, el contrato o el pedido. La exportación la aprueba el Gerente General; la venta nacional
            queda vigente con su precio confirmado. Cada camión despachado se factura por sacos × peso por saco y queda como cuenta por cobrar.
            El sistema no calcula impuestos: guarda el número de factura, el DEX y los certificados.</p>
        </div>
      </div>
      <PestanasErp activa="ventas" />
      <Resultado ok={ok} error={error} />

      {yo.factura && (
        <section className="tarjeta">
          <h2>Camiones despachados sin factura ({camiones.length})</h2>
          {camiones.length === 0 ? <p className="ayuda">Cada camión despachado ya tiene su factura.</p> : (
            <form action={emitirFactura} className="formulario-pedido">
              <input type="hidden" name="volver" value="/erp/ventas" />
              <div className="tabla-desplazable">
                <table className="teso-tabla">
                  <thead><tr><th></th><th>Salida</th><th>Camión</th><th>Cliente</th><th className="num">Sacos</th><th className="num">Sacos × peso</th><th className="num">Báscula (neto)</th></tr></thead>
                  <tbody>
                    {camiones.map((c) => (
                      <tr key={c.asignacion_id}>
                        <td><input type="checkbox" name="camion" value={c.asignacion_id} aria-label={`Facturar ${c.placa ?? 'camión'}`} /></td>
                        <td>{fechaCorta(c.fecha)}</td>
                        <td>{c.placa ?? '—'}{c.mision ? <><br /><span className="ayuda">{c.mision}</span></> : null}</td>
                        <td>{c.cliente ?? <span className="ayuda">Cliente sin ficha de tercero</span>}</td>
                        <td className="num">{c.sacos ?? 'Granel'}{c.peso_saco ? <span className="ayuda"> × {c.peso_saco} kg</span> : null}</td>
                        <td className="num">{c.kg_nominal ? kilos(num(c.kg_nominal)) : '—'}</td>
                        <td className="num">{c.neto_kg ? kilos(num(c.neto_kg)) : '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <p className="ayuda">Marque el camión (o los camiones, si la venta se factura por pedido). Sacos y peso por saco salen de la carga; cámbielos solo si la factura dice otra cosa.</p>
              <div className="rejilla">
                <label>Venta
                  <select name="venta" required defaultValue="">
                    <option value="">Elija…</option>
                    {vigentes.map((v) => (
                      <option key={v.id} value={v.id}>V-{v.numero} · {v.cliente} · {v.referencia ?? v.documento} · {monto(num(v.precio_t), v.moneda)}/t · por {v.facturacion === 'camion' ? 'camión' : 'pedido'}</option>
                    ))}
                  </select>
                </label>
                <label>N° de factura comercial<input name="numero" required maxLength={40} /></label>
                <label>Fecha de la factura<input type="date" name="fecha" defaultValue={hoy} required /></label>
                <label>Sacos (si cambia)<input name="sacos" inputMode="numeric" /></label>
                <label>Peso por saco, kg (si cambia)<input name="peso_saco" inputMode="decimal" /></label>
                <label>Kilos (solo a granel)<input name="kg" inputMode="decimal" /></label>
                <label>Precio por t (si cambia)<input name="precio_t" inputMode="decimal" /></label>
                <label>Flete aparte (monto)<input name="flete" inputMode="decimal" /></label>
                <label>DEX<input name="dex" maxLength={60} /></label>
                <label>Certificados<input name="certificados" maxLength={300} placeholder="Origen, fitosanitario…" /></label>
              </div>
              <button className="boton">Registrar factura</button>
            </form>
          )}
        </section>
      )}

      <div className="teso-filtros">
        <div className="segmento-estado">
          <Link href="/erp/ventas" aria-current={ver !== 'todas' ? 'page' : undefined}>Vigentes y por aprobar</Link>
          <Link href="/erp/ventas?ver=todas" aria-current={ver === 'todas' ? 'page' : undefined}>Todas</Link>
        </div>
      </div>
      <section className="tarjeta teso-tabla-tarjeta">
        {ventas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay ventas registradas.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>N°</th><th>Cliente</th><th>Condiciones</th><th className="num">Toneladas</th><th className="num">Anticipo por aplicar</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {ventas.map((v) => (
                  <tr key={v.id}>
                    <td>V-{v.numero}<br /><span className="ayuda">{v.tipo === 'exportacion' ? 'Exportación' : 'Nacional'} · {v.documento}{v.referencia ? ` ${v.referencia}` : ''}</span></td>
                    <td>{v.cliente}{v.producto ? <><br /><span className="ayuda">{v.producto}</span></> : null}</td>
                    <td>{monto(num(v.precio_t), v.moneda)}/t{v.incoterm ? ` · ${v.incoterm}` : ''}
                      <br /><span className="ayuda">{FORMAS_PAGO_VENTA[v.forma_pago] ?? v.forma_pago}
                        {v.anticipo_pct ? ` · anticipo ${v.anticipo_aplicacion === 'primeros' ? 'en los primeros envíos' : `${num(v.anticipo_pct)} % por factura`}` : ''}
                        {v.plazo_dias > 0 ? ` · ${v.plazo_dias} días desde la ${v.plazo_desde === 'entrega' ? 'entrega' : 'factura'}` : ''}
                        {' · factura por '}{v.facturacion === 'camion' ? 'camión' : 'pedido'} · flete {(FLETES_VENTA[v.flete] ?? v.flete).toLowerCase()}</span>
                      {v.nota ? <><br /><span className="ayuda">{v.nota}</span></> : null}</td>
                    <td className="num">{num(v.facturado_t).toLocaleString('es-BO', { maximumFractionDigits: 3 })}{v.toneladas ? ` de ${num(v.toneladas)}` : ''}</td>
                    <td className="num">{num(v.anticipo_saldo) > 0 ? monto(num(v.anticipo_saldo), v.moneda) : '—'}</td>
                    <td><span className="teso-chip">{ESTADOS_VENTA[v.estado] ?? v.estado}</span>
                      {v.registrado_por ? <><br /><span className="ayuda">Registró {v.registrado_por}</span></> : null}
                      {v.motivo ? <><br /><span className="ayuda">{v.motivo}</span></> : null}</td>
                    <td>
                      {v.estado === 'registrada' && yo.gg && <Decidir clase="venta" id={v.id} volver="/erp/ventas" />}
                      {v.estado === 'aprobada' && yo.factura && (
                        <form action={cerrarVenta} className="erp-decidir">
                          <input type="hidden" name="id" value={v.id} /><input type="hidden" name="volver" value="/erp/ventas" />
                          <button className="boton boton-chico secundario">Cerrar (cumplida)</button>
                        </form>
                      )}
                      {['registrada', 'aprobada'].includes(v.estado) && yo.vende && (
                        <form action={anularVenta} className="erp-decidir">
                          <input type="hidden" name="id" value={v.id} /><input type="hidden" name="volver" value="/erp/ventas" />
                          <input name="motivo" required placeholder="Motivo" aria-label="Motivo de la anulación" maxLength={300} />
                          <button className="boton boton-chico peligro">Anular</button>
                        </form>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <h2 style={{ padding: '16px 20px 0' }}>Últimas facturas</h2>
        {facturas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todavía no hay facturas.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Factura</th><th>Fecha</th><th>Cliente</th><th>Camiones</th><th className="num">Kilos</th><th className="num">Total</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {facturas.map((f) => (
                  <tr key={f.id}>
                    <td>{f.numero}<br /><span className="ayuda">V-{f.venta_numero}{f.estado === 'anulada' ? ' · anulada' : ''}</span></td>
                    <td>{fechaCorta(f.fecha)}</td><td>{f.cliente}</td><td>{f.camiones ?? '—'}</td>
                    <td className="num">{f.sacos ? `${f.sacos} sacos · ` : ''}{kilos(num(f.kg))}</td>
                    <td className="num">{monto(num(f.total), f.moneda)}</td>
                    <td className="num">{f.estado === 'anulada' ? '—' : monto(num(f.saldo), f.moneda)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        <p className="ayuda" style={{ padding: '0 20px 16px' }}><Link href="/erp/cobros">Ver cobros, cartera y estado de cuenta por cliente</Link></p>
      </section>

      {yo.vende && (
        <section className="tarjeta">
          <h2>Registrar venta</h2>
          <form action={registrarVenta} className="formulario-pedido">
            <input type="hidden" name="volver" value="/erp/ventas" />
            <div className="rejilla">
              <label>Tipo<select name="tipo"><option value="exportacion">Exportación</option><option value="nacional">Nacional</option></select></label>
              <label>Documento<select name="documento"><option value="contrato">Contrato</option><option value="proforma">Proforma</option><option value="pedido">Pedido (WhatsApp u otro)</option></select></label>
              <label>N° o referencia<input name="referencia" maxLength={60} placeholder="CT-012, proforma 45, pedido del 15-dic…" /></label>
              <SelectTercero terceros={(tercerosR.data ?? []) as never[]} etiqueta="Cliente" rol="cliente" />
              <label>Producto
                <select name="producto" defaultValue="">
                  <option value="">—</option>
                  {productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
                </select>
              </label>
              <label>Toneladas (contrato o pedido)<input name="toneladas" inputMode="decimal" /></label>
              <label>Moneda<select name="moneda"><option value="USD">Dólares</option><option value="BOB">Bolivianos</option></select></label>
              <label>Precio por tonelada<input name="precio_t" required inputMode="decimal" /></label>
              <label>Incoterm (exportación)<input name="incoterm" maxLength={30} placeholder="FCA Yacuiba, CPT Lima…" /></label>
              <label>Forma de pago<select name="forma_pago">{Object.entries(FORMAS_PAGO_VENTA).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              <label>El anticipo se descuenta
                <select name="anticipo_aplicacion"><option value="proporcional">En proporción de cada factura</option><option value="primeros">Completo en los primeros envíos</option></select>
              </label>
              <label>Anticipo, % de cada factura<input name="anticipo_pct" inputMode="decimal" placeholder="Solo si es en proporción" /></label>
              <label>Plazo, días<input name="plazo_dias" inputMode="numeric" defaultValue="0" /></label>
              <label>Plazo desde<select name="plazo_desde"><option value="factura">La factura</option><option value="entrega">La entrega en destino</option></select></label>
              <label>Facturación<select name="facturacion"><option value="camion">Una factura por camión</option><option value="pedido">Una factura por pedido</option></select></label>
              <label>Flete<select name="flete">{Object.entries(FLETES_VENTA).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              <label>Nota<input name="nota" maxLength={500} /></label>
            </div>
            <button className="boton">Registrar venta</button>
          </form>
        </section>
      )}
    </div>
  );
}
