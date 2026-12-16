import { crearClienteServidor } from '@/lib/supabase/server';
import { leerYo } from '@/lib/erp';
import { FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import FormTercero from '../FormTercero';

export const dynamic = 'force-dynamic';

export default async function PaginaNuevoTercero({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <FaltaMigracion titulo="Nuevo tercero" />;
  const yo = leerYo(yoCrudo);
  if (!yo.terceros) return <SinAcceso titulo="Nuevo tercero" />;
  return (
    <>
      <Resultado ok={ok} error={error} />
      <FormTercero t={{}} volver="/erp/terceros/nuevo"
        ayuda="Una sola ficha por persona o empresa, con todos sus papeles. El NIT o CI es obligatorio." />
    </>
  );
}
