import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { ahoraLocal, armarTabla } from '@/lib/recepciones';
import { basesDescuento, silosConSaldo } from '@/lib/recepcionesServidor';
import FormularioRecepcionPlanta from '@/componentes/FormularioRecepcionPlanta';
import { registrarRecepcion } from '../acciones';

export const dynamic = 'force-dynamic';

/** Nueva recepción: soya o aditivo de un proveedor del catálogo (diseño Subframe «Nueva recepción - v1», «v2 aditivo con proveedor» y «v3 tipo de producto»). */
export default async function PaginaNuevaRecepcion({ searchParams }: { searchParams: Promise<{ tipo?: string }> }) {
  const tipo = (await searchParams).tipo === 'aditivo' ? 'aditivo' : 'soya';
  const soya = tipo === 'soya';
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const [{ data: permisos }, { data: productos, error }, { data: provs }, { data: recientes }, bases, silos] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('productos').select('id, nombre, alergeno, prefijo_lote, recepcion_humedad_tope, recepcion_impurezas_tope, descuentos:descuentos_recepcion(factor, desde, descuento_pct)').eq('tipo_material', soya ? 'materia_prima' : 'aditivo').eq('activo', true).order('nombre'),
    supabase.from('proveedores').select('id, codigo, nombre, zona, proveedores_tipos!inner(tipos_proveedor!inner(recepcion, activo))')
      .eq('activo', true).eq('proveedores_tipos.tipos_proveedor.recepcion', tipo).eq('proveedores_tipos.tipos_proveedor.activo', true).order('nombre'),
    supabase.from('recepciones_planta').select('proveedor_id, producto_id, placa, guia, neto_kg, humedad_pct, fecha, anulada_en, lote:lotes_producidos(codigo)')
      .eq('tipo', tipo).gte('fecha', `${soya ? hoy.slice(0, 7) + '-01' : `${Number(hoy.slice(0, 4)) - 1}${hoy.slice(4, 10)}`}T00:00:00-04:00`)
      .order('fecha', { ascending: false }).limit(1000),
    basesDescuento(supabase),
    silosConSaldo(supabase),
  ]);

  const cabecera = (
    <div className="rp-cabecera">
      <p className="rp-migas"><Link href="/produccion/recepciones">Producción › Recepciones</Link> › <span>Nueva recepción</span></p>
      <h1>Nueva recepción</h1>
      <p className="rp-bajada">{soya
        ? 'Registre el camión que llega a la planta. El peso neto y el número de lote se calculan solos.'
        : 'Registre el aditivo que llega. Su lote entra en cuarentena hasta que calidad lo analice y lo libere.'}</p>
    </div>
  );
  if (!permisos.registraRecepciones) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">Las recepciones las registran producción, almacén o el administrador.</div></section>;
  }
  if (error) {
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">La recepción no está disponible en este momento. Avise al administrador del sistema.</div></section>;
  }
  type FilaProducto = { id: string; nombre: string; alergeno: string; prefijo_lote: string | null; recepcion_humedad_tope: number | null;
    recepcion_impurezas_tope: number | null; descuentos: { factor: string; desde: number; descuento_pct: number }[] | null };
  const filasProd = (productos ?? []) as unknown as FilaProducto[];
  const lista = filasProd.map((x) => ({ id: x.id, nombre: x.nombre, alergeno: x.alergeno,
    tabla: armarTabla(x.descuentos, x.recepcion_humedad_tope, x.recepcion_impurezas_tope) }));
  if (lista.length === 0) {
    return (
      <section className="rp-pagina">{cabecera}
        <div className="mensaje-error">{soya
          ? 'No hay un producto de materia prima activo. Márquelo en Catálogos → Productos (Tipo de material: Materia prima).'
          : 'No hay aditivos activos. Créelos en Catálogos → Productos con Tipo de material «Aditivo» y su alérgeno.'}</div>
        {!soya && <p><Link href="/produccion/recepciones/nueva">← Volver a soya en grano</Link></p>}
      </section>
    );
  }

  const validas = (recientes ?? []).filter((r) => !r.anulada_en);
  // Número sugerido con año (PREFIJO-DDMMAA-NN; aditivo sin prefijo propio: RA). Si dos llegan a la vez, la base asigna el siguiente.
  const codigos: Record<string, string> = {};
  await Promise.all(filasProd.map(async (x) => {
    const { data: codigo } = await supabase.rpc('sugerir_codigo_recepcion', { p_producto: x.id, p_fecha: hoy });
    codigos[x.id] = typeof codigo === 'string' ? codigo : '…';
  }));
  // Placas y guías ya registradas hoy: aviso de camión repetido.
  const deHoy = validas.filter((r) => new Date(r.fecha as string).toLocaleDateString('sv-SE', { timeZone: 'America/La_Paz' }) === hoy);
  const placasHoy = [...new Set(deHoy.map((r) => String(r.placa ?? '').toUpperCase()).filter(Boolean))];
  const guiasHoy = [...new Set(deHoy.map((r) => String(r.guia ?? '').toUpperCase()).filter(Boolean))];
  const entregasMes = new Map<string, number>();
  const inicioMes = `${hoy.slice(0, 7)}-01`;
  for (const r of validas) {
    if ((r.fecha as string).slice(0, 10) >= inicioMes) entregasMes.set(r.proveedor_id as string, (entregasMes.get(r.proveedor_id as string) ?? 0) + 1);
  }

  return (
    <section className="rp-pagina">
      {cabecera}
      <FormularioRecepcionPlanta
        accion={registrarRecepcion}
        tipo={tipo}
        productos={lista}
        proveedores={((provs ?? []) as { id: string; codigo: string; nombre: string; zona: string | null }[])
          .map(({ id, codigo, nombre, zona }) => ({ id, codigo, nombre, zona, entregasMes: entregasMes.get(id) ?? 0 }))}
        silos={silos}
        entregas={validas.map((r) => ({
          origen: r.proveedor_id as string, productoId: r.producto_id as string, lote: (r.lote as unknown as { codigo: string } | null)?.codigo ?? '',
          netoKg: Number(r.neto_kg), humedad: Number(r.humedad_pct),
        }))}
        codigos={codigos}
        uid={randomUUID()}
        placasHoy={placasHoy}
        guiasHoy={guiasHoy}
        ahora={ahoraLocal()}
        humedadBase={bases.humedad}
        impurezasBase={bases.impurezas}
      />
    </section>
  );
}
