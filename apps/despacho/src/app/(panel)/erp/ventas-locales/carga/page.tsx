import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { num } from '@/lib/erp';
import { leerYoVl, MODALIDADES, PRESENTACIONES, unidadVenta } from '@/lib/ventaLocal';
import { ComoFunciona, Encabezado, Resultado, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import BotonEnviar from '../../Envio';
import { cargarNota } from '../acciones';
import '../ventaLocal.css';

export const dynamic = 'force-dynamic';

const RUTA = '/erp/ventas-locales/carga';

type Planta = { unidad_id: string; planta: string; activa: boolean };
type LineaCarga = { linea_id: string; producto_id: string; producto: string; presentacion: string; sacos: number };
type NotaCarga = {
  id: string; codigo: string; cliente: string; modalidad: string; destino: string | null; forma_pago: string; pagada: boolean; estado: string;
  placa: string | null; conductor: string | null; lineas: LineaCarga[] | null; cargas: { linea_id: string; lote: string; sacos: number }[]; salida_en: string | null;
};
type Lote = { id: string; codigo: string; producto_id: string; presentacion: string; saldo_unidades: number | null; saldo_kg: number; estado: string; vence: string | null; fecha_produccion: string | null };

const ESTADO_CARGA: Record<string, { texto: string; tono: 'ok' | 'espera' | 'error' | 'neutral' }> = {
  lista: { texto: 'Lista para cargar', tono: 'ok' },
  por_cobrar: { texto: 'Esperando cobro: no cargar', tono: 'error' },
  cargada: { texto: 'Cargada: espera salida', tono: 'espera' },
  salio: { texto: 'Salió', tono: 'neutral' },
};

/** Venta local › Carga del día (VL4, diseño Subframe 03): almacén carga cada nota cobrada eligiendo el lote; sin montos. */
export default async function PaginaCargaVentaLocal({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; planta?: string }> }) {
  const { ok, error, planta: elegida } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('vl_yo');
  if (eYo) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <h1>Carga de ventas locales</h1>
        <div className="mensaje-error">{mensajeLectura('las ventas locales', eYo)}</div>
      </section>
      </>
    );
  }
  const yo = leerYoVl(yoCrudo);
  if (!yo.carga && !yo.ve && !yo.porteria) return <><AvisoLectura /><SinAcceso titulo="Carga de ventas locales" /></>;
  const { data: pData } = await supabase.rpc('vl_plantas_lista');
  const plantas = ((pData ?? []) as Planta[]).filter((p) => p.activa);
  const planta = plantas.find((p) => p.unidad_id === elegida) ?? plantas[0];
  if (!planta) {
    return (
      <>
      <AvisoLectura />
        <Encabezado titulo="Carga de ventas locales" />
        <section className="erp-tarjeta"><p className="erp-vacio">Ninguna planta está habilitada para venta local.</p></section>
      </>
    );
  }
  const { data: nData } = await supabase.rpc('vl_carga_dia', { p_unidad: planta.unidad_id });
  const notas = (nData ?? []) as NotaCarga[];
  const productos = [...new Set(notas.filter((n) => n.estado === 'lista').flatMap((n) => (n.lineas ?? []).map((l) => l.producto_id)))];
  const { data: lData } = productos.length && yo.carga
    ? await supabase.from('lotes_producidos').select('id, codigo, producto_id, presentacion, saldo_unidades, saldo_kg, estado, vence, fecha_produccion')
      .in('producto_id', productos).gt('saldo_kg', 0).order('fecha_produccion', { ascending: true })
    : { data: [] };
  const lotes = (lData ?? []) as Lote[];
  const volver = `${RUTA}?planta=${planta.unidad_id}`;
  const listas = notas.filter((n) => n.estado === 'lista').length;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Carga de ventas locales" ayuda={`${planta.planta} · ${listas} ${listas === 1 ? 'nota lista' : 'notas listas'} para cargar`}>
        <Link className="boton secundario" href="/porteria">Portería</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Solo se carga una nota cobrada (o a crédito aprobado). Almacén elige el lote de cada producto y escribe los sacos contados: deben ser exactamente los de la nota. Si un producto sale de dos lotes, use la segunda fila. El descarte de soya se vende a granel: se escriben los kilos de la balanza.</p>
        <p>Los sacos se descuentan del lote al registrar la carga. Con el bloqueo de lotes encendido, un lote no liberado o vencido no se carga.</p>
        <p>Después, portería registra la salida con la placa y el conductor. Esta pantalla no muestra montos.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {plantas.length > 1 && (
        <div className="erp-filtros">
          <div className="segmento-estado">
            {plantas.map((p) => (
              <Link key={p.unidad_id} href={`${RUTA}?planta=${p.unidad_id}`} aria-current={p.unidad_id === planta.unidad_id ? 'page' : undefined}>{p.planta}</Link>
            ))}
          </div>
        </div>
      )}

      {notas.length === 0 && <section className="erp-tarjeta"><p className="erp-vacio">No hay ventas locales para cargar hoy.</p></section>}

      {notas.map((n) => {
        const e = ESTADO_CARGA[n.estado] ?? { texto: n.estado, tono: 'neutral' as const };
        return (
          <section key={n.id} className="erp-tarjeta vl-carga">
            <div className="erp-tarjeta-cabeza">
              <h2>{n.codigo} · {n.cliente}</h2>
              <Chip tono={e.tono}>{e.texto}</Chip>
            </div>
            <p className="ayuda">{MODALIDADES[n.modalidad] ?? n.modalidad}{n.destino ? ` · ${n.destino}` : ''}{n.forma_pago === 'credito' ? ' · a crédito' : ''}
              {n.placa || n.conductor ? ` · ${[n.placa, n.conductor].filter(Boolean).join(' · ')}` : ''}
              {n.salida_en ? ` · salió ${new Date(n.salida_en).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit' })}` : ''}</p>
            {n.estado === 'lista' && yo.carga ? (
              <form action={cargarNota}>
                <input type="hidden" name="id" value={n.id} /><input type="hidden" name="codigo" value={n.codigo} />
                <input type="hidden" name="volver" value={volver} />
                <div className="erp-tabla-envoltura">
                  <table className="erp-tabla">
                    <thead><tr><th>Producto</th><th className="num">Cantidad de la nota</th><th>Lote</th><th className="num">Contado o pesado</th></tr></thead>
                    <tbody>
                      {(n.lineas ?? []).map((l) => {
                        const opciones = lotes.filter((x) => x.producto_id === l.producto_id && x.presentacion === l.presentacion);
                        return [0, 1].map((k) => (
                          <tr key={`${l.linea_id}-${k}`} className={k === 1 ? 'vl-fila-extra' : undefined}>
                            <td>{k === 0 ? <>{l.producto}<span className="erp-secundario">{PRESENTACIONES[l.presentacion] ?? l.presentacion}</span><input type="hidden" name="linea" value={l.linea_id} /></> : <span className="ayuda">Segundo lote (si hace falta)</span>}</td>
                            <td className="num">{k === 0 ? `${num(l.sacos).toLocaleString('es-BO')} ${unidadVenta(l.presentacion)}` : ''}</td>
                            <td>
                              <select name={`lote_${l.linea_id}_${k}`} defaultValue={k === 0 && opciones[0] ? opciones[0].id : ''} required={k === 0} aria-label={`Lote de ${l.producto}`}>
                                <option value="">{opciones.length ? (k === 0 ? 'Elija…' : '—') : 'No hay lotes con saldo'}</option>
                                {opciones.map((x) => (
                                  <option key={x.id} value={x.id}>
                                    {x.codigo} · quedan {num(x.presentacion === 'granel' ? x.saldo_kg : x.saldo_unidades ?? 0).toLocaleString('es-BO')} {unidadVenta(x.presentacion)}{x.estado !== 'liberado' ? ` · ${x.estado.replace('_', ' ')}` : ''}{x.vence ? ` · vence ${fechaCorta(x.vence)}` : ''}
                                  </option>
                                ))}
                              </select>
                            </td>
                            <td className="num"><input name={`sacos_${l.linea_id}_${k}`} inputMode="numeric" className="vl-num" placeholder={k === 0 ? `de ${l.sacos}` : ''} required={k === 0} aria-label={`${l.presentacion === 'granel' ? 'Kilos pesados' : 'Sacos contados'} de ${l.producto}`} /></td>
                          </tr>
                        ));
                      })}
                    </tbody>
                  </table>
                </div>
                <div className="vl-carga-pie"><BotonEnviar texto="Registrar carga" /></div>
              </form>
            ) : (
              <ul className="erp-lista-simple">
                {(n.lineas ?? []).map((l) => {
                  const cargado = n.cargas.filter((c) => c.linea_id === l.linea_id);
                  return (
                    <li key={l.linea_id}>
                      <span>{l.producto} · {num(l.sacos).toLocaleString('es-BO')} {unidadVenta(l.presentacion)}</span>
                      <span className="ayuda">{cargado.length ? cargado.map((c) => `lote ${c.lote}: ${num(c.sacos).toLocaleString('es-BO')}`).join(' · ') : n.estado === 'por_cobrar' ? 'No cargar hasta que la contadora cobre' : '—'}</span>
                    </li>
                  );
                })}
              </ul>
            )}
          </section>
        );
      })}
    </>
  );
}
