import Link from 'next/link';
import { formatoHora } from '@/lib/tipos';
import { nombreEstadoLote } from '@/lib/lotesProducidos';
import { avisoAlcance, situacionCaso, textoDiferencia, type AlcanceLote, type CasoCalidad } from '@/lib/noConforme';
import FormularioNoConforme from './FormularioNoConforme';
import { cerrarReproceso, decidirNoConforme } from '@/app/(panel)/lotes/acciones';

const kg = (n: number | null) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`);
const PASO: Record<string, string> = { separado: 'Parte separada en un lote propio', rechazado: 'Rechazado', reproceso_iniciado: 'Reproceso iniciado', reproceso_terminado: 'Reproceso terminado' };

function Evidencias({ rutas, enlaces, titulo }: { rutas: string[]; enlaces: Map<string, string>; titulo: string }) {
  if (!rutas.length) return null;
  return <p className="detalle">{titulo}: {rutas.map((r, i) => { const u = enlaces.get(r); return <span key={r}>{i > 0 && ' · '}{u ? <a href={u} target="_blank" rel="noreferrer">Archivo {i + 1}</a> : `Archivo ${i + 1}`}</span>; })}</p>;
}

/** Rechazo y reproceso: decisión con alcance, evidencia y restricción de despacho. Solo producto terminado. */
export default function NoConformeLote({ loteId, estado, saldoKg, saldoUnidades, granel, casos, alcance, enlaces, puedeRegistrar }: {
  loteId: string; estado: string; saldoKg: number; saldoUnidades: number | null; granel: boolean;
  casos: CasoCalidad[]; alcance: AlcanceLote; enlaces: Map<string, string>; puedeRegistrar: boolean;
}) {
  const abierto = casos.find((c) => c.lote_id === loteId && c.tipo === 'reproceso' && !c.cerrado_en);
  const derivados = alcance.lotes.filter((l) => !l.propio);
  const avisos = avisoAlcance(alcance);
  const puede = puedeRegistrar && saldoKg > 0;
  const campos = (
    <>
      {granel ? <p className="detalle">En un silo la decisión alcanza a todo el lote: {kg(saldoKg)}.</p> : (
        <label>Cantidad afectada (unidades)<input name="cantidad" inputMode="numeric" placeholder={`Vacío = todo: ${saldoUnidades ?? 0}`} />
          <span className="detalle">Si es una parte, pasa a un lote propio y el resto conserva su estado.</span></label>)}
      <label>Ubicación física *<input name="ubicacion" required minLength={2} maxLength={80} placeholder="Ej. Nave 1, estiba 4" /></label>
      <label>Motivo *<textarea name="motivo" required minLength={10} maxLength={300} rows={2} /></label>
      {alcance.responsables.length > 0 && <label>Responsable *<select name="responsable_id" required defaultValue=""><option value="" disabled>Elija</option>{alcance.responsables.map((r) => <option key={r.id} value={r.id}>{r.nombre}</option>)}</select></label>}
    </>);
  if (!puede && casos.length === 0) return null;
  return (
    <section className="seccion-calidad" aria-label="Rechazo y reproceso">
      <h3>Rechazo y reproceso</h3>
      {(estado === 'rechazado' || estado === 'en_reproceso') && <p className="mensaje-error" role="status">{nombreEstadoLote(estado)}: no se puede cargar, vender ni consumir.</p>}
      {(derivados.length > 0 || avisos.length > 0) && (
        <div className="detalle"><strong>Alcance</strong>
          {derivados.length > 0 && <p>Lotes derivados: {derivados.map((l, i) => <span key={l.id}>{i > 0 && ', '}<Link href={`/lotes/${l.id}`}>{l.codigo}</Link> ({nombreEstadoLote(l.estado).toLowerCase()}, {kg(l.saldo_kg)})</span>)}</p>}
          {avisos.map((a) => <p key={a}>{a}</p>)}
        </div>)}
      {casos.length > 0 && <ul className="historial-lote">{casos.map((c) => {
        const s = situacionCaso(c), d = textoDiferencia(c);
        return (<li key={c.id}>
          <strong>{s.texto} · {kg(c.kg)}{c.unidades != null ? ` (${c.unidades} unidades)` : ''}</strong>
          {c.lote_id !== loteId && <span className="detalle">En el lote <Link href={`/lotes/${c.lote_id}`}>{c.lote}</Link>, separado de este</span>}
          {c.lote_id === loteId && c.separado_de && <span className="detalle">Separado de <Link href={`/lotes/${c.separado_de_id}`}>{c.separado_de}</Link></span>}
          <span className="detalle">{formatoHora(c.abierto_en)} · Responsable: {c.responsable ?? '—'} · Registró: {c.abierto_por ?? '—'} · Ubicación: {c.ubicacion}</span>
          <span className="motivo-historial">{c.motivo}</span>
          <Evidencias rutas={c.evidencias} enlaces={enlaces} titulo="Evidencia" />
          {c.cerrado_en && <span className="detalle">Terminó: {formatoHora(c.cerrado_en)} · {c.cerrado_por ?? '—'} · {kg(c.kg_resultado)}{d ? ` · ${d}` : ''}</span>}
          {c.nota_cierre && <span className="motivo-historial">{c.nota_cierre}</span>}
          <Evidencias rutas={c.evidencias_cierre} enlaces={enlaces} titulo="Evidencia del reproceso" />
          <details><summary className="detalle">Historial de decisiones</summary>{c.historial.map((h) => <p key={`${h.accion}-${h.en}`} className="detalle">{formatoHora(h.en)} · {PASO[h.accion] ?? h.accion} · {h.usuario ?? '—'}</p>)}</details>
        </li>);
      })}</ul>}
      {puede && <div className="botones-decision no-imprimir">
        {abierto && (
          <details className="agregar" open><summary>Terminar reproceso</summary>
            <FormularioNoConforme loteId={loteId} boton="Terminar reproceso" accion={cerrarReproceso.bind(null, abierto.id)}>
              <label>Resultado *<select name="resultado" required defaultValue=""><option value="" disabled>Elija</option><option value="recuperado">Recuperado: vuelve a análisis</option><option value="rechazado">No recuperado: queda rechazado</option></select></label>
              <label>Peso después del reproceso (kg) *<input name="kg" required inputMode="decimal" /></label>
              <label>Qué se hizo *<textarea name="nota" required minLength={10} maxLength={300} rows={2} /></label>
              <p className="detalle">Entraron {kg(abierto.kg)}. La diferencia queda por investigar: no se ajusta el saldo ni se registra como merma.</p>
            </FormularioNoConforme></details>)}
        {estado !== 'en_reproceso' && (
          <details className="agregar"><summary>Enviar a reproceso</summary>
            <FormularioNoConforme loteId={loteId} boton="Enviar a reproceso" accion={decidirNoConforme.bind(null, loteId, 'reprocesar')}>{campos}
              <label className="casilla"><input type="checkbox" name="exige_analisis" defaultChecked /> Exigir un análisis nuevo al terminar</label></FormularioNoConforme></details>)}
        {estado !== 'en_reproceso' && estado !== 'rechazado' && (
          <details className="agregar decision-retener"><summary>Rechazar</summary>
            <FormularioNoConforme loteId={loteId} boton="Rechazar" peligro accion={decidirNoConforme.bind(null, loteId, 'rechazar')}>{campos}</FormularioNoConforme></details>)}
      </div>}
    </section>
  );
}
