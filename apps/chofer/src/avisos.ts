import { supabase } from './supabase';
import { guardarEstado, leerEstado } from './estado';
import { avisar } from './notificaciones';

export interface AvisoServidor {
  id: string;
  texto: string;
  creado_en: string;
}

/**
 * Guarda los avisos de despacho que llegaron con el envío de ubicaciones, suena una vez por
 * aviso nuevo y deja anotado que hay que confirmar «recibido».
 */
export async function recibirAvisos(lista: AvisoServidor[] | undefined) {
  if (!lista || lista.length === 0) return;
  const estado = await leerEstado();
  const conocidos = new Set(estado.avisos.map((a) => a.id));
  const nuevos = lista.filter((a) => !conocidos.has(a.id));
  const recibidos = [...new Set([...estado.avisosPorConfirmar.recibidos, ...lista.map((a) => a.id)])];
  await guardarEstado({
    avisos: [...estado.avisos, ...nuevos.map((a) => ({ ...a, entendido: false }))].slice(-20),
    avisosPorConfirmar: { ...estado.avisosPorConfirmar, recibidos },
  });
  // Un sonido corto; el texto se lee en la pantalla, con el camión detenido.
  if (nuevos.length > 0) await avisar('aviso-despacho', 'Aviso de despacho', 'Tiene un aviso de despacho. Léalo cuando se detenga.');
}

/** El chofer tocó «Entendido» (funciona sin señal: se confirma después). */
export async function marcarEntendido(id: string) {
  const estado = await leerEstado();
  await guardarEstado({
    avisos: estado.avisos.map((a) => (a.id === id ? { ...a, entendido: true } : a)),
    avisosPorConfirmar: {
      ...estado.avisosPorConfirmar,
      entendidos: [...new Set([...estado.avisosPorConfirmar.entendidos, id])],
    },
  });
  void confirmarAvisos().catch(() => undefined);
}

/** Envía las confirmaciones pendientes. Si no hay señal quedan guardadas para el próximo envío. */
export async function confirmarAvisos(): Promise<void> {
  const estado = await leerEstado();
  const { recibidos, entendidos } = estado.avisosPorConfirmar;
  if (!estado.asignacionId || (recibidos.length === 0 && entendidos.length === 0)) return;
  const { error } = await supabase.rpc('marcar_avisos', { p_asignacion: estado.asignacionId, p_recibidos: recibidos, p_entendidos: entendidos });
  if (error) return;
  // Se quita solo lo que se envió (pudo llegar otra confirmación mientras tanto).
  const actual = await leerEstado();
  await guardarEstado({
    avisosPorConfirmar: {
      recibidos: actual.avisosPorConfirmar.recibidos.filter((x) => !recibidos.includes(x)),
      entendidos: actual.avisosPorConfirmar.entendidos.filter((x) => !entendidos.includes(x)),
    },
  });
}
