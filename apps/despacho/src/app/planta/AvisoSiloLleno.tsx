import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { kgTexto } from '@/lib/turnos';
import { silosLlenos, type SiloProducto } from '@/lib/estimado';

/**
 * P4 · regla de planta (13-dic-2026): al cerrar un turno de harina, los silos se llenan solos en cascada
 * (EX-01 → EX-02 → …). Aquí solo se informa por dónde pasó la harina y, si quedaron todos llenos, se avisa.
 * El operador no cambia el silo.
 */
export default async function AvisoSiloLleno({ lineaId, cascada, llenos }: { lineaId: string; cascada: string[]; llenos: boolean }) {
  const supabase = await crearClienteServidor();
  const silos = ((await supabase.rpc('silos_producto_linea', { p_linea: lineaId })).data as SiloProducto[] | null) ?? [];
  const todos = llenos && (silos.length === 0 || silosLlenos(silos));
  const enUso = silos.find((s) => s.en_uso);
  if (todos) {
    const total = silos.reduce((a, s) => a + Number(s.saldo_kg), 0);
    const cap = silos.reduce((a, s) => a + Number(s.capacidad_kg ?? 0), 0);
    return (
      <div role="alert" className="tarjeta mensaje-aviso">
        <p><strong>Los {silos.length || ''} silos de harina están llenos</strong>{cap > 0 ? ` (${kgTexto(total)} estimados de ${kgTexto(cap)})` : ''}.
          {' '}Lo que sobró del turno quedó en {enUso?.codigo ?? cascada[cascada.length - 1] ?? 'el último silo'}. Envase desde silo antes del próximo turno.</p>
        <Link className="boton secundario boton-chico" href="/planta/envasar-silo">Envasar desde silo</Link>
      </div>
    );
  }
  if (cascada.length < 2) return null;
  return (
    <div role="status" className="tarjeta mensaje-ok">
      <p>La harina del turno pasó sola de <strong>{cascada.join(' → ')}</strong>
        {enUso ? <> · ahora se llena <strong>{enUso.codigo}</strong>{Number(enUso.capacidad_kg ?? 0) > 0 ? ` (${kgTexto(Number(enUso.saldo_kg))} de ${kgTexto(Number(enUso.capacidad_kg))})` : ''}</> : null}.</p>
    </div>
  );
}
