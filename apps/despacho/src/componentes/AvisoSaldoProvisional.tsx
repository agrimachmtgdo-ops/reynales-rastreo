import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cerradosPorDeclarar, textoProvisional, type TurnoPorDeclarar } from '@/lib/hisExtPendientes';

/** Mientras falte declarar HIS-EXT, los saldos afectados son provisionales: se avisa donde se consultan existencias. */
export default async function AvisoSaldoProvisional() {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('his_ext_por_declarar');
  const lista = (Array.isArray(data) ? data : []) as TurnoPorDeclarar[];
  const a = textoProvisional(lista);
  if (!a) return null;
  return (
    <div className="mensaje-aviso" role="status">
      <strong>Saldos provisionales en {a.silos}.</strong> Falta declarar de dónde salieron {a.hasta} de grano{a.turnos > 1 ? ` en ${a.turnos} turnos` : ''}. No tome estos saldos como existencia física confirmada ni el rendimiento de harina de esas fechas como definitivo.{' '}
      {cerradosPorDeclarar(lista).slice(0, 3).map((t) => <Link key={t.turno_id} href={`/planta/${t.turno_id}`}>Declarar {t.fecha.split('-').reverse().slice(0, 2).join('/')}{t.turno ? ` · ${t.turno}` : ''}{' '}</Link>)}
      <Link href="/produccion/silos/conciliacion#his-ext">Ver conciliación</Link>
    </div>
  );
}
