import Link from 'next/link';
import type { SupabaseClient } from '@supabase/supabase-js';
import '../../erp/erp.css';
import { Chip } from '../../erp/Controles';
import BotonEnviar from '../../erp/Envio';
import ArchivoErp from '../../erp/ArchivoErp';
import RecibirLineas, { type LineaRecibir } from './RecibirLineas';
import { recibirCompraProduccion } from './acciones';

/*
 * Producción · Recepciones · compras del ERP que llegan a planta (20280329000100, plan aprobado 17-dic-2026).
 * Edwin confirma lo que llegó, también por partes. Solo bienes que entran a planta y sin montos ni precios.
 */

export type VistaRecepciones = 'soya' | 'compras' | 'recibidas';

interface PorLlegar {
  id: string; numero: number; con_oc: boolean; proveedor: string; estado: 'aprobada' | 'parcial'; aprobado_en: string | null;
  que_llega: string | null; faltante: string | null; renglones_faltan: number; recepciones: number;
}
interface Recibida {
  id: string; compra_id: string; compra_numero: number; con_oc: boolean; proveedor: string; numero: number; recibido_en: string;
  recibido_por: string | null; factura_numero: string | null; con_foto: boolean; nota: string | null; que_llego: string | null; compra_estado: string;
}
interface ParaRecibir {
  id: string; numero: number; con_oc: boolean; proveedor: string; estado: string; tipo: string; factura_numero: string | null; lineas: LineaRecibir[];
}

const codigo = (c: { con_oc: boolean; numero: number }) => `${c.con_oc ? 'OC' : 'C'}-${c.numero}`;
const fecha = (iso: string | null) => (iso
  ? new Date(iso).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' }) : '—');
const fechaHora = (iso: string) => new Date(iso).toLocaleString('es-BO', {
  timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false,
});

/** Cuántas compras de bienes esperan llegar (para el conteo de la pestaña). Sin la migración o sin permiso: null. */
export async function contarPorLlegar(supabase: SupabaseClient): Promise<number | null> {
  const { data, error } = await supabase.rpc('erp_compras_por_llegar');
  return error ? null : ((data ?? []) as unknown[]).length;
}

/** Pestañas arriba de Recepciones: soya en báscula, compras por llegar y recibidas. */
export function PestanasRecepciones({ vista, porLlegar }: { vista: VistaRecepciones; porLlegar: number | null }) {
  const pestana = (v: VistaRecepciones, texto: React.ReactNode, href: string) => (
    <Link href={href} aria-current={vista === v ? 'page' : undefined}>{texto}</Link>
  );
  return (
    <nav className="erp-subpestanas" aria-label="Qué llega a planta">
      {pestana('soya', 'Soya en báscula', '/produccion/recepciones')}
      {pestana('compras', <>Compras por llegar{porLlegar ? <>&nbsp;<Chip tono="espera">{porLlegar}</Chip></> : null}</>, '/produccion/recepciones?vista=compras')}
      {pestana('recibidas', 'Recibidas', '/produccion/recepciones?vista=recibidas')}
    </nav>
  );
}

export default async function ComprasErp({ supabase, vista, compra, ok, error }: {
  supabase: SupabaseClient; vista: 'compras' | 'recibidas'; compra?: string; ok?: string; error?: string;
}) {
  const idCompra = compra && /^[0-9a-f-]{36}$/i.test(compra) ? compra : null;
  const [porLlegar, recibidas, panel] = await Promise.all([
    supabase.rpc('erp_compras_por_llegar'),
    vista === 'recibidas' ? supabase.rpc('erp_compra_recepciones_lista', { p_limite: 100 }) : Promise.resolve({ data: [], error: null }),
    idCompra ? supabase.rpc('erp_compra_para_recibir', { p_id: idCompra }) : Promise.resolve({ data: null, error: null }),
  ]);
  const lista = (porLlegar.data ?? []) as PorLlegar[];
  const hechas = (recibidas.data ?? []) as Recibida[];
  const abierta = panel.data as ParaRecibir | null;

  return (
    <div className="erp erp-incrustado">
      <PestanasRecepciones vista={vista} porLlegar={porLlegar.error ? null : lista.length} />
      {error ? <div className="erp-aviso error" role="alert">{error}</div> : null}
      {ok ? <div className="mensaje-ok" role="status">{ok}</div> : null}
      {porLlegar.error ? (
        <div className="mensaje-error">Las compras por llegar no están disponibles. Falta aplicar en Supabase la migración
          20280329000100_erp_recepcion_parcial_firma_conciliacion.sql o su usuario no recibe compras.</div>
      ) : vista === 'compras' ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Compras aprobadas que esperan llegar a planta</h2></div>
          {lista.length === 0 ? <p className="erp-vacio">No hay compras por llegar.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Nº</th><th>Proveedor</th><th>Qué llega</th><th>Aprobada</th><th>Estado</th><th /></tr></thead>
                <tbody>
                  {lista.map((c) => (
                    <tr key={c.id} className="erp-fila-h8">
                      <td>{codigo(c)}</td>
                      <td>{c.proveedor}</td>
                      <td>{c.faltante ? <>Falta: {c.faltante}</> : c.que_llega}</td>
                      <td>{fecha(c.aprobado_en)}</td>
                      <td>{c.estado === 'parcial' ? <Chip tono="espera">Faltan {c.renglones_faltan}</Chip> : <Chip>Por llegar</Chip>}</td>
                      <td className="erp-acciones-fila">
                        <Link className="boton boton-chico" href={`/produccion/recepciones?vista=compras&compra=${c.id}`}>Recibir</Link>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      ) : (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Llegadas confirmadas</h2></div>
          {recibidas.error ? <p className="erp-vacio">No se pudo leer las llegadas.</p> : hechas.length === 0 ? <p className="erp-vacio">Todavía no hay llegadas confirmadas.</p> : (
            <div className="erp-tabla-envoltura">
              <table className="erp-tabla">
                <thead><tr><th>Fecha</th><th>Compra</th><th>Proveedor</th><th>Qué llegó</th><th>Factura Nº</th><th>Quién</th><th>Foto</th></tr></thead>
                <tbody>
                  {hechas.map((r) => (
                    <tr key={r.id} className="erp-fila-h8">
                      <td>{fechaHora(r.recibido_en)}</td>
                      <td>{codigo({ con_oc: r.con_oc, numero: r.compra_numero })}{r.numero > 1 ? ` · ${r.numero}.ª` : ''}
                        {r.compra_estado === 'parcial' ? <> <Chip tono="espera">Parcial</Chip></> : null}</td>
                      <td>{r.proveedor}</td>
                      <td title={r.nota ?? undefined}>{r.que_llego}</td>
                      <td>{r.factura_numero ?? '—'}</td>
                      <td>{r.recibido_por ?? '—'}</td>
                      <td>{r.con_foto ? <a href={`/produccion/recepciones/archivo/${r.id}`} target="_blank" rel="noreferrer">Ver</a> : '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      )}

      {idCompra ? (
        <>
          <Link className="erp-panel-fondo" href="/produccion/recepciones?vista=compras" aria-label="Cerrar" />
          <aside className="erp-panel-lateral" aria-labelledby="erp-panel-titulo">
            {!abierta || abierta.tipo !== 'bien' || !['aprobada', 'parcial'].includes(abierta.estado) ? (
              <>
                <header><h2 id="erp-panel-titulo">Recibir compra</h2></header>
                <div className="erp-panel-cuerpo"><p className="erp-vacio">Esta compra ya no espera llegar a planta.</p></div>
                <div className="erp-panel-pie"><Link className="boton secundario" href="/produccion/recepciones?vista=compras">Cerrar</Link></div>
              </>
            ) : (
              <form action={recibirCompraProduccion} className="erp-formulario" style={{ display: 'contents' }}>
                <input type="hidden" name="id" value={abierta.id} />
                <header><h2 id="erp-panel-titulo">Recibir compra {codigo(abierta)} · {abierta.proveedor}</h2></header>
                <div className="erp-panel-cuerpo">
                  <RecibirLineas lineas={abierta.lineas} />
                  <label className="erp-campo">Factura o boleta Nº <span className="erp-opcional">opcional</span>
                    <input name="factura_numero" maxLength={40} defaultValue={abierta.factura_numero ?? ''} /></label>
                  <ArchivoErp carpeta="recepciones" nombre="foto_ruta" etiqueta="Foto o PDF de la factura o boleta" />
                  <label className="erp-campo">Nota <span className="erp-opcional">opcional</span>
                    <textarea name="nota" maxLength={300} rows={2} /></label>
                </div>
                <div className="erp-panel-pie">
                  <Link className="boton secundario" href="/produccion/recepciones?vista=compras">Cancelar</Link>
                  <BotonEnviar texto="Confirmar llegada" />
                </div>
              </form>
            )}
          </aside>
        </>
      ) : null}
    </div>
  );
}
