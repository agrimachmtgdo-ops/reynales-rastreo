import type { BalanceCaptura, GrupoBalance } from '@/lib/cierreCaptura';
import { avisoRendimiento } from '@/lib/cierreDia';

const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const conSigno = (n: number) => `${n > 0 ? '+' : ''}${kg(n)}`;
const pc = (n: number | null) => (n == null ? 'Pendiente' : `${n.toLocaleString('es-BO')} %`);

function Linea({ nombre, g, nota }: { nombre: string; g: GrupoBalance; nota?: string }) {
  if (!g.total) return null;
  return (
    <div className={g.faltan ? 'falta' : undefined}><dt>{nombre}{nota && <small>{nota}</small>}</dt>
      <dd>{g.faltan === 0 ? kg(g.kg) : g.kg > 0 ? <>{kg(g.kg)}<small>faltan {g.faltan}</small></> : 'Pendiente'}</dd></div>
  );
}

/** Balance de masa del día con lo confirmado hasta ahora. Mientras falte algo no hay rendimiento. */
export default function BalanceDia({ b, envasadoKg, medir, planPct }: { b: BalanceCaptura; envasadoKg: number; medir: boolean; planPct: number | null }) {
  const aviso = b.completo ? avisoRendimiento(envasadoKg + b.grupos.subproducto_extrusion.kg, b.medido ?? b.calculado, planPct) : null;
  const pendiente = [b.faltan ? `${b.faltan} por confirmar` : '', b.sinRespaldo ? `${b.sinRespaldo} sin respaldo` : '', medir && b.medido == null ? 'falta la soya medida' : ''].filter(Boolean).join(' · ');
  return (
    <div className="cd-resumen cd-balance-dia" aria-live="polite">
      <h2>Balance del día <span className={`rp-pildora ${b.completo ? '' : 'oro'}`}>{b.confirmados} de {b.total}</span></h2>
      <progress className="cd-avance" max={b.total || 1} value={b.confirmados} aria-label="Conceptos confirmados" />
      {pendiente && <p className="cd-nota">{pendiente}.</p>}
      <dl>
        <div><dt>Producto terminado envasado</dt><dd>{kg(envasadoKg)}</dd></div>
        <Linea nombre="Subproductos para extrusión" g={b.grupos.subproducto_extrusion} />
        <Linea nombre="Descartes comercializables" g={b.grupos.descarte_comercializable} />
        <Linea nombre="Merma real comprobada" g={b.grupos.merma_real} />
        <Linea nombre="Pendiente de clasificación" g={b.grupos.por_clasificar} />
        <Linea nombre="Reproceso interno" nota="no suma al consumo" g={b.grupos.reproceso} />
      </dl>
      <h3>Consumo de soya</h3>
      <dl>
        <div className="cd-total"><dt>Calculado{!b.completo && b.faltan + b.sinRespaldo > 0 && <small>parcial</small>}</dt><dd>{kg(b.calculado)}</dd></div>
        <div><dt>Medido</dt><dd>{b.medido != null ? kg(b.medido) : medir ? 'Pendiente' : 'Sin medición'}</dd></div>
        <div className={b.diferencia ? 'falta' : undefined}><dt>Diferencia<small>pendiente de investigación</small></dt><dd>{b.diferencia == null ? 'No disponible' : b.completo ? conSigno(b.diferencia) : 'Pendiente'}</dd></div>
      </dl>
      {b.diferencia != null && b.diferencia < 0 && b.completo && <p className="mensaje-aviso">Lo medido es menor que lo que salió. Revise la medición o las cantidades: así no se puede registrar.</p>}
      <h3>Indicadores</h3>
      <dl>
        <div><dt>Rendimiento comercial</dt><dd>{pc(b.comercial)}</dd></div>
        <div><dt>Aprovechamiento industrial</dt><dd>{pc(b.aprovechamiento)}</dd></div>
        <div><dt>Descarte comercializable</dt><dd>{pc(b.descarte)}</dd></div>
        <div><dt>Merma real</dt><dd>{pc(b.merma)}</dd></div>
        {b.porClasificar != null && b.porClasificar > 0 && <div><dt>Por clasificar</dt><dd>{pc(b.porClasificar)}</dd></div>}
      </dl>
      {b.completo && b.medido == null && <p className="cd-nota">Calculado con las salidas declaradas. No es una medición.</p>}
      {b.completo && b.comercial === 100 && <p className="mensaje-aviso">Todo quedó en cero. Confirme que ese día no salió nada más que lo envasado.</p>}
      {aviso && (
        <p className="mensaje-aviso cd-aviso-rendimiento">
          Aprovechamiento {aviso.pct.toLocaleString('es-BO')} %, por debajo de la referencia de {aviso.plan.toLocaleString('es-BO')} %
          ({kg(aviso.faltaKg)} menos). Revise lo anotado antes de firmar.
        </p>
      )}
    </div>
  );
}
