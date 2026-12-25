import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import { estadoSoya, type SoyaTurno } from '@/lib/soyaTurno';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { kgTexto } from '@/lib/turnos';
import { declararSoya } from './accionesSoya';
import './soyaTurno.css';

/** De qué silo salió la soya del turno. El cálculo no cambia: cambia el silo que la entrega. */
export default function SoyaDelTurno({ turnoId, v }: { turnoId: string; v: SoyaTurno }) {
  const e = estadoSoya(v);
  const calculada = Number(v.calculada_kg ?? 0);
  const opciones = v.opciones ?? [];
  return (
    <section className="pt-seccion hx sy" aria-labelledby="sy-titulo">
      <h2 id="sy-titulo">Soya usada en el turno <small className="pl-sub">{kgTexto(calculada)} calculados</small></h2>
      <p className={`pt-alerta ${e.tono}`} role="status"><strong>{e.texto}</strong></p>
      {(v.salidas ?? []).map((s) => (
        <div key={`${s.silo}-${s.calculada}`} className="pl-aditivos-fila"><span>{s.silo}<small> · {s.calculada ? 'Calculado' : 'Registrado por el jefe'}</small></span><strong>{kgTexto(Number(s.kg))}</strong></div>
      ))}
      {v.indicado && <p className="ayuda">Indicado a las {horaLaPaz(v.indicado.registrado_en)}: {v.indicado.nota}</p>}
      {v.puede && opciones.length > 1 && calculada > 0 && (
        <details className="hx-corregir" open={(v.salidas ?? []).some((s) => s.siguio) || undefined}><summary>Salió de otro silo</summary>
          <FormularioAccion accion={declararSoya.bind(null, turnoId, randomUUID())} boton="Registrar silo" clase="hx-form sy-form"
            confirmar="La soya sale en libros del silo que eligió y el anterior recupera lo que no entregó. ¿Registrar?" accionConfirmar="Sí, registrar">
            <label>¿De qué silo salió? *
              <select name="silo" required defaultValue="">
                <option value="" disabled>Elija el silo</option>
                {opciones.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {kgTexto(Number(o.saldo_kg))} en libros{o.actual ? ' · el actual' : ''}</option>)}
              </select></label>
            <fieldset><legend>¿Cuánto? *</legend>
              <label className="sy-opcion"><input type="radio" name="alcance" value="toda" required /><span>Toda la soya calculada</span></label>
              <label className="sy-opcion"><input type="radio" name="alcance" value="parte" /><span>Solo una parte</span></label>
            </fieldset>
            <label className="sy-kg">Kilos de esa parte *<input name="kg" inputMode="decimal" autoComplete="off" maxLength={9} placeholder="Ej. 5.000" /></label>
            <label>¿Cómo se sabe? *<input name="nota" autoComplete="off" minLength={5} maxLength={300} placeholder="Ej. el jefe abrió ese silo al empezar" required /></label>
          </FormularioAccion>
        </details>
      )}
    </section>
  );
}
