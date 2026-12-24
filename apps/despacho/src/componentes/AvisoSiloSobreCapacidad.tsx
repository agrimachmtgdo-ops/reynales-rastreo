import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { silosExcedidos, type SiloComprobado } from '@/lib/origenProduccion';

const kg = (n: number) => `${Math.round(Number(n)).toLocaleString('es-BO')} kg`;

/** Un silo de harina con más kilos en libros que los que caben: falta registrar envasado o contar. No ajusta nada. */
export default async function AvisoSiloSobreCapacidad() {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('produccion_calculada_comprobada');
  const lista = silosExcedidos(Array.isArray(data) ? (data as SiloComprobado[]) : []);
  if (!lista.length) return null;
  return (
    <div className="mensaje-aviso" role="status">
      <strong>{lista.length === 1 ? `${lista[0]!.silo} figura con más harina de la que cabe.` : `${lista.map((s) => s.silo).join(', ')} figuran con más harina de la que cabe.`}</strong>{' '}
      {lista.map((s) => `${s.silo}: ${kg(s.saldo_kg)} en libros, capacidad ${kg(Number(s.capacidad_kg))}`).join('. ')}.{' '}
      Registre el <Link href="/planta/envasar-silo">envasado que falte</Link> y después el <Link href="/produccion/silos">conteo del silo</Link>.
    </div>
  );
}
