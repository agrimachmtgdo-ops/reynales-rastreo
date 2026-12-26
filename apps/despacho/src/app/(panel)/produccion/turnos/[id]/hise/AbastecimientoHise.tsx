import FormularioAccion from '@/componentes/FormularioAccion';
import SiloAlimentacion from '@/app/planta/SiloAlimentacion';
import { decidirOtraSoya, reasignarSoya } from '@/app/planta/accionesOrigenSoya';
import { subtotales, type Abastecimiento, type FilaAbastecimiento, type OrigenSoya } from '@/lib/origenSoya';
import { kg1, metodoConsumo, type MetodoConsumo } from '@/lib/revisionHise';

const n1 = (n: number | undefined) => (n == null ? '—' : Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 }));
const pct = (n: number | null | undefined) => (n == null ? null : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`);
const COSTO = { validada: 'Costo definitivo', propuesta: 'Costo provisional', sin_precio: 'Sin precio aprobado' } as const;
const metodo = (f: FilaAbastecimiento) => (f.calculada ? { texto: 'Calculado por producción', estado: { texto: 'Estimado', clase: 'oro' as const } }
  : metodoConsumo({ calculada: false, estimada: false, nota: null, metodo: f.metodo ? { metodo: f.metodo as MetodoConsumo, unidades: null, peso_unidad_kg: null, fundamento: null, por: null, en: f.hora } : null }));

/** Abastecimiento: de qué silo y lote salió cada kilo, con su saldo antes y después, y lo que todavía no tiene origen. */
export default function AbastecimientoHise({ turnoId, v, ab, pendienteHisKg, produccionKg, comprobadaKg, rendimiento, balance }: {
  turnoId: string; v: OrigenSoya; ab: Abastecimiento | null; pendienteHisKg: number; produccionKg: number; /** null: el silo no tiene un control físico que lo confirme. */ comprobadaKg: number | null;
  rendimiento: number | null; balance: { texto: string; clase: string };
}) {
  const filas = ab?.filas ?? [], s = subtotales(filas, v, pendienteHisKg), c = v.calculo;
  const abierto = !!v.abierto, falta = s.pendiente > 0;
  const pedidas = (v.excepciones ?? []).filter((x) => x.estado === 'pedida');
  const actual = [...new Set(filas.filter((f) => f.clase === 'materia_prima').map((f) => f.silo))].join(' y ') || v.silo_linea;
  const nuevo = (v.reparto?.tramos ?? []).filter((t) => t.asignado_kg > 0).map((t) => `${kg1(t.asignado_kg)} de ${t.silo}`).join(' y ');
  const confirmado = (v.historial ?? []).some((h) => !h.anulado_en);
  return (
    <section className="rv-tarjeta hs-contenedor" id="abastecimiento" aria-labelledby="ab-t">
      <div className="rv-tarjeta-cabeza"><h3 id="ab-t">Abastecimiento y consumo de materia prima</h3><span className={`rv-insignia ${falta ? 'ambar' : 'verde'}`}>{abierto ? 'Se descuenta al cerrar' : falta ? 'Falta asignar' : 'Todo asignado'}</span></div>
      <dl className="ab-cifras">
        <div><dt>Producción estimada</dt><dd>{kg1(produccionKg)}</dd></div>
        <div><dt>Producción comprobada</dt><dd>{comprobadaKg == null ? 'Sin comprobar' : kg1(comprobadaKg)}</dd></div>
        <div><dt>Materia prima requerida</dt><dd>{kg1(s.requerida)}</dd></div>
        <div><dt>Materia prima descontada</dt><dd>{kg1(s.descontada)}</dd></div>
        <div className={falta ? 'oro' : undefined}><dt>Pendiente de asignar</dt><dd>{kg1(s.pendiente)}</dd></div>
        <div><dt>Rendimiento teórico</dt><dd>{pct(c?.rendimiento_pct) ?? 'Sin dato'}</dd></div>
        <div><dt>Rendimiento comprobado</dt><dd>{comprobadaKg == null || falta ? 'Sin medición' : pct(rendimiento) ?? 'Sin medición'}</dd></div>
        <div><dt>Balance</dt><dd>{balance.texto}</dd></div>
      </dl>
      {filas.length > 0 && (
        <table className="hs-tabla">
          <thead><tr><th scope="col">Producto</th><th scope="col">Silo</th><th scope="col">Lote</th><th scope="col" className="num">Saldo anterior</th><th scope="col" className="num">Consumido</th><th scope="col" className="num">Saldo posterior</th><th scope="col">Cómo se conoce</th><th scope="col">Estado</th><th scope="col">Responsable</th></tr></thead>
          <tbody>{filas.map((f) => {
            const m = metodo(f);
            return (
              <tr key={`${f.evento_id}-${f.lote}`}>
                <th scope="row" data-etiqueta="Producto">{f.producto ?? 'Sin identificar'}{f.proveedor && <small>{f.proveedor}</small>}</th>
                <td data-etiqueta="Silo">{f.silo ?? '—'}</td><td data-etiqueta="Lote">{f.lote}</td>
                <td data-etiqueta="Saldo anterior" className="num">{n1(f.antes_kg)}</td><td data-etiqueta="Consumido" className="num"><strong>{n1(f.kg)}</strong></td><td data-etiqueta="Saldo posterior" className="num">{n1(f.despues_kg)}</td>
                <td data-etiqueta="Cómo se conoce">{m.texto}{f.costo_estado && <small>{COSTO[f.costo_estado]}{f.bs_kg != null ? `: Bs ${(f.bs_kg * f.kg).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` : ''}</small>}</td>
                <td data-etiqueta="Estado"><span className={`rv-insignia ${m.estado.clase === 'oro' ? 'ambar' : m.estado.clase || 'gris'}`}>{m.estado.texto}</span></td>
                <td data-etiqueta="Responsable">{f.calculada ? 'Sistema' : f.por ?? '—'}</td>
              </tr>);
          })}</tbody>
        </table>
      )}
      <dl className="ab-cifras">
        <div><dt>Soya industrial</dt><dd>{kg1(s.soya)}</dd></div><div><dt>HIS-EXT</dt><dd>{kg1(s.his)}</dd></div><div><dt>Ingredientes</dt><dd>{kg1(s.ingredientes)}</dd></div>
        <div className={falta ? 'oro' : undefined}><dt>Pendiente de asignar</dt><dd>{kg1(s.pendiente)}</dd></div>
      </dl>
      <p className="rv-nota">Los saldos por lote siguen el orden de recepción, del más antiguo al más nuevo. Es una asignación administrativa: dentro del silo la soya se mezcla.</p>

      <SiloAlimentacion turnoId={turnoId} v={v} />

      {pedidas.map((x) => v.autoriza && (
        <div key={x.id} className="ab-gerencia no-imprimir">
          <strong>{x.pidio ?? 'Planta'} pide usar {x.silo} ({x.producto})</strong>
          <p>Hasta {kg1(x.kg_solicitado)}. Motivo: {x.motivo}</p>
          <p>{x.impacto.lineas ? `Es la soya de ${x.impacto.lineas}. ` : ''}Quedarían {kg1(Number(x.impacto.queda_kg ?? 0))}{x.impacto.dias_despues != null ? `, para ${n1(x.impacto.dias_despues)} días en vez de ${n1(x.impacto.dias_antes ?? undefined)}` : ''}. Revise los pedidos comprometidos antes de autorizar.</p>
          <FormularioAccion accion={decidirOtraSoya.bind(null, turnoId, x.id)} boton="Guardar decisión" clase="hs-form">
            <div className="hs-par"><label>Decisión *<select name="decision" required defaultValue=""><option value="" disabled>Elija</option><option value="si">Autorizar</option><option value="no">No autorizar</option></select></label>
              <label>Hasta cuántos kilos<input name="kg" inputMode="decimal" defaultValue={String(x.kg_solicitado).replace('.', ',')} maxLength={9} /></label>
              <label>Vale por (horas)<input name="horas" inputMode="numeric" defaultValue="12" maxLength={2} /></label></div>
            <label>Nota <small>(obligatoria si no autoriza)</small><input name="nota" maxLength={300} autoComplete="off" /></label>
          </FormularioAccion>
        </div>
      ))}
      {v.autoriza && v.puede && !abierto && confirmado && !v.activo && (
        <div className="ab-gerencia no-imprimir">
          <strong>Descontar la soya de los silos confirmados</strong>
          <p>Hoy figura en {actual}. Pasaría a: {nuevo || 'ningún silo'}{Number(v.reparto?.falta_kg ?? 0) > 0 ? `; ${kg1(v.reparto!.falta_kg)} quedarían como diferencia de inventario` : ''}. La harina y su análisis no cambian.</p>
          <FormularioAccion accion={reasignarSoya.bind(null, turnoId, true, v.huella ?? '')} boton="Autorizar en este turno" clase="hs-form" confirmar="Los kilos vuelven al silo anterior y salen de los confirmados. ¿Autorizar?" accionConfirmar="Sí, autorizar">
            <label>Motivo *<input name="motivo" minLength={5} maxLength={500} autoComplete="off" required /></label>
          </FormularioAccion>
        </div>
      )}
      {c && (
        <details className="rv-ayuda"><summary>Cómo se calcula la soya</summary>
          <table className="hs-libro"><tbody>
            <tr><th scope="row">Producción menos ingredientes</th><td className="num">{n1(c.produccion_kg)} − {n1(c.ingredientes_kg)}</td><td className="num">{n1(c.produccion_kg - c.ingredientes_kg)}</td></tr>
            <tr><th scope="row">Dividido entre el rendimiento de la soya</th><td className="num">÷ {pct(c.rendimiento_pct)}</td><td className="num">{n1(c.materia_prima_kg)}</td></tr>
            <tr><th scope="row">Menos HIS-EXT declarado y por declarar</th><td className="num">− {n1(Number(c.his_ext_kg) + Number(c.his_ext_pendiente_kg))}</td><td className="num"><strong>{n1(c.soya_kg)}</strong></td></tr>
          </tbody></table>
          <p className="rv-nota">El rendimiento se aplica a la soya y al HIS-EXT; los ingredientes entran kilo por kilo. Si se aplicara a toda la mezcla ({pct(c.mezcla.rendimiento_pct)}{c.mezcla.aprobado ? '' : ', sin aprobar'}), la soya sería {kg1(c.mezcla.soya_kg)}. Es solo una comparación: la fórmula cambia cuando Gerencia lo decida.</p>
          {(c.mezcla.en_proceso_inicial_kg != null || c.mezcla.en_proceso_final_kg != null) && <p className="rv-nota">En limpieza, molienda y tolva había {c.mezcla.en_proceso_inicial_kg == null ? 'una cantidad sin medir' : kg1(c.mezcla.en_proceso_inicial_kg)} al empezar y {c.mezcla.en_proceso_final_kg == null ? 'una cantidad sin medir' : kg1(c.mezcla.en_proceso_final_kg)} al terminar.</p>}
        </details>
      )}
    </section>
  );
}
