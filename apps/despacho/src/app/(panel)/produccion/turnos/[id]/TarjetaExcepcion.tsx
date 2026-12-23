import FormularioAccion from '@/componentes/FormularioAccion';
import ArchivoErp from '@/app/(panel)/erp/ArchivoErp';
import { aprobarTurnoExcepcional } from '@/app/planta/acciones';
import { fechaHoraLaPaz } from '@/lib/centroControl';
import type { ExcepcionTurno } from '@/lib/excepcionTurno';

const ESTADO_LOTE_TEXTO: Record<string, string> = { liberado: 'Liberado', en_produccion: 'En producción', en_analisis: 'En análisis', retenido: 'Retenido' };

/** Aprobación excepcional de un turno histórico sin horas: resuelve solo las horas; los demás controles se cumplen todos. */
export default function TarjetaExcepcion({ turnoId, e }: { turnoId: string; e: ExcepcionTurno }) {
  const x = e.excepcion;
  return (
    <div className="rv-tarjeta" id="excepcion">
      <div className="rv-tarjeta-cabeza"><h3>Aprobación excepcional de turno histórico</h3>
        {x && <span className={`rv-insignia ${x.estado === 'aprobada' ? 'verde' : 'gris'}`}>{x.estado === 'aprobada' ? 'Aprobada' : 'Revertida'}</span>}</div>
      {x && <p className="rv-nota">«{x.motivo}» · {x.autorizado_por} · {fechaHoraLaPaz(Date.parse(x.autorizado_en))}{x.respaldo ? ` · Respaldo: ${x.respaldo}` : ''}
        {x.archivo && <> · <a href={`/produccion/turnos/excepciones/archivo/${turnoId}`} target="_blank" rel="noopener noreferrer">Ver respaldo</a></>}
        {x.revertido_en ? ` · Revertida por ${x.revertido_por ?? '—'} el ${fechaHoraLaPaz(Date.parse(x.revertido_en))}` : ''}</p>}
      <p className="rv-nota">Horas de {(e.equipos ?? []).map((q) => q.nombre).join(' y ')}: sin registro histórico. No se inventan ni valen cero.</p>
      <ul className="tl-controles">
        {(e.controles ?? []).map((c) => <li key={c.texto} className={c.ok ? 'ok' : 'falta'}><b aria-hidden="true">{c.ok ? '✓' : '✕'}</b> {c.texto}<span className="solo-lector">{c.ok ? ': cumple' : ': falta'}</span>{!c.ok && c.detalle ? <small>{c.detalle}</small> : null}</li>)}
      </ul>
      <p className="rv-nota">El turno no contará en: {(e.excluye ?? []).join(', ').toLowerCase()}. Aprobar no libera lotes ni mueve existencias.</p>
      {(e.lotes ?? []).length > 0 && <p className="rv-nota">Lotes del turno: {(e.lotes ?? []).map((l) => `${l.codigo} (${ESTADO_LOTE_TEXTO[l.estado] ?? l.estado})`).join(', ')}.</p>}
      {e.autoriza && e.puede && (
        <FormularioAccion accion={aprobarTurnoExcepcional.bind(null, turnoId)} boton="Aprobar por excepción" clase="rv-decision-form" claseBoton="boton">
          <label>Motivo<textarea name="motivo" required minLength={20} maxLength={300} rows={3} placeholder="Por qué no existen las horas de este turno (al menos 20 letras)" /></label>
          <label>Respaldo disponible<input name="respaldo" maxLength={300} placeholder="Ej. parte en papel, informe del jefe de turno" autoComplete="off" /></label>
          <ArchivoErp carpeta="turnos-excepcion" nombre="archivo" etiqueta="Documento de respaldo" />
        </FormularioAccion>
      )}
      {!e.autoriza && !x && <p className="rv-nota">Solo Gerencia o el administrador pueden aprobarlo por excepción.</p>}
      {e.autoriza && !e.puede && x?.estado !== 'aprobada' && <p className="rv-alerta-linea ambar">La excepción resuelve solo las horas: complete antes los controles que faltan.</p>}
    </div>
  );
}
