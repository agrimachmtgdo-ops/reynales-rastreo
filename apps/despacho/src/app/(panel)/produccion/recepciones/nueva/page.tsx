import AvisoLectura from '@/componentes/AvisoLectura';
import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { armarCastigos, armarCastigosPropios, armarRubros, armarTabla, type ClaseProducto, type RubroRecepcion } from '@/lib/recepciones';
import { basesDescuento, silosConSaldo, tarasPorPlaca } from '@/lib/recepcionesServidor';
import { numerosUsados, placaNormal, type FilaBoleta } from '@/lib/boletaRecepcion';
import FormularioRecepcionPlanta from '@/componentes/FormularioRecepcionPlanta';
import { hayModulo } from '@/lib/calidadOperativaServidor';
import { registrarEntrada } from '../acciones';

export const dynamic = 'force-dynamic';

/**
 * Entrada de camión (1ª pesada): materia prima (soya) o aditivo de un proveedor del catálogo (diseño Subframe
 * «Recepción - v4 entrada (1ª pesada)»). Fase 0 · D: cada producto trae sus rubros de la muestra, sus clases o
 * calibres y si se recibe en báscula de plataforma (sacos).
 */
export default async function PaginaNuevaRecepcion({ searchParams }: { searchParams: Promise<{ tipo?: string }> }) {
  const tipo = (await searchParams).tipo === 'aditivo' ? 'aditivo' : 'materia_prima';
  const soya = tipo === 'materia_prima';
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const haceUnAno = `${Number(hoy.slice(0, 4)) - 1}${hoy.slice(4, 10)}T00:00:00-04:00`;
  const haceSeisMeses = new Date(`${hoy}T00:00:00-04:00`);
  haceSeisMeses.setMonth(haceSeisMeses.getMonth() - 6);
  // Publicación: este panel funciona con la base antes y después de la migración 20271003000100 (recepción
  // configurable). Antes, la materia prima se llamaba «soya» en recepciones_planta.tipo y tipos_proveedor.recepcion,
  // y no existían recepcion_plataforma, rubros_de_recepcion ni clases_producto: se leen los dos nombres y, si falta
  // lo nuevo, se usan los rubros de siempre, sin clases ni báscula de plataforma.
  const tiposLeer = soya ? ['materia_prima', 'soya'] : ['aditivo'];
  const columnasProducto = (nuevas: boolean) => `id, nombre, prefijo_lote, producto_base_id, ${nuevas ? 'recepcion_plataforma, ' : ''}recepcion_humedad_tope, recepcion_impurezas_tope, descuentos:descuentos_recepcion(factor, desde, descuento_pct), castigos:castigos_recepcion(rubro, tramos, maximo, obligatorio)`;
  const leerProductos = async () => {
    const consulta = (nuevas: boolean) => supabase.from('productos').select(columnasProducto(nuevas)).eq('tipo_material', soya ? 'materia_prima' : 'aditivo').eq('activo', true).order('nombre');
    const r = await consulta(true);
    return r.error && (r.error.code === '42703' || r.error.code === 'PGRST204') ? consulta(false) : r;
  };
  const [{ data: permisos }, { data: productos, error }, { data: provs }, { data: recientes }, bases, silos, taras, { data: enPlanta }, { data: autorizan }, { data: boletas }] = await Promise.all([
    consultarPermisos(supabase),
    leerProductos(),
    supabase.from('proveedores').select('id, codigo, nombre, zona, proveedores_tipos!inner(tipos_proveedor!inner(recepcion, activo))')
      .eq('activo', true).in('proveedores_tipos.tipos_proveedor.recepcion', tiposLeer).eq('proveedores_tipos.tipos_proveedor.activo', true).order('nombre'),
    supabase.from('recepciones_planta').select('proveedor_id, producto_id, placa, guia, neto_kg, humedad_pct, fecha, anulada_en, estado, lote:lotes_producidos(codigo)')
      .in('tipo', tiposLeer).gte('fecha', `${soya ? hoy.slice(0, 7) + '-01' : `${Number(hoy.slice(0, 4)) - 1}${hoy.slice(4, 10)}`}T00:00:00-04:00`)
      .order('fecha', { ascending: false }).limit(1000),
    basesDescuento(supabase),
    silosConSaldo(supabase),
    tarasPorPlaca(supabase, haceUnAno),
    supabase.from('recepciones_planta').select('placa').eq('estado', 'en_planta').is('anulada_en', null).limit(500),
    // C2 · Quién puede autorizar «Aceptar con condición» o «Rechazar» (la decisión se toma antes de descargar).
    soya ? supabase.rpc('autorizan_recepcion') : Promise.resolve({ data: [] }),
    // Tickets y guías de los últimos seis meses (soya y aditivos comparten la báscula): no se repiten.
    supabase.from('recepciones_planta').select('proveedor_id, guia, ticket_entrada, ticket_salida, pesaje, estado, placa, lote:lotes_producidos(codigo)')
      .is('anulada_en', null).gte('fecha', haceSeisMeses.toISOString()).order('fecha', { ascending: false }).limit(5000),
  ]);

  const cabecera = (
    <div className="rp-cabecera">
      <p className="rp-migas"><Link href="/produccion/recepciones">Producción › Recepciones</Link> › <span>Entrada de camión</span></p>
      <h1>Entrada de camión · 1ª pesada</h1>
      <p className="rp-bajada">{soya
        ? 'Registre el camión lleno al llegar y decida si se acepta antes de descargar. Queda «En planta» hasta pesar la tara a la salida; ahí se crea el lote con el neto.'
        : 'Registre el aditivo al llegar. Al pesar la tara se crea su lote, que entra en cuarentena hasta que calidad lo libere.'}</p>
    </div>
  );
  if (!permisos.registraRecepciones) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">Las recepciones las registran producción, almacén o el administrador.</div></section></>;
  }
  if (error) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">La recepción no está disponible en este momento. Avise al administrador del sistema.</div></section></>;
  }
  type FilaProducto = { id: string; nombre: string; prefijo_lote: string | null; producto_base_id: string | null; recepcion_plataforma?: boolean | null;
    recepcion_humedad_tope: number | null;
    recepcion_impurezas_tope: number | null; descuentos: { factor: string; desde: number; descuento_pct: number }[] | null;
    castigos: { rubro: string; tramos: unknown; maximo: number | null; obligatorio: boolean }[] | null };
  const filasProd = (productos ?? []) as unknown as FilaProducto[];
  // Fase 0 · D: rubros de la muestra y clases o calibres de cada producto (los suyos o los de su producto base).
  const ids = filasProd.map((x) => x.id);
  const familias = [...new Set([...ids, ...filasProd.map((x) => x.producto_base_id).filter((x): x is string => !!x)])];
  const [{ data: rubrosFilas }, { data: clasesFilas }] = ids.length ? await Promise.all([
    supabase.rpc('rubros_de_recepcion', { p_productos: ids }),
    // Solo clases de productos de materia prima o aditivo: las C-1, C-2 y C-3 de los productos terminados de soya
    // quedan en el catálogo, pero no son de recepción (la base tampoco las acepta).
    supabase.from('clases_producto').select('id, producto_id, codigo, nombre, regla, productos!inner(tipo_material)')
      .in('producto_id', familias).in('productos.tipo_material', ['materia_prima', 'aditivo']).eq('activo', true).order('orden'),
  ]) : [{ data: [] }, { data: [] }];
  const rubrosDe = (id: string) => ((rubrosFilas ?? []) as (RubroRecepcion & { producto_id: string })[]).filter((r) => r.producto_id === id);
  const clasesDe = (x: FilaProducto) => ((clasesFilas ?? []) as (ClaseProducto & { producto_id: string })[])
    .filter((c) => c.producto_id === x.id || c.producto_id === x.producto_base_id)
    .map(({ id, codigo, nombre, regla }) => ({ id, codigo, nombre, regla }));
  const lista = filasProd.map((x) => {
    const rubros = armarRubros(rubrosDe(x.id), tipo, x.recepcion_humedad_tope, x.recepcion_impurezas_tope);
    return { id: x.id, nombre: x.nombre,
      tabla: armarTabla(x.descuentos, x.recepcion_humedad_tope, x.recepcion_impurezas_tope), castigos: armarCastigos(x.castigos),
      castigosPropios: armarCastigosPropios(x.castigos, rubros),
      rubros, clases: clasesDe(x), plataforma: !!x.recepcion_plataforma };
  });
  // En los textos, la materia prima se llama «soya» mientras todos sus tipos sean soya (Yacuiba).
  const materia = filasProd.every((x) => /soya/i.test(x.nombre)) ? 'soya' : 'materia prima';
  if (lista.length === 0) {
    return (
      <>
      <AvisoLectura />
      <section className="rp-pagina">{cabecera}
        <div className="mensaje-error">{soya
          ? 'No hay un producto de materia prima activo. Márquelo en Catálogos → Productos (Tipo de material: Materia prima).'
          : 'No hay aditivos activos. Créelos en Catálogos → Productos con Tipo de material «Aditivo» y su alérgeno.'}</div>
        {!soya && <p><Link href="/produccion/recepciones/nueva">← Volver a materia prima</Link></p>}
      </section>
      </>
    );
  }

  const validas = (recientes ?? []).filter((r) => !r.anulada_en);
  // Número sugerido con año (PREFIJO-AAMMDD-NN; aditivo sin prefijo propio: RA). Si dos llegan a la vez, la base asigna el siguiente.
  const codigos: Record<string, string> = {};
  await Promise.all(filasProd.map(async (x) => {
    const { data: codigo } = await supabase.rpc('sugerir_codigo_recepcion', { p_producto: x.id, p_fecha: hoy });
    codigos[x.id] = typeof codigo === 'string' ? codigo : '…';
  }));
  // Placas ya registradas hoy: aviso de otro viaje.
  const deHoy = validas.filter((r) => new Date(r.fecha as string).toLocaleDateString('sv-SE', { timeZone: 'America/La_Paz' }) === hoy);
  const placasHoy = [...new Set(deHoy.map((r) => placaNormal(r.placa as string | null)).filter(Boolean))];
  const entregasMes = new Map<string, number>();
  const inicioMes = `${hoy.slice(0, 7)}-01`;
  for (const r of validas) {
    if ((r.fecha as string).slice(0, 10) >= inicioMes) entregasMes.set(r.proveedor_id as string, (entregasMes.get(r.proveedor_id as string) ?? 0) + 1);
  }

  const conCalidad = soya && await hayModulo();

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      <FormularioRecepcionPlanta
        accion={registrarEntrada}
        tipo={tipo}
        materia={materia}
        productos={lista}
        proveedores={((provs ?? []) as { id: string; codigo: string; nombre: string; zona: string | null }[])
          .map(({ id, codigo, nombre, zona }) => ({ id, codigo, nombre, zona, entregasMes: entregasMes.get(id) ?? 0 }))}
        silos={silos}
        entregas={validas.filter((r) => r.estado !== 'en_planta').map((r) => ({
          origen: r.proveedor_id as string, productoId: r.producto_id as string, lote: (r.lote as unknown as { codigo: string } | null)?.codigo ?? '',
          netoKg: Number(r.neto_kg), humedad: Number(r.humedad_pct),
        }))}
        codigos={codigos}
        uid={randomUUID()}
        placasHoy={placasHoy}
        hoy={hoy}
        usados={numerosUsados((boletas ?? []) as unknown as FilaBoleta[])}
        placasEnPlanta={(enPlanta ?? []).map((r) => placaNormal(r.placa as string | null)).filter(Boolean)}
        taras={taras}
        humedadBase={bases.humedad}
        impurezasBase={bases.impurezas}
        conCalidad={conCalidad}
        autorizan={(autorizan ?? []) as { id: string; nombre: string; perfil: string }[]}
      />
    </section>
    </>
  );
}
