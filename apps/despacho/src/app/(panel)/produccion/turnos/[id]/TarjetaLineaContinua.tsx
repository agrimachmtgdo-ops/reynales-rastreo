import Link from 'next/link';
import { horaBo, kgN, pctN, type BalanceExtrusion, type TrazaMezcla } from '@/lib/lineaContinua';

/**
 * Extrusión continua: balance de la línea en el turno. La soya y la producción son estimadas, así que no se presenta como
 * una medición física ni se le calcula una diferencia.
 */
export function TarjetaBalanceLinea({ b }: { b: BalanceExtrusion }) {
  const filas: [string, number | null, string][] = [
    ['En proceso al iniciar', b.inicial_kg, b.inicial_kg == null ? 'Sin registro' : 'Registrado'],
    ['Soya industrial', b.soya_estimada_kg, 'Estimada'],
    ...(Number(b.soya_registrada_kg) > 0 ? [['Soya industrial registrada', b.soya_registrada_kg, 'Registrada'] as [string, number, string]] : []),
    ['HIS-EXT', b.his_ext_kg, 'Registrado'],
    ['Otros ingredientes', b.aditivos_kg, 'Registrado'],
    ['En proceso al cerrar', b.final_kg, b.final_kg == null ? 'Sin registro' : 'Registrado'],
    ['Producción', b.produccion_kg, 'Estimada por horas'],
    ['Mermas identificadas', b.mermas_kg, 'Registradas'],
    ['Humedad y pérdidas previstas', b.prevista_por_rendimiento_kg, `Por rendimiento de ${pctN(b.rendimiento_pct, 2)}`],
  ];
  return (
    <div className="rv-tarjeta" id="balance-linea">
      <div className="rv-tarjeta-cabeza"><h3>Balance de la línea</h3><span className="rv-insignia ambar">Estimado</span></div>
      <div className="rv-tabla-envoltura"><table className="rv-tabla">
        <thead><tr><th>Concepto</th><th className="num">Cantidad</th><th>Origen del dato</th></tr></thead>
        <tbody>{filas.map(([t, kg, o]) => <tr key={t}><td>{t}</td><td className="num">{kgN(kg)}</td><td>{o}</td></tr>)}</tbody>
      </table></div>
      <p className="rv-nota">{b.nota}</p>
    </div>
  );
}

/** Fórmulas del turno: cada período con lo que pedía la fórmula y lo que se incorporó. */
export function TarjetaPeriodos({ b }: { b: BalanceExtrusion }) {
  return (
    <div className="rv-tarjeta" id="formulas">
      <h3>Fórmulas del turno</h3>
      {b.periodos.length === 0 && <p className="rv-nota">No se eligió una fórmula en este turno.</p>}
      {b.periodos.map((p) => (
        <section key={p.id} className="tl-periodo">
          <div className="rv-tarjeta-cabeza"><strong>{p.codigo} v{p.version} · {p.nombre}</strong>
            <span className="rv-nota">{horaBo(p.desde)} a {p.hasta ? horaBo(p.hasta) : 'cierre'} · producción estimada {kgN(p.produccion_estimada_kg)}</span></div>
          {p.motivo && <p className="rv-nota">Cambio: {p.motivo}{p.registrado_por ? ` (${p.registrado_por})` : ''}</p>}
          <div className="rv-tabla-envoltura"><table className="rv-tabla">
            <thead><tr><th>Ingrediente</th><th className="num">Fórmula</th><th className="num">Incorporado</th><th className="num">% estimado</th></tr></thead>
            <tbody>
              {(p.ingredientes ?? []).map((i) => (
                <tr key={i.producto_id}><td>{i.nombre}{i.estimado ? ' (estimada)' : ''}</td><td className="num">{pctN(i.pct, 2)}</td><td className="num">{kgN(i.kg)}</td>
                  <td className={`num${i.fuera ? ' rojo' : ''}`}>{pctN(i.pct_ejecutado)}{i.fuera ? ' · fuera' : ''}</td></tr>
              ))}
              {p.fuera_de_formula.map((i) => <tr key={i.nombre}><td>{i.nombre}</td><td className="num">No incluido</td><td className="num">{kgN(i.kg)}</td><td /></tr>)}
            </tbody>
          </table></div>
        </section>
      ))}
    </div>
  );
}

/** De los lotes de materia prima al producto envasado. */
export function TarjetaTrazaMezcla({ z }: { z: TrazaMezcla }) {
  const lote = (id: string, codigo: string) => <Link href={`/lotes/${id}`}>{codigo}</Link>;
  return (
    <details className="rv-plegable" id="traza">
      <summary>Trazabilidad: {z.entradas.length} lote{z.entradas.length === 1 ? '' : 's'} de entrada, {z.silos.length} al silo, {z.envasados.length} envasado{z.envasados.length === 1 ? '' : 's'}</summary>
      <div className="rv-tabla-envoltura"><table className="rv-tabla">
        <thead><tr><th>Lote de entrada</th><th>Producto</th><th>Ubicación</th><th>Proveedor</th><th className="num">Cantidad</th></tr></thead>
        <tbody>{z.entradas.map((e) => <tr key={`${e.lote_id}${e.estimado}`}><td>{lote(e.lote_id, e.lote)}</td><td>{e.producto}</td><td>{e.ubicacion ?? '—'}</td><td>{e.proveedor ?? '—'}</td>
          <td className="num">{kgN(e.kg)}{e.estimado ? ' (est.)' : ''}</td></tr>)}</tbody>
      </table></div>
      {z.silos.map((s, i) => (
        <p key={i} className="rv-nota">Entró al silo {s.silo}, lote {lote(s.lote_id, s.lote)}: {kgN(s.kg)} estimados{Number(s.residual_kg) > 0 ? `. El silo tenía ${kgN(s.residual_kg)} de antes: el producto queda mezclado.` : '. El silo estaba vacío.'}</p>
      ))}
      {z.envasados.map((s) => <p key={`${s.lote_id}${s.desde}`} className="rv-nota">Envasado en {lote(s.lote_id, s.lote)}, desde {s.desde}: {kgN(s.kg)}</p>)}
      <p className="rv-nota">{z.despachos.length ? `${z.despachos.length} despacho${z.despachos.length === 1 ? '' : 's'}: el cliente y el camión están en la ficha del lote envasado.` : 'Todavía sin despachos.'}</p>
    </details>
  );
}
