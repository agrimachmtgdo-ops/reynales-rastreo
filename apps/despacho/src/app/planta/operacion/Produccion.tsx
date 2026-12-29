'use client';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { ORIGEN_FACTOR, duracion, produccionPorMaquina, relojYApertura, type TurnoOp } from '@/lib/operacionTurno';
import { fechaBo } from '@/lib/fechas';
import { Seccion, kg } from './comun';

const num = (n: number, d = 2) => n.toLocaleString('es-BO', { maximumFractionDigits: d });

/** Producción de cada extrusora, con el origen de cada dato y la cuenta a la vista. Nada de esto es una medición. */
export default function Produccion({ d, factor, abierto, hasta, total }: { d: TurnoOp; factor: number | null; abierto: string | null; hasta: number; total: { kg: number | null; falta: string | null } }) {
  const p = produccionPorMaquina(d.equipos, d.marcha, factor, hasta);
  if (!p.length) return null;
  const f = d.factor, firmadas = p.some((x) => x.de_cierre), horas = (x: (typeof p)[number]) => (x.horas == null ? null : x.de_cierre ? `${num(x.horas)} h` : duracion(x.marcha_min!));
  const filas: [string, (x: (typeof p)[number]) => React.ReactNode][] = [
    ['Capacidad nominal', (x) => (x.capacidad ? `${num(x.capacidad, 0)} kg/h` : 'Sin configurar')],
    ['Factor operativo', () => (factor ? num(factor) : 'Sin configurar')],
    ['Capacidad efectiva', (x) => (x.efectiva ? `${num(x.efectiva, 0)} kg/h` : '—')],
    ['Inicio real', (x) => (x.inicio ? <>{horaLaPaz(x.inicio)}{x.continua && <small>venía en marcha</small>}</> : 'Sin registro')],
    [firmadas ? 'Horas firmadas al cerrar' : 'Horas efectivas', (x) => horas(x) ?? 'Sin registro'],
    ['Paradas', (x) => (x.parada_min == null ? 'Sin registro' : x.paradas ? `${x.paradas} · ${duracion(x.parada_min)}` : 'Ninguna')],
    ['Producción estimada', (x) => (x.estimada_kg == null ? 'Sin datos' : <b>{kg(x.estimada_kg, 0)}</b>)],
    ['Producción comprobada', () => 'Sin medición individual'],
  ];
  return (
    <Seccion id="ot-produccion" titulo="Producción por extrusora" estado={<small>{total.kg == null ? total.falta : `Línea: ${kg(total.kg, 0)} estimados`}</small>}>
      <table className="ot-comparar"><thead><tr><th scope="col"><span className="solo-lector">Dato</span></th>{p.map((x) => <th key={x.id} scope="col">{x.nombre}</th>)}</tr></thead>
        <tbody>{filas.map(([t, v]) => <tr key={t}><th scope="row">{t}</th>{p.map((x) => <td key={x.id}>{v(x)}</td>)}</tr>)}</tbody></table>
      {f && <p className="ayuda">Factor {f.valor != null ? num(Number(f.valor)) : 'sin configurar'}: viene de {f.origen === 'configuracion' ? 'la ' : 'un '}{ORIGEN_FACTOR[f.origen]}{f.desde ? ` del ${fechaBo(f.desde)}` : ''}{f.fijado ? ', fijado al abrir el turno' : ''}.{f.fijado && f.linea != null && Number(f.linea) !== Number(f.valor) ? ` La línea usa ahora ${num(Number(f.linea))}; este turno conserva el suyo.` : ''}</p>}
      <details className="ot-historial"><summary>Cómo se calcula y por qué no es el tiempo desde la apertura</summary>
        <ul>
          {p.map((x) => { const r = abierto && !x.de_cierre ? relojYApertura(d.marcha, x.id, abierto, hasta) : null; return (
            <li key={x.id}><span><b>{x.nombre}:</b> {x.estimada_kg == null ? 'faltan sus horas o su capacidad.' : `${horas(x)} × ${num(x.capacidad!, 0)} kg/h × ${num(factor!)} = ${kg(x.estimada_kg, 0)}.`}</span>
              {r && <small>Desde la apertura pasaron {duracion(r.desde_apertura)}. {[r.antes ? `Ya marchaba ${duracion(r.antes)} antes de abrir, desde la entrega del turno anterior: se suman aquí y no en aquel turno` : '', r.parada ? `Estuvo parada ${duracion(r.parada)}: no producen` : '',
                r.sin_anotar ? `Pasaron ${duracion(r.sin_anotar)} hasta su primer registro` : '', r.terminada ? `Terminó hace ${duracion(r.terminada)}` : ''].filter(Boolean).join('. ') || 'Coincide con la marcha'}.</small>}</li>); })}
          <li><small>La producción comprobada de la línea se conoce al envasar o al cerrar el lote del silo. Los horómetros siguen en pruebas y no están instalados: ninguna hora sale de ellos.</small></li>
        </ul></details>
    </Seccion>
  );
}
