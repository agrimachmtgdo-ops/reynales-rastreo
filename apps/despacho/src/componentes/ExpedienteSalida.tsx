import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { ORIGEN_SALIDA, type SalidaPorRegularizar } from '@/lib/calidadSalidas';
import './salidas.css';

/** Datos de una salida sin autorización: la hora real y la del registro van por separado; lo original no se cambia. */
export default function ExpedienteSalida({ s }: { s: SalidaPorRegularizar }) {
  return (
    <dl className="expediente-salida">
      <dt>Origen</dt><dd>{ORIGEN_SALIDA[s.origen]}</dd>
      <dt>Salió</dt><dd>{s.salida_efectiva ? fechaHoraBo(s.salida_efectiva) : s.viaje ? `Sin registrar. El viaje figura iniciado ${fechaHoraBo(s.viaje)}` : 'Sin registrar'}</dd>
      {!s.calculada && <><dt>Registró</dt><dd>{s.registro ?? 'Sin identificar'} · {fechaHoraBo(s.registrada_en)}</dd></>}
      {s.responsable_salida && <><dt>Responsable de la salida</dt><dd>{s.responsable_salida}</dd></>}
      <dt>Incumplió</dt><dd>{s.condiciones.join(' · ')}</dd>
      {s.motivo && <><dt>Qué pasó</dt><dd>{s.motivo}</dd></>}
      <dt>Conductor</dt><dd>{s.conductor ?? 'Sin registrar'}</dd>
      <dt>Evidencia</dt>
      <dd>{s.evidencias.length === 0 ? <strong className="texto-alerta">Falta</strong> : s.evidencias.map((e, i) => (
        <span key={e.id} className="expediente-evidencia"><a href={`/porteria/evidencia/${s.id}?archivo=${e.id}`} target="_blank" rel="noreferrer">Archivo {i + 1}</a> {e.por ?? ''} · {fechaHoraBo(e.en)}{e.nota ? ` · ${e.nota}` : ''}</span>
      ))}</dd>
      {!s.calculada && s.estado !== 'regularizado' && <><dt>Regulariza</dt><dd>{s.responsable ?? 'Nadie lo tomó'}{s.plazo ? ` · plazo ${fechaBo(s.plazo)}` : ''}{s.fuera_de_plazo ? <strong className="texto-alerta"> · fuera de plazo</strong> : null}</dd></>}
      {s.estado === 'regularizado' && <><dt>Cierre</dt><dd>{s.cerro ?? 'Sin identificar'} · {fechaHoraBo(s.cerrada_en)} · {s.nota_cierre}
        {s.referencia ? ` · ${s.referencia}` : ''}{s.documento ? <> · <a href={`/porteria/evidencia/${s.id}`} target="_blank" rel="noreferrer">Documento de cierre</a></> : null}</dd></>}
    </dl>
  );
}
