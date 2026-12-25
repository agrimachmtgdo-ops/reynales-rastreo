import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { presentacionTexto, type Presentacion } from '@/lib/turnos';
import { avanzarEnvasado } from './acciones';
import type { EnvasadoAbierto } from './FormularioEnvasado';

const hora = (iso: string) => new Date(iso).toLocaleString('es-BO', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: 'America/La_Paz' });

/** Envasados empezados y sin registrar. Son borradores: el silo no se descuenta hasta confirmar. */
export default function EnvasadosAbiertos({ lista, codigos, elegido, ruta }: { lista: EnvasadoAbierto[]; codigos: Map<string, string>; elegido?: string; ruta: string }) {
  if (!lista.length) return null;
  return (
    <section className="ev-tarjeta ev-abiertos" aria-labelledby="ev-ab">
      <h2 id="ev-ab" className="ev-titulo">Empezados y sin registrar</h2>
      <p className="ev-ayuda">Todavía no se descontó nada del silo.</p>
      <ul>{lista.map((e) => (
        <li key={e.id}>
          <div><strong>{e.terminado_en ? 'Terminado' : 'Envasando'} de {codigos.get(e.silo_id) ?? 'silo'} · {presentacionTexto(e.presentacion as Presentacion)}</strong>
            <span className="ev-ayuda">Desde {hora(e.iniciado_en)}{e.terminado_en ? ` hasta ${hora(e.terminado_en)}` : ''}{e.quien ? ` · ${e.quien}` : ''}{e.unidades ? ` · último avance: ${e.unidades.toLocaleString('es-BO')}` : ''}</span></div>
          <div className="ev-pasos">
            {!e.terminado_en && <>
              <FormularioAccion accion={avanzarEnvasado.bind(null, e.id, 'avance')} boton="Guardar avance" claseBoton="boton secundario"><label>Van hasta ahora<input name="unidades" inputMode="numeric" autoComplete="off" placeholder="Cantidad" /></label></FormularioAccion>
              <FormularioAccion accion={avanzarEnvasado.bind(null, e.id, 'terminar')} boton="Terminar ahora">{null}</FormularioAccion>
            </>}
            {e.terminado_en && (elegido === e.id ? <span className="ev-ayuda">Complete los datos aquí abajo.</span> : <Link className="boton" href={`${ruta}?abierto=${e.id}`}>Contar y registrar</Link>)}
            <details className="ev-anular"><summary>Descartar</summary>
              <FormularioAccion accion={avanzarEnvasado.bind(null, e.id, 'descartar')} boton="Descartar" claseBoton="boton secundario"><label>Por qué se descarta <Req /><input name="motivo" required maxLength={300} autoComplete="off" placeholder="Ej. Silo equivocado" /></label></FormularioAccion>
            </details>
          </div>
        </li>))}</ul>
    </section>
  );
}
