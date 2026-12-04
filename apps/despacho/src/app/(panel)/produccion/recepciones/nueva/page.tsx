import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { ahoraLocal } from '@/lib/recepciones';
import { basesDescuento, silosConSaldo } from '@/lib/recepcionesServidor';
import FormularioRecepcionPlanta from '@/componentes/FormularioRecepcionPlanta';
import { registrarRecepcion } from '../acciones';

export const dynamic = 'force-dynamic';

/** Nueva recepción: soya de un productor o aditivo de un proveedor (diseño Subframe «Nueva recepción - v1»). */
export default async function PaginaNuevaRecepcion({ searchParams }: { searchParams: Promise<{ tipo?: string }> }) {
  const tipo = (await searchParams).tipo === 'aditivo' ? 'aditivo' : 'soya';
  const soya = tipo === 'soya';
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const [{ data: permisos }, { data: productos, error }, { data: prods }, { data: recientes }, bases, silos] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('productos').select('id, nombre, alergeno').eq('tipo_material', soya ? 'materia_prima' : 'aditivo').eq('activo', true).order('nombre'),
    soya ? supabase.from('productores').select('id, codigo, nombre, zona').eq('activo', true).order('nombre') : Promise.resolve({ data: [] }),
    supabase.from('recepciones_planta').select('productor_id, proveedor, neto_kg, humedad_pct, fecha, anulada_en, lote:lotes_producidos(codigo)')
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
    return <section className="rp-pagina">{cabecera}<div className="mensaje-error">Falta aplicar en Supabase la migración de recepción de soya (20270302000100_recepcion_soya.sql).</div></section>;
  }
  const lista = (productos ?? []) as { id: string; nombre: string; alergeno: string }[];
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
  let codigoSugerido = 'RA-…';
  if (soya) {
    const { data: codigo } = await supabase.rpc('sugerir_codigo_lote', { p_producto: lista[0]!.id, p_fecha: hoy });
    codigoSugerido = typeof codigo === 'string' ? codigo : 'RS-…';
  } else {
    const base = `RA-${hoy.slice(8, 10)}${hoy.slice(5, 7)}-`;
    const { data: usados } = await supabase.from('lotes_producidos').select('codigo').eq('clase', 'aditivo').like('codigo', `${base}%`);
    const tomados = new Set((usados ?? []).map((u) => u.codigo as string));
    let n = 1;
    while (tomados.has(`${base}${String(n).padStart(2, '0')}`)) n += 1;
    codigoSugerido = `${base}${String(n).padStart(2, '0')}`;
  }
  const entregasMes = new Map<string, number>();
  for (const r of validas) if (r.productor_id) entregasMes.set(r.productor_id as string, (entregasMes.get(r.productor_id as string) ?? 0) + 1);
  const proveedores = [...new Set(validas.map((r) => r.proveedor as string | null).filter((x): x is string => !!x))].sort((a, b) => a.localeCompare(b, 'es'));

  return (
    <section className="rp-pagina">
      {cabecera}
      <FormularioRecepcionPlanta
        accion={registrarRecepcion}
        tipo={tipo}
        productos={lista}
        productores={((prods ?? []) as { id: string; codigo: string; nombre: string; zona: string | null }[]).map((p) => ({ ...p, entregasMes: entregasMes.get(p.id) ?? 0 }))}
        proveedores={proveedores}
        silos={silos}
        entregas={validas.map((r) => ({
          origen: (soya ? r.productor_id : r.proveedor) as string, lote: (r.lote as unknown as { codigo: string } | null)?.codigo ?? '',
          netoKg: Number(r.neto_kg), humedad: Number(r.humedad_pct),
        }))}
        codigoSugerido={codigoSugerido}
        ahora={ahoraLocal()}
        humedadBase={bases.humedad}
        impurezasBase={bases.impurezas}
      />
    </section>
  );
}
