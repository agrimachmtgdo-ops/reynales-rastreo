import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { CORRECCION, pasosDe, type EstadoCorreccion } from '@/lib/gd/catalogo/correcciones';
import { kilos } from '@/lib/gd/textos';
import { pasoCorreccion, pedirCorreccion } from '../acciones';
import Dialogo from '../Dialogo';
import type { Contexto, Factura, Linea } from './tipos';

interface Corregida { id: string; linea_id: string; fiscal: { cantidad: number; unidad?: string; renglon: number; descripcion: string }; kg: number; motivo: string; respaldo: string; estado: EstadoCorreccion; nota: string | null; solicitado_por: string | null; solicitado_en: string; autorizado_por: string | null; autorizado_en: string | null; revision: number }
const BOTON: Partial<Record<EstadoCorreccion, string>> = { por_revisar: 'Enviar a revisión', por_autorizar: 'Revisada: pedir autorización', aprobada: 'Autorizar', rechazada: 'Rechazar', regularizacion_pendiente: 'Falta regularizar ante el SIN', regularizada: 'Ya se regularizó' };

/** Alertas de los renglones y correcciones para uso operativo. La factura no cambia: lo corregido se guarda aparte. */
export default async function Correcciones({ f, lineas, c, nombre }: { f: Factura; lineas: (Linea & { id: string })[]; c: Contexto; nombre: (id: string | null) => string }) {
  const s = await crearClienteServidor(); const [{ data: as }, { data: cs }] = await Promise.all([s.rpc('gd_factura_alertas', { p_factura: f.id }), s.from('gd_correcciones').select('id, linea_id, fiscal, kg, motivo, respaldo, estado, nota, solicitado_por, solicitado_en, autorizado_por, autorizado_en, revision').eq('factura_id', f.id).order('solicitado_en')]);
  const alertas = (as ?? []) as { renglon: number; regla: string; detalle: string }[]; const hechas = (cs ?? []) as Corregida[]; const libres = lineas.filter((l) => l.clase === 'producto' && !hechas.some((x) => x.linea_id === l.id && x.estado !== 'rechazada'));
  const puede = (x: Corregida, e: EstadoCorreccion) => (e === 'por_revisar' ? true : e === 'aprobada' || x.estado === 'por_autorizar' ? c.yo.aprueba : c.yo.valida); const documentos = c.documentos.filter((d) => d.estado === 'activo');
  return (
    <>
      {alertas.length ? <div className="erp-aviso espera"><strong>Revise estos renglones</strong><ul className="erp-lista">{alertas.map((a, i) => <li key={i}>Renglón {a.renglon}: {a.detalle}</li>)}</ul></div> : null}
      {hechas.map((x) => (
        <div key={x.id} className="gd-provisional"><strong>Renglón {x.fiscal.renglon}: {CORRECCION[x.estado].toLowerCase()}</strong>
          <p>La factura dice {Number(x.fiscal.cantidad).toLocaleString('es-BO')} {x.fiscal.unidad?.toLowerCase()}. Para uso operativo son {kilos(x.kg)}. {x.motivo}</p>
          <small>Respaldo: {x.respaldo}. La pidió {nombre(x.solicitado_por)} el {fechaBo(x.solicitado_en)}{x.autorizado_en ? `; la autorizó ${nombre(x.autorizado_por)} el ${fechaBo(x.autorizado_en)}` : ''}.{x.nota ? ` ${x.nota}` : ''}</small>
          {c.editable ? <span className="gd-fila-acciones">{pasosDe(x.estado).filter((e) => puede(x, e)).map((e) => (
            <Dialogo key={e} boton={BOTON[e]!} titulo={BOTON[e]!}><FormularioAccion accion={pasoCorreccion} boton="Guardar"><input type="hidden" name="id" value={x.id} /><input type="hidden" name="revision" value={x.revision} /><input type="hidden" name="estado" value={e} /><input type="hidden" name="expediente" value={c.expediente.id} />
              {e === 'regularizada' ? <label className="erp-campo">Documento que lo prueba<select name="documento" required defaultValue=""><option value="" disabled>Elija</option>{documentos.map((d) => <option key={d.id} value={d.id}>{d.tipo.replaceAll('_', ' ')} {d.numero ?? fechaBo(d.creado_en)}</option>)}</select></label> : null}
              <label className="erp-campo">Nota<input name="nota" required={e === 'rechazada'} minLength={e === 'rechazada' ? 5 : undefined} maxLength={500} /></label></FormularioAccion></Dialogo>))}</span> : null}
        </div>))}
      {c.editable && f.etapa !== 'descartada' && libres.length ? (
        <details className="gd-plegable"><summary>Corregir un renglón mal emitido, para uso operativo</summary>
          <p className="ayuda">La factura no cambia y esto no la regulariza ante el SIN. Cuenta en los informes cuando la Gerencia la autoriza.</p>
          <FormularioAccion accion={pedirCorreccion} boton="Solicitar la corrección"><input type="hidden" name="expediente" value={c.expediente.id} />
            <div className="erp-rejilla">
              <label className="erp-campo doble">Renglón<select name="linea" required defaultValue={libres.length === 1 ? libres[0]!.id : ''}><option value="" disabled>Elija</option>{libres.map((l) => <option key={l.id} value={l.id}>{l.renglon}. {Number(l.cantidad).toLocaleString('es-BO')} {l.unidad} de {l.descripcion}</option>)}</select></label>
              <label className="erp-campo">Kilos correctos de todo el renglón<input name="kg" required inputMode="decimal" maxLength={20} /></label>
              <label className="erp-campo ancho">Qué se escribió mal<input name="motivo" required minLength={10} maxLength={500} /></label>
              <label className="erp-campo doble">Documento que prueba los kilos<input name="respaldo" required minLength={5} maxLength={300} placeholder="Boleta de pesaje, orden de despacho" /></label>
              {documentos.length ? <label className="erp-campo">Si está en el expediente<select name="respaldo_id" defaultValue=""><option value="">No está</option>{documentos.map((d) => <option key={d.id} value={d.id}>{d.tipo.replaceAll('_', ' ')} {d.numero ?? fechaBo(d.creado_en)}</option>)}</select></label> : null}
            </div></FormularioAccion></details>) : null}
    </>);
}
/** Lo facturado contra el pedido, la lista de empaque, el despacho y el pesaje. Solo aparece si algo se aparta. */
export async function Fuentes({ expediente }: { expediente: string }) {
  const { data } = await (await crearClienteServidor()).rpc('gd_fuentes_comparar', { p_expediente: expediente }); const xs = ((data ?? []) as { fuente: string; kg: number; facturado: number; diferencia: number; alerta: boolean }[]).filter((x) => x.alerta); if (!xs.length) return null;
  const F: Record<string, string> = { pedido: 'el pedido', lista_empaque: 'la lista de empaque', despacho: 'el despacho', pesaje: 'el pesaje' };
  return <div className="erp-aviso espera"><strong>Los kilos facturados no coinciden con otra fuente</strong><ul className="erp-lista">{xs.map((x) => <li key={x.fuente}>Facturado {kilos(x.facturado)}; {F[x.fuente]} dice {kilos(x.kg)}.</li>)}</ul></div>;
}
