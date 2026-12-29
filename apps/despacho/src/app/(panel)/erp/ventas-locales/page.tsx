import { randomUUID } from 'node:crypto';
import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { fechaHoraBo } from '@/lib/fechas';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { hoyLaPaz, num } from '@/lib/erp';
import { conLateralVerde } from '@/lib/menuLateral';
import { bs, clavePresentacion, condicionPago, esFiltroEstado, ESTADOS_NOTA, leerCreditos, PERIODOS_NOTA, numeroFactura, pasosNota, textoFactura, type YoVl, leerYoVl, MEDIOS_COBRO, MODALIDADES, PRESENTACIONES, RAZONES, sacosNota, tonoNota, unidadVenta } from '@/lib/ventaLocal';
import { ComoFunciona, Encabezado, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu } from '../Controles';
import Confirmar from '../Confirmar';
import CampoFecha from '../CampoFecha';
import CamposIdentidad from '../CamposIdentidad';
import BotonEnviar from '../Envio';
import Condicional from '../Condicional';
import { PaginaFormulario, Seccion } from '../Formulario';
import { AvisoCredito, BotonNota, LineasNota, ResumenNota, type PrecioPlanta } from './LineasNota';
import { ClienteNota, Tarjetas, type ClienteVl } from './ClienteNota';
import { ICONOS_VL } from './iconos';
import IconoTrazo from '@/componentes/IconoTrazo';
import { anularNota, registrarDevolucion, registrarNota, vincularFactura } from './acciones';
import AvisoContado from '@/componentes/AvisoContado';
import { leerContadoRechazados } from '@/lib/contadoImpagoServidor';
import { kg1 } from '@/lib/ultimoSaco';
import AutorizarContado from '../ventas/AutorizarContado';
import ListadoNotas, { type NotaDeLista } from './ListadoNotas';
import './ventaLocal.css';

export const dynamic = 'force-dynamic';

const RUTA = '/erp/ventas-locales';

type Planta = { unidad_id: string; planta: string; prefijo: string; siguiente: number; proximo: string; caja_id: string | null; caja: string | null; activa: boolean };
type NotaFila = {
  id: string; codigo: string; unidad_id: string; planta: string; fecha: string; cliente: string; documento: string | null; ocasional: boolean;
  modalidad: string; forma_pago: string; plazo_dias: number; sacos: number; total: number; descuento_max_pct: number; razones: string[];
  estado: string; factura_numero: string | null; vendedor: string | null; registrado_en: string; saldo: number | null;
};
type Linea = { id: string; producto: string; presentacion: string; sacos: number; precio_lista: number; precio: number; descuento_pct: number; importe: number };
type Detalle = {
  id: string; codigo: string; unidad_id: string; planta: string; fecha: string; cliente: string; documento: string | null; tipo_documento: string | null; telefono: string | null;
  ocasional: boolean; modalidad: string; destino: string | null; fecha_entrega: string | null; flete_bs: number | null; placa: string | null;
  conductor: string | null; forma_pago: string; plazo_dias: number; factura_numero: string | null; factura_fecha?: string | null; nota: string | null; total_lista: number; total: number;
  descuento_max_pct: number; razones: string[]; estado: string; motivo: string | null; vendedor: string | null; registrado_por: string | null;
  registrado_en: string; decidido_en: string | null; cobrado_en: string | null; cargada_en: string | null; salida_en: string | null;
  lineas: Linea[]; cargas: { id: string; linea_id: string; lote: string; sacos: number; kg?: number; devuelta: boolean }[];
  devoluciones: { id: string; sacos: number; monto: number; motivo: string; estado: string; registrado_en: string }[];
  cobro: { medio: string; cuenta: string | null; referencia: string | null; fecha: string; numero: string | number } | null;
  saldo: number | null; vence: string | null;
  credito: { limite: number | null; deuda: number; vencido: number; vencido_usd?: number; libre: number | null } | null;
};

const ABIERTAS = ['por_aprobar', 'por_cobrar', 'lista', 'cargada'];

/** ERP › Ventas locales (VL2): la nota de venta de Yacuiba y Monteagudo, su ficha y su impresión. */
export default async function PaginaVentasLocales({ searchParams }: {
  searchParams: Promise<{ ok?: string; error?: string; nuevo?: string; id?: string; planta?: string; ver?: string; estado?: string }>;
}) {
  const { ok, error, nuevo, id, planta: plantaElegida, ver, estado } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('vl_yo');
  if (eYo) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <h1>Ventas locales</h1>
        <div className="mensaje-error">{mensajeLectura('las ventas locales', eYo)}</div>
      </section>
      </>
    );
  }
  const yo = leerYoVl(yoCrudo);
  if (!yo.ve && !yo.vende) return <><AvisoLectura /><SinAcceso titulo="Ventas locales" /></>;
  const { data: pData } = await supabase.rpc('vl_plantas_lista');
  const plantas = (pData ?? []) as Planta[];
  const activas = plantas.filter((p) => p.activa);

  // Formulario: nueva nota de venta (diseño v2, 20-dic-2026: solo vende la planta de Yacuiba) ---------------------
  if (nuevo === 'nota' && yo.vende) {
    const planta = activas.find((p) => /yacuiba/i.test(p.planta)) ?? null;
    const [tercerosR, preciosR, creditoR] = await Promise.all([
      supabase.rpc('erp_terceros', { p_buscar: null }),
      planta ? supabase.rpc('vl_precios_lista', { p_unidad: planta.unidad_id, p_fecha: null }) : Promise.resolve({ data: [] }),
      // Límite, deuda y disponible de cada cliente, para avisar antes de guardar.
      supabase.rpc('vl_credito_clientes'),
    ]);
    const precios: Record<string, PrecioPlanta[]> = {};
    if (planta) {
      precios[planta.unidad_id] = ((preciosR.data ?? []) as PrecioPlanta[])
        .map((x) => ({ ...x, precio_saco: x.precio_saco === null ? null : Number(x.precio_saco) }));
    }
    // Sacos disponibles por producto y presentación: lotes liberados, sin vencer y con saldo.
    const disponibles: Record<string, number> = {};
    const productos = [...new Set((precios[planta?.unidad_id ?? ''] ?? []).map((x) => x.producto_id))];
    if (productos.length > 0) {
      const { data: lotes } = await supabase.from('lotes_producidos').select('producto_id, presentacion, saldo_unidades, saldo_kg, estado, vence')
        .in('producto_id', productos).gt('saldo_kg', 0);
      if (lotes) {
        // Con lotes legibles, todo producto de la lista muestra su disponible (0 si no hay); sin permiso no se muestra.
        for (const x of precios[planta!.unidad_id] ?? []) disponibles[clavePresentacion(x.producto_id, x.presentacion)] = 0;
        const hoyLp = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
        for (const l of lotes as { producto_id: string; presentacion: string | null; saldo_unidades: number | null; saldo_kg: number; estado: string; vence: string | null }[]) {
          if (l.estado !== 'liberado' || (l.vence && l.vence < hoyLp)) continue;
          const k = clavePresentacion(l.producto_id, l.presentacion);
          if (k in disponibles) disponibles[k] = (disponibles[k] ?? 0) + Math.floor(num(l.presentacion === 'granel' ? l.saldo_kg : l.saldo_unidades ?? 0));
        }
      }
    }
    const datosNota = { precios, descuentoMax: yo.descuento_max, creditos: creditoR.error ? null : leerCreditos(creditoR.data) };
    const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <PaginaFormulario volver={RUTA} origen="Ventas locales" titulo="Nueva nota de venta" action={registrarNota} clase="vl-form"
          ayuda="Planta Yacuiba · precios en Bs por saco, sin IVA."
          resumen={<>
            <ResumenNota {...datosNota} numero={planta?.proximo ?? '—'} fecha={fechaCorta(hoy)} />
            {error ? <p className="erp-aviso error"><strong>La nota no se registró.</strong> {error} Lo que escribió sigue en el formulario.</p> : null}
            <div className="erp-resumen-botones"><BotonNota {...datosNota} /><Link href={RUTA} className="erp-cancelar">Cancelar</Link></div>
            <p className="ayuda">La nota no suma IVA. Si el cliente pide factura, se emite en el otro sistema y se anota su número.</p>
          </>}>
          <input type="hidden" name="volver" value={RUTA} />
          {/* De texto y no «hidden»: el borrador la recupera tras un error, y un reintento no crea otra nota. */}
          <input type="text" name="clave" defaultValue={randomUUID()} readOnly tabIndex={-1} aria-hidden="true" style={{ display: 'none' }} />
          {error ? <p className="erp-aviso error vl-no-registrada"><strong>La nota no se registró.</strong> {error} Lo que escribió sigue en el formulario: corrija y vuelva a enviar.</p> : null}
          {planta ? <input type="hidden" name="unidad" value={planta.unidad_id} /> : null}
          <Seccion n={1} titulo="Cliente" nota="Registrado en Terceros u ocasional con NIT o CI">
            {planta ? (
              <div className="vl-planta">
                <IconoTrazo d={ICONOS_VL.lugar} tamano={18} />
                <strong>Vende Planta {planta.planta}</strong>
                <span>Nota N°</span><b>{planta.proximo}</b>
              </div>
            ) : <p className="erp-nota-firma">La planta de Yacuiba no está habilitada para venta local. Configúrela en «Precios y plantas».</p>}
            <ClienteNota clientes={(tercerosR.data ?? []) as ClienteVl[]} creditos={datosNota.creditos} />
          </Seccion>
          <Seccion n={2} titulo="Productos y precio" nota="Bs por saco (el descarte de soya, por kg) · sin IVA · deje el precio vacío para vender a precio de lista">
            <LineasNota precios={precios} descuentoMax={yo.descuento_max} disponibles={disponibles} />
          </Seccion>
          <Seccion n={3} titulo="Entrega">
            <Tarjetas nombre="modalidad" etiqueta="Modalidad" opciones={[
              { valor: 'retiro', titulo: 'Retiro en planta', texto: 'El cliente recoge con su vehículo.', icono: ICONOS_VL.paquete },
              { valor: 'entrega', titulo: 'Entrega en destino', texto: 'Llevamos la carga; pide destino y flete.', icono: ICONOS_VL.camion },
            ]} />
            <div className="erp-rejilla">
              <Condicional campo="modalidad" valores={['entrega']}>
                <label className="erp-campo doble">Destino<input name="destino" required minLength={3} maxLength={200} placeholder="Dirección, ciudad" /></label>
                <label className="erp-campo">Flete, Bs <span className="erp-obligatorio">opcional</span><input name="flete_bs" inputMode="decimal" /></label>
              </Condicional>
              <label className="erp-campo">Fecha de retiro o entrega <span className="erp-obligatorio">opcional</span><input type="date" name="fecha_entrega" min={hoy} /></label>
              <label className="erp-campo">Placa <span className="erp-obligatorio">opcional</span><input name="placa" minLength={3} maxLength={20} placeholder="1234ABC" /></label>
              <label className="erp-campo doble">Conductor <span className="erp-obligatorio">opcional</span><input name="conductor" minLength={3} maxLength={80} placeholder="Nombre de quien recoge" title="Nombre del conductor: al menos 3 letras, o déjelo vacío" /></label>
            </div>
          </Seccion>
          <Seccion n={4} titulo="Pago y factura">
            <Tarjetas nombre="forma_pago" etiqueta="Forma de pago" opciones={[
              { valor: 'contado', titulo: 'Contado', texto: 'La contadora cobra en Caja del día antes de cargar.', icono: ICONOS_VL.billete },
              { valor: 'credito', titulo: 'Crédito · 15 o 30 días', texto: 'Dentro del crédito disponible sigue directo; si no, lo autoriza gerencia.', icono: ICONOS_VL.reloj },
            ]} />
            <AvisoCredito {...datosNota} />
            <div className="erp-rejilla">
              <Condicional campo="forma_pago" valores={['credito']}>
                <label className="erp-campo">Plazo<select name="plazo_dias" defaultValue="30"><option value="15">15 días</option><option value="30">30 días</option></select></label>
              </Condicional>
              <label className="erp-campo">N° de factura (otro sistema) <span className="erp-obligatorio">opcional</span><input name="factura_numero" maxLength={40} placeholder="Solo si pidió factura" /></label>
              <label className="erp-campo doble">Nota interna <span className="erp-obligatorio">opcional</span><textarea name="nota" maxLength={500} rows={2} placeholder="Ej.: recoge el lunes a primera hora" /></label>
            </div>
          </Seccion>
        </PaginaFormulario>
      </>
    );
  }

  // Ficha de la nota --------------------------------------------------------------------------------------------
  if (id && /^[0-9a-f-]{36}$/i.test(id)) {
    const { data: dCrudo } = await supabase.rpc('vl_nota_detalle', { p_id: id });
    const n = dCrudo as Detalle | null;
    if (!n) {
      return (
        <>
        <AvisoLectura />
        <section className="tarjeta">
          <h1>Nota de venta</h1>
          <p>La nota no existe o no tiene acceso a ella.</p>
          <Link href={RUTA}>Volver a Ventas locales</Link>
        </section>
        </>
      );
    }
    const vuelta = `${RUTA}?id=${n.id}`;
    const [{ data: { user } }, { data: hCrudo }, contado] = await Promise.all([supabase.auth.getUser(), supabase.rpc('vl_factura_historial', { p_nota: n.id }), n.forma_pago === 'contado' ? leerContadoRechazados(supabase) : []]);
    const rechazada = contado.find((c) => c.id === n.id);
    const historial = (hCrudo ?? []) as { en: string; antes: string | null; despues: string; motivo: string | null; quien: string | null }[];
    const propia = n.registrado_por === user?.id;
    const puedeAnular = !['salio', 'anulada', 'rechazada'].includes(n.estado) && (yo.aprueba || (propia && ['por_aprobar', 'por_cobrar'].includes(n.estado)));
    const descuento = num(n.total_lista) - num(n.total);
    return (
      <>
      <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <Encabezado titulo={`Nota ${n.codigo}`} ayuda={`${n.planta} · ${fechaCorta(n.fecha)} · ${n.cliente}`}>
          <Link className="boton secundario" href={RUTA}>Volver</Link>
          {!['anulada', 'rechazada'].includes(n.estado) && <Link className="boton" href={`${RUTA}/${n.id}/imprimir`}>Imprimir nota</Link>}
        </Encabezado>
        {rechazada && <AvisoContado venta={rechazada}><AutorizarContado venta={rechazada} volver={vuelta} /></AvisoContado>}
        <PasosNota n={n} yo={yo} bloqueada={rechazada?.bloqueada ?? false} />
        <div className="vl-ficha">
          <section className="erp-tarjeta">
            <div className="erp-tarjeta-cabeza">
              <h2>Estado</h2>
              <Chip tono={tonoNota(n.estado)}>{ESTADOS_NOTA[n.estado] ?? n.estado}</Chip>
            </div>
            {n.estado === 'por_aprobar' && (
              <>
                <p className="erp-nota-firma">✎ Espera la aprobación de gerencia: {n.razones.map((r) => (r === 'descuento' ? `descuento de ${num(n.descuento_max_pct).toLocaleString('es-BO')} %` : (RAZONES[r] ?? r).toLowerCase())).join(' y ')}.</p>
                {yo.aprueba && !propia && <Decidir clase="nota_venta" id={n.id} volver={vuelta} que={`la nota ${n.codigo}`} />}
                {yo.aprueba && propia && <p className="ayuda">Usted la registró: la aprueba otra persona de gerencia.</p>}
              </>
            )}
            {n.motivo && <p className="ayuda">Motivo: {n.motivo}</p>}
            <dl className="vl-datos">
              <div><dt>Cliente</dt><dd>{n.cliente}{n.documento ? ` · ${(n.tipo_documento ?? 'doc').toUpperCase()} ${n.documento}` : ''}{n.ocasional ? ' · ocasional' : ''}</dd></div>
              <div><dt>Entrega</dt><dd>{MODALIDADES[n.modalidad] ?? n.modalidad}{n.destino ? ` · ${n.destino}` : ''}{n.fecha_entrega ? ` · ${fechaCorta(n.fecha_entrega)}` : ''}</dd></div>
              <div><dt>Camión</dt><dd>{[n.placa, n.conductor].filter(Boolean).join(' · ') || '—'}</dd></div>
              <div><dt>Pago</dt><dd>{condicionPago(n)}{n.vence ? ` · vence ${fechaCorta(n.vence)}` : ''}</dd></div>
              <div><dt>Factura</dt><dd>{textoFactura(n.factura_numero)}{n.factura_fecha ? ` · emitida el ${fechaCorta(n.factura_fecha)}` : ''}</dd></div>
              <div><dt>Vendedor</dt><dd>{n.vendedor ?? '—'}</dd></div>
              {n.cobro && <div><dt>Cobro</dt><dd>{MEDIOS_COBRO[n.cobro.medio] ?? n.cobro.medio}{n.cobro.cuenta ? ` · ${n.cobro.cuenta}` : ''}{n.cobro.referencia ? ` · op. ${n.cobro.referencia}` : ''} · {fechaCorta(n.cobro.fecha)}</dd></div>}
              {n.saldo !== null && n.forma_pago === 'credito' && <div><dt>Saldo por cobrar</dt><dd>{bs(num(n.saldo))}</dd></div>}
              {n.credito && n.estado === 'por_aprobar' && (
                <div><dt>Crédito del cliente</dt><dd>Límite {n.credito.limite === null ? 'sin fijar' : bs(num(n.credito.limite))} · debe {bs(num(n.credito.deuda))}{num(n.credito.vencido) > 0 ? ` (vencido ${bs(num(n.credito.vencido))})` : ''}{num(n.credito.vencido_usd ?? 0) > 0 ? ` · vencido USD ${num(n.credito.vencido_usd ?? 0).toLocaleString('es-BO')}` : ''}</dd></div>
              )}
              {n.nota && <div><dt>Nota</dt><dd>{n.nota}</dd></div>}
            </dl>
            {yo.cobra && n.factura_fecha !== undefined && !['por_aprobar', 'rechazada', 'anulada'].includes(n.estado) && (
              <details className="erp-desplegable"><summary>{numeroFactura(n.factura_numero) ? 'Corregir la factura' : 'Anotar la factura'}</summary>
                <form action={vincularFactura} className="erp-rejilla">
                  <input type="hidden" name="id" value={n.id} /><input type="hidden" name="volver" value={vuelta} />
                  <label className="erp-campo">N° de factura<input name="numero" required maxLength={40} defaultValue={numeroFactura(n.factura_numero) ?? ''} /></label>
                  <CampoFecha nombre="fecha" etiqueta="Fecha de la factura" valor={n.factura_fecha} max={hoyLaPaz()} />
                  {n.estado !== 'por_cobrar' && <CamposIdentidad />}
                  {numeroFactura(n.factura_numero) && <label className="erp-campo ancho">Motivo del cambio<input name="motivo" minLength={5} maxLength={300} /></label>}
                  <p className="ayuda ancho">La nota sigue siendo la venta: anotar la factura no cambia el importe, el cobro ni el saldo.</p>
                  <button className="boton boton-chico">Guardar</button>
                </form>
              </details>
            )}
            {historial.length > 0 && <ul className="erp-lista-simple" aria-label="Historial de la factura">{historial.map((h) => <li key={h.en}><span className="ayuda">{fechaHoraBo(h.en)} · {h.quien ?? 'Usuario'} anotó {h.despues}{h.antes ? ` (antes ${h.antes})` : ''}{h.motivo ? `: ${h.motivo}` : ''}</span></li>)}</ul>}
            {puedeAnular && (
              <form action={anularNota} className="vl-anular">
                <input type="hidden" name="id" value={n.id} /><input type="hidden" name="volver" value={vuelta} />
                <Confirmar texto="Anular nota" titulo={`Anular la nota ${n.codigo}`} confirmar="Anular" peligro motivo
                  detalle="La nota queda anulada con su número. Si ya se cargó, los sacos vuelven al lote; si tenía cobro o factura, se revierten." />
              </form>
            )}
          </section>
          <section className="erp-tarjeta erp-tarjeta-tabla">
            <div className="erp-tarjeta-cabeza"><h2>Productos</h2></div>
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Producto</th><th className="num">Cantidad</th><th className="num">Precio de lista</th><th className="num">Descuento</th><th className="num">Precio</th><th className="num">Importe</th></tr></thead>
                <tbody>
                  {n.lineas.map((l) => (
                    <tr key={l.id}>
                      <td>{l.producto}<span className="erp-secundario">{PRESENTACIONES[l.presentacion] ?? l.presentacion}</span></td>
                      <td className="num">{num(l.sacos).toLocaleString('es-BO')} {unidadVenta(l.presentacion)}</td>
                      <td className="num">{bs(num(l.precio_lista))}</td>
                      <td className="num">{num(l.descuento_pct) > 0 ? `${num(l.descuento_pct).toLocaleString('es-BO')} %` : '—'}</td>
                      <td className="num">{bs(num(l.precio))}</td>
                      <td className="num"><strong>{bs(num(l.importe))}</strong></td>
                    </tr>
                  ))}
                </tbody>
                <tfoot>
                  {descuento > 0 && <tr><td colSpan={5}>Descuento frente a la lista</td><td className="num">− {bs(descuento)}</td></tr>}
                  <tr><td colSpan={5}><strong>Total sin IVA</strong></td><td className="num"><strong>{bs(num(n.total))}</strong></td></tr>
                </tfoot>
              </table>
            </div>
            {n.cargas.length > 0 && (
              <p className="ayuda">Cargado: {n.cargas.filter((c) => !c.devuelta).map((c) => `${num(c.sacos).toLocaleString('es-BO')} ${unidadVenta(n.lineas.find((l) => l.id === c.linea_id)?.presentacion)} del lote ${c.lote}`).join(' · ') || 'devuelto al lote'}{pesoReal(n) !== null ? ` · peso real entregado: ${kg1(pesoReal(n)!)}` : ''}</p>
            )}
            {n.devoluciones.length > 0 && (
              <ul className="erp-lista-simple">
                {n.devoluciones.map((d) => (
                  <li key={d.id}>
                    <span>Devolución de {num(d.sacos).toLocaleString('es-BO')} {n.lineas.every((l) => l.presentacion === 'granel') ? 'kg' : 'sacos'} · {bs(num(d.monto))} · {d.motivo}</span>
                    <Chip tono={d.estado === 'aprobada' ? 'ok' : d.estado === 'rechazada' ? 'error' : 'espera'}>{d.estado === 'propuesta' ? 'Por aprobar' : d.estado === 'aprobada' ? 'Aprobada' : 'Rechazada'}</Chip>
                  </li>
                ))}
              </ul>
            )}
            {n.estado === 'salio' && (yo.vende || yo.cobra) && n.cargas.some((c) => !c.devuelta) && (
              <details className="vl-devolucion">
                <summary>Registrar devolución</summary>
                <form action={registrarDevolucion} className="erp-rejilla">
                  <input type="hidden" name="id" value={n.id} /><input type="hidden" name="volver" value={vuelta} />
                  {n.cargas.filter((c) => !c.devuelta).map((c) => (
                    <label key={c.id} className="erp-campo">
                      Lote {c.lote} · salieron {num(c.sacos).toLocaleString('es-BO')} {unidadVenta(n.lineas.find((l) => l.id === c.linea_id)?.presentacion)}
                      <input type="hidden" name="carga" value={c.id} />
                      <input name={`dev_${c.id}`} inputMode="numeric" placeholder="Cuánto vuelve" />
                    </label>
                  ))}
                  <label className="erp-campo ancho">Motivo<input name="motivo" required minLength={3} maxLength={300} /></label>
                  <div className="erp-campo"><span>&nbsp;</span><BotonEnviar texto="Registrar devolución" /></div>
                </form>
                <p className="ayuda">La aprueba gerencia: entonces la mercadería vuelve al lote y se emite la nota de crédito por el monto.</p>
              </details>
            )}
          </section>
        </div>
      </>
    );
  }

  // Lista -------------------------------------------------------------------------------------------------------
  const unidad = plantaElegida && plantas.some((p) => p.unidad_id === plantaElegida) ? plantaElegida : null;
  // Rediseño de Yacuiba (23-dic-2026): abre en su planta, con las notas de cualquier fecha para filtrar en pantalla.
  const { data: empresa } = await supabase.from('empresa').select('ciudad').maybeSingle();
  if (conLateralVerde((empresa as { ciudad: string | null } | null)?.ciudad)) {
    // Todas las notas, por páginas: el importe, los sacos y los pendientes se suman en pantalla sobre esta lista.
    const { data, error: eLista } = await completas((d, h) => supabase.rpc('vl_notas_lista', { p_unidad: null, p_desde: null, p_hasta: null, p_estado: null })
      .order('fecha', { ascending: false }).order('codigo', { ascending: false }).range(d, h));
    const propia = plantaElegida === 'todas' ? '' : unidad ?? plantas.find((p) => conLateralVerde(p.planta))?.unidad_id ?? '';
    return (
      <>
        <AvisoLectura />
        <Resultado ok={ok} error={error} />
        <ListadoNotas notas={(data ?? []) as NotaDeLista[]} plantas={plantas.map((p) => ({ unidad_id: p.unidad_id, planta: p.planta }))} yo={yo} hoy={hoyLaPaz()}
          inicial={{ unidad: propia, periodo: ver && Object.hasOwn(PERIODOS_NOTA, ver) ? ver : 'abiertas', estado: estado && esFiltroEstado(estado) ? estado : '' }}
          error={eLista ? mensajeLectura('las notas de venta', eLista) : null} />
      </>
    );
  }
  const desde = new Date(Date.now() - 60 * 86400000).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const { data: nData } = await completas((d, h) => supabase.rpc('vl_notas_lista', { p_unidad: unidad, p_desde: ver === 'todas' ? desde : null, p_hasta: null, p_estado: null })
    .order('fecha', { ascending: false }).order('codigo', { ascending: false }).range(d, h));
  const todas = (nData ?? []) as NotaFila[];
  const notas = ver === 'todas' ? todas : todas.filter((n) => ABIERTAS.includes(n.estado));
  const porAprobar = todas.filter((n) => n.estado === 'por_aprobar').length;
  const porCobrar = todas.filter((n) => n.estado === 'por_cobrar').length;
  const enlace = (q: Record<string, string | null>) => {
    const s = new URLSearchParams(Object.entries({ planta: unidad, ver: ver === 'todas' ? 'todas' : null, ...q }).filter(([, v]) => v) as [string, string][]).toString();
    return s ? `${RUTA}?${s}` : RUTA;
  };

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Ventas locales"
        ayuda="Notas de venta de Yacuiba y Monteagudo en Bs por saco, sin IVA: al contado se cobran antes de cargar; a crédito, dentro del límite.">
        {yo.cobra && <Link className="boton secundario" href={`${RUTA}/caja${unidad ? `?planta=${unidad}` : ''}`}>Caja del día{porCobrar ? ` (${porCobrar})` : ''}</Link>}
        {yo.carga && <Link className="boton secundario" href={`${RUTA}/carga${unidad ? `?planta=${unidad}` : ''}`}>Carga de almacén</Link>}
        {yo.porteria && <Link className="boton secundario" href="/porteria#pt-vl">Portería</Link>}
        {(!yo.cobra || yo.fija_precios || yo.configura) && <Link className="boton secundario" href={`${RUTA}/precios`}>Precios y plantas</Link>}
        {yo.vende && <Link className="boton" href={`${RUTA}?nuevo=nota${unidad ? `&planta=${unidad}` : ''}`}>Nueva nota</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>El vendedor registra la nota con el precio de lista de la planta; puede descontar hasta {yo.descuento_max.toLocaleString('es-BO')} %. Un descuento mayor, o un crédito fuera del límite del cliente, lo aprueba gerencia.</p>
        <p>Al contado, la contadora cobra (efectivo, QR o transferencia) antes de cargar. A crédito (15 o 30 días), la nota queda como cuenta por cobrar del ERP.</p>
        <p>Cada planta lleva su numeración (NV-YAC, NV-MON). La nota no suma IVA: la factura, si el cliente la pide, se emite en el otro sistema y se anota su número.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <div className="erp-filtros">
        <div className="segmento-estado">
          <Link href={enlace({ ver: null })} aria-current={ver !== 'todas' ? 'page' : undefined}>
            Abiertas{porAprobar ? ` · ${porAprobar} por aprobar` : ''}{porCobrar ? ` · ${porCobrar} por cobrar` : ''}
          </Link>
          <Link href={enlace({ ver: 'todas' })} aria-current={ver === 'todas' ? 'page' : undefined}>Últimos 60 días</Link>
        </div>
        {plantas.length > 1 && (
          <div className="segmento-estado">
            <Link href={enlace({ planta: null })} aria-current={!unidad ? 'page' : undefined}>Todas las plantas</Link>
            {plantas.map((p) => (
              <Link key={p.unidad_id} href={enlace({ planta: p.unidad_id })} aria-current={unidad === p.unidad_id ? 'page' : undefined}>{p.planta}</Link>
            ))}
          </div>
        )}
      </div>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {notas.length === 0 ? <p className="erp-vacio">{ver === 'todas' ? 'No hay notas en los últimos 60 días.' : 'No hay notas abiertas.'}</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Nota</th><th>Cliente</th><th>Entrega y pago</th><th className="num">Sacos</th><th className="num">Total</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {notas.map((n) => (
                  <tr key={n.id}>
                    <td><Link href={`${RUTA}?id=${n.id}`}><strong>{n.codigo}</strong></Link><span className="erp-secundario">{n.planta} · {fechaCorta(n.fecha)}</span></td>
                    <td>{n.cliente}<span className="erp-secundario">{n.documento ?? 'Sin NIT o CI'}{n.ocasional ? ' · ocasional' : ''}</span></td>
                    <td>{MODALIDADES[n.modalidad] ?? n.modalidad}<span className="erp-secundario">{condicionPago(n)}{numeroFactura(n.factura_numero) ? ` · factura ${numeroFactura(n.factura_numero)}` : ''}</span></td>
                    <td className="num">{sacosNota(num(n.sacos))}</td>
                    <td className="num"><strong>{bs(num(n.total))}</strong>{num(n.descuento_max_pct) > 0 ? <span className="erp-secundario">desc. hasta {num(n.descuento_max_pct).toLocaleString('es-BO')} %</span> : null}</td>
                    <td><Chip tono={tonoNota(n.estado)}>{ESTADOS_NOTA[n.estado] ?? n.estado}</Chip>{n.vendedor ? <span className="erp-secundario">{n.vendedor}</span> : null}</td>
                    <td>
                      <div className="erp-acciones-fila">
                        <Link className="boton boton-chico secundario" href={`${RUTA}?id=${n.id}`}>Ver</Link>
                        {!['anulada', 'rechazada'].includes(n.estado) && (
                          <Menu><Link href={`${RUTA}/${n.id}/imprimir`}>Imprimir nota</Link></Menu>
                        )}
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
              <tfoot>
                <tr>
                  <td colSpan={3}>{notas.length} {notas.length === 1 ? 'nota' : 'notas'}</td>
                  <td className="num">{notas.filter((n) => !['anulada', 'rechazada'].includes(n.estado)).reduce((s, n) => s + num(n.sacos), 0).toLocaleString('es-BO')}</td>
                  <td className="num">{bs(notas.filter((n) => !['anulada', 'rechazada'].includes(n.estado)).reduce((s, n) => s + num(n.total), 0))}</td>
                  <td colSpan={2}></td>
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>
    </>
  );
}

/** Kilos que salieron de los lotes: lo pesado, con el último saco real. null si no hay carga o la base no lo dice. */
const pesoReal = (n: Detalle) => { const c = n.cargas.filter((x) => !x.devuelta); return c.length && c.every((x) => x.kg != null) ? c.reduce((s, x) => s + num(x.kg!), 0) : null; };
const hora = (iso: string | null) => (iso ? fechaHoraBo(iso) : null);

/** Avance de la nota: los pasos del registro, quién hace cada uno y el botón del paso que sigue (si le toca a usted). */
function PasosNota({ n, yo, bloqueada }: { n: Detalle; yo: YoVl; bloqueada: boolean }) {
  const pasos = pasosNota(n);
  const actual = pasos.find((p) => p.estado === 'actual');
  const enlace = !actual || bloqueada ? null
    : actual.clave === 'cobrada' && yo.cobra ? { href: `${RUTA}/caja?planta=${n.unidad_id}`, texto: 'Cobrar en la caja del día' }
    : actual.clave === 'cargada' && yo.carga ? { href: `${RUTA}/carga?planta=${n.unidad_id}`, texto: 'Registrar la carga' }
    : actual.clave === 'salio' && yo.porteria ? { href: '/porteria#pt-vl', texto: 'Dar salida en portería' }
    : null;
  const quePasa: Record<string, string> = {
    aprobada: 'Gerencia aprueba o rechaza la nota en Pendientes (descuento mayor al permitido o crédito fuera del límite).',
    cobrada: `La contadora cobra la nota en la caja de ventas locales de ${n.planta}. Hasta entonces almacén no la carga.`,
    cargada: 'Almacén elige el lote, cuenta los sacos y registra la carga. Los sacos se descuentan del lote.',
    salio: 'Portería escribe la placa y el conductor (o quien retira) y marca la salida.',
  };
  return (
    <section className="erp-tarjeta vl-pasos" aria-labelledby="vl-pasos-titulo">
      <div className="erp-tarjeta-cabeza"><h2 id="vl-pasos-titulo">Pasos del registro</h2></div>
      <ol className="barra-etapas" aria-label="Pasos de la nota">
        {pasos.map((p, i) => (
          <li key={p.clave} className={p.estado} aria-current={p.estado === 'actual' ? 'step' : undefined}>
            <span className="marca" aria-hidden="true">{p.estado === 'hecha' ? '✓' : i + 1}</span>
            <span className="nombre">{p.nombre}</span>
            <span className="hora">{p.estado === 'hecha' ? (p.clave === 'cobrada' && n.forma_pago === 'credito' ? 'A crédito' : hora(p.hora) ?? 'Hecho') : p.quien}</span>
            <span className="visualmente-oculto">{p.estado === 'hecha' ? ' (hecho)' : p.estado === 'actual' ? ' (paso actual)' : ' (pendiente)'}</span>
          </li>
        ))}
      </ol>
      {actual && actual.clave !== 'registrada' && !bloqueada && (
        <div className="vl-paso-actual">
          <p><strong>Ahora: {actual.quien}.</strong> {quePasa[actual.clave]}</p>
          {enlace && <Link className="boton" href={enlace.href}>{enlace.texto}</Link>}
        </div>
      )}
      {!actual && n.estado === 'salio' && <p className="ayuda">Registro completo: la mercadería salió de planta.</p>}
    </section>
  );
}
