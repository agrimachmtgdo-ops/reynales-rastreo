import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaHoraBo } from '@/lib/fechas';
import type { TardioOp } from '@/lib/operacionTurno';
import { regularizarCorte } from '../accionesOperacion';
import { kgTexto as kg } from '@/lib/existencias';
import { Etiqueta } from './comun';

const QUE: Record<string, string> = { consumo: 'Consumo', merma: 'Merma', llenado: 'Entrada a silo', envasado: 'Envasado', transferencia: 'Transferencia' }, MATERIAL: Record<string, string> = { aditivo: 'ingrediente', materia_prima: 'soya', subproducto: 'HIS-EXT' };
const DECISION = { aplicar: 'Aplicado a existencias', incluido: 'Ya estaba en lo contado', descartar: 'Descartado' } as const;

/** Registros de antes del corte del inventario que llegaron después. El conteo no cambia solo: otra persona decide cada uno, con el conteo cerrado. */
export default function Tardios({ v }: { v: { corte: string; conteo_abierto: boolean; filas: TardioOp[] } }) {
  const retenidos = v.filas.filter((x) => x.clase === 'retenido'), libros = v.filas.filter((x) => x.clase === 'en_libros'), faltan = retenidos.filter((x) => !x.decision).length;
  const fila = (x: TardioOp) => (
    <li key={x.id}>
      <div className="ot-fila"><div><b>{QUE[x.tipo] ?? x.tipo}{x.material ? ` de ${MATERIAL[x.material] ?? x.material}` : ''}{x.kg != null ? ` · ${kg(Math.abs(Number(x.kg)))}` : ''}</b><small>{x.linea}{x.silo ? ` · ${x.silo}` : ''}</small></div>
        <Etiqueta clase={x.clase === 'en_libros' ? 'gris' : x.decision ? 'verde' : 'ambar'}>{x.clase === 'en_libros' ? 'En libros, listado por el conteo' : x.decision ? DECISION[x.decision] : 'Por regularizar'}</Etiqueta></div>
      <dl className="ot-pares"><div><dt>Ocurrió</dt><dd>{fechaHoraBo(x.ocurrido_en)}</dd></div>{x.anotado_en && <div><dt>Se anotó</dt><dd>{fechaHoraBo(x.anotado_en)}</dd></div>}<div><dt>Se recibió</dt><dd>{fechaHoraBo(x.registrado_en)}</dd></div>
        <div><dt>Cuenta</dt><dd>{x.por ?? 'sin nombre'}</dd></div><div><dt>Dispositivo</dt><dd>{x.dispositivo ? x.dispositivo.slice(0, 4).toUpperCase() : 'No informado'}</dd></div></dl>
      {x.decision && <small>Decidió {x.decidido_por ?? 'sin nombre'}, {fechaHoraBo(x.decidido_en)}: {x.motivo}</small>}
      {x.clase === 'retenido' && !x.decision && (x.puede ? (
        <details className="ot-historial"><summary>Regularizar</summary>
          <FormularioAccion accion={regularizarCorte.bind(null, x.id)} boton="Guardar decisión" claseBoton="boton" cancelar>
            <label>Qué corresponde *<select name="decision" required defaultValue=""><option value="" disabled>Elija</option>{x.puede_aplicar && <option value="aplicar">Aplicarlo: no estaba en lo contado</option>}<option value="incluido">Ya estaba en lo contado: no mover existencias</option><option value="descartar">Descartarlo: no ocurrió</option></select></label>
            <label>Cómo se comparó con el conteo *<textarea name="motivo" rows={2} required minLength={10} maxLength={500} /></label></FormularioAccion></details>
      ) : <small>{v.conteo_abierto ? 'Se decide cuando el conteo esté cerrado.' : 'Lo decide otra persona autorizada, distinta de quien lo envió.'}</small>)}
    </li>);
  return (
    <section className="tarjeta ot-seccion" id="corte" aria-labelledby="corte-t">
      <div className="ot-cabeza"><h2 id="corte-t">Registros de antes del corte que llegaron después</h2><Etiqueta clase={faltan ? 'ambar' : 'verde'}>{faltan ? `${faltan} por regularizar` : 'Sin pendientes'}</Etiqueta></div>
      <p className="ayuda">Corte del inventario: {fechaHoraBo(v.corte)}. {v.conteo_abierto ? 'El conteo sigue abierto: no se muestran cantidades.' : 'El conteo está cerrado y no cambia con lo que se decida aquí.'}</p>
      {v.filas.length === 0 ? <p>No llegó nada tarde.</p> : <ul className="ot-lista">{[...retenidos, ...libros].map(fila)}</ul>}
    </section>
  );
}
