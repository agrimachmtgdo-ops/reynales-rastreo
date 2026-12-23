import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { num } from '@/lib/erp';
import { ETAPAS, NIVELES, type Politica, type Requisito } from '@/lib/controlDocumental';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import Confirmar from '../../Confirmar';
import BotonEnviar from '../../Envio';
import { firmarPolitica, guardarPolitica, guardarRequisito, vigenciaPolitica } from '../../acciones';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/compras/politica';
const TITULO = 'Política documental';
const INTEGRIDAD = [
  'No se paga dos veces la misma obligación ni por encima de su saldo.', 'No se paga una obligación anulada o rechazada, de otro proveedor o en otra moneda.',
  'Un anticipo no se aplica dos veces.', 'Solo se paga lo aprobado, y nadie aprueba lo que registró.', 'Lo aprobado no se modifica: se anula, con su motivo, y se registra de nuevo.',
];

/** Compras y Acopio › Política documental: qué documento se pide en cada etapa, con qué plazo y quién la firmó. */
export default async function PaginaPolitica({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('erp_doc_politica_ver');
  if (error?.code === 'PGRST202') return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  if (error) return <><AvisoLectura /><Encabezado titulo={TITULO} /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
  const p = data as Politica;
  const esGerente = p.cargo === 'gerente_general';
  const mia = esGerente ? p.gerencia_en : p.contabilidad_en;
  const completa = !!p.gerencia_en && !!p.contabilidad_en;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Qué documentos se piden para pagar, en qué etapa y con qué plazo.">
        <Link className="boton secundario erp-boton-link" href="/erp/compras/regularizacion">Regularización de pagos</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Normal: tiene todo. Condicionado: falta algo que se puede regularizar, con la autorización del Gerente General. Bloqueado: falta un documento crítico y el pago no se ejecuta.</p>
        <p>La falta de un documento nunca oculta la deuda: la obligación se registra y se ve igual.</p>
        <p>Cambiar un valor o un requisito quita las firmas. Al ponerla en vigencia rige para los pagos que se registren desde ese momento.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      <section className="erp-tarjeta">
        <div className="erp-tarjeta-cabeza"><h2>{p.vigente_desde ? 'En vigencia' : 'En revisión'}</h2>{p.vigente_desde ? <Chip tono="ok">Desde {fechaHoraBo(p.vigente_desde)}</Chip> : <Chip tono="espera">Solo advierte</Chip>}</div>
        <div className="erp-formulario" style={{ padding: 12 }}>
          <p>Gerencia General: {p.gerencia_en ? `${p.gerencia}, ${fechaHoraBo(p.gerencia_en)}` : 'sin firma'}. Contabilidad: {p.contabilidad_en ? `${p.contabilidad}, ${fechaHoraBo(p.contabilidad_en)}` : 'sin firma'}.</p>
          <div className="erp-acciones-fila" style={{ justifyContent: 'flex-start' }}>
            {p.configura && !mia ? <form action={firmarPolitica}><input type="hidden" name="volver" value={RUTA} /><Confirmar texto={`Firmar por ${esGerente ? 'Gerencia General' : 'Contabilidad'}`} claseBoton="boton" titulo="Firmar la política documental" detalle="Firma los valores y requisitos tal como están en esta pantalla. Todavía no entra en vigencia." confirmar="Firmar" /></form> : null}
            {esGerente && !p.vigente_desde && completa ? <form action={vigenciaPolitica}><input type="hidden" name="volver" value={RUTA} /><input type="hidden" name="activar" value="si" /><Confirmar texto="Poner en vigencia" claseBoton="boton" titulo="Poner en vigencia la política" detalle="Desde ahora, un pago nuevo sin sus documentos no se ejecuta sin su excepción. Los pagos ya registrados no cambian." confirmar="Poner en vigencia" /></form> : null}
            {esGerente && p.vigente_desde ? <form action={vigenciaPolitica}><input type="hidden" name="volver" value={RUTA} /><Confirmar texto="Volver a solo advertir" titulo="Volver a solo advertir" detalle="Los pagos dejan de detenerse por documentos. Las regularizaciones siguen su curso." confirmar="Solo advertir" /></form> : null}
          </div>
        </div>
      </section>
      <form action={guardarPolitica} className="erp-tarjeta">
        <input type="hidden" name="volver" value={RUTA} />
        <div className="erp-tarjeta-cabeza"><h2>Límites y plazos</h2></div>
        <fieldset disabled={!p.configura} className="erp-rejilla" style={{ border: 0, padding: 12, margin: 0 }}>
          <label className="erp-campo">Compra menor, hasta Bs<input name="menor" required inputMode="decimal" defaultValue={num(p.compra_menor_bs).toLocaleString('es-BO', { minimumFractionDigits: 2 })} /></label>
          <label className="erp-campo">Regularización, en días hábiles<input name="dias" type="number" required min={1} max={60} defaultValue={p.dias_habiles} /></label>
          <label className="erp-campo">Pagos urgentes, en horas<input name="horas" type="number" required min={1} max={720} defaultValue={p.horas_urgente} /></label>
          <label className="erp-campo">Compras seguidas, días que se suman<input name="fraccion" type="number" required min={1} max={60} defaultValue={p.dias_fraccion} /><small>Compras al mismo proveedor dentro de estos días cuentan juntas.</small></label>
          <label className="erp-campo">Compras seguidas, desde cuántas avisa<input name="compras" type="number" required min={2} max={50} defaultValue={p.compras_fraccion} /><small>Avisa para revisar. No frena ninguna compra.</small></label>
          {p.configura ? <div><BotonEnviar texto="Guardar valores" className="boton" /></div> : null}
        </fieldset>
        <p className="ayuda" style={{ padding: '0 12px 12px' }}>Autoriza la excepción: Gerente General. Valida lo tributario y concilia: Contabilidad. Paga: Tesorería. Las retenciones no se calculan aquí.</p>
      </form>
      <section className="erp-tarjeta">
        <div className="erp-tarjeta-cabeza"><h2>Controles que ninguna excepción salta</h2></div>
        <ul style={{ margin: 0, padding: '4px 12px 12px 28px' }}>{INTEGRIDAD.map((x) => <li key={x}>{x}</li>)}</ul>
      </section>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Requisitos por categoría</h2></div>
        {p.categorias.map((c) => (
          <details key={c.codigo} className="erp-detalle" style={{ padding: '8px 12px', borderTop: '1px solid var(--e-borde)' }}>
            <summary><strong>{c.nombre}</strong> · {c.responsable}{c.centro_costo ? ` · ${c.centro_costo}` : ''} {c.fuente ? <Chip>{c.requisitos.filter((r) => r.activo).length} requisitos</Chip> : <Chip tono="espera">Fase posterior</Chip>}</summary>
            {c.nota ? <p className="ayuda">{c.nota}</p> : null}
            {c.requisitos.length ? (
              <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
                <thead><tr><th>Etapa</th><th>Se pide</th><th>Si falta</th></tr></thead>
                <tbody>{c.requisitos.map((r) => <Fila key={r.id} r={r} configura={p.configura} />)}</tbody>
              </table></div>
            ) : null}
          </details>
        ))}
      </section>
      {p.historial.length ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Historial de cambios y firmas</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta"><thead><tr><th>Cuándo</th><th>Quién</th><th>Cambio</th></tr></thead>
            <tbody>{p.historial.map((h, i) => <tr key={i}><td>{fechaHoraBo(h.en)}</td><td>{h.quien ?? '—'}</td><td>{h.detalle}</td></tr>)}</tbody></table></div>
        </section>
      ) : null}
    </>
  );
}

function Fila({ r, configura }: { r: Requisito; configura: boolean }) {
  const valor = r.activo ? r.si_falta : 'no';
  return (
    <tr>
      <td>{ETAPAS[r.etapa]}</td><td>{r.titulo}</td>
      <td>{configura ? (
        <form action={guardarRequisito} className="erp-acciones-fila" style={{ justifyContent: 'flex-start' }}>
          <input type="hidden" name="id" value={r.id} /><input type="hidden" name="volver" value={RUTA} /><input type="hidden" name="antes" value={r.si_falta} />
          <select name="nivel" defaultValue={valor} aria-label={`Si falta: ${r.titulo}`}><option value="condicionado">Condiciona el pago</option><option value="bloqueado">Bloquea el pago</option><option value="no">No se pide</option></select>
          <BotonEnviar texto="Guardar" className="boton secundario boton-chico" />
        </form>
      ) : r.activo ? <Chip tono={NIVELES[r.si_falta].tono}>{NIVELES[r.si_falta].texto}</Chip> : 'No se pide'}</td>
    </tr>
  );
}
