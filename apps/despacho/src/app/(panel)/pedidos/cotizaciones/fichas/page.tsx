import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import EditorFicha, { type FuenteFicha } from '@/componentes/EditorFicha';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoFecha } from '@/lib/pedidos';
import { codigoSugerido, COLUMNAS_FICHA, type FichaEspecificacion } from '@/lib/fichas';
import { guardarFichaEspecificacion } from '../acciones';

export const dynamic = 'force-dynamic';

type Producto = { id: string; nombre: string; partida_arancelaria: string | null; producto_base_id: string | null };

/** V1b · Configuración → Fichas técnicas: especificaciones por producto con versiones. Editan administrador y gerencia. */
export default async function PaginaFichas({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios && !permisos.autorizaPrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Fichas técnicas</h1><p>Solo el administrador, gerencia y comercial las ven.</p></section></>;
  }
  const [{ data: prods }, { data: fichas, error }] = await Promise.all([
    supabase.from('productos').select('id, nombre, partida_arancelaria, producto_base_id').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('fichas_especificacion').select(COLUMNAS_FICHA).order('version', { ascending: false }),
  ]);
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Fichas técnicas</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }
  // Los productos base (con calidades que dependen de él) no se venden: se muestran al final.
  const productos = ((prods ?? []) as Producto[]);
  const esBase = new Set(productos.map((p) => p.producto_base_id).filter(Boolean) as string[]);
  const ordenados = [...productos.filter((p) => !esBase.has(p.id)), ...productos.filter((p) => esBase.has(p.id))];
  const todas = (fichas ?? []) as FichaEspecificacion[];
  const vigente = new Map(todas.filter((f) => f.vigente).map((f) => [f.producto_id, f]));
  const elegido = ordenados.find((p) => p.id === sp.producto) ?? ordenados.find((p) => vigente.has(p.id)) ?? ordenados[0];
  if (!elegido) return <><AvisoLectura /><section className="tarjeta"><h1>Fichas técnicas</h1><p>No hay productos activos.</p></section></>;
  const f = vigente.get(elegido.id) ?? null;
  const versiones = todas.filter((x) => x.producto_id === elegido.id);
  const fuentes: FuenteFicha[] = ordenados.filter((p) => p.id !== elegido.id && vigente.has(p.id))
    .map((p) => ({ nombre: p.nombre, parametros: vigente.get(p.id)!.parametros, textos: vigente.get(p.id)!.textos }));

  return (
    <>
    <AvisoLectura />
    <div className="pagina-fichas">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link>
            {permisos.autorizaPrecios && <> › <Link href="/pedidos/cotizaciones/configuracion">Configuración</Link></>}</p>
          <h1>Fichas técnicas</h1>
          <p className="ayuda">Especificaciones de calidad por producto. La versión vigente se adjunta sola a cada proforma.</p>
        </div>
        <div className="botones">
          {f && <Link className="boton secundario" href={`/pedidos/cotizaciones/fichas/${elegido.id}`}>Ver ficha impresa</Link>}
        </div>
      </div>

      <div className="rejilla-fichas">
        <nav className="tarjeta lista-productos-ficha" aria-label="Productos">
          <span className="rotulo-lista">Productos</span>
          {ordenados.map((p) => {
            const v = vigente.get(p.id);
            return (
              <Link key={p.id} href={`/pedidos/cotizaciones/fichas?producto=${p.id}`} className={p.id === elegido.id ? 'activo' : undefined}>
                <strong>{p.nombre}</strong>
                {v ? <small>Versión {v.version} vigente · {v.parametros.length} parámetros</small>
                  : <small className="sin-ficha">{esBase.has(p.id) ? 'Producto base (no se vende)' : 'Sin ficha: la proforma sale sin anexo'}</small>}
              </Link>
            );
          })}
          {fuentes.length > 0 && !f && <p className="nota-ficha">Puede partir de la ficha de otro producto con «Copiar de otro producto» y ajustar lo que cambia.</p>}
        </nav>

        <div>
          <h2 className="titulo-producto-ficha">{elegido.nombre}</h2>
          <EditorFicha
            key={`${elegido.id}-${f?.version ?? 0}`}
            accion={guardarFichaEspecificacion.bind(null, elegido.id)}
            inicial={{
              codigo: f?.codigo ?? codigoSugerido(elegido.nombre),
              descripcion: f?.descripcion ?? '',
              norma: f?.norma ?? '',
              parametros: f?.parametros ?? [],
              textos: f?.textos ?? [],
            }}
            version={f?.version ?? 0}
            fuentes={fuentes}
            soloLectura={!permisos.autorizaPrecios}
          />
          {versiones.length > 1 && (
            <section className="tarjeta bloque-ficha">
              <h2>Versiones</h2>
              <ul className="lista-versiones">
                {versiones.map((v) => (
                  <li key={v.id} className={v.vigente ? 'actual' : undefined}>
                    <Link href={`/pedidos/cotizaciones/fichas/${elegido.id}?version=${v.version}`}>v{v.version}</Link>
                    <span>{v.vigente ? 'Vigente' : 'Anterior'}</span>
                    <small>desde {formatoFecha(v.vigente_desde)}</small>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </div>
      </div>
    </div>
    </>
  );
}
