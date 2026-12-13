import FormularioAccion from '@/componentes/FormularioAccion';
import { kgTexto } from '@/lib/turnos';
import { estadoSilo, siloSiguiente, type SiloProducto } from '@/lib/estimado';
import { cambiarSiloLlenado } from '@/app/planta/acciones';

/**
 * Turnos · E3b (diseño D3): silos de producto de la línea (harina integral) con su harina estimada, el lote en
 * curso y cuál se está llenando. La tableta, producción o el administrador cambian el silo en uso.
 */
export default function TarjetaSilosProducto({ silos, lineaId, turnoId, opera }: { silos: SiloProducto[]; lineaId: string; turnoId: string; opera: boolean }) {
  // E1 (A1): si el silo en uso pasa su capacidad, se sugiere el de menos harina y queda elegido para cambiar.
  const sugerido = siloSiguiente(silos);
  return (
    <div className="tarjeta sp-tarjeta">
      <div className="bl-tabla-cabeza"><h2>Silos de producto</h2>
        <small>Harina estimada en cada silo. Lo envasado baja el silo; al vaciarlo, el cierre de lote compara lo estimado con lo real (Producción → Silos).</small></div>
      {silos.length === 0 ? <p className="ayuda oro">La línea no tiene silos de producto. Márquelos en Catálogos → Planta → Silos (campo «Silo de producto de la línea»).</p> : (
        <ul className="sp-lista">
          {silos.map((s) => {
            const est = estadoSilo(s);
            const cap = Number(s.capacidad_kg ?? 0);
            const lleno = cap > 0 ? Math.min(100, (Number(s.saldo_kg) / cap) * 100) : 0;
            return (
              <li key={s.id}>
                <div className="sp-fila">
                  <span><strong>{s.codigo}</strong>{s.lotes.length ? ` · lote ${s.lotes.map((l) => l.codigo).join(', ')}` : ''} · <em className={`sp-estado ${est.clase}`}>{est.texto}</em></span>
                  <small>{Number(s.saldo_kg) > 0 ? `${kgTexto(Number(s.saldo_kg))} estimados` : '0 kg'}{cap > 0 ? ` de ${kgTexto(cap)}` : ''}</small>
                </div>
                <div className="sp-barra" aria-hidden="true"><div className={est.clase} style={{ width: `${lleno}%` }} /></div>
                {cap > 0 && Number(s.saldo_kg) > cap && <small className="rojo">Pasa la capacidad del silo{s.en_uso && sugerido ? `: cambie al silo ${sugerido.codigo} (el más vacío)` : ''}. Revise también el factor de ajuste.</small>}
              </li>
            );
          })}
        </ul>
      )}
      {opera && silos.length > 0 && (
        <details className="sp-cambiar" open={!!sugerido}>
          <summary>Cambiar el silo que se está llenando</summary>
          <FormularioAccion accion={cambiarSiloLlenado.bind(null, lineaId, turnoId)} boton="Guardar" claseBoton="boton secundario boton-chico" cancelar>
            <label>Silo que se está llenando
              <select name="silo_id" defaultValue={sugerido?.id ?? silos.find((s) => s.en_uso)?.id ?? ''} required>
                <option value="" disabled>Elija…</option>
                {silos.map((s) => <option key={s.id} value={s.id}>{s.codigo}{s.nombre ? ` · ${s.nombre}` : ''}</option>)}
              </select>
            </label>
            <small className="ayuda">Desde ahora, cada turno que se cierre entra a este silo.</small>
          </FormularioAccion>
        </details>
      )}
    </div>
  );
}
