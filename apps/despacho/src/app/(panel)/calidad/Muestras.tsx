import Link from 'next/link';
import { claseRojoFenol, nombreRojoFenol, textoValor } from '@/lib/calidad';
import type { MuestraRojo, MuestraSeleccion } from '@/lib/calidadOperativaServidor';
import { fechaHoraBo } from '@/lib/fechas';

const cifra = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 4 });

/** Archivos con su enlace de 30 minutos. */
export function Archivos({ rutas, enlaces, texto }: { rutas: string[]; enlaces: Record<string, string>; texto: string }) {
  if (!rutas.length) return null;
  return <p className="detalle">{rutas.map((r, i) => <span key={r}>{i > 0 && ' · '}{enlaces[r] ? <a href={enlaces[r]} target="_blank" rel="noreferrer">{texto} {i + 1}</a> : `${texto} ${i + 1} (sin enlace)`}</span>)}</p>;
}

function Pie({ m }: { m: MuestraRojo | MuestraSeleccion }) {
  return (
    <>
      <p className="detalle">Muestra {fechaHoraBo(m.tomada_en ?? m.creado_en)} · registró {m.usuario?.nombre ?? '—'} el {fechaHoraBo(m.creado_en)} · {m.lote ? `lote ${m.lote.codigo}` : 'sin lote todavía'}</p>
      {m.tardio_motivo && <p className="detalle">Registro tardío: {m.tardio_motivo}</p>}
      {m.nota && <p className="detalle">Nota: {m.nota}</p>}
      {m.correccion_motivo && <p className="detalle">Corrige una versión anterior: {m.correccion_motivo}</p>}
    </>
  );
}

/** Muestras de rojo fenol y de selección, con las versiones corregidas a la vista. */
export function ListaMuestras({ rojo = [], seleccion = [], enlaces = {}, corregir }: { rojo?: MuestraRojo[]; seleccion?: MuestraSeleccion[]; enlaces?: Record<string, string>; corregir?: (id: string) => string | null }) {
  const corregidas = new Set([...rojo, ...seleccion].map((m) => m.corrige_id).filter(Boolean));
  if (!rojo.length && !seleccion.length) return <p className="cal-nada">Todavía no hay muestras.</p>;
  const boton = (id: string) => { const h = !corregidas.has(id) && corregir?.(id); return h ? <Link className="boton secundario boton-chico" href={h}>Corregir</Link> : null; };
  return (
    <ul className="cal-linea">
      {rojo.map((m) => (
        <li key={m.id} className={corregidas.has(m.id) ? 'cal-tachado' : undefined}>
          <div className="fila-calidad"><strong>Rojo fenol{m.equipo ? ` · ${m.equipo.nombre}` : ''}</strong><span className={`etiqueta-estado ${claseRojoFenol(m.resultado)}`}>{nombreRojoFenol(m.resultado)}</span>{corregidas.has(m.id) && <span className="etiqueta-estado gris">Corregida</span>}{boton(m.id)}</div>
          {(m.temperatura_c !== null || m.humedad_pct !== null || m.aspecto) && <p>{[m.temperatura_c !== null && `${cifra(m.temperatura_c)} °C`, m.humedad_pct !== null && `humedad ${cifra(m.humedad_pct)} %`, m.aspecto].filter(Boolean).join(' · ')}</p>}
          <Pie m={m} /><Archivos rutas={m.fotos} enlaces={enlaces} texto="Foto" />
        </li>
      ))}
      {seleccion.map((m) => (
        <li key={m.id} className={corregidas.has(m.id) ? 'cal-tachado' : undefined}>
          <div className="fila-calidad"><strong>Selección · {m.punto}</strong><span className={`etiqueta-estado ${m.evaluacion === 'conforme' ? 'ok' : 'alerta'}`}>{m.evaluacion === 'conforme' ? 'Conforme' : 'Desviada'}</span>{corregidas.has(m.id) && <span className="etiqueta-estado gris">Corregida</span>}{boton(m.id)}</div>
          <p>{m.limites.map((l) => `${l.nombre} ${textoValor({ tipo: 'numero', unidad: l.unidad }, m.valores[l.id])}${m.fuera_limite.includes(l.nombre) ? ' (fuera de límite)' : ''}`).join(' · ')}</p>
          <Pie m={m} />
        </li>
      ))}
    </ul>
  );
}
