import { claseOee, duracionTexto, pctOee, type Oee } from '@/lib/oee';
import { oeeImposible } from '@/lib/revisionTurno';

const kg = (n: number | null | undefined) => `${Math.round(Number(n ?? 0)).toLocaleString('es-BO')} kg`;

/**
 * OEE del turno: disponibilidad × desempeño × calidad, con la misma duración del resto de la pantalla (obs. 37).
 * Si algún factor pasa de 100 % el OEE no se muestra: queda como alerta roja. La fórmula nombra lo que de verdad usa
 * (al silo en harina, envasado en soya).
 */
export default function TarjetaOee({ o, horario, alSilo = false, provisional = [] }: { o: Oee & { imposible?: boolean }; horario: string; alSilo?: boolean; /** Por qué todavía no es definitivo. */ provisional?: string[] }) {
  const prov = provisional.length > 0 && !oeeImposible(o) && o.oee != null;
  const imposible = oeeImposible(o);
  const salida = alSilo ? 'kg al silo' : 'kg envasados';
  const factores = [
    { nombre: 'Disponibilidad', v: o.disponibilidad_pct, detalle: `${duracionTexto(o.marcha_min)} en marcha de ${duracionTexto(o.planificado_min)}` },
    { nombre: 'Desempeño', v: o.desempeno_pct, detalle: o.con_capacidad ? `${kg(o.envasado_kg)} de ${kg(o.posible_kg)} posibles` : 'Falta la capacidad de la línea' },
    { nombre: 'Calidad', v: o.calidad_pct, detalle: Number(o.no_conforme_kg) > 0 ? `${kg(o.no_conforme_kg)} a descarte o reproceso` : 'Sin descarte ni reproceso' },
  ];
  return (
    <div className="rv-tarjeta rv-oee">
      <div className="rv-tarjeta-cabeza">
        <h3>OEE del turno</h3>
        <span className={`rv-insignia ${imposible ? 'rojo' : o.oee == null || prov ? 'gris' : claseOee(o.oee) || 'gris'}`}>
          {prov ? 'Provisional · ' : ''}{imposible ? 'No se calcula' : o.oee == null ? 'Sin desempeño' : pctOee(o.oee)}
        </span>
      </div>
      <p className="rv-nota">Turno {horario} · {duracionTexto(o.real_min)}{o.parada_abierta || o.en_curso ? ' · calculado hasta ahora' : ''}</p>
      {prov && <p className="rv-alerta-linea ambar">OEE provisional: {provisional.join(', ')}.</p>}
      <div className="rv-oee-factores">
        {factores.map((f) => (
          <div key={f.nombre} className={f.v != null && Number(f.v) > 100.05 ? 'rojo' : undefined}>
            <small>{f.nombre}</small><strong>{pctOee(f.v)}</strong><span>{f.detalle}</span>
          </div>
        ))}
      </div>
      {imposible && (
        <p className="rv-alerta-linea rojo">Un factor pasa de 100 %, y eso no es posible: el OEE no se muestra hasta corregir el horómetro, las paradas o la capacidad.</p>
      )}
      <details className="rv-ayuda">
        <summary>Cómo se calcula</summary>
        <p>Tiempo planificado = turno menos paradas planificadas. Disponibilidad = en marcha ÷ planificado. Desempeño = {salida} ÷ (capacidad
          {o.capacidad_kg_h ? ` ${Number(o.capacidad_kg_h).toLocaleString('es-BO')} kg/h` : ''} × horas en marcha). Calidad = ({salida} − descarte y reproceso) ÷ {salida}.
          Paradas dentro del turno: {duracionTexto(o.no_planificada_min)} no planificadas · {duracionTexto(o.externa_min)} externas · {duracionTexto(o.planificada_min)} planificadas.</p>
      </details>
    </div>
  );
}
