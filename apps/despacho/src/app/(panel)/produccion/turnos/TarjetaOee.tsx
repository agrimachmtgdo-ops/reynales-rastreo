import { claseOee, duracionTexto, pctOee, type Oee } from '@/lib/oee';
import { horaBolivia } from '@/lib/turnos';

const kg = (n: number | null | undefined) => `${Math.round(Number(n ?? 0)).toLocaleString('es-BO')} kg`;

/** T2c: OEE del turno (diseño «Turnos T2c - paradas con hora y OEE»): disponibilidad × desempeño × calidad. */
export default function TarjetaOee({ o, desde, hasta }: { o: Oee; desde?: string | null; hasta?: string | null }) {
  return (
    <div className="tarjeta oee-tarjeta">
      <div className="oee-cabeza">
        <h2>OEE del turno</h2>
        <small>Turno real {desde ? horaBolivia(desde) : ''} – {hasta ? horaBolivia(hasta) : 'ahora'} · {duracionTexto(o.real_min)}</small>
      </div>
      <div className="oee-cifras">
        <div><small>Disponibilidad</small><strong>{pctOee(o.disponibilidad_pct)}</strong>
          <span>{duracionTexto(o.marcha_min)} de {duracionTexto(o.planificado_min)} en marcha</span></div>
        <div><small>Desempeño</small><strong>{pctOee(o.desempeno_pct)}</strong>
          <span>{o.con_capacidad ? `${kg(o.envasado_kg)} de ${kg(o.posible_kg)} posibles` : 'Falta la capacidad de la línea (Catálogos → Planta)'}</span></div>
        <div><small>Calidad</small><strong>{pctOee(o.calidad_pct)}</strong>
          <span>{Number(o.no_conforme_kg) > 0 ? `${kg(o.no_conforme_kg)} a descarte o reproceso` : 'Sin mermas a descarte ni reproceso'}</span></div>
        <div className={`oee-total ${claseOee(o.oee)}`}><small>OEE</small><strong>{pctOee(o.oee)}</strong>
          <span>{o.oee == null ? 'Sin desempeño no se calcula' : `${pctOee(o.disponibilidad_pct).replace(' %', '')} × ${pctOee(o.desempeno_pct).replace(' %', '')} × ${pctOee(o.calidad_pct).replace(' %', '')}`}</span></div>
      </div>
      <p className="ayuda">
        Paradas: {duracionTexto(o.no_planificada_min)} no planificadas · {duracionTexto(o.externa_min)} externas · {duracionTexto(o.planificada_min)} planificadas (no restan).
        Tiempo planificado = turno real menos paradas planificadas. Desempeño = kg envasados ÷ (capacidad{o.capacidad_kg_h ? ` ${Number(o.capacidad_kg_h).toLocaleString('es-BO')} kg/h` : ''} × horas en marcha).
        {o.parada_abierta || o.en_curso ? ' Con el turno o una parada en curso, el OEE se calcula hasta ahora.' : ''}
      </p>
    </div>
  );
}
