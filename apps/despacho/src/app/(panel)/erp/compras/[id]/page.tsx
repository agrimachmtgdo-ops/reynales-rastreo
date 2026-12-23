import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, FORMAS_PAGO, leerYo, num } from '@/lib/erp';
import { FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { Chip, tonoEstado } from '../../Controles';
import Confirmar from '../../Confirmar';
import { cerrarSaldoCompra, clasificarCompra } from '../../acciones';
import type { OpcionesCompra } from '@/lib/controlDocumental';
import CamposClasificacion from '../CamposClasificacion';
import BotonEnviar from '../../Envio';
import Imprimir from '../../Imprimir';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

type Linea = { id: string; descripcion: string; cantidad: number; unidad: string | null; precio: number; llegado?: number; falta?: number };
type Recepcion = {
  id: string; numero: number; recibido_en: string; factura_numero: string | null; nota: string | null; con_foto: boolean;
  recibido_por: string | null; que_llego: string | null;
};
const fechaHora = (iso: string) => new Date(iso).toLocaleString('es-BO', {
  timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false,
});

/** Orden de compra o compra, lista para imprimir. */
export default async function PaginaCompra({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { id } = await params;
  const { ok, error } = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Compra" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Compra" /></>;
  const [{ data }, empresa, opc] = await Promise.all([supabase.rpc('erp_compra_detalle', { p_id: id }), empresaPublica(), supabase.rpc('erp_compra_opciones')]);
  const opciones = opc.data as OpcionesCompra | null;
  if (!data) notFound();
  const { compra: c, lineas, recepciones = [] } = data as {
    compra: Record<string, string | number | boolean | null>; lineas: Linea[]; recepciones?: Recepcion[];
  };
  const codigo = `${c.con_oc ? 'OC' : 'C'}-${String(c.numero)}`;
  const conRecepcion = ['parcial', 'recibida'].includes(String(c.estado)) || recepciones.length > 0;
  const moneda = c.moneda as 'BOB' | 'USD';
  const categoria = opciones?.categorias.find((x) => x.codigo === c.categoria)?.nombre;
  const equipo = opciones?.equipos.find((x) => x.id === c.equipo_id)?.nombre;

  return (
    <>
    <AvisoLectura />
    <div className="erp-documento" style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
      <div className="erp-form-barra erp-no-imprimir">
        <Link href="/erp/compras" className="erp-volver" aria-label="Volver a Compras">←</Link>
        <Link href="/erp/compras">Compras</Link>
        <span aria-hidden="true">›</span>
        <strong>{c.con_oc ? 'OC' : 'C'}-{String(c.numero)}</strong>
        <span style={{ marginLeft: 'auto' }}><Imprimir /></span>
      </div>
      <Resultado ok={ok} error={error} />
      {c.estado === 'parcial' ? (
        <section className="erp-tarjeta erp-no-imprimir" style={{ display: 'flex', alignItems: 'center', gap: 12, flexWrap: 'wrap' }}>
          <p className="erp-aviso" style={{ flex: '1 1 320px' }}>Llegó incompleta: faltan {String(c.faltante ?? '—')}. Deuda por lo que llegó: {monto(num(c.recibido), moneda)}.</p>
          {yo.registra && (
            <form action={cerrarSaldoCompra}>
              <input type="hidden" name="id" value={id} /><input type="hidden" name="volver" value={`/erp/compras/${id}`} />
              <Confirmar texto="Cerrar saldo pendiente" titulo={`Cerrar el saldo pendiente de ${codigo}`} motivo confirmar="Cerrar saldo"
                detalle={`Lo que falta ya no se espera. La compra queda Recibida y se debe solo lo que llegó (${monto(num(c.recibido), moneda)}).`} />
            </form>
          )}
        </section>
      ) : null}
      {opciones && !['rechazada', 'anulada'].includes(String(c.estado)) ? (
        <details className="erp-tarjeta erp-detalle erp-no-imprimir"><summary>{categoria ? `Categoría: ${categoria}` : 'Clasificar la compra'}</summary>
          <form action={clasificarCompra} className="erp-formulario" style={{ marginTop: 12 }}>
            <input type="hidden" name="id" value={id} /><input type="hidden" name="volver" value={`/erp/compras/${id}`} />
            <CamposClasificacion opciones={opciones} valor={c} />
            <p className="ayuda">No cambia el proveedor, la moneda ni el importe.</p>
            <div><BotonEnviar texto="Guardar clasificación" className="boton" /></div>
          </form>
        </details>
      ) : null}
      <section className="tarjeta erp-tarjeta">
        <p className="teso-antetitulo">{empresa.razon_social || empresa.nombre_corto}</p>
        <h1>{c.con_oc ? 'Orden de compra' : 'Compra'} N° {String(c.numero)}</h1>
        <p>Fecha {fechaCorta(String(c.fecha))} · {c.tipo === 'servicio' ? 'Servicio' : 'Bien que entra a planta'} · Estado:{' '}
          <Chip tono={tonoEstado(String(c.estado))}>{ESTADOS[String(c.estado)] ?? String(c.estado)}</Chip>
          {c.saldo_cerrado ? <> · Saldo cerrado por {String(c.saldo_cerrado)}{c.motivo ? `: ${String(c.motivo)}` : ''}</> : null}</p>
        <div className="rejilla">
          <p><strong>Proveedor</strong><br />{String(c.proveedor)}<br />NIT o CI {String(c.documento ?? '—')}
            {c.telefono ? <><br />{String(c.telefono)}</> : null}{c.direccion ? <><br />{String(c.direccion)}{c.ciudad ? `, ${String(c.ciudad)}` : ''}</> : null}</p>
          <p><strong>Condiciones</strong><br />{FORMAS_PAGO[String(c.forma_pago)] ?? String(c.forma_pago)}{c.plazo_dias ? ` a ${String(c.plazo_dias)} días` : ''}
            <br />{c.con_factura ? `Con factura${c.factura_numero ? ` N° ${String(c.factura_numero)}` : ''}` : 'Sin factura'}
            {categoria ? <><br />Categoría: {categoria}</> : null}{equipo ? <><br />Equipo: {equipo}</> : null}{c.urgente ? <><br />Urgente: {String(c.urgente_motivo)}</> : null}
            {c.area ? <><br />Área: {String(c.area)}</> : null}{c.solicitante ? <><br />Solicitante: {String(c.solicitante)}</> : null}</p>
        </div>
        <table className="erp-tabla">
          <thead><tr><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th>{conRecepcion ? <th className="num">Llegó</th> : null}<th className="num">Precio unitario</th><th className="num">Importe</th></tr></thead>
          <tbody>
            {lineas.map((l) => (
              <tr key={l.id}>
                <td>{l.descripcion}</td><td className="num">{num(l.cantidad).toLocaleString('es-BO')}</td><td>{l.unidad ?? ''}</td>
                {conRecepcion ? <td className="num">{num(l.llegado).toLocaleString('es-BO')}</td> : null}
                <td className="num">{monto(num(l.precio), moneda)}</td><td className="num">{monto(Math.round(num(l.cantidad) * num(l.precio) * 100) / 100, moneda)}</td>
              </tr>
            ))}
            <tr><td colSpan={conRecepcion ? 5 : 4}><strong>Total</strong></td><td className="num"><strong>{monto(num(c.total), moneda)}</strong></td></tr>
          </tbody>
        </table>
        {c.nota ? <p>Nota: {String(c.nota)}</p> : null}
        {recepciones.length > 0 ? (
          <>
            <h2 style={{ fontSize: 14, margin: '8px 0 0' }}>Recepciones</h2>
            <table className="erp-tabla">
              <thead><tr><th>Nº</th><th>Fecha</th><th>Qué llegó</th><th>Factura o boleta</th><th>Recibió</th><th className="erp-no-imprimir">Foto</th></tr></thead>
              <tbody>
                {recepciones.map((r) => (
                  <tr key={r.id}>
                    <td>{r.numero}</td><td>{fechaHora(r.recibido_en)}</td>
                    <td>{r.que_llego ?? '—'}{r.nota ? <span className="erp-secundario">{r.nota}</span> : null}</td>
                    <td>{r.factura_numero ?? '—'}</td><td>{r.recibido_por ?? '—'}</td>
                    <td className="erp-no-imprimir">{r.con_foto ? <a href={`/produccion/recepciones/archivo/${r.id}`} target="_blank" rel="noreferrer">Ver</a> : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </>
        ) : null}
        <div className="rejilla erp-firmas">
          <p>Registró<br /><strong>{String(c.registrado ?? '—')}</strong></p>
          <p>Aprobó<br /><strong>{String(c.aprobado ?? 'Pendiente')}</strong></p>
        </div>
      </section>
    </div>
    </>
  );
}
