import Link from 'next/link';
import { notFound } from 'next/navigation';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { fechaHoraBo } from '@/lib/fechas';
import { ESTADOS_COBRO, ESTADOS_VENTA, FORMAS_PAGO_VENTA, leerYoVentas, MEDIOS, num } from '@/lib/erp';
import { avisos, pendientes, toneladas, type CicloPedido } from '@/lib/ciclo';
import { volverSeguro } from '@/lib/carteras';
import { Encabezado, FaltaMigracion, SinAcceso } from '../../../Pestanas';
import { Chip, tonoEstado } from '../../../Controles';
import Imprimir from '../../../Imprimir';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/ventas/ciclo';

/** F3 · Un pedido de punta a punta: envíos y camiones, entrega, facturas y cobros, con lo que falta en cada paso. */
export default async function PaginaCicloPedido({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ volver?: string }> }) {
  const { id } = await params;
  const { volver } = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: yoCrudo }, { data, error }] = await Promise.all([supabase.rpc('erp_yo_ventas'), supabase.rpc('erp_ciclo_pedido', { p_id: id })]);
  const yo = leerYoVentas(yoCrudo);
  if (error?.code === 'PGRST202') return <><AvisoLectura /><FaltaMigracion error={error} titulo="Pedido" /></>;
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo="Pedido" /></>;
  if (error?.message === 'Ese pedido no existe.') notFound();
  if (error) return <><AvisoLectura /><Encabezado titulo="Pedido" /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
  const c = data as CicloPedido;
  const p = pendientes(c);
  const m = c.moneda;
  const cifra = (v: number | null) => (v === null || !m ? '—' : monto(num(v), m));
  const a = avisos(c, monto);
  // El recorrido de cada documento lo abre administración; Comercial ve su número.
  const doc = (tipo: string, clave: string, texto: string) => (yo.factura ? <Link href={`/erp/documento?tipo=${tipo}&id=${clave}`}><strong>{texto}</strong></Link> : <strong>{texto}</strong>);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={`Pedido ${c.codigo}`} ayuda={<><Link href={volverSeguro(volver ?? null, RUTA)}>Pedidos hasta el cobro</Link> · {c.tercero_id ? <Link href={`/erp/terceros/${c.tercero_id}`}>{c.cliente}</Link> : c.cliente} · {c.producto} · hasta el {fechaCorta(c.entrega_hasta)}{c.cerrado ? ' · cerrado' : ''}</>}>
        {!c.venta_id && yo.vende && c.tercero_id ? <Link className="boton erp-boton-link" href={`/erp/ventas?nuevo=venta&pedido=${c.id}`}>Registrar la venta</Link> : null}
        {c.venta_estado === 'aprobada' && yo.factura && p.porFacturar > 0 ? <Link className="boton erp-boton-link" href={`/erp/ventas?nuevo=factura&venta=${c.venta_id}`}>Facturar camiones</Link> : null}
        <Link className="boton secundario erp-boton-link" href={`/pedidos/${c.id}`}>Abrir el pedido</Link>
        <Imprimir />
      </Encabezado>
      {a.length > 0 && <section className="erp-tarjeta"><ul className="erp-lista-simple" aria-label="Por resolver">{a.map((x, i) => <li key={i}><span>{x.texto}</span><Chip tono={x.grave ? 'error' : 'espera'}>{x.grave ? 'Por resolver' : 'Revisar'}</Chip></li>)}</ul></section>}

      <section className="erp-cifras" aria-label="Cantidades">
        <div className="erp-cifra"><span>Pedido</span><strong>{toneladas(num(c.pedido_kg))}</strong><small>Programado {toneladas(num(c.programado_kg))}</small></div>
        <div className="erp-cifra"><span>Despachado</span><strong>{toneladas(num(c.despachado_kg))}</strong><small>{num(c.estimado_kg) > 0 ? `${toneladas(num(c.estimado_kg))} sin báscula` : `Faltan ${toneladas(p.porDespachar)}`}</small></div>
        <div className="erp-cifra"><span>En tránsito</span><strong>{toneladas(p.enTransito)}</strong></div>
        <div className="erp-cifra"><span>Aceptado por el cliente</span><strong>{toneladas(num(c.aceptado_kg))}</strong><small>Faltan {toneladas(p.porAceptar)}</small></div>
        <div className="erp-cifra"><span>Facturado</span><strong>{toneladas(num(c.facturado_kg))}</strong><small>{p.porFacturar > 0 ? `${toneladas(p.porFacturar)} despachadas sin factura` : 'Nada despachado sin factura'}</small></div>
      </section>
      <section className="erp-cifras" aria-label="Importes">
        <div className="erp-cifra"><span>Compromiso, no es deuda</span><strong>{cifra(c.compromiso)}</strong><small>{c.compromiso === null ? 'Sin venta registrada' : `Sin facturar ${cifra(p.compromisoSinFacturar)}`}</small></div>
        <div className="erp-cifra"><span>Facturado</span><strong>{cifra(c.facturado)}</strong><small>{num(c.acreditado) > 0 ? `Notas de crédito ${cifra(c.acreditado)}` : 'Reconocido como deuda'}</small></div>
        <div className="erp-cifra"><span>Cobrado y aplicado</span><strong>{cifra(c.cobrado)}</strong>{num(c.cheques) > 0 ? <small>Cheques en cartera {cifra(c.cheques)}</small> : null}</div>
        <div className={`erp-cifra${num(c.vencido) > 0 ? ' alerta' : ''}`}><span>Deuda del cliente</span><strong>{cifra(c.saldo)}</strong><small>{num(c.vencido) > 0 ? `Vencido ${cifra(c.vencido)}` : 'Sin mora'}</small></div>
        <div className="erp-cifra"><span>Anticipo sin aplicar</span><strong>{cifra(c.anticipo)}</strong><small>A favor del cliente</small></div>
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla erp-tarjeta-texto">
        <div className="erp-tarjeta-cabeza"><h2>Venta y crédito</h2>{c.venta_estado ? <Chip tono={tonoEstado(c.venta_estado)}>{ESTADOS_VENTA[c.venta_estado] ?? c.venta_estado}</Chip> : <Chip tono="espera">Sin venta</Chip>}</div>
        {!c.venta_id ? <p className="ayuda">{c.tercero_id ? 'El pedido todavía no tiene su venta: sin ella no hay precio, factura ni deuda.' : 'El cliente no está unido a su ficha de tercero: únalo en Catálogos, Clientes, antes de registrar la venta.'}</p> : (
          <p>V-{c.venta_numero} · {c.venta_tipo === 'exportacion' ? 'Exportación' : 'Nacional'} · {cifra(c.precio_t)}/t · {FORMAS_PAGO_VENTA[c.forma_pago ?? ''] ?? c.forma_pago}{num(c.plazo_dias) > 0 ? ` · ${c.plazo_dias} días desde la ${c.plazo_desde === 'entrega' ? 'entrega' : 'factura'}` : ''}
            {c.credito ? ` · Límite de crédito ${cifra(c.credito.limite)}, debe ${cifra(c.credito.deuda)}${num(c.credito.vencida) > 0 ? ` (vencido ${cifra(c.credito.vencida)})` : ''}` : ' · Sin límite de crédito fijado'}</p>
        )}
        {c.vinculos.map((v) => <p className="ayuda" key={v.en}>{fechaHoraBo(v.en)} · {v.quien ?? 'Usuario'} vinculó la venta al pedido {v.despues}{v.antes ? ` (antes ${v.antes})` : ''}{v.motivo ? `: ${v.motivo}` : ''}</p>)}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Envíos y camiones</h2></div>
        {c.envios.length === 0 ? <p className="erp-vacio">Todavía no hay envíos confirmados.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Envío</th><th>Camión</th><th>Situación</th><th>Salida</th><th className="num">Peso</th><th className="num">Recibido</th><th>Factura</th></tr></thead>
            {c.envios.map((e) => (
              <tbody key={e.envio_id}>
                <tr><td><strong>Envío {e.numero}</strong><span className="erp-secundario">{toneladas(num(e.programado_kg))}{e.entrega ? ` · entrega ${fechaCorta(e.entrega)}` : ''}</span></td>
                  <td colSpan={3}>{e.camiones.length === 0 ? 'Sin camiones asignados' : e.tramos > 1 ? 'Con transbordo: se cuenta una sola vez' : null}</td>
                  <td className="num"><strong>{toneladas(num(e.despachado_kg))}</strong></td><td className="num"><strong>{toneladas(num(e.aceptado_kg))}</strong></td><td /></tr>
                {e.camiones.map((k) => (
                  <tr key={k.id}>
                    <td>{e.tramos > 1 ? `Tramo ${k.tramo}` : null}</td>
                    <td><Link href={`/misiones/${k.mision_id}`}>{k.placa ?? 'Sin placa'}</Link><span className="erp-secundario">{k.mision}</span></td>
                    <td>{ETIQUETA_ETAPA[k.etapa as Etapa] ?? k.etapa}</td><td>{k.fecha ? fechaCorta(k.fecha) : '—'}</td>
                    <td className="num">{k.kg === null ? '—' : `${num(k.kg).toLocaleString('es-BO')} kg`}{k.kg !== null && !k.pesado && k.tramo === 1 ? <span className="erp-secundario">Previsto, sin báscula</span> : null}</td>
                    <td className="num">{k.recibido_kg === null ? '—' : `${num(k.recibido_kg).toLocaleString('es-BO')} kg`}{k.recibido_por ? <span className="erp-secundario">{k.recibido_por}</span> : null}</td>
                    <td>{k.tramo > 1 ? '—' : k.factura ? doc('factura', k.factura_id!, k.factura) : k.etapa === 'programado' ? '—' : <Chip tono="espera">Por facturar</Chip>}</td>
                  </tr>
                ))}
              </tbody>
            ))}
          </table></div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Facturas</h2></div>
        {c.facturas.length === 0 ? <p className="erp-vacio">Todavía no hay facturas: el cliente no debe nada por este pedido.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Factura</th><th>Fecha</th><th>Vence</th><th className="num">Camiones</th><th className="num">Kilos</th><th className="num">Total</th><th className="num">Saldo</th></tr></thead>
            <tbody>{c.facturas.map((f) => (
              <tr key={f.id}><td>{doc('factura', f.id, f.numero)}{num(f.parte) < 1 ? <span className="erp-secundario">{Math.round(num(f.parte) * 100)} % es de este pedido</span> : null}</td>
                <td>{fechaCorta(f.fecha)}</td><td>{f.vence ? fechaCorta(f.vence) : 'Al entregar'}</td><td className="num">{f.camiones}</td><td className="num">{num(f.kg).toLocaleString('es-BO')}</td><td className="num">{monto(num(f.total), f.moneda)}</td><td className="num">{monto(num(f.saldo), f.moneda)}</td></tr>
            ))}</tbody>
          </table></div>
        )}
        {c.notas_credito.map((x) => <p className="ayuda" key={x.id}>Nota de crédito NC-{x.numero} del {fechaCorta(x.fecha)}: {monto(num(x.monto), x.moneda)} · {x.motivo} · {x.estado === 'aprobada' ? 'aprobada' : 'por aprobar, todavía no baja la deuda'}</p>)}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Anticipos y cobros</h2></div>
        {c.cobros.length === 0 ? <p className="erp-vacio">Todavía no hay cobros de este pedido.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Documento</th><th>Fecha</th><th>Medio</th><th className="num">Importe</th><th>Aplicado a</th><th className="num">Sin aplicar</th><th>Estado</th></tr></thead>
            <tbody>{c.cobros.map((k) => (
              <tr key={k.id}><td>{doc('cobro', k.id, `C-${k.numero}`)}<span className="erp-secundario">{k.tipo === 'anticipo' ? 'Anticipo' : 'Cobro'}</span></td>
                <td>{fechaCorta(k.fecha)}</td><td>{MEDIOS[k.medio] ?? k.medio}</td><td className="num">{monto(num(k.importe), k.moneda)}</td>
                <td>{k.aplicaciones.length === 0 ? '—' : k.aplicaciones.map((x) => `${x.factura}: ${monto(num(x.monto), k.moneda)}`).join(' · ')}</td><td className="num">{num(k.disponible) > 0 ? monto(num(k.disponible), k.moneda) : '—'}</td>
                <td><Chip tono={tonoEstado(k.estado)}>{ESTADOS_COBRO[k.estado] ?? k.estado}</Chip></td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
