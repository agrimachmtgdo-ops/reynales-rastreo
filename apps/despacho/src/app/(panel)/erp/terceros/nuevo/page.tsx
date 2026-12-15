import { crearClienteServidor } from '@/lib/supabase/server';
import { leerYo } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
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
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div><p className="teso-antetitulo">ERP · Terceros</p><h1>Nuevo tercero</h1>
          <p className="ayuda">Antes de registrar, busque en la lista: si ya existe, agréguele el papel que le falta.</p></div>
      </div>
      {yo.acceso && <PestanasErp activa="terceros" />}
      <Resultado ok={ok} error={error} />
      <section className="tarjeta"><FormTercero t={{}} volver="/erp/terceros/nuevo" /></section>
    </div>
  );
}
