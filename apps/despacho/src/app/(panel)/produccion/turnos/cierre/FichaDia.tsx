import Link from 'next/link';
import type { ReactNode } from 'react';
import { CLASES_SALIDA, TIPO_MOVIMIENTO, aprovechamientoTotal, type ClaseSalida, type FichaCierre } from '@/lib/balanceMasa';

const kg = (n: number | null | undefined) => (n == null ? 'Sin dato' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`);
const p = (n: number | null | undefined) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO')} %`);
const fecha = (f: string) => f.slice(0, 10).split('-').reverse().join('/');
const ESTADO: Record<string, string> = { liberado: 'Liberado', en_produccion: 'En producción', en_analisis: 'En análisis', retenido: 'Retenido', rechazado: 'Rechazado' };
const FUENTE: Record<string, string> = { tolva: 'báscula de tolva', nivel_silo: 'nivel del silo', bascula: 'báscula', otro: 'otra forma' };

function Seccion({ n, titulo, total, nota, children }: { n: number; titulo: string; total?: ReactNode; nota?: string; children?: ReactNode }) {
  return (
    <section className="cd-tarjeta">
      <h2><span>{n}. {titulo}</span>{total != null && <strong className="cd-total-grupo">{total}</strong>}</h2>
      {nota && <p className="cd-nota">{nota}</p>}
      {children}
    </section>
  );
}

/** Lo que salió de una clase, con su lote, lo que queda hoy y a dónde fue. */
function Lotes({ f, clase }: { f: FichaCierre; clase: ClaseSalida }) {
  const mermas = (f.jornada.mermas ?? []).filter((m) => m.clasificacion === clase);
  if (!mermas.length) return <p className="cd-nota">{clase === 'merma_real' ? 'Nadie registró una merma comprobada en este día.' : 'Nada registrado.'}</p>;
  return (
    <div className="tabla-desplazable">
      <table className="cd-tabla">
        <thead><tr><th>Categoría</th><th className="num">Kg</th><th>Lote</th><th className="num">Queda</th><th>Destino</th></tr></thead>
        <tbody>{mermas.map((m) => {
          const l = f.lotes.find((x) => x.clase === 'merma' && x.motivos?.includes(m.motivo));
          return (
            <tr key={m.motivo}>
              <td>{m.motivo}</td><td className="num">{kg(m.kg)}</td>
              <td>{l ? <Link href={`/lotes/${l.lote_id}`}>{l.codigo}</Link> : 'Sin lote'}{l && (l.motivos?.length ?? 0) > 1 ? <small>junto con {l.motivos!.filter((x) => x !== m.motivo).join(', ')}</small> : null}</td>
              <td className="num">{l ? kg(l.saldo_kg) : '—'}</td>
              <td>{l?.salidas?.length ? l.salidas.map((s, i) => <span key={i} className="cd-salida">{s.donde}: {kg(s.kg)}</span>) : l ? `En ${l.silo ?? 'planta'}` : 'No va a un silo'}</td>
            </tr>
          );
        })}</tbody>
      </table>
    </div>
  );
}

/** Cierre registrado, en nueve partes: de dónde salió la soya, en qué se convirtió, dónde está y qué falta explicar. */
export default function FichaDia({ f, planPct }: { f: FichaCierre; planPct: number | null }) {
  const j = f.jornada;
  const clase = (id: ClaseSalida) => CLASES_SALIDA.find((c) => c.id === id)!;
  const productos = f.lotes.filter((l) => l.clase === 'producto');
  const salida = Number(j.producto_kg) + Number(j.subproducto_kg ?? 0) + Number(j.descarte_kg ?? 0) + Number(j.por_clasificar_kg ?? 0) + Number(j.merma_real_kg ?? 0);
  const proceso = j.en_proceso_inicial_kg != null && j.en_proceso_final_kg != null;
  return (
    <>
      <Seccion n={1} titulo="Materia prima" total={kg(j.consumo_kg)}
        nota={j.consumo_metodo === 'medido' ? `Medida con ${FUENTE[j.consumo_fuente ?? ''] ?? 'otra forma'}.` : `Calculada: es la suma de todo lo que salió${proceso ? ', más lo que quedó en la línea y menos lo que había al empezar' : ''}. No se pesó al entrar a la línea.`}>
        <div className="tabla-desplazable"><table className="cd-tabla">
          <thead><tr><th>Lote de soya</th><th>Recepción</th><th className="num">Usado</th><th className="num">Queda</th></tr></thead>
          <tbody>{f.materia_prima.map((l) => <tr key={l.lote_id}><td><Link href={`/lotes/${l.lote_id}`}>{l.codigo}</Link></td><td>{fecha(l.recepcion)}</td><td className="num">{kg(l.kg)}</td><td className="num">{kg(l.saldo_kg)}</td></tr>)}</tbody>
        </table></div>
      </Seccion>
      <Seccion n={2} titulo="Producto terminado" total={kg(j.producto_kg)}>
        <div className="tabla-desplazable"><table className="cd-tabla">
          <thead><tr><th>Lote</th><th>Producto</th><th>Calidad</th><th className="num">Envasado</th><th className="num">Queda</th></tr></thead>
          <tbody>{productos.map((l) => <tr key={l.lote_id}><td><Link href={`/lotes/${l.lote_id}`}>{l.codigo}</Link></td><td>{l.producto}</td><td>{ESTADO[l.estado] ?? l.estado}</td><td className="num">{kg(l.kg)}</td><td className="num">{kg(l.saldo_kg)}</td></tr>)}</tbody>
        </table></div>
      </Seccion>
      <Seccion n={3} titulo={clase('subproducto_extrusion').titulo} total={kg(j.subproducto_kg)} nota="Se aprovechan en la harina. El rechazo electrónico necesita evaluación de aptitud antes de usarse."><Lotes f={f} clase="subproducto_extrusion" /></Seccion>
      <Seccion n={4} titulo={clase('descarte_comercializable').titulo} total={kg(j.descarte_kg)} nota="Se venden desde DES-01. No son una pérdida."><Lotes f={f} clase="descarte_comercializable" /></Seccion>
      <Seccion n={5} titulo={clase('merma_real').titulo} total={kg(j.merma_real_kg)}>
        <Lotes f={f} clase="merma_real" />
        {Number(j.por_clasificar_kg) > 0 && <><p className="mensaje-aviso">{kg(j.por_clasificar_kg)} por clasificar: Gerencia decide si se venden o son merma real.</p><Lotes f={f} clase="por_clasificar" /></>}
      </Seccion>
      <Seccion n={6} titulo="Balance de masa" total={j.diferencia_kg == null ? undefined : `Diferencia ${kg(j.diferencia_kg)}`}>
        <dl className="cd-balance">
          <div><dt>Soya que salió del silo</dt><dd>{kg(j.consumo_kg)}</dd></div>
          {proceso && <><div><dt>+ En proceso al inicio</dt><dd>{kg(j.en_proceso_inicial_kg)}</dd></div><div><dt>− En proceso al final</dt><dd>{kg(j.en_proceso_final_kg)}</dd></div>
            <div><dt>Soya procesada en la jornada</dt><dd>{kg(j.procesada_kg)}</dd></div></>}
          <div><dt>Producto + subproductos + descartes{Number(j.merma_real_kg) + Number(j.por_clasificar_kg) > 0 ? ' + merma y por clasificar' : ''}</dt><dd>{kg(salida)}</dd></div>
          {j.diferencia_kg != null && <div><dt>Diferencia de balance pendiente de investigación</dt><dd className={Number(j.diferencia_kg) > 0 ? 'rojo' : undefined}>{kg(j.diferencia_kg)}</dd></div>}
          {Number(j.reproceso_kg) > 0 && <div><dt>Reproceso (volvió a la línea)</dt><dd>{kg(j.reproceso_kg)}</dd></div>}
        </dl>
        {j.diferencia_kg == null && <p className="cd-nota">Cuadra porque la soya se calculó con estas mismas salidas. No demuestra que no haya faltantes: para eso hace falta medir la soya o contar el silo.</p>}
      </Seccion>
      <Seccion n={7} titulo="Rendimientos">
        <dl className="cd-balance">
          <div><dt>Rendimiento comercial (producto envasado)</dt><dd>{p(j.comercial_pct)}</dd></div>
          <div><dt>Recuperación industrial (a extrusión)</dt><dd>{p(j.extrusion_pct)}</dd></div>
          <div><dt>Descartes para la venta</dt><dd>{p(j.descarte_pct)}</dd></div>
          <div className="cd-total"><dt>Aprovechamiento total (los tres anteriores)</dt><dd>{p(aprovechamientoTotal(j))}</dd></div>
          <div><dt>Merma real</dt><dd>{p(j.merma_pct)}</dd></div>
        </dl>
        {planPct != null && <p className="cd-nota">Referencia de la línea: {planPct.toLocaleString('es-BO')} %. Se compara con producto más extrusión ({p(j.aprovechamiento_pct)}), sin los descartes, y está por validar.</p>}
      </Seccion>
      <Seccion n={8} titulo="Movimientos generados" nota="Los hizo el registro del cierre, una sola vez.">
        <div className="tabla-desplazable"><table className="cd-tabla">
          <thead><tr><th>Movimiento</th><th>Lote</th><th>Silo</th><th>Categoría</th><th className="num">Kg</th></tr></thead>
          <tbody>{f.movimientos.map((m, i) => <tr key={i}><td>{TIPO_MOVIMIENTO[m.tipo] ?? m.tipo}</td><td>{m.lote}</td><td>{m.silo ?? '—'}</td><td>{m.motivo ?? 'Soya'}</td><td className="num">{Number(m.kg) > 0 ? '+' : ''}{kg(m.kg)}</td></tr>)}</tbody>
        </table></div>
        {f.aprobar && <p className="cd-nota"><strong>Al aprobar:</strong> el cierre y {f.aprobar.turnos} {f.aprobar.turnos === 1 ? 'turno pasa' : 'turnos pasan'} a «Aprobado». No se crea ningún movimiento ni cambia ninguna existencia{f.aprobar.lotes_en_analisis > 0 ? `, y ${f.aprobar.lotes_en_analisis === 1 ? 'el lote' : `los ${f.aprobar.lotes_en_analisis} lotes`} sin liberar ${f.aprobar.lotes_en_analisis === 1 ? 'sigue' : 'siguen'} a la espera de Calidad` : ''}.</p>}
      </Seccion>
      <Seccion n={9} titulo="Trazabilidad">
        <p className="cd-traza">{f.materia_prima.map((l) => l.codigo).join(', ') || 'Sin lote'} <span aria-label="pasó por">→</span> línea del {fecha(j.fecha)} <span aria-label="dio">→</span> {productos.length} {productos.length === 1 ? 'lote envasado' : 'lotes envasados'} y {f.lotes.length - productos.length} de subproductos y descartes</p>
        {f.lotes.some((l) => l.salidas?.length) ? (
          <ul className="cd-lista">{f.lotes.filter((l) => l.salidas?.length).map((l) => <li key={l.lote_id}><Link href={`/lotes/${l.lote_id}`}>{l.codigo}</Link>: {l.salidas!.map((s) => `${s.donde}, ${kg(s.kg)}`).join(' · ')}</li>)}</ul>
        ) : <p className="cd-nota">Todavía no salió nada de los lotes de este día.</p>}
      </Seccion>
    </>
  );
}
