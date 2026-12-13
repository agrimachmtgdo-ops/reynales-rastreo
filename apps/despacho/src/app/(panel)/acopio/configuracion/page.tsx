import ConfiguracionAcopio from '@/componentes/ConfiguracionAcopio';
import { guardarConfiguracion } from '../acciones';
import { CabeceraAcopio, contextoAcopio, leerConfiguracion, SinAcopio } from '../comun';

export const dynamic = 'force-dynamic';

/** Fase 1 · A · Configuración del acopio de esta base (solo el administrador). */
export default async function PaginaConfiguracionAcopio() {
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <SinAcopio activo={activo} ve={ve} />;
  const cabecera = (
    <CabeceraAcopio titulo="Configuración del acopio" seccion="configuracion" permisos={permisos}
      bajada="Tipo de proveedor de los productores, producto que se acopia, peso de un saco vacío y numeración de las boletas." />
  );
  if (!permisos.esAdmin) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">La configuración del acopio la cambia el administrador.</div></section>;
  }
  const [config, { data: tipos }, { data: productos }, { data: ultima }] = await Promise.all([
    leerConfiguracion(supabase),
    supabase.from('tipos_proveedor').select('id, nombre').eq('recepcion', 'materia_prima').eq('activo', true).order('nombre'),
    supabase.from('productos').select('id, nombre').eq('tipo_material', 'materia_prima').eq('activo', true).order('nombre'),
    supabase.from('boletas_acopio').select('numero').order('numero', { ascending: false }).limit(1).maybeSingle(),
  ]);
  if (!config) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">No se pudo leer la configuración del acopio. Vuelva a intentarlo.</div></section>;
  }
  return (
    <section className="rp-pagina">
      {cabecera}
      <ConfiguracionAcopio
        accion={guardarConfiguracion}
        tipos={(tipos ?? []) as { id: string; nombre: string }[]}
        productos={(productos ?? []) as { id: string; nombre: string }[]}
        valores={config}
        minimo={((ultima as { numero: number } | null)?.numero ?? 0) + 1}
      />
    </section>
  );
}
