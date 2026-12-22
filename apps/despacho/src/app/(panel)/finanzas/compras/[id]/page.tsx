import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { fechaCorta, monto, type Moneda } from '@/lib/tesoreria';
import { CATEGORIAS, ESTADO_OC, UNIDADES, cantidad, type Categoria, type EstadoOc, type Unidad } from '@/lib/compras';
import PestanasFinanzas from '../../Pestanas';
import { anularOrden, anularRecepcion, cerrarOrden, facturar, firmarOrden, recibir } from '../acciones';

export const dynamic = 'force-dynamic';

interface Orden {
  id: string; numero: string; tercero_id: string; categoria: Categoria; fecha: string; entrega_esperada: string | null;
  moneda: Moneda; plazo_dias: number; descripcion: string | null; total: number; equivalente_bs: number;
  firmas_requeridas: number; requiere_propietario: boolean; estado: EstadoOc; motivo_anulacion: string | null;
  registrado_por: string | null; concepto_id: string; centro_id: string | null;
}
interface Linea { id: string; numero: number; descripcion: string; unidad: Unidad; cantidad: number; precio: number; monto: number }
interface Recepcion { id: string; linea_id: string; fecha: string; cantidad: number; nota: string | null; estado: string; motivo_anulacion: string | null }
interface Doc { id: string; numero: string; numero_proveedor: string | null; fecha: string; monto: number; estado: string; cotejo: string | null; cotejo_detalle: string | null }

const ESTADO_DOC: Record<string, string> = { por_aprobar: 'Por aprobar', observado: 'Observada', aprobado: 'Aprobada', anulado: 'Anulada' };

/** Finanzas › Compras › una orden de compra: firmar, recibir, facturar con cotejo, cerrar (F2). */
export default async function PaginaOrden({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; error?: string }>;
}) {
  const { id } = await params;
  const sp = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Compras</h1><p>Las compras las ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const { data: o, error: eo } = await supabase.from('ordenes_compra').select('*').eq('id', id).maybeSingle();
  if (eo) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Compras</h1><div className="mensaje-error">{mensajeLectura('esta información', eo)}</div></section></>;
  }
  if (!o) notFound();
  const orden = o as Orden;
  const [ter, con, cen, lin, fir, rec, docs, usr, yo] = await Promise.all([
    supabase.from('terceros').select('nombre').eq('id', orden.tercero_id).maybeSingle(),
    supabase.from('conceptos_financieros').select('codigo, nombre').eq('id', orden.concepto_id).maybeSingle(),
    orden.centro_id ? supabase.from('centros_costo').select('codigo, nombre').eq('id', orden.centro_id).maybeSingle() : Promise.resolve({ data: null }),
    supabase.from('oc_lineas').select('id, numero, descripcion, unidad, cantidad, precio, monto').eq('orden_id', id).order('numero'),
    supabase.from('oc_firmas').select('usuario_id, propietario, firmado_en').eq('orden_id', id).order('firmado_en'),
    supabase.from('oc_recepciones').select('id, linea_id, fecha, cantidad, nota, estado, motivo_anulacion').eq('orden_id', id).order('fecha').order('registrado_en'),
    supabase.from('cxp_documentos').select('id, numero, numero_proveedor, fecha, monto, estado, cotejo, cotejo_detalle').eq('orden_id', id).order('fecha'),
    supabase.from('usuarios').select('id, nombre'),
    supabase.auth.getUser(),
  ]);
  const lineas = ((lin.data ?? []) as Linea[]).map((l) => ({ ...l, cantidad: Number(l.cantidad), precio: Number(l.precio), monto: Number(l.monto) }));
  const recepciones = ((rec.data ?? []) as Recepcion[]).map((r) => ({ ...r, cantidad: Number(r.cantidad) }));
  const documentos = ((docs.data ?? []) as Doc[]).map((d) => ({ ...d, monto: Number(d.monto) }));
  const vivos = documentos.filter((d) => d.estado !== 'anulado').map((d) => d.id);
  const { data: fac } = vivos.length
    ? await supabase.from('oc_facturado').select('linea_id, cantidad').in('documento_id', vivos)
    : { data: [] as { linea_id: string; cantidad: number }[] };
  const nombres = new Map(((usr.data ?? []) as { id: string; nombre: string }[]).map((u) => [u.id, u.nombre]));
  const firmas = (fir.data ?? []) as { usuario_id: string; propietario: boolean; firmado_en: string }[];
  const miId = yo.data.user?.id ?? null;

  const recibido = new Map<string, number>();
  for (const r of recepciones) if (r.estado === 'vigente') recibido.set(r.linea_id, (recibido.get(r.linea_id) ?? 0) + r.cantidad);
  const facturado = new Map<string, number>();
  for (const f of (fac ?? []) as { linea_id: string; cantidad: number }[]) facturado.set(f.linea_id, (facturado.get(f.linea_id) ?? 0) + Number(f.cantidad));
  const porFacturar = lineas.map((l) => ({ ...l, pend: Math.max(0, Math.round(((recibido.get(l.id) ?? 0) - (facturado.get(l.id) ?? 0)) * 1000) / 1000) }));
  const montoPorFacturar = Math.round(porFacturar.reduce((a, l) => a + l.pend * l.precio, 0) * 100) / 100;

  const abierta = orden.estado === 'aprobada';
  const yaFirme = !!miId && firmas.some((f) => f.usuario_id === miId);
  const puedeFirmar = orden.estado === 'por_firmar' && permisos.configuraTesoreria && miId !== orden.registrado_por && !yaFirme;
  const hayRecepciones = recepciones.some((r) => r.estado === 'vigente');
  const hayFacturas = vivos.length > 0;
  const hoy = hoyLaPaz();
  const mon = orden.moneda;
  const nombreTercero = (ter.data as { nombre: string } | null)?.nombre ?? 'Proveedor';
  const c = con.data as { codigo: string; nombre: string } | null;
  const ce = cen.data as { codigo: string; nombre: string } | null;
  const lineaDe = new Map(lineas.map((l) => [l.id, l]));

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo"><Link href="/finanzas/compras">Finanzas · Compras</Link></p>
          <h1>{orden.numero} · {nombreTercero}</h1>
          <p className="ayuda">
            {CATEGORIAS[orden.categoria]} · {fechaCorta(orden.fecha)}{orden.entrega_esperada ? ` · entrega esperada ${fechaCorta(orden.entrega_esperada)}` : ''} · plazo de pago {orden.plazo_dias} días
            {c ? ` · ${c.codigo} ${c.nombre}` : ''}{ce ? ` · ${ce.codigo} ${ce.nombre}` : ''}
          </p>
          {orden.descripcion && <p className="ayuda">{orden.descripcion}</p>}
        </div>
        <div className="botones"><Link className="boton secundario" href={`/finanzas/terceros/${orden.tercero_id}`}>Estado de cuenta del proveedor</Link></div>
      </div>
      <PestanasFinanzas activa="compras" />
      {sp.ok && <p className="teso-aviso" role="status">{sp.ok}</p>}
      {sp.error && <p className="mensaje-error" role="alert">{sp.error}</p>}

      <section className="cxp-tarjetas" aria-label="Resumen">
        <div className="tarjeta cxp-cifra"><span className="ayuda">Estado</span><strong>{ESTADO_OC[orden.estado]}</strong>
          <span className="ayuda">{orden.firmas_requeridas === 0 ? 'Sin firma (monto bajo)' : `Firmas ${firmas.length} de ${orden.firmas_requeridas}${orden.requiere_propietario ? ', una del propietario' : ''}`}</span></div>
        <div className="tarjeta cxp-cifra"><span className="ayuda">Total de la orden</span><strong>{monto(orden.total, mon)}</strong>
          <span className="ayuda">{mon === 'USD' ? `≈ ${monto(Number(orden.equivalente_bs), 'BOB')}` : `${lineas.length} línea${lineas.length === 1 ? '' : 's'}`}</span></div>
        <div className="tarjeta cxp-cifra"><span className="ayuda">Recibido sin factura</span><strong className={montoPorFacturar > 0 ? 'cxp-cifra-oro' : undefined}>{monto(montoPorFacturar, mon)}</strong><span className="ayuda">a precio de la orden</span></div>
      </section>
      {orden.estado === 'anulada' && <p className="mensaje-error">Anulada: {orden.motivo_anulacion}</p>}

      {firmas.length > 0 && (
        <p className="ayuda">Firmada por {firmas.map((f) => `${nombres.get(f.usuario_id) ?? 'usuario'}${f.propietario ? ' (propietario)' : ''} el ${fechaCorta(f.firmado_en.slice(0, 10))}`).join('; ')}.</p>
      )}
      {orden.estado === 'por_firmar' && (
        puedeFirmar
          ? <form action={firmarOrden} className="teso-form-linea"><input type="hidden" name="id" value={orden.id} /><button className="boton">Firmar la orden</button>
              <span className="ayuda">{orden.requiere_propietario ? 'La última firma tiene que ser del propietario.' : 'Con su firma queda aprobada.'}</span></form>
          : <p className="ayuda">Espera la firma de {orden.requiere_propietario ? 'gerencia y del propietario' : 'gerencia'}. Quien registró la orden no la puede firmar.</p>
      )}

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza"><h2>Líneas</h2></div>
        <div className="tabla-desplazable">
          <table className="teso-tabla">
            <thead><tr><th>#</th><th>Descripción</th><th className="num">Pedido</th><th className="num">Recibido</th><th className="num">Facturado</th><th className="num">Precio</th><th className="num">Monto</th></tr></thead>
            <tbody>
              {lineas.map((l) => (
                <tr key={l.id}>
                  <td>{l.numero}</td><td>{l.descripcion}</td>
                  <td className="num">{cantidad(l.cantidad)} {UNIDADES[l.unidad]}</td>
                  <td className="num">{cantidad(recibido.get(l.id) ?? 0)}</td>
                  <td className="num">{cantidad(facturado.get(l.id) ?? 0)}</td>
                  <td className="num">{monto(l.precio, mon)}</td>
                  <td className="num">{monto(l.monto, mon)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {abierta && (
        <section className="tarjeta teso-panel">
          <h2>Registrar lo que llegó</h2>
          <p className="ayuda">Se admite hasta un 5 % más de lo pedido. Lo que llega queda como «recibido sin factura» hasta que se registre la factura.</p>
          <form action={recibir}>
            <input type="hidden" name="id" value={orden.id} />
            <div className="teso-form">
              <label>Fecha de llegada<input type="date" name="fecha" defaultValue={hoy} max={hoy} required /></label>
              <label>Nota (opcional)<input name="nota" maxLength={200} placeholder="Guía, placa, quién recibió" /></label>
              {lineas.map((l) => {
                const falta = Math.max(0, l.cantidad - (recibido.get(l.id) ?? 0));
                return <label key={l.id}>{l.numero}. {l.descripcion} ({UNIDADES[l.unidad]}, faltan {cantidad(falta)})
                  <input name={`cantidad_${l.id}`} inputMode="decimal" placeholder="0" /></label>;
              })}
            </div>
            <button className="boton">Guardar la recepción</button>
          </form>
        </section>
      )}

      {(abierta || orden.estado === 'cerrada') && montoPorFacturar > 0 && (
        <section className="tarjeta teso-panel">
          <h2>Registrar la factura del proveedor</h2>
          <p className="ayuda">Se coteja con la orden y con lo recibido. Si cuadra (precio hasta 2 % y monto hasta Bs 1 de diferencia), entra directo a lo que debemos y no se vuelve a firmar; si no cuadra, queda por aprobar en Por pagar.</p>
          <form action={facturar}>
            <input type="hidden" name="id" value={orden.id} />
            <div className="teso-form">
              <label>Número de factura<input name="numero_proveedor" maxLength={40} required /></label>
              <label>Fecha de la factura<input type="date" name="fecha" defaultValue={hoy} max={hoy} required /></label>
              <label>Monto total de la factura ({mon === 'USD' ? 'US$' : 'Bs'})<input name="monto" inputMode="decimal" defaultValue={montoPorFacturar.toFixed(2).replace('.', ',')} required /></label>
              <label>Retención
                <select name="retencion_tipo" defaultValue="ninguna"><option value="ninguna">Sin retención</option><option value="bienes">Bienes</option><option value="servicios">Servicios</option></select>
              </label>
            </div>
            <div className="tabla-desplazable">
              <table className="teso-tabla">
                <thead><tr><th>Línea</th><th className="num">Cantidad facturada</th><th className="num">Precio en la factura</th></tr></thead>
                <tbody>
                  {porFacturar.filter((l) => l.pend > 0).map((l) => (
                    <tr key={l.id}>
                      <td>{l.numero}. {l.descripcion} ({UNIDADES[l.unidad]})</td>
                      <td className="num"><input name={`cantidad_${l.id}`} inputMode="decimal" defaultValue={String(l.pend).replace('.', ',')} aria-label={`Cantidad facturada de la línea ${l.numero}`} /></td>
                      <td className="num"><input name={`precio_${l.id}`} inputMode="decimal" defaultValue={String(l.precio).replace('.', ',')} aria-label={`Precio de la línea ${l.numero}`} /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <button className="boton">Registrar la factura</button>
          </form>
        </section>
      )}

      {recepciones.length > 0 && (
        <section className="tarjeta teso-tabla-tarjeta">
          <div className="teso-tabla-cabeza"><h2>Recepciones</h2></div>
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Fecha</th><th>Línea</th><th className="num">Cantidad</th><th>Nota</th><th /></tr></thead>
              <tbody>
                {recepciones.map((r) => (
                  <tr key={r.id}>
                    <td>{fechaCorta(r.fecha)}</td>
                    <td>{lineaDe.get(r.linea_id)?.descripcion ?? ''}</td>
                    <td className="num">{cantidad(r.cantidad)}</td>
                    <td>{r.estado === 'anulada' ? `Anulada: ${r.motivo_anulacion ?? ''}` : r.nota ?? ''}</td>
                    <td>{r.estado === 'vigente' && orden.estado !== 'anulada' && (facturado.get(r.linea_id) ?? 0) === 0 && (
                      <form action={anularRecepcion} className="teso-form-linea">
                        <input type="hidden" name="id" value={orden.id} /><input type="hidden" name="recepcion" value={r.id} />
                        <input name="motivo" required minLength={3} placeholder="Motivo" aria-label="Motivo para anular la recepción" />
                        <button className="boton secundario">Anular</button>
                      </form>
                    )}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      {documentos.length > 0 && (
        <section className="tarjeta teso-tabla-tarjeta">
          <div className="teso-tabla-cabeza"><h2>Facturas del proveedor</h2></div>
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Factura</th><th>Fecha</th><th className="num">Monto</th><th>Estado</th><th>Cotejo</th></tr></thead>
              <tbody>
                {documentos.map((d) => (
                  <tr key={d.id}>
                    <td>{d.numero_proveedor ?? d.numero}</td><td>{fechaCorta(d.fecha)}</td>
                    <td className="num">{monto(d.monto, mon)}</td>
                    <td>{ESTADO_DOC[d.estado] ?? d.estado}</td>
                    <td>{d.cotejo === 'cuadra' ? 'Cuadra' : d.cotejo === 'no_cuadra' ? d.cotejo_detalle ?? 'No cuadra' : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {documentos.some((d) => d.estado === 'por_aprobar' || d.estado === 'observado') && <p className="ayuda"><Link href="/tesoreria/pagar">Las que no cuadran se aprueban en Por pagar.</Link></p>}
        </section>
      )}

      {(abierta || orden.estado === 'por_firmar') && (
        <section className="tarjeta teso-panel">
          <h2>Cerrar o anular</h2>
          {abierta && hayRecepciones && (
            <form action={cerrarOrden} className="teso-form-linea"><input type="hidden" name="id" value={orden.id} />
              <button className="boton secundario">Cerrar la orden</button><span className="ayuda">Lo que falta recibir ya no se espera.</span></form>
          )}
          {!hayRecepciones && !hayFacturas && (
            <form action={anularOrden} className="teso-form-linea"><input type="hidden" name="id" value={orden.id} />
              <input name="motivo" required minLength={3} placeholder="Motivo" aria-label="Motivo para anular la orden" />
              <button className="boton secundario">Anular la orden</button></form>
          )}
        </section>
      )}
    </div>
    </>
  );
}
