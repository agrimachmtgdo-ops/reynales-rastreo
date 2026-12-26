'use client';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { CLASE_TIEMPO, duracion, type ClaseTiempo, type DesempenoOp } from '@/lib/operacionTurno';
import { Etiqueta, Seccion } from './comun';

/** Paradas del turno, cada minuto en una sola clase. Prepara los indicadores; no presenta un OEE mientras falten mediciones. */
export default function Desempeno({ v, harina }: { v: DesempenoOp; harina: boolean }) {
  const titulo = (c: ClaseTiempo) => (harina ? CLASE_TIEMPO[c].titulo : CLASE_TIEMPO[c].titulo.replace('extrusora', 'máquina'));
  const min: Record<ClaseTiempo, number> = { marcha: v.marcha_completa_min, individual: v.parada_individual_min, simultanea: v.parada_simultanea_min, total: v.parada_total_min, sin_registro: v.sin_registro_min };
  // Con una sola máquina, su parada es la de la línea: las otras dos clases no existen.
  const clases = (Object.keys(CLASE_TIEMPO) as ClaseTiempo[]).filter((c) => v.maquinas > 1 || (c !== 'individual' && c !== 'simultanea')), ratos = v.intervalos.filter((x) => x.clase !== 'marcha');
  return (
    <Seccion id="ot-paradas" titulo="Paradas y desempeño" plegada estado={<small>{v.observado_min ? `${duracion(v.linea_detenida_min)} con la línea detenida` : 'Sin marcha anotada'}</small>}>
      {v.observado_min > 0 && <>
        <div className="ot-tiempo" aria-hidden="true">{clases.filter((c) => min[c] > 0).map((c) => <i key={c} className={c} style={{ flexGrow: min[c] }} />)}</div>
        <ul className="ot-lista">{clases.map((c) => <li key={c}><div className="ot-fila"><div><b>{v.maquinas === 1 && c === 'marcha' ? 'En marcha' : titulo(c)}</b><small>{v.maquinas === 1 ? (c === 'total' ? 'La línea tiene una sola máquina' : '') : CLASE_TIEMPO[c].ayuda}</small></div><strong>{duracion(min[c])}</strong></div></li>)}</ul>
        <p className="ot-resumen">Suman {duracion(v.observado_min)}, el tiempo observado: ningún minuto se cuenta dos veces. {v.capacidad_reducida_min > 0 ? `Hubo capacidad reducida durante ${duracion(v.capacidad_reducida_min)}, equivalentes a ${duracion(v.capacidad_reducida_equivalente_min)} de línea completa.` : 'Sin reducción parcial de capacidad.'}</p>
        {ratos.length > 0 && <details className="ot-historial"><summary>Rato por rato ({ratos.length})</summary><ul>{ratos.map((x) => <li key={x.desde}><span><b>{horaLaPaz(x.desde)} a {horaLaPaz(x.hasta)}</b> · {titulo(x.clase).toLowerCase()}</span><small>{duracion(x.minutos)}</small></li>)}</ul></details>}
      </>}
      <div className="ot-oee"><b>OEE</b> <Etiqueta clase="gris">Sin bases suficientes: no se presenta</Etiqueta><ul>{v.oee.faltan.map((x) => <li key={x}>{x}</li>)}</ul></div>
    </Seccion>
  );
}
