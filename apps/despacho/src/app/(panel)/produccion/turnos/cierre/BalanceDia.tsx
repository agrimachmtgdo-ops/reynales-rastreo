import { kgTexto as kg, type BalanceCaptura, type Certeza, type GrupoBalance } from '@/lib/cierreCaptura';

const conSigno = (n: number) => `${n > 0 ? '+' : ''}${kg(n)}`;
const pc = (n: number | null) => (n == null ? 'Pendiente' : `${n.toLocaleString('es-BO')} %`);
const CERTEZA: Record<Certeza, [string, string, string]> = {
  provisional: ['Provisional', 'oro', 'Faltan datos: los porcentajes cambian con cada pesaje.'],
  estimado: ['Estimado', 'gris', 'Sobre la suma de lo que salió. No es una medición.'],
  medido: ['Con soya medida', '', 'Sobre la soya medida, sin lo que quedó en la línea.'],
};

function Linea({ nombre, g, nota }: { nombre: string; g: GrupoBalance; nota?: string }) {
  if (!g.total) return null;
  return (
    <div className={g.faltan ? 'falta' : undefined}><dt>{nombre}{nota && <small>{nota}</small>}</dt>
      <dd>{g.faltan === 0 ? kg(g.kg) : g.kg > 0 || g.faltan < g.total ? <>{kg(g.kg)}<small>{g.faltan === 1 ? 'falta 1' : `faltan ${g.faltan}`}</small></> : 'Pendiente'}</dd></div>
  );
}

/** Balance de masa del día con lo pesado hasta ahora. Los porcentajes dicen siempre si son provisionales o estimados. */
export default function BalanceDia({ b, envasadoKg, medir, alertas }: { b: BalanceCaptura; envasadoKg: number; medir: boolean; alertas: string[] }) {
  const pendiente = [b.faltan ? `${b.faltan} por registrar` : '', b.sinRespaldo ? `${b.sinRespaldo} sin respaldo` : '', medir && b.medido == null ? 'falta la soya medida' : ''].filter(Boolean).join(' · ');
  const [titulo, clase, explica] = CERTEZA[b.certeza];
  return (
    <div className="cd-resumen cd-balance-dia" aria-live="polite">
      <h2>Balance de masa <span className={`rp-pildora ${b.completo ? '' : 'oro'}`}>{b.confirmados} de {b.total}</span></h2>
      <progress className="cd-avance" max={b.total || 1} value={b.confirmados} aria-label="Conceptos confirmados" />
      {pendiente && <p className="cd-nota">{pendiente}.</p>}
      <dl>
        <div><dt>Producto terminado envasado</dt><dd>{kg(envasadoKg)}</dd></div>
        <Linea nombre="Subproductos aprovechables" nota="HIS-01, a extrusión" g={b.grupos.subproducto_extrusion} />
        <Linea nombre="Descartes comercializables" nota="DES-01, a la venta" g={b.grupos.descarte_comercializable} />
        <Linea nombre="Mermas reales" g={b.grupos.merma_real} />
        <Linea nombre="Pendiente de clasificación" g={b.grupos.por_clasificar} />
        <div className="cd-total"><dt>Total de salidas{!b.completo && b.faltan + b.sinRespaldo > 0 && <small>parcial</small>}</dt><dd>{kg(b.salidas)}</dd></div>
        <div><dt>+ En proceso al final</dt><dd>{b.enProceso?.final == null ? 'Sin anotar' : kg(Number(b.enProceso.final))}</dd></div>
        <div><dt>− En proceso al inicio</dt><dd>{b.enProceso?.inicial == null ? 'Sin anotar' : kg(Number(b.enProceso.inicial))}</dd></div>
        <div className="cd-total"><dt>Consumo calculado<small>{b.completo ? 'estimado, no medido' : 'parcial'}</small></dt><dd>{kg(b.calculado)}</dd></div>
        <div><dt>Consumo medido</dt><dd>{b.medido != null ? kg(b.medido) : medir ? 'Pendiente' : 'Sin medición'}</dd></div>
        {b.diferencia != null && <div className={b.diferencia ? 'falta' : undefined}><dt>Diferencia real<small>no es merma</small></dt><dd>{b.faltan + b.sinRespaldo === 0 ? conSigno(b.diferencia) : 'Pendiente'}</dd></div>}
        <Linea nombre="Reproceso interno" nota="no suma al consumo" g={b.grupos.reproceso} />
      </dl>
      {alertas.map((x) => <p key={x} className="mensaje-aviso">{x}</p>)}
      <h3>Indicadores <span className={`rp-pildora ${clase}`}>{titulo}</span></h3>
      <table className="cd-indicadores">
        <thead><tr><th>Sobre la soya procesada</th><th>kg</th><th>%</th></tr></thead>
        <tbody>{b.indicadores.map((x) => (
          <tr key={x.id}><th scope="row">{x.nombre}</th><td>{x.kg == null ? '—' : x.kg.toLocaleString('es-BO', { maximumFractionDigits: 1 })}</td><td>{pc(x.pct)}</td></tr>
        ))}</tbody>
      </table>
      <p className="cd-nota">{explica}{b.variacion == null ? ' Los turnos no anotaron el producto en proceso: el consumo no lo incluye.' : ''}</p>
    </div>
  );
}
