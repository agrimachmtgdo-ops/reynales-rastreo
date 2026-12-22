import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { navesSugeridas } from '@/lib/naves';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { presentacionSugerida } from '@/lib/lotes';
import FormularioLote, { type LoteReciente, type ProductoLote } from '@/componentes/FormularioLote';
import { registrarLote } from '../acciones';

export const dynamic = 'force-dynamic';


/** Registrar un lote producido (rediseño aprobado; pensado también para el celular de planta). */
export default async function NuevoLote({ searchParams }: { searchParams: Promise<{ producto?: string; inicial?: string }> }) {
  const { producto: elegido, inicial } = await searchParams;
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const [{ data: permisos }, { data: productos }, { data: recientes }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('productos').select('id, nombre, presentacion, vida_util_dias, control_rojo_fenol, control_fisico').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('lotes_producidos')
      .select('id, producto_id, codigo, fecha_produccion, presentacion, unidades_producidas, kg_producidos, nave, estado').eq('clase', 'terminado')
      .order('creado_en', { ascending: false }).limit(100),
  ]);

  if (!permisos.registraLotes) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <h1>Nuevo lote</h1>
        <p>Registran lotes los perfiles Producción, Almacén, Logística y el administrador. Pídale a un administrador que le agregue el perfil.</p>
        <Link href="/lotes" className="boton secundario">Volver al inventario</Link>
      </section>
      </>
    );
  }

  // Número que el sistema pondría hoy a cada producto (el definitivo se fija al guardar).
  const lista: ProductoLote[] = await Promise.all((productos ?? []).map(async (p) => {
    const { data: codigo } = await supabase.rpc('sugerir_codigo_lote', { p_producto: p.id, p_fecha: hoy });
    return {
      id: p.id,
      nombre: p.nombre,
      vida_util_dias: p.vida_util_dias,
      presentacion: presentacionSugerida(p.presentacion) ?? 'saco_50',
      codigoHoy: typeof codigo === 'string' ? codigo : 'L-0000-01',
      control_rojo_fenol: Boolean(p.control_rojo_fenol),
      control_fisico: Boolean(p.control_fisico),
    };
  }));
  const naves = navesSugeridas((recientes ?? []).map((r) => r.nave));

  return (
    <>
    <AvisoLectura />
    <section className="pagina-lote-nuevo-v2">
      <p className="migas"><Link href="/lotes">Lotes</Link> / Nuevo lote</p>
      <h1>Nuevo lote</h1>
      <FormularioLote
        productos={lista}
        recientes={(recientes ?? []) as LoteReciente[]}
        naves={naves}
        hoy={hoy}
        productoInicial={lista.some((p) => p.id === elegido) ? elegido : undefined}
        inicial={inicial === '1'}
        registrar={registrarLote}
      />
    </section>
    </>
  );
}
