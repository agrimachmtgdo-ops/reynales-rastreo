import Link from 'next/link';
import LotesHis from './LotesHis';
import { conflictosHis, detalleTurnoHis, rangoKg, rastroDeclaracion, silosDelTurno, type ConciliacionHisExt } from '@/lib/conciliacionHis';
import { fechaHoraBo } from '@/lib/fechas';
import { kg1 } from '@/lib/revisionHise';
import './conciliacionHis.css';

const dia = (f: string) => f.split('-').reverse().slice(0, 2).join('/');

/**
 * Todos los turnos que esperan declaración de HIS-EXT frente a los saldos de hoy. Consulta: no reserva ni descuenta, y lo
 * desconocido no pasa a cero ni a soya. La usan «Revisar turno» y la conciliación de silos.
 */
export default function ConciliacionHis({ c, turnoId }: { c: ConciliacionHisExt; /** Turno que se está revisando. */ turnoId?: string }) {
  const p = c.proyeccion, his = c.his.silo ?? 'HIS-EXT', soya = c.soya.silo ?? 'Soya';
  if (!c.turnos.length && !c.regularizados.length && !c.abiertos?.length) return null;
  // Un silo de soya por renglón: el que confirmó cada turno. Sin la migración nueva sigue el dato único de antes.
  const silos = c.silos?.length ? c.silos : null;
  return (
    <div className="ch">
      {c.turnos.length > 0 && (<>
        {conflictosHis(c).map((t) => <p key={t} className="mensaje-aviso">{t}</p>)}
        <dl className="ch-cifras">
          <div><dt>Falta asignar</dt><dd className="ch-falta">{kg1(c.total_kg)}</dd><dd className="ch-nota">Consumo de {c.turnos.length === 1 ? '1 turno' : `${c.turnos.length} turnos`}, sin origen declarado</dd></div>
          <div><dt>{his} en libros</dt><dd>{kg1(c.his.saldo_kg)}</dd><dd className="ch-nota">{c.conteo_his ? `Conteo físico: ${kg1(c.conteo_his.kg)}, ${fechaHoraBo(c.conteo_his.en)}` : 'Sin conteo físico'}</dd></div>
          {silos ? silos.map((s) => <div key={s.silo}><dt>{s.silo} en libros</dt><dd>{kg1(s.saldo_kg)}</dd><dd className="ch-nota">Le faltaría descontar hasta {kg1(s.falta_kg)}</dd></div>)
            : <div><dt>{soya} en libros</dt><dd>{kg1(c.soya.saldo_kg)}</dd><dd className="ch-nota">Antes de lo que falta asignar</dd></div>}
          {Number(c.sin_silo_kg ?? 0) > 0 && <div><dt>Sin silo confirmado</dt><dd className="ch-falta">{kg1(Number(c.sin_silo_kg))}</dd><dd className="ch-nota">No se carga a ningún silo</dd></div>}
        </dl>
        {c.fondo && <LotesHis lotes={c.fondo} titulo="El saldo de HIS-EXT es uno solo para todos los turnos" />}
        <h4>Turnos cerrados por declarar, del más antiguo al más nuevo</h4>
        <ol className="ch-turnos">
          {c.turnos.map((t) => (
            <li key={t.turno_id} className={t.turno_id === turnoId ? 'actual' : undefined}>
              <div><strong>{t.turno_id === turnoId ? <>{t.turno ?? 'Turno'} del {dia(t.fecha)} (este turno)</> : <Link href={`/produccion/turnos/${t.turno_id}#his-ext`}>{t.turno ?? 'Turno'} del {dia(t.fecha)}</Link>}</strong><small>{detalleTurnoHis(t)}{t.soya?.length ? ` · soya de ${silosDelTurno(t)}` : ''}</small>{t.excepcion && <small>Entregado con excepción: {t.excepcion.responsable}, hasta el {fechaHoraBo(t.excepcion.plazo)}{t.excepcion.vencida ? ' (vencida)' : ''}</small>}</div>
              <div className="ch-kg"><strong>{kg1(t.pendiente_kg)}</strong><small>{Number(t.his_max_kg) > 0 ? `hasta ${kg1(t.his_max_kg)} de ${his}` : `sin saldo en ${his}`}</small></div>
            </li>
          ))}
        </ol>
        <h4>Saldos al terminar de declarar</h4>
        <dl className="ch-cifras">
          <div><dt>{his}</dt><dd>{rangoKg(p.his_min, p.his_max)}</dd></div>
          {silos ? silos.map((s) => <div key={s.silo}><dt>{s.silo}</dt><dd>{rangoKg(s.min_kg, s.max_kg)}</dd></div>) : <div><dt>{soya}</dt><dd>{rangoKg(p.soya_min, p.soya_max)}</dd></div>}
          <div><dt>{(silos?.length ?? 1) > 1 ? 'Todos juntos' : 'Los dos juntos'}</dt><dd>{kg1(p.suma)}</dd><dd className="ch-nota">No depende de cuál se usó</dd></div>
        </dl>
        <p className="ch-nota">Nada se reserva ni se descuenta hasta que cada turno declare. Mientras falte declarar, no apruebe ajustes de conteo de {his} ni de {soya}: la diferencia se descontaría dos veces.</p>
      </>)}
      {(c.abiertos?.length ?? 0) > 0 && <p className="ch-nota">{c.abiertos!.length === 1 ? 'Hay 1 turno en curso' : `Hay ${c.abiertos!.length} turnos en curso`} que declara al entregarse: {c.abiertos!.map((t) => `${t.turno ?? 'Turno'} del ${dia(t.fecha)}`).join(', ')}. No se suma a lo que falta asignar.</p>}
      {c.regularizados.length > 0 && (
        <details className="rv-ayuda" open={!c.turnos.length || undefined}><summary>Declaraciones hechas ({c.regularizados.length})</summary>
          <ul className="ch-hechas">{c.regularizados.map((r) => {
            const q = rastroDeclaracion(r);
            return <li key={r.en}><strong>{r.turno ?? 'Turno'} del {dia(r.fecha)}: {Number(r.datos.kg) > 0 ? kg1(r.datos.kg) : 'no usó HIS-EXT'}</strong> · {r.por ?? 'Planta'}, {fechaHoraBo(r.en)}
              <small>{q.texto}</small>{q.nota && <small className="ch-aviso">{q.nota}</small>}</li>;
          })}</ul></details>
      )}
    </div>
  );
}
