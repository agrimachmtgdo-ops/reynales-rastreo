import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { kgTexto } from '@/lib/turnos';
import type { SiloProducto } from '@/lib/estimado';
import { cambiarSiloLlenado } from './acciones';

/**
 * Turnos · E1 (A1 de la prueba de punta a punta): al cerrar un turno de harina el silo en uso quedó sobre su
 * capacidad. No frena el cierre: avisa y deja cambiar el silo que se llena, con el sugerido ya elegido.
 */
export default async function AvisoSiloLleno({ lineaId, turnoId, lleno, siguiente }: { lineaId: string; turnoId: string; lleno: string; siguiente?: string }) {
  const supabase = await crearClienteServidor();
  const silos = ((await supabase.rpc('silos_producto_linea', { p_linea: lineaId })).data as SiloProducto[] | null) ?? [];
  const actual = silos.find((s) => s.codigo === lleno);
  const sugerido = silos.find((s) => s.codigo === siguiente);
  if (actual && !actual.en_uso) return null; // ya se cambió el silo
  return (
    <div role="alert" className="tarjeta mensaje-aviso">
      <p>
        <strong>El silo {lleno} pasa su capacidad</strong>
        {actual ? ` (${kgTexto(Number(actual.saldo_kg))}${Number(actual.capacidad_kg ?? 0) > 0 ? ` de ${kgTexto(Number(actual.capacidad_kg))}` : ''})` : ''}.
        {' '}Cambie el silo que se está llenando antes del próximo turno{sugerido ? `: el más vacío es ${sugerido.codigo}` : ''}.
      </p>
      {silos.length > 1 && (
        <FormularioAccion accion={cambiarSiloLlenado.bind(null, lineaId, turnoId)} boton="Cambiar silo" claseBoton="boton secundario boton-chico">
          <label>Silo que se está llenando
            <select name="silo_id" defaultValue={sugerido?.id ?? actual?.id ?? ''} required>
              <option value="" disabled>Elija…</option>
              {silos.map((s) => <option key={s.id} value={s.id}>{s.codigo} · {kgTexto(Number(s.saldo_kg))}{Number(s.capacidad_kg ?? 0) > 0 ? ` de ${kgTexto(Number(s.capacidad_kg))}` : ''}</option>)}
            </select>
          </label>
        </FormularioAccion>
      )}
    </div>
  );
}
