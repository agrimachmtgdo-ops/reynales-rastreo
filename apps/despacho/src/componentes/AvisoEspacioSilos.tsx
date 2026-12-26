import Link from 'next/link';
import { detalleError } from '@/lib/errores';
import { avisoEspacio, programaHarina, type EspacioSilos } from '@/lib/espacioSilos';
import { fechaHoraBo } from '@/lib/fechas';
import { fechaCorta } from '@/lib/planProduccion';
import type { DatosPlan } from '@/lib/planServidor';
import { crearClienteServidor } from '@/lib/supabase/server';

const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;

/** Planificación: avisa cuando la harina programada no entra en los silos. Solo informa: no cambia el plan ni lo bloquea. */
export default async function AvisoEspacioSilos({ datos, ve }: { datos: DatosPlan; ve: boolean }) {
  if (!ve || datos.error) return null;
  const { data, error } = await (await crearClienteServidor()).rpc('espacio_silos_harina');
  if (error) return error.code === 'PGRST202' ? null : <p className="mensaje-error" role="alert">No se pudo comparar el plan con el espacio de los silos: {detalleError(error)}</p>;
  const e = data as EspacioSilos;
  const aviso = (titulo: string, texto: string, alerta: boolean, enlace = true) => (
    <div className="aviso-plan" role={alerta ? 'alert' : 'status'}><span className="icono-aviso-plan" aria-hidden="true">{alerta ? '!' : 'i'}</span><div><strong>{titulo}</strong><span>{texto}</span></div>
      {enlace && <Link className="boton secundario no-imprimir" href="/produccion/silos/capacidad">Medir capacidad</Link>}</div>);
  if (e.conteo_abierto && e.libre_kg == null) return aviso('Hay un conteo físico abierto.', `Corte del ${fechaHoraBo(e.conteo_abierto)}. El espacio de los silos se compara con el plan cuando el conteo se cierre.`, false, false);
  if (!e.silos) return null;
  const a = avisoEspacio(e, programaHarina(datos, e.productos ?? [])), sinMedir = e.capacidad_sin_medir ?? [], sinCapacidad = e.sin_capacidad ?? [];
  const base = [
    `Espacio libre neto: ${kg(Math.max(0, a.neto_kg))} (${kg(Number(e.libre_kg))} libres menos ${kg(Number(e.exceso_kg))} de exceso).`,
    sinCapacidad.length ? `Sin capacidad cargada: ${sinCapacidad.join(', ')}.` : '',
    sinMedir.length ? 'La capacidad es provisional: falta la medición física.' : '',
  ].filter(Boolean).join(' ');
  if (a.neto_kg < 0 && !a.excede) return aviso('La harina registrada ya no cabe en los silos.', `Hay ${kg(-a.neto_kg)} sin lugar. ${base}`, true);
  if (a.excede) return aviso(`La harina programada no cabe en los silos desde el ${fechaCorta(a.excede.fecha)}.`, `Hasta ese día hay ${kg(a.excede.programado_kg)} programados: hay que envasar al menos ${kg(a.excede.envasar_kg)} antes de terminarlo. ${base}`, true);
  if (a.programado_kg <= 0) return null;
  return aviso('La harina programada cabe en los silos.', `${kg(a.programado_kg)} hasta el ${fechaCorta(a.hasta!)}. ${base}`, false);
}
