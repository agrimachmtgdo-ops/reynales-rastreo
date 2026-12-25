import Link from 'next/link';
import { fechaHoraBo } from '@/lib/fechas';
import { presentacionTexto, type Presentacion } from '@/lib/turnos';
import { TEXTO_CALIDAD, calidadSilo, sellos, type EstadoSilo, type GrupoCalidad, type SiloExistencia } from '@/lib/existenciasSilos';

export const kilos = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const toneladas = (n: number) => `${(n / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 })} t`;

function control(s: SiloExistencia): string {
  const c = s.control;
  if (!c) return 'Nunca se contó';
  return `${c.tipo === 'cierre' ? 'Declarado vacío' : `${kilos(Number(c.fisico_kg))} contados`} · ${fechaHoraBo(c.en)}${c.posteriores ? `, con ${c.posteriores} ${c.posteriores === 1 ? 'movimiento' : 'movimientos'} después` : ''}`;
}

/** Un silo de harina: saldo en libros, ocupación, Calidad y últimos hechos. Sin dato, lo dice; nunca pone cero por un error. */
export default function TarjetaSilo({ silo: s, estado: e, elegido }: { silo: SiloExistencia; estado: EstadoSilo; elegido: boolean }) {
  const sin = e.existencia === 'sin_informacion', c = calidadSilo(s.lotes), pct = e.ocupacion_pct;
  const calidad = (['liberada', 'analisis', 'retenida'] as GrupoCalidad[]).filter((g) => c[g] > 0);
  return (
    <article className={`mz-tarjeta ex-silo${e.exceso_kg > 0 ? ' ex-pasado' : ''}`} aria-labelledby={`ex-${s.id}`}>
      <header><h2 id={`ex-${s.id}`}>{s.codigo}</h2>{s.nombre && s.nombre !== s.codigo && <p className="mz-gris">{s.nombre}</p>}</header>
      <p className="ex-sellos">{sellos(e).map((x) => <span key={x.texto} className={`mz-sello ${x.clase}`}>{x.texto}</span>)}</p>
      <div className="ex-saldo">{sin ? <strong>Sin dato</strong> : <><strong>{kilos(Number(s.saldo_kg))}</strong><span>{toneladas(Number(s.saldo_kg))} en libros</span></>}</div>
      {pct != null && (
        <div className="ex-ocupacion"><div className="ex-barra" role="img" aria-label={`Ocupación en libros: ${Math.round(pct)} % de la capacidad`}><i style={{ width: `${Math.min(pct, 100)}%` }} /></div>
          <span>{Math.round(pct)} % de {kilos(Number(s.capacidad_kg))}</span></div>
      )}
      {e.conciliar.length > 0 && <ul className="ex-motivos">{e.conciliar.map((m) => <li key={m}>{m}</li>)}</ul>}
      <dl className="ex-datos">
        <div><dt>Capacidad nominal</dt><dd>{s.capacidad_kg ? kilos(Number(s.capacidad_kg)) : 'Sin cargar'}</dd></div>
        <div><dt>Capacidad libre estimada</dt><dd>{e.libre_kg == null ? 'Sin dato' : e.exceso_kg > 0 ? `Ninguna, sobran ${kilos(e.exceso_kg)}` : `${kilos(e.libre_kg)}${e.conciliar.length ? ', por comprobar' : ''}`}</dd></div>
        <div><dt>Equivale en sacos de 50 kg</dt><dd>{e.sacos == null ? 'Sin dato' : `${e.sacos.toLocaleString('es-BO')} teóricos`}</dd></div>
        <div><dt>Lotes abiertos</dt><dd>{sin ? 'Sin dato' : s.lotes.length}</dd></div>
        <div><dt>Calidad</dt><dd>{calidad.length === 0 ? 'Sin lotes con saldo' : calidad.map((g) => <span key={g} className="ex-linea">{TEXTO_CALIDAD[g].texto}: {kilos(c[g])}</span>)}
          {c.sin_control > 0 && <span className="ex-linea ex-alerta">{kilos(c.sin_control)} entraron después del análisis</span>}</dd></div>
        <div><dt>Último ingreso de producción</dt><dd>{s.ultimo_ingreso ? `${kilos(Number(s.ultimo_ingreso.kg))} · ${fechaHoraBo(s.ultimo_ingreso.en)}` : 'Ninguno'}</dd></div>
        <div><dt>Último envasado</dt><dd>{s.ultimo_envasado ? `${Number(s.ultimo_envasado.unidades).toLocaleString('es-BO')} × ${presentacionTexto(s.ultimo_envasado.presentacion as Presentacion)} · ${fechaHoraBo(s.ultimo_envasado.en)}` : 'Ninguno'}</dd></div>
        <div><dt>Último control físico</dt><dd>{control(s)}</dd></div>
      </dl>
      <Link className="boton secundario" href={`?silo=${s.id}#movimientos`} aria-current={elegido || undefined}>Ver movimientos<span className="solo-lector"> de {s.codigo}</span></Link>
    </article>
  );
}
