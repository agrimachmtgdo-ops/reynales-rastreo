import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { ahoraLocal } from '@/lib/recepciones';
import { basesDescuento, silosConSaldo } from '@/lib/recepcionesServidor';
import FormularioRecepcionPlanta from '@/componentes/FormularioRecepcionPlanta';
import { registrarRecepcion } from '../acciones';

export const dynamic = 'force-dynamic';

/** Nueva recepción de soya (diseño Subframe «Nueva recepción - v1 escritorio»). */
export default async function PaginaNuevaRecepcion() {
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const [{ data: permisos }, { data: producto, error }, { data: prods }, { data: recientes }, bases, silos] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('productos').select('id, nombre, alergeno').eq('tipo_material', 'materia_prima').eq('activo', true)
      .order('nombre').limit(1).maybeSingle(),
    supabase.from('productores').select('id, codigo, nombre, zona').eq('activo', true).order('nombre'),
    supabase.from('recepciones_planta').select('productor_id, neto_kg, humedad_pct, fecha, anulada_en, lote:lotes_producidos(codigo)')
      .eq('tipo', 'soya').gte('fecha', `${hoy.slice(0, 7)}-01T00:00:00-04:00`).order('fecha', { ascending: false }).limit(1000),
    basesDescuento(supabase),
    silosConSaldo(supabase),
  ]);

  const cabecera = (
    <div className="rp-cabecera">
      <p className="rp-migas"><Link href="/produccion/recepciones">Producción › Recepciones</Link> › <span>Nueva recepción</span></p>
      <h1>Nueva recepción</h1>
      <p className="rp-bajada">Registre el camión que llega a la planta. El peso neto y el número de lote se calculan solos.</p>
    </div>
  );
  if (!permisos.registraRecepciones) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">Las recepciones las registran producción, almacén o el administrador.</div></section>;
  }
  if (error || !producto) {
    return (
      <section className="rp-pagina">{cabecera}
        <div className="mensaje-error">{error
          ? 'Falta aplicar en Supabase la migración de recepción de soya (20270302000100_recepcion_soya.sql).'
          : 'No hay un producto de materia prima activo. Márquelo en Catálogos → Productos (Tipo de material: Materia prima).'}</div>
      </section>
    );
  }

  const { data: codigo } = await supabase.rpc('sugerir_codigo_lote', { p_producto: producto.id, p_fecha: hoy });
  const validas = (recientes ?? []).filter((r) => !r.anulada_en);
  const entregasMes = new Map<string, number>();
  for (const r of validas) entregasMes.set(r.productor_id as string, (entregasMes.get(r.productor_id as string) ?? 0) + 1);
  // Silos libres o reservados para este producto (la base revisa también los alérgenos).
  const silosSoya = silos.filter((s) => !s.productoId || s.productoId === producto.id);

  return (
    <section className="rp-pagina">
      {cabecera}
      <FormularioRecepcionPlanta
        accion={registrarRecepcion}
        productoId={producto.id}
        productoNombre={producto.nombre}
        productores={(prods ?? []).map((p) => ({ ...p, entregasMes: entregasMes.get(p.id) ?? 0 }))}
        silos={silosSoya}
        entregas={validas.map((r) => ({
          productorId: r.productor_id as string, lote: (r.lote as unknown as { codigo: string } | null)?.codigo ?? '',
          netoKg: Number(r.neto_kg), humedad: Number(r.humedad_pct),
        }))}
        codigoSugerido={typeof codigo === 'string' ? codigo : 'RS-…'}
        ahora={ahoraLocal()}
        humedadBase={bases.humedad}
        impurezasBase={bases.impurezas}
      />
    </section>
  );
}
