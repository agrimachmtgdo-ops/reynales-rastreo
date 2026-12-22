import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerYo } from '@/lib/erp';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { veFinanzasErp } from '@/lib/menu';
import { FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import FormTercero from '../FormTercero';

export const dynamic = 'force-dynamic';

export default async function PaginaNuevoTercero({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { ok, error } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Nuevo tercero" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.terceros) return <><AvisoLectura /><SinAcceso titulo="Nuevo tercero" /></>;
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  const soloCliente = !veFinanzasErp(permisos);
  return (
    <>
      <AvisoLectura />
      <Resultado ok={ok} error={error} />
      <FormTercero t={{}} volver="/erp/terceros/nuevo" soloCliente={soloCliente} titulo={soloCliente ? 'Nuevo cliente' : undefined}
        ayuda="Una sola ficha por persona o empresa, con todos sus papeles. El NIT o CI es obligatorio." />
    </>
  );
}
