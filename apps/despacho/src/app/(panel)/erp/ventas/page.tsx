import AvisoContado from '@/componentes/AvisoContado';
import { leerContadoRechazados } from '@/lib/contadoImpagoServidor';
import AutorizarContado from './AutorizarContado';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS_VENTA, FLETES_VENTA, FORMAS_PAGO_VENTA, kilos, leerYoVentas, num, origenFactura } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CamposIdentidad from '../CamposIdentidad';
import CifraViva from '../CifraViva';
import Condicional from '../Condicional';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import SelectTercero from '../SelectTercero';
import { sumaPorMoneda } from '../totales';
import type { CicloPedido } from '@/lib/ciclo';
import { anularVenta, cerrarVenta, emitirFactura, registrarVenta, vincularVenta } from '../acciones';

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
  id: string; numero: string; tipo: string | null; venta_numero: number | null; cliente: string; fecha: string; moneda: 'BOB' | 'USD'; sacos: number | null;
  kg: number | null; total: number; saldo: number; camiones: string | null; estado: string;
};
type PedidoLibre = {
  id: string; codigo: string; tercero_id: string; cliente: string; producto_id: string | null; producto: string; toneladas: number; incoterm: string | null; orden_compra: string | null;
};

const RUTA = '/erp/ventas';

/** ERP › Ventas y facturas: la venta fija las condiciones; cada camión despachado se factura y queda como cuenta por cobrar. */
export default async function PaginaVentas({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; ver?: string; nuevo?: string; venta?: string; pedido?: string }> }) {
  const { ok, error, ver, nuevo, venta: ventaElegida, pedido: pedidoElegido } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Ventas y facturas" /></>;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Ventas y facturas" /></>;
  const [{ data: vData }, camionesR, facturasR, tercerosR, productosR, porFirmarR, pedidosR, ciclosR, rechazados] = await Promise.all([
    completasRpc(supabase, 'erp_ventas_lista', { p_estado: null }, { primero: ['registrada', 'aprobada'] }),
    yo.factura ? supabase.rpc('erp_camiones_por_facturar') : Promise.resolve({ data: [] }),
    supabase.rpc('erp_facturas_lista', { p_tercero: null, p_abiertas: false }),
    yo.vende ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    yo.vende ? supabase.from('productos').select('id, nombre').eq('tipo_material', 'terminado').eq('activo', true).order('nombre') : Promise.resolve({ data: [] }),
    // Quién aprueba cada venta pendiente lo decide la base (exportación: el Gerente General; nacional a crédito: el Gerente
    // General o, si él la registró, el Jefe adm. financiero).
    supabase.rpc('erp_pendientes_ventas'),
    // F3: pedidos sin venta, para vincularlos (sin la migración falla y no se ofrece).
    yo.vende ? supabase.rpc('erp_pedidos_sin_venta', { p_tercero: null }) : Promise.resolve({ data: [] }),
    supabase.rpc('erp_ciclo_lista'),
    leerContadoRechazados(supabase),
  ]);
  const rechazada = new Map(rechazados.map((c) => [c.id, c]));
  const puedoAprobar = new Set(((porFirmarR.data ?? []) as { clase: string; id: string; puedo_aprobar: boolean }[])
    .filter((p) => p.clase === 'venta' && p.puedo_aprobar).map((p) => p.id));
  const todas = (vData ?? []) as Venta[];
  const ventas = ver === 'todas' ? todas : todas.filter((v) => ['registrada', 'aprobada'].includes(v.estado));
  const vigentes = todas.filter((v) => v.estado === 'aprobada');
  const camiones = (camionesR.data ?? []) as Camion[];
  const facturas = ((facturasR.data ?? []) as Factura[]).slice(0, 30);
  const productos = (productosR.data ?? []) as { id: string; nombre: string }[];
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const pedidos = (pedidosR.data ?? []) as PedidoLibre[];
  const pedidoDe = new Map(((ciclosR.data ?? []) as { id: string; codigo: string; venta_id: string | null }[]).filter((c) => c.venta_id).map((c) => [c.venta_id!, c]));
  const pedido = pedidos.find((p) => p.id === pedidoElegido) ?? null;
  const porAprobar = todas.filter((v) => v.estado === 'registrada').length;

  // Formulario: nueva venta ------------------------------------------------------------------------------------
  if (nuevo === 'venta' && yo.vende) {
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <PaginaFormulario volver={RUTA} origen="Ventas y facturas" titulo="Nueva venta" action={registrarVenta}
          ayuda="Registre la proforma, el contrato o el pedido con sus condiciones. Cada camión despachado se factura después contra esta venta."
          resumen={<>
            <h2>Total de la venta</h2>
            <CifraViva modo="producto" campo="toneladas" campo2="precio_t" campoMoneda="moneda" moneda="USD" grande />
            <Fila k="Precio por t" v={<CifraViva modo="campo" campo="precio_t" campoMoneda="moneda" moneda="USD" />} />
            <Fila k="Toneladas" v={<CifraViva modo="campo" campo="toneladas" formato="numero" />} />
            <Fila k="Base de la factura" v="Sacos × peso por saco" />
            <NotaFirma>La exportación y la venta nacional a crédito las aprueba el Gerente General. La venta nacional al contado o anticipada queda vigente con su precio confirmado.</NotaFirma>
            <BotonesResumen texto="Registrar venta" volver={RUTA} />
          </>}>
          <input type="hidden" name="volver" value={RUTA} />
          <Seccion n={1} titulo="Cliente y documento">
            <Segmentado nombre="tipo" etiqueta="Tipo de venta" opciones={[['exportacion', 'Exportación'], ['nacional', 'Nacional']]} />
            <div className="erp-rejilla">
              <SelectTercero terceros={(tercerosR.data ?? []) as never[]} etiqueta="Cliente" rol="cliente" valor={pedido?.tercero_id} />
              <label className="erp-campo">Pedido <span className="erp-obligatorio">une la venta con sus camiones</span>
                <select name="pedido" defaultValue={pedido?.id ?? ''}>
                  <option value="">Sin pedido en el sistema</option>
                  {pedidos.map((p) => <option key={p.id} value={p.id}>{p.codigo} · {p.cliente} · {num(p.toneladas).toLocaleString('es-BO')} t</option>)}
                </select>
              </label>
              <label className="erp-campo">Documento
                <select name="documento" defaultValue="contrato"><option value="contrato">Contrato</option><option value="proforma">Proforma</option><option value="pedido">Pedido (WhatsApp u otro)</option></select>
              </label>
              <label className="erp-campo ancho">N° o referencia <span className="erp-obligatorio">opcional</span>
                <input name="referencia" maxLength={60} defaultValue={pedido?.orden_compra ?? undefined} placeholder="CT-012, proforma 45, pedido del 15-dic…" />
              </label>
            </div>
          </Seccion>
          <Seccion n={2} titulo="Producto y precio">
            <div className="erp-rejilla">
              <label className="erp-campo">Producto <span className="erp-obligatorio">opcional</span>
                <select name="producto" defaultValue={pedido?.producto_id ?? ''}>
                  <option value="">—</option>
                  {productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
                </select>
              </label>
              <label className="erp-campo">Toneladas del contrato o pedido<input name="toneladas" inputMode="decimal" defaultValue={pedido ? String(num(pedido.toneladas)).replace('.', ',') : undefined} /></label>
              <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['USD', 'Dólares'], ['BOB', 'Bolivianos']]} />
              <label className="erp-campo">Precio por tonelada<input name="precio_t" required inputMode="decimal" /></label>
              <Condicional campo="tipo" valores={['exportacion']}>
                <label className="erp-campo">Incoterm<input name="incoterm" maxLength={30} defaultValue={pedido?.incoterm ?? undefined} placeholder="FCA Yacuiba, CPT Lima…" /></label>
              </Condicional>
            </div>
          </Seccion>
          <Seccion n={3} titulo="Pago y anticipo">
            <div className="erp-rejilla">
              <label className="erp-campo">Forma de pago<select name="forma_pago">{Object.entries(FORMAS_PAGO_VENTA).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              {/* Solo se ve (y se pide) lo que corresponde a la forma de pago elegida. */}
              <Condicional campo="forma_pago" valores={['anticipo_y_saldo']}>
                <label className="erp-campo">El anticipo se descuenta
                  <select name="anticipo_aplicacion" required><option value="proporcional">En proporción de cada factura</option><option value="primeros">Completo en los primeros envíos</option></select>
                </label>
                <Condicional campo="anticipo_aplicacion" valores={['proporcional']}>
                  <label className="erp-campo">Anticipo, % de cada factura<input name="anticipo_pct" inputMode="decimal" required placeholder="Ej.: 30" /></label>
                </Condicional>
              </Condicional>
              <Condicional campo="forma_pago" valores={['credito', 'contra_documentos']}>
                <label className="erp-campo">Plazo, días<input name="plazo_dias" inputMode="numeric" required defaultValue="0" /></label>
                <label className="erp-campo">Plazo desde<select name="plazo_desde"><option value="factura">La factura</option><option value="entrega">La entrega en destino</option></select></label>
              </Condicional>
            </div>
          </Seccion>
          <Seccion n={4} titulo="Facturación y flete">
            <div className="erp-rejilla">
              <Segmentado nombre="facturacion" etiqueta="Facturación" opciones={[['camion', 'Una por camión'], ['pedido', 'Una por pedido']]} />
              <label className="erp-campo">Flete<select name="flete">{Object.entries(FLETES_VENTA).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              <label className="erp-campo ancho">Nota <span className="erp-obligatorio">opcional</span><textarea name="nota" maxLength={500} rows={2} /></label>
            </div>
          </Seccion>
        </PaginaFormulario>
      </>
    );
  }

  // Formulario: facturar camiones -------------------------------------------------------------------------------
  if (nuevo === 'factura' && yo.factura) {
    // F3: si se llega desde una venta, solo se ofrecen los camiones de su cliente y, si está unida a un pedido, los de ese pedido.
    const deVenta = vigentes.find((v) => v.id === ventaElegida) ?? null;
    const suPedido = deVenta ? pedidoDe.get(deVenta.id) ?? null : null;
    const cicloR = suPedido ? await supabase.rpc('erp_ciclo_pedido', { p_id: suPedido.id }) : null;
    const suyos = cicloR?.data ? new Set((cicloR.data as CicloPedido).envios.flatMap((e) => e.camiones.map((k) => k.id))) : null;
    const elegibles = camiones.filter((c) => (!deVenta || c.tercero_id === deVenta.tercero_id) && (!suyos || suyos.has(c.asignacion_id)));
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <PaginaFormulario volver={RUTA} origen="Ventas y facturas" titulo="Facturar camiones" action={emitirFactura}
          ayuda="Marque el camión, o los camiones si la venta se factura por pedido. La factura queda como cuenta por cobrar."
          resumen={<>
            <h2>Camiones marcados</h2>
            <CifraViva modo="marcados" campo="camion" contar formato="numero" grande />
            <Fila k="Sacos × peso" v={<CifraViva modo="marcados" campo="camion" formato="kg" />} />
            <Fila k="Sin factura" v={elegibles.length} />
            <Fila k="Base de la factura" v="Sacos × peso por saco" />
            <Fila k="Báscula" v="Solo control (±100 kg)" />
            <p className="ayuda">Se descuenta el anticipo que corresponde a la venta. El sistema no calcula impuestos.</p>
            <BotonesResumen texto="Registrar factura" volver={RUTA} />
          </>}>
          <input type="hidden" name="volver" value={RUTA} />
          <Seccion n={1} titulo="Camiones despachados" nota={deVenta && elegibles.length < camiones.length ? <>{elegibles.length} de {suPedido ? `el pedido ${suPedido.codigo}` : 'este cliente'} · <Link href={`${RUTA}?nuevo=factura`}>Ver los {camiones.length}</Link></> : `${camiones.length} sin factura`}>
            {elegibles.length === 0 ? <p className="erp-vacio">{deVenta ? 'No quedan camiones por facturar en esta venta.' : 'Cada camión despachado ya tiene su factura.'}</p> : (
              <div className="erp-tabla-envoltura">
                <table className="erp-tabla">
                  <thead><tr><th></th><th>Salida</th><th>Camión</th><th>Cliente</th><th className="num">Sacos</th><th className="num">Sacos × peso</th><th className="num">Báscula (neto)</th></tr></thead>
                  <tbody>
                    {elegibles.map((c) => (
                      <tr key={c.asignacion_id}>
                        <td><input type="checkbox" name="camion" value={c.asignacion_id} data-monto={num(c.kg_nominal)} aria-label={`Facturar ${c.placa ?? 'camión'}`} /></td>
                        <td>{fechaCorta(c.fecha)}</td>
                        <td><strong>{c.placa ?? '—'}</strong>{c.mision ? <span className="erp-secundario">{c.mision}</span> : null}</td>
                        <td>{c.cliente ?? <span className="ayuda">Cliente sin ficha de tercero</span>}</td>
                        <td className="num">{c.sacos ?? 'Granel'}{c.peso_saco ? <span className="erp-secundario">× {c.peso_saco} kg</span> : null}</td>
                        <td className="num">{c.kg_nominal ? kilos(num(c.kg_nominal)) : '—'}</td>
                        <td className="num">{c.neto_kg ? kilos(num(c.neto_kg)) : '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </Seccion>
          <Seccion n={2} titulo="Venta y factura">
            <div className="erp-rejilla">
              <label className="erp-campo ancho">Venta
                <select name="venta" required defaultValue={vigentes.some((v) => v.id === ventaElegida) ? ventaElegida : ''}>
                  <option value="">Elija…</option>
                  {vigentes.map((v) => (
                    <option key={v.id} value={v.id}>V-{v.numero} · {v.cliente} · {v.referencia ?? v.documento} · {monto(num(v.precio_t), v.moneda)}/t · por {v.facturacion === 'camion' ? 'camión' : 'pedido'}</option>
                  ))}
                </select>
              </label>
              <label className="erp-campo">N° de factura comercial<input name="numero" required maxLength={40} /></label>
              <label className="erp-campo">Fecha de la factura<input type="date" name="fecha" defaultValue={hoy} required /></label>
              <CamposIdentidad />
            </div>
          </Seccion>
          <Seccion n={3} titulo="Ajustes" nota="Solo si la factura dice otra cosa">
            <div className="erp-rejilla tres">
              <label className="erp-campo">Sacos<input name="sacos" inputMode="numeric" /></label>
              <label className="erp-campo">Peso por saco, kg<input name="peso_saco" inputMode="decimal" /></label>
              <label className="erp-campo">Kilos (solo a granel)<input name="kg" inputMode="decimal" /></label>
              <label className="erp-campo">Precio por t<input name="precio_t" inputMode="decimal" /></label>
              <label className="erp-campo">Flete aparte (monto)<input name="flete" inputMode="decimal" /></label>
            </div>
          </Seccion>
          <Seccion n={4} titulo="Documentos de exportación" nota="Opcional">
            <div className="erp-rejilla">
              <label className="erp-campo">DEX<input name="dex" maxLength={60} /></label>
              <label className="erp-campo">Certificados<input name="certificados" maxLength={300} placeholder="Origen, fitosanitario…" /></label>
            </div>
          </Seccion>
        </PaginaFormulario>
      </>
    );
  }

  // Lista ------------------------------------------------------------------------------------------------------
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Ventas y facturación"
        ayuda="Cada venta fija las condiciones; cada camión despachado se factura por sacos × peso por saco y queda como cuenta por cobrar.">
        <Link className="boton secundario" href={`${RUTA}/ciclo`}>Pedidos hasta el cobro</Link>
        {yo.factura && <Link className="boton secundario" href={`${RUTA}?nuevo=factura`}>Facturar camiones{camiones.length ? ` (${camiones.length})` : ''}</Link>}
        {yo.vende && <Link className="boton" href={`${RUTA}?nuevo=venta`}>Nueva venta</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Comercial registra la proforma, el contrato o el pedido. La exportación y la venta nacional a crédito las aprueba el Gerente General (la que registra él, el Jefe administrativo financiero); la venta nacional al contado o anticipada queda vigente con su precio confirmado.</p>
        <p>Cada camión despachado se factura por sacos × peso por saco y queda como cuenta por cobrar; la báscula es solo control.</p>
        <p>El sistema no calcula impuestos: guarda el número de factura, el DEX y los certificados.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <div className="erp-filtros">
        <div className="segmento-estado">
          <Link href={RUTA} aria-current={ver !== 'todas' ? 'page' : undefined}>Vigentes y por aprobar{porAprobar ? ` · ${porAprobar} por aprobar` : ''}</Link>
          <Link href={`${RUTA}?ver=todas`} aria-current={ver === 'todas' ? 'page' : undefined}>Todas</Link>
        </div>
      </div>

      {ventas.filter((v) => rechazada.has(v.id)).map((v) => (
        <section key={v.id} className="erp-tarjeta" aria-label={`V-${v.numero}: cobro rechazado`}>
          <div className="erp-tarjeta-cabeza"><h2>V-{v.numero} · {v.cliente}</h2></div>
          <AvisoContado venta={rechazada.get(v.id)}><AutorizarContado venta={rechazada.get(v.id)!} volver={RUTA} /></AvisoContado>
        </section>
      ))}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {ventas.length === 0 ? <p className="erp-vacio">No hay ventas registradas.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Cliente</th><th>Condiciones</th><th className="num">Toneladas</th><th className="num">Anticipo por aplicar</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {ventas.map((v) => {
                  const anular = ['registrada', 'aprobada'].includes(v.estado) && yo.vende;
                  const cerrar = v.estado === 'aprobada' && yo.factura;
                  return (
                    <tr key={v.id}>
                      <td><strong>V-{v.numero}</strong><span className="erp-secundario">{v.tipo === 'exportacion' ? 'Exportación' : 'Nacional'} · {v.documento}{v.referencia ? ` ${v.referencia}` : ''}</span>{pedidoDe.has(v.id) ? <span className="erp-secundario">Pedido <Link href={`${RUTA}/ciclo/${pedidoDe.get(v.id)!.id}`}>{pedidoDe.get(v.id)!.codigo}</Link></span> : null}</td>
                      <td>{v.cliente}{v.producto ? <span className="erp-secundario">{v.producto}</span> : null}</td>
                      <td>{monto(num(v.precio_t), v.moneda)}/t{v.incoterm ? ` · ${v.incoterm}` : ''}
                        <span className="erp-secundario">{FORMAS_PAGO_VENTA[v.forma_pago] ?? v.forma_pago}
                          {v.anticipo_pct ? ` · anticipo ${v.anticipo_aplicacion === 'primeros' ? 'en los primeros envíos' : `${num(v.anticipo_pct)} % por factura`}` : ''}
                          {v.plazo_dias > 0 ? ` · ${v.plazo_dias} días desde la ${v.plazo_desde === 'entrega' ? 'entrega' : 'factura'}` : ''}
                          {' · factura por '}{v.facturacion === 'camion' ? 'camión' : 'pedido'} · flete {(FLETES_VENTA[v.flete] ?? v.flete).toLowerCase()}</span>
                        {v.nota ? <span className="erp-secundario">{v.nota}</span> : null}</td>
                      <td className="num">{num(v.facturado_t).toLocaleString('es-BO', { maximumFractionDigits: 3 })}{v.toneladas ? ` de ${num(v.toneladas)}` : ''}</td>
                      <td className="num">{num(v.anticipo_saldo) > 0 ? monto(num(v.anticipo_saldo), v.moneda) : '—'}</td>
                      <td><Chip tono={tonoEstado(v.estado)}>{ESTADOS_VENTA[v.estado] ?? v.estado}</Chip>
                        {v.registrado_por ? <span className="erp-secundario">Registró {v.registrado_por}</span> : null}
                        {v.motivo ? <span className="erp-secundario">{v.motivo}</span> : null}
                        {rechazada.has(v.id) && <Chip tono={rechazada.get(v.id)!.bloqueada ? 'error' : 'espera'}>Cobro rechazado</Chip>}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {v.estado === 'registrada' && puedoAprobar.has(v.id) && <Decidir clase="venta" id={v.id} volver={RUTA} que={`la venta V-${v.numero}`} />}
                          {v.estado === 'aprobada' && yo.factura && <Link className="boton boton-chico secundario" href={`${RUTA}?nuevo=factura&venta=${v.id}`}>Facturar</Link>}
                          {(anular || cerrar) && (
                            <Menu>
                              {anular && pedidos.some((p) => p.tercero_id === v.tercero_id) && (
                                <details className="erp-desplegable"><summary>{pedidoDe.has(v.id) ? 'Cambiar pedido' : 'Vincular pedido'}</summary>
                                  <form action={vincularVenta}>
                                    <input type="hidden" name="id" value={v.id} /><input type="hidden" name="volver" value={RUTA} />
                                    <label className="erp-campo">Pedido del cliente
                                      <select name="pedido" required defaultValue=""><option value="">Elija…</option>
                                        {pedidos.filter((p) => p.tercero_id === v.tercero_id).map((p) => <option key={p.id} value={p.id}>{p.codigo} · {p.producto} · {num(p.toneladas).toLocaleString('es-BO')} t</option>)}
                                      </select></label>
                                    {pedidoDe.has(v.id) && <label className="erp-campo">Motivo del cambio<input name="motivo" required minLength={5} maxLength={300} /></label>}
                                    <button className="boton boton-chico">Vincular</button>
                                  </form>
                                </details>
                              )}
                              {cerrar && (
                                <form action={cerrarVenta}>
                                  <input type="hidden" name="id" value={v.id} /><input type="hidden" name="volver" value={RUTA} />
                                  <Confirmar texto="Cerrar como cumplida" titulo={`Cerrar la venta V-${v.numero}`}
                                    detalle="La venta deja de recibir facturas. El anticipo que sobre queda a favor del cliente." confirmar="Cerrar venta" />
                                </form>
                              )}
                              {anular && (
                                <form action={anularVenta}>
                                  <input type="hidden" name="id" value={v.id} /><input type="hidden" name="volver" value={RUTA} />
                                  <Confirmar texto="Anular venta" titulo={`Anular la venta V-${v.numero}`} detalle="La venta queda anulada y no se puede facturar." confirmar="Anular" peligro motivo />
                                </form>
                              )}
                            </Menu>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza">
          <h2>Últimas facturas</h2>
          <Link href="/erp/cobros">Ver saldos en Cuentas por cobrar</Link>
        </div>
        {facturas.length === 0 ? <p className="erp-vacio">Todavía no hay facturas.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Factura</th><th>Fecha</th><th>Cliente</th><th>Camiones</th><th className="num">Kilos</th><th className="num">Total</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {facturas.map((f) => (
                  <tr key={f.id}>
                    <td><strong>{f.numero}</strong><span className="erp-secundario">{origenFactura(f)}</span>{f.estado === 'anulada' ? <Chip>Anulada</Chip> : null}</td>
                    <td>{fechaCorta(f.fecha)}</td><td>{f.cliente}</td><td>{f.camiones ?? '—'}</td>
                    <td className="num">{f.kg === null ? '—' : <>{f.sacos ? `${f.sacos} sacos · ` : ''}{kilos(num(f.kg))}</>}</td>
                    <td className="num">{monto(num(f.total), f.moneda)}</td>
                    <td className="num">{f.estado === 'anulada' ? '—' : monto(num(f.saldo), f.moneda)}</td>
                  </tr>
                ))}
              </tbody>
              <tfoot>
                <tr>
                  <td colSpan={5}>{facturas.length} {facturas.length === 1 ? 'factura' : 'facturas'}</td>
                  <td className="num">{sumaPorMoneda(facturas.filter((f) => f.estado !== 'anulada'), (f) => f.moneda, (f) => num(f.total))}</td>
                  <td className="num">{sumaPorMoneda(facturas.filter((f) => f.estado !== 'anulada'), (f) => f.moneda, (f) => num(f.saldo))}</td>
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
