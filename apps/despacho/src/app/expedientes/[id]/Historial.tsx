import Link from 'next/link';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cambios, frase, resumir, type Evento } from '@/lib/gd/textos';

/** Quién hizo qué, cuándo y por qué. Contabilidad y Gerencia ven además el valor anterior y el nuevo. No se puede editar ni borrar. */
export default async function Historial({ expediente, antes, audita }: { expediente: string; antes: number | null; audita: boolean }) {
  const { data, error } = await (await crearClienteServidor()).rpc('gd_historial', { p_expediente: expediente, p_antes: antes });
  if (error) return <p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudo leer el historial.')}</p>;
  const filas = (data ?? []) as Evento[];
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>Historial</h2><small className="ayuda">No se edita ni se borra</small></div>
      <ul className="gd-lista">{resumir(filas).map((x) => {
        const c = audita ? cambios(x) : [];
        return (
          <li key={x.id}><span className="gd-texto"><strong>{x.actor}</strong> · {frase(x)}{x.motivo ? <><br /><small>Motivo: {x.motivo}</small></> : null}
            {c.length ? <><br /><small>{c.map((y) => `${y.campo}: ${y.antes} → ${y.despues}`).join(' · ')}</small></> : null}</span><small>{fechaHoraBo(x.en)}</small></li>);
      })}</ul>
      {filas.length === 100 ? <p className="erp-vacio"><Link href={`/expedientes/${expediente}?ver=historial&antes=${filas.at(-1)!.id}`}>Ver lo anterior</Link></p> : null}
    </section>
  );
}
