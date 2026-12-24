import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import { ACCIONES, type DetalleLote } from '@/lib/existencias';

export const dynamic = 'force-dynamic';

interface LoteCadena {
  nivel: number; lote_id: string; codigo: string; producto: string | null; origen: string | null; fecha: string | null; vence: string | null;
  kg: number; para?: string[]; desde?: string[];
}
interface Trazabilidad {
  lote: { id: string; codigo: string; producto: string | null; origen: string | null; estado: string; fecha: string | null; vence: string | null; kg_producidos: number; saldo_kg: number };
  atras: LoteCadena[];
  recepciones: { lote: string; fecha: string; proveedor: string | null; proveedor_codigo: string | null; guia: string | null; placa: string | null; neto_kg: number | null }[];
  proveedores: string[];
  sin_origen: { codigo: string; origen: string | null }[];
  adelante: LoteCadena[];
  despachos: { lote: string; fecha: string; mision: string | null; cliente: string | null; placa: string | null; kg: number; unidades: number | null; por_texto: boolean }[];
  clientes: string[];
}

const kg = (n: number | null | undefined) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`);
const dia = (f: string | null | undefined) => fechaBo(f);
const ORIGEN: Record<string, string> = { recepcion: 'Recepción', produccion: 'Producción', inventario_inicial: 'Inventario inicial' };

/**
 * Producción fase 3 (hallazgo 4): trazabilidad de un lote para un retiro de producto. Hacia atrás, de qué lotes se hizo,
 * hasta la recepción y el proveedor; hacia adelante, qué lotes se hicieron con él y a qué clientes se despachó.
 */
export default async function PaginaTrazabilidad({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const codigo = (sp.codigo ?? '').trim().toUpperCase().slice(0, 40);
  let loteId = sp.lote && /^[0-9a-f-]{36}$/i.test(sp.lote) ? sp.lote : null;
  let opciones: { id: string; codigo: string; producto: { nombre: string } | null }[] = [];
  let exacto = true;
  if (!loteId && codigo) {
    const limpio = codigo.replace(/[%_]/g, '');
    const { data } = await supabase.from('lotes_producidos').select('id, codigo, producto:productos(nombre)').ilike('codigo', limpio).limit(20);
    opciones = (data ?? []) as unknown as typeof opciones;
    // Obs. 51: si no hay uno con ese código exacto, se ofrecen los que lo contienen («261213» encuentra HIS-261213-01 y -02).
    if (!opciones.length && limpio.length >= 3) {
      const { data: parecidos } = await supabase.from('lotes_producidos').select('id, codigo, producto:productos(nombre)')
        .ilike('codigo', `%${limpio}%`).order('fecha_produccion', { ascending: false }).limit(20);
      opciones = (parecidos ?? []) as unknown as typeof opciones;
      exacto = false;
    }
    if (opciones.length === 1 && exacto) loteId = opciones[0]!.id;
  }
  const { data, error } = loteId ? await supabase.rpc('trazabilidad_lote', { p_lote: loteId }) : { data: null, error: null };
  const tz = data as Trazabilidad | null;
  // F5: ventas locales, devoluciones y reservas de la cadena. Si la base todavía no lo tiene, se muestra lo anterior.
  const { data: extra } = tz && loteId ? await supabase.rpc('exi_lote', { p_lote: loteId, p_lotes: tz.adelante.map((l) => l.lote_id) }) : { data: null };
  const mas = extra as DetalleLote | null;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <h1>Trazabilidad de un lote</h1>
        <p className="rp-bajada">Para un retiro de producto: de qué se hizo el lote (hasta la recepción y el proveedor) y a quién llegó (lotes hechos con él, cargas y clientes).</p>
        <p><Link href="/existencias/vinculos">Vínculos por revisar</Link></p>
      </div>
      <form method="get" className="cd-elegir">
        <label>Código del lote<input name="codigo" defaultValue={tz?.lote.codigo ?? codigo} maxLength={40} autoCapitalize="characters" placeholder="Ej. HIS-261213-01 o parte del código" /></label>
        <button className="boton secundario" type="submit">Buscar</button>
      </form>
      {codigo && !loteId && (opciones.length === 0
        ? <p className="vacio-catalogo">No hay un lote con el código {codigo}.</p>
        : (
          <div>
            <p>{exacto ? `Hay ${opciones.length} lotes con el código ${codigo}. Elija uno:` : `No hay un lote con el código exacto ${codigo}. Lotes que lo contienen:`}</p>
            <ul>{opciones.map((o) => <li key={o.id}><Link href={`/produccion/trazabilidad?lote=${o.id}`}>{o.codigo} · {o.producto?.nombre ?? 'sin producto'}</Link></li>)}</ul>
          </div>
        ))}
      {error ? <div className="mensaje-error">{error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div> : null}
      {tz && (
        <>
          <h2><Link href={`/lotes/${tz.lote.id}`}>{tz.lote.codigo}</Link> · {tz.lote.producto ?? ''}</h2>
          <p className="sf-gris">
            {ORIGEN[tz.lote.origen ?? ''] ?? tz.lote.origen ?? 'Sin origen'} · producido el {dia(tz.lote.fecha)} · vence {dia(tz.lote.vence)} · {kg(tz.lote.kg_producidos)} producidos, {kg(tz.lote.saldo_kg)} en saldo · {tz.lote.estado}
            {mas?.estado && (<><br />
              En planta: {kg(mas.estado.retenido_kg)} retenidos, {kg(mas.estado.reservado_kg)} reservados, {kg(mas.estado.disponible_kg)} disponibles y {kg(mas.estado.en_carga_kg)} en carga.</>)}
            <br /><Link href={`/lotes/ficha?lote=${encodeURIComponent(tz.lote.codigo)}`}>Ficha de entrega para un reclamo</Link>
          </p>
          {tz.sin_origen.length > 0 && (
            <p className="mensaje-aviso">
              El rastro hacia atrás se corta en {tz.sin_origen.map((s) => `${s.codigo} (${ORIGEN[s.origen ?? ''] ?? s.origen ?? 'sin origen'})`).join(', ')}: no tiene recepción ni lotes de entrada registrados.
            </p>
          )}

          <h3>Hacia atrás: de qué se hizo</h3>
          <p className="ayuda">Por turno: cada lote se une con lo que se consumió en el turno en que recibió producción. Si el turno hizo dos lotes, los dos comparten esas entradas.</p>
          {tz.atras.length === 0 ? <p className="vacio-catalogo">Sin lotes de entrada registrados.</p> : (
            <div className="tabla-desplazable"><table className="tabla">
              <thead><tr><th>Nivel</th><th>Lote</th><th>Producto</th><th>Origen</th><th>Kg usados</th><th>Para</th></tr></thead>
              <tbody>{tz.atras.map((l) => (
                <tr key={l.lote_id}><td>{l.nivel}</td><td><Link href={`/produccion/trazabilidad?lote=${l.lote_id}`}>{l.codigo}</Link></td><td>{l.producto ?? '—'}</td>
                  <td>{ORIGEN[l.origen ?? ''] ?? l.origen ?? '—'}</td><td>{kg(l.kg)}</td><td>{(l.para ?? []).join(', ')}</td></tr>
              ))}</tbody>
            </table></div>
          )}
          <h3>Recepciones y proveedores</h3>
          {tz.recepciones.length === 0 ? <p className="vacio-catalogo">Ninguna recepción en la cadena.</p> : (
            <div className="tabla-desplazable"><table className="tabla">
              <thead><tr><th>Fecha</th><th>Lote</th><th>Proveedor</th><th>Guía</th><th>Placa</th><th>Neto</th></tr></thead>
              <tbody>{tz.recepciones.map((r, i) => (
                <tr key={i}><td>{dia(r.fecha)}</td><td>{r.lote}</td><td>{r.proveedor ?? '—'}{r.proveedor_codigo ? ` (${r.proveedor_codigo})` : ''}</td><td>{r.guia ?? '—'}</td><td>{r.placa ?? '—'}</td><td>{kg(r.neto_kg)}</td></tr>
              ))}</tbody>
            </table></div>
          )}

          <h3>Hacia adelante: qué se hizo con él</h3>
          {tz.adelante.length === 0 ? <p className="vacio-catalogo">No se usó en otros lotes.</p> : (
            <div className="tabla-desplazable"><table className="tabla">
              <thead><tr><th>Nivel</th><th>Lote</th><th>Producto</th><th>Kg producidos</th><th>Desde</th></tr></thead>
              <tbody>{tz.adelante.map((l) => (
                <tr key={l.lote_id}><td>{l.nivel}</td><td><Link href={`/produccion/trazabilidad?lote=${l.lote_id}`}>{l.codigo}</Link></td><td>{l.producto ?? '—'}</td><td>{kg(l.kg)}</td><td>{(l.desde ?? []).join(', ')}</td></tr>
              ))}</tbody>
            </table></div>
          )}
          <h3>Despachos y clientes</h3>
          {tz.clientes.length > 0 && <p><strong>Clientes:</strong> {tz.clientes.join(', ')}</p>}
          {tz.despachos.length === 0 ? <p className="vacio-catalogo">Sin cargas registradas.</p> : (
            <div className="tabla-desplazable"><table className="tabla">
              <thead><tr><th>Fecha</th><th>Lote</th><th>Misión</th><th>Cliente</th><th>Placa</th><th>Kg</th><th>Unidades</th></tr></thead>
              <tbody>{tz.despachos.map((d, i) => (
                <tr key={i}><td>{dia(d.fecha)}</td><td>{d.lote}{d.por_texto ? ' (anotado a mano)' : ''}</td><td>{d.mision ?? '—'}</td><td>{d.cliente ?? '—'}</td><td>{d.placa ?? '—'}</td><td>{kg(d.kg)}</td><td>{d.unidades ?? '—'}</td></tr>
              ))}</tbody>
            </table></div>
          )}
          {mas && (
            <>
              <h3>Ventas locales</h3>
              {mas.ventas.length === 0 ? <p className="vacio-catalogo">Sin ventas locales de este lote.</p> : (
                <div className="tabla-desplazable"><table className="tabla">
                  <thead><tr><th>Fecha</th><th>Lote</th><th>Nota</th><th>Cliente</th><th>Placa</th><th>Kg</th><th>Sacos</th></tr></thead>
                  <tbody>{mas.ventas.map((v, i) => (
                    <tr key={i}><td>{fechaHoraBo(v.fecha)}</td><td>{v.lote}</td><td>{v.nota}{v.devuelta ? ' (carga anulada)' : v.estado === 'cargada' ? ' (sin salir)' : ''}</td><td>{v.cliente ?? '—'}</td><td>{v.placa ?? '—'}</td><td>{kg(v.kg)}</td><td>{v.sacos}</td></tr>
                  ))}</tbody>
                </table></div>
              )}
              {mas.devoluciones.length > 0 && (
                <>
                  <h3>Devoluciones de clientes</h3>
                  <div className="tabla-desplazable"><table className="tabla">
                    <thead><tr><th>Fecha</th><th>Lote</th><th>Nota</th><th>Kg</th><th>Por decidir</th></tr></thead>
                    <tbody>{mas.devoluciones.map((d, i) => (
                      <tr key={i}><td>{fechaHoraBo(d.fecha)}</td><td>{d.lote}</td><td>{d.nota}</td><td>{kg(d.kg)}</td><td>{d.pendiente_kg > 0 ? kg(d.pendiente_kg) : 'Resuelta'}</td></tr>
                    ))}</tbody>
                  </table></div>
                </>
              )}
              <h3>Cuadre de kilos del lote</h3>
              <div className="tabla-desplazable"><table className="tabla">
                <thead><tr><th>Movimiento</th><th>Kg</th></tr></thead>
                <tbody>
                  {mas.cuadre.map((c) => <tr key={c.tipo}><td>{TIPOS_MOVIMIENTO[c.tipo] ?? c.tipo}</td><td>{kg(c.kg)}</td></tr>)}
                  <tr><td><strong>Saldo</strong></td><td><strong>{kg(mas.cuadre.reduce((t, c) => t + Number(c.kg), 0))}</strong></td></tr>
                </tbody>
              </table></div>
              {mas.historial.length > 0 && (
                <>
                  <h3>Reservas y decisiones de Calidad</h3>
                  <div className="tabla-desplazable"><table className="tabla">
                    <thead><tr><th>Fecha</th><th>Qué pasó</th><th>Kg</th><th>Venta</th><th>Quién</th></tr></thead>
                    <tbody>{mas.historial.map((h, i) => (
                      <tr key={i}><td>{fechaHoraBo(h.creado_en)}</td><td>{ACCIONES[h.accion] ?? h.accion}{h.motivo ? `: ${h.motivo}` : ''}</td><td>{kg(h.kg)}</td><td>{h.venta ?? '—'}</td><td>{h.usuario ?? 'Sistema'}</td></tr>
                    ))}</tbody>
                  </table></div>
                </>
              )}
            </>
          )}
        </>
      )}
    </section>
    </>
  );
}
