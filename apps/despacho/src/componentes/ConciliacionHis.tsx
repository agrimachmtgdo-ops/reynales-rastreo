import Link from 'next/link';
import { conflictosHis, detalleTurnoHis, rangoKg, type ConciliacionHisExt } from '@/lib/conciliacionHis';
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
  if (!c.turnos.length && !c.regularizados.length) return null;
  return (
    <div className="ch">
      {c.turnos.length > 0 && (<>
        {conflictosHis(c).map((t) => <p key={t} className="mensaje-aviso">{t}</p>)}
        <dl className="ch-cifras">
          <div><dt>Falta asignar</dt><dd className="ch-falta">{kg1(c.total_kg)}</dd><dd className="ch-nota">Consumo de {c.turnos.length === 1 ? '1 turno' : `${c.turnos.length} turnos`}, sin origen declarado</dd></div>
          <div><dt>{his} en libros</dt><dd>{kg1(c.his.saldo_kg)}</dd><dd className="ch-nota">{c.conteo_his ? `Conteo físico: ${kg1(c.conteo_his.kg)}, ${fechaHoraBo(c.conteo_his.en)}` : 'Sin conteo físico'}</dd></div>
          <div><dt>{soya} en libros</dt><dd>{kg1(c.soya.saldo_kg)}</dd><dd className="ch-nota">Antes de lo que falta asignar</dd></div>
        </dl>
        <h4>Turnos por regularizar, del más antiguo al más nuevo</h4>
        <ol className="ch-turnos">
          {c.turnos.map((t) => (
            <li key={t.turno_id} className={t.turno_id === turnoId ? 'actual' : undefined}>
              <div><strong>{t.turno_id === turnoId ? <>{t.turno ?? 'Turno'} del {dia(t.fecha)} (este turno)</> : <Link href={`/produccion/turnos/${t.turno_id}#his-ext`}>{t.turno ?? 'Turno'} del {dia(t.fecha)}</Link>}</strong><small>{detalleTurnoHis(t)}</small></div>
              <div className="ch-kg"><strong>{kg1(t.pendiente_kg)}</strong><small>{Number(t.his_max_kg) > 0 ? `hasta ${kg1(t.his_max_kg)} de ${his}` : `sin saldo en ${his}`}</small></div>
            </li>
          ))}
        </ol>
        <h4>Saldos al terminar de declarar</h4>
        <dl className="ch-cifras">
          <div><dt>{his}</dt><dd>{rangoKg(p.his_min, p.his_max)}</dd></div>
          <div><dt>{soya}</dt><dd>{rangoKg(p.soya_min, p.soya_max)}</dd></div>
          <div><dt>Los dos juntos</dt><dd>{kg1(p.suma)}</dd><dd className="ch-nota">No depende de cuál se usó</dd></div>
        </dl>
        <p className="ch-nota">Nada se reserva ni se descuenta hasta que cada turno declare. Mientras falte declarar, no apruebe ajustes de conteo de {his} ni de {soya}: la diferencia se descontaría dos veces.</p>
      </>)}
      {c.regularizados.length > 0 && (
        <details className="rv-ayuda" open={!c.turnos.length || undefined}><summary>Declaraciones hechas ({c.regularizados.length})</summary>
          <ul className="ch-hechas">{c.regularizados.map((r) => {
            const a = r.datos.antes, d = r.datos.despues;
            return <li key={r.en}><strong>{r.turno ?? 'Turno'} del {dia(r.fecha)}: {Number(r.datos.kg) > 0 ? kg1(r.datos.kg) : 'no usó HIS-EXT'}</strong> · {r.por ?? 'Planta'}, {fechaHoraBo(r.en)}
              <small>{a.silo_his ?? his} de {kg1(a.his_kg)} a {kg1(d.his_kg)}{a.silo_soya ? ` · ${a.silo_soya} de ${kg1(Number(a.soya_kg))} a ${kg1(Number(d.soya_kg))}` : ''}</small></li>;
          })}</ul></details>
      )}
    </div>
  );
}
