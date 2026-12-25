import Link from 'next/link';
import { fechaHoraBo } from '@/lib/fechas';
import { presentacionTexto, type Presentacion } from '@/lib/turnos';
import { PRESENTACIONES_KG, TEXTO_CALIDAD, calidadSilo, sellos, unidadesTeoricas, type EstadoSilo, type GrupoCalidad, type Operacion, type SiloExistencia } from '@/lib/existenciasSilos';
import Sellos from './Sellos';

export const kilos = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const toneladas = (n: number) => `${(n / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 })} t`;

function control(s: SiloExistencia): string {
  const c = s.control;
  if (!c) return 'Nunca se contó';
  return `${c.tipo === 'cierre' ? (c.comprobado ? 'Vacío comprobado' : 'Declarado vacío, sin comprobar') : `${kilos(Number(c.fisico_kg))} contados`} · ${fechaHoraBo(c.en)}${c.posteriores ? `, con ${c.posteriores} ${c.posteriores === 1 ? 'movimiento' : 'movimientos'} después` : ''}`;
}

/** Barra de llenado. Lo que pasa de la capacidad se dibuja aparte: nunca se recorta en 100 %. */
function Barra({ pct }: { pct: number }) {
  const total = Math.max(pct, 100);
  return (
    <div className="ex-barra" role="img" aria-label={`Ocupación en libros: ${Math.round(pct)} % de la capacidad${pct > 100 ? ', pasa lo que cabe' : ''}`}>
      <i style={{ width: `${(Math.min(pct, 100) / total) * 100}%` }} />{pct > 100 && <b style={{ width: `${((pct - 100) / total) * 100}%` }} />}
    </div>
  );
}

/** Un silo de harina: saldo en libros, ocupación, Calidad y últimos hechos. Sin dato, lo dice; nunca pone cero por un error. */
export default function TarjetaSilo({ silo: s, estado: e, elegido, operacion, enlace }: { silo: SiloExistencia; estado: EstadoSilo; elegido: boolean; operacion: Operacion | null; enlace: string }) {
  const sin = e.existencia === 'sin_informacion', c = calidadSilo(s.lotes), pct = e.ocupacion_pct, saldo = Number(s.saldo_kg);
  const calidad = (['liberada', 'analisis', 'retenida'] as GrupoCalidad[]).filter((g) => c[g] > 0);
  const tono = e.exceso_kg > 0 ? 'rojo' : e.conciliar.length ? 'naranja' : e.existencia === 'estimada' ? 'oro' : 'verde';
  return (
    <article className={`mz-tarjeta ex-silo ex-${tono}`} aria-labelledby={`ex-${s.id}`}>
      <header><h2 id={`ex-${s.id}`}>{s.codigo}</h2><p className="mz-gris">{s.producto ?? s.nombre ?? 'Sin producto asignado'}</p></header>
      <Sellos lista={sellos(e, operacion)} />
      <div className="ex-saldo">{sin ? <strong>Sin dato</strong> : <><strong>{kilos(saldo)}</strong><span>{toneladas(saldo)} en libros</span></>}</div>
      {pct != null && <div className="ex-ocupacion"><Barra pct={pct} /><span>{Math.round(pct)} % de su capacidad{e.exceso_kg > 0 && <strong> · sobran {kilos(e.exceso_kg)}</strong>}</span></div>}
      {e.conciliar.length > 0 && <ul className="ex-motivos">{e.conciliar.map((m) => <li key={m}>{m}</li>)}</ul>}
      <dl className="ex-datos">
        <div><dt>Capacidad {s.capacidad_tipo === 'comprobada' ? 'comprobada' : 'provisional'}</dt><dd>{s.capacidad_kg ? kilos(Number(s.capacidad_kg)) : 'Sin cargar'}</dd></div>
        <div><dt>Capacidad libre estimada</dt><dd>{e.libre_kg == null ? 'Sin dato' : e.exceso_kg > 0 ? 'Ninguna' : `${kilos(e.libre_kg)}${e.conciliar.length ? ', por comprobar' : ''}`}</dd></div>
        <div><dt>Confianza del saldo</dt><dd>{e.confianza.nivel}<small>{e.confianza.motivo}</small></dd></div>
        {s.lotes && <div><dt>Calidad{sin ? '' : ` · ${s.lotes.length} ${s.lotes.length === 1 ? 'lote' : 'lotes'}`}</dt><dd>{calidad.length === 0 ? 'Sin lotes con saldo' : calidad.map((g) => <span key={g} className="ex-linea">{TEXTO_CALIDAD[g].texto}: {kilos(c[g])}</span>)}
          {c.sin_control > 0 && <span className="ex-linea ex-alerta">{kilos(c.sin_control)} entraron después del análisis</span>}</dd></div>}
      </dl>
      <details className="ex-mas"><summary>Equivalencia y últimos movimientos</summary><dl className="ex-datos">
        <div><dt>Equivale, en teoría, a</dt><dd>{sin ? 'Sin dato' : PRESENTACIONES_KG.map(([n, k], i) => <span key={n} className={i ? 'ex-linea ex-menor' : 'ex-linea'}>{unidadesTeoricas(saldo, k).toLocaleString('es-BO')} {n}</span>)}</dd></div>
        <div><dt>Último ingreso de producción</dt><dd>{s.ultimo_ingreso ? `${kilos(Number(s.ultimo_ingreso.kg))} · ${fechaHoraBo(s.ultimo_ingreso.en)}` : 'Ninguno'}</dd></div>
        <div><dt>Último envasado</dt><dd>{s.ultimo_envasado ? `${Number(s.ultimo_envasado.unidades).toLocaleString('es-BO')} × ${presentacionTexto(s.ultimo_envasado.presentacion as Presentacion)} · ${fechaHoraBo(s.ultimo_envasado.en)}` : 'Ninguno'}</dd></div>
        <div><dt>Último control físico</dt><dd>{control(s)}</dd></div>
      </dl></details>
      <Link className="boton secundario" href={enlace} aria-current={elegido || undefined}>Ver movimientos<span className="solo-lector"> de {s.codigo}</span></Link>
    </article>
  );
}
