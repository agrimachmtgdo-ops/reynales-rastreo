import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import {
  ADUANAS, FILAS_VISIBLES, RELACIONES, SUBPARTIDA_HARINA, TEXTO_ADUANAS, TEXTO_OPORTUNIDAD, TEXTO_RELACION,
  ddmm, diaMes, filtrar, filtrosLista, nombreEmpresa, tendencia, textoMarcas, textoRelacion, toneladas, usd,
  nombreProducto, type Comprador, type ListaCompradores, type Oportunidad, type ProductoVigilado,
} from '@/lib/compradores';
import SelectorProductoMercado from '@/componentes/SelectorProductoMercado';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';
import { crearProspectoComprador, crearTareaOportunidad, descartarOportunidad } from './acciones';

export const dynamic = 'force-dynamic';

/** Próximo martes (lectura semanal de la SUNAT), «15/12». */
function proximoMartes(): string {
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const d = new Date(`${hoy}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + ((2 - d.getUTCDay() + 7) % 7 || 7));
  return ddmm(d.toISOString().slice(0, 10));
}

const claseRelacion = (c: Comprador) => (c.oportunidad ? 'cpr-chip-oro' : c.relacion === 'cliente' ? 'cpr-chip-verde' : c.relacion === 'prospecto' ? 'cpr-chip-suave' : 'cpr-chip-gris');

/** Comercial → Compradores del Perú (F1b, diseño «Compradores - v1 lista escritorio»). */
export default async function PaginaCompradores({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const f = filtrosLista(sp);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Compradores del Perú</h1><p>Esta página la ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const [{ data, error }, { data: prodData }] = await Promise.all([
    supabase.rpc('mercado_compradores', { p_subpartida: f.sub, p_aduanas: f.aduanas, p_semanas: 9 }),
    supabase.from('mercado_subpartidas').select('subpartida, nombre, vendemos').eq('activa', true).order('orden'),
  ]);
  const productos = (prodData ?? []) as ProductoVigilado[];
  const producto = nombreProducto(productos, f.sub);
  const enlace = (cambios: Record<string, string | null>) => {
    const q = new URLSearchParams();
    const base: Record<string, string | null> = { sub: f.sub === SUBPARTIDA_HARINA ? null : f.sub, ad: f.aduanas === 'desaguadero' ? null : f.aduanas, rel: f.relacion === 'todos' ? null : f.relacion, q: f.q || null };
    for (const [k, v] of Object.entries({ ...base, ...cambios })) if (v) q.set(k, v);
    const s = q.toString();
    return s ? `/comercial/compradores?${s}` : '/comercial/compradores';
  };

  const cabecera = (
    <div className="cpr-cabecera">
      <div>
        <p className="wa-migas">Comercial › Compradores</p>
        <h1>Compradores del Perú</h1>
        <p className="wa-subtitulo">Empresas que importan {producto} según la SUNAT: cuánto compran, a qué marca y a qué precio. Datos públicos por RUC.</p>
      </div>
      {!error && (data as ListaCompradores | null)?.hay_datos && (
        <a className="boton secundario" href={`/comercial/compradores/exportar?sub=${f.sub}&ad=${f.aduanas}`}>Excel</a>
      )}
    </div>
  );

  const filtros = (lista?: ListaCompradores) => (
    <div className="cpr-filtros">
      {productos.length > 0 && (
        <SelectorProductoMercado productos={productos} actual={f.sub}
          conservar={{ ad: f.aduanas === 'desaguadero' ? null : f.aduanas, rel: f.relacion === 'todos' ? null : f.relacion, q: f.q || null }} />
      )}
      <nav className="segmento-estado" aria-label="Aduanas">
        {ADUANAS.map((a) => <Link key={a} href={enlace({ ad: a === 'desaguadero' ? null : a })} className={f.aduanas === a ? 'activo' : ''}>{TEXTO_ADUANAS[a]}</Link>)}
      </nav>
      <nav className="segmento-estado" aria-label="Relación con nuestra empresa">
        {RELACIONES.map((r) => <Link key={r} href={enlace({ rel: r === 'todos' ? null : r })} className={f.relacion === r ? 'activo' : ''}>{TEXTO_RELACION[r]}</Link>)}
      </nav>
      <form className="pros-buscar cpr-buscar" action="/comercial/compradores">
        {f.sub !== SUBPARTIDA_HARINA && <input type="hidden" name="sub" value={f.sub} />}
        {f.aduanas !== 'desaguadero' && <input type="hidden" name="ad" value={f.aduanas} />}
        {f.relacion !== 'todos' && <input type="hidden" name="rel" value={f.relacion} />}
        <input type="search" name="q" defaultValue={f.q} placeholder="Buscar por nombre o RUC" aria-label="Buscar comprador" />
      </form>
      {lista?.hay_datos && (
        <p className="mer-estado-datos cpr-estado-datos"><span className="mer-punto" />SUNAT {diaMes(lista.desde)} – {diaMes(lista.hasta)} · próxima lectura mar {proximoMartes()}</p>
      )}
    </div>
  );

  if (error) {
    const falta = error.message.includes('Could not find') || error.message.includes('does not exist');
    return (
      <>
      <AvisoLectura />
      <div className="cpr-pagina">{cabecera}
        <section className="tarjeta"><div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer: ${detalleError(error)}`}</div></section>
      </div>
      </>
    );
  }
  const lista = data as ListaCompradores;
  if (!lista?.hay_datos) {
    return (
      <>
      <AvisoLectura />
      <div className="cpr-pagina">{cabecera}{filtros()}
        <section className="tarjeta"><p>{f.aduanas === 'desaguadero'
          ? 'Todavía no hay datos de la SUNAT para este producto. La lectura corre cada martes.'
          : 'Todavía no hay datos de otras aduanas: se están leyendo las semanas publicadas (tarda unas horas después de aplicar la migración).'}</p></section>
      </div>
      </>
    );
  }

  const r = lista.resumen!;
  const todos = lista.compradores ?? [];
  const filas = filtrar(todos, f.relacion, f.q);
  const visibles = f.todos ? filas : filas.slice(0, FILAS_VISIBLES);
  const maxMes = Math.max(1, ...todos.map((c) => c.compra_mes));
  const meses = lista.meses ?? 2;
  const textoMeses = meses >= 1.5 ? `${Math.round(meses)} MESES` : 'EL PERIODO';
  const porTipo = r.oportunidades_por_tipo ?? {};
  const textoOps = ([['nuevo', 'nuevo', 'nuevos'], ['crece', 'crece rápido', 'crecen rápido'], ['cliente_bajo', 'cliente bajó', 'clientes bajaron']] as const)
    .filter(([k]) => porTipo[k]).map(([k, uno, varios]) => `${porTipo[k]} ${porTipo[k] === 1 ? uno : varios}`).join(' · ');
  const hayNoComparable = visibles.some((c) => !c.comparable && c.fob_t != null);
  const ops = lista.oportunidades ?? [];
  const nuevos = ops.filter((o) => o.tipo === 'nuevo');
  const destacadas = ops.filter((o) => o.tipo !== 'nuevo').slice(0, 4);

  const tarjetaOportunidad = (o: Oportunidad) => {
    const c = todos.find((x) => x.ruc === o.ruc);
    const yaRelacion = c && c.relacion !== 'sin_contacto';
    return (
      <div key={o.id} className={`cpr-op${o.tipo === 'cliente_bajo' ? ' cpr-op-oro' : ''}`}>
        <div className="cpr-op-cabeza"><span>{TEXTO_OPORTUNIDAD[o.tipo].toUpperCase()}</span><small>{ddmm(o.semana)}</small></div>
        <strong>{nombreEmpresa(o.importador)}</strong>
        <p>{o.detalle}</p>
        <div className="cpr-op-botones">
          {yaRelacion
            ? <FormularioAccion accion={crearTareaOportunidad} boton="Crear tarea" claseBoton="boton boton-chico"><input type="hidden" name="oportunidad" value={o.id} /><input type="hidden" name="ruc" value={o.ruc} /></FormularioAccion>
            : <FormularioAccion accion={crearProspectoComprador} boton="Crear prospecto" claseBoton="boton boton-chico"><input type="hidden" name="ruc" value={o.ruc} /><input type="hidden" name="subpartida" value={f.sub} /><input type="hidden" name="oportunidad" value={o.id} /></FormularioAccion>}
          <Link className="boton secundario boton-chico" href={`/comercial/compradores/${o.ruc}?sub=${f.sub}`}>Ver ficha</Link>
          <FormularioAccion accion={descartarOportunidad} boton="No interesa" accionConfirmar="Sí, descartar" claseBoton="cpr-enlace" confirmar="¿Descartar esta oportunidad?"><input type="hidden" name="oportunidad" value={o.id} /><input type="hidden" name="ruc" value={o.ruc} /></FormularioAccion>
        </div>
      </div>
    );
  };

  return (
    <>
    <AvisoLectura />
    <div className="cpr-pagina">
      {cabecera}
      {filtros(lista)}

      <div className="cpr-tarjetas">
        <div className="cpr-cifra"><span>COMPRADORES</span><strong>{r.compradores}</strong><small>{r.compradores > 10 && r.top10_pct != null ? `10 compran el ${Math.round(r.top10_pct)} % del volumen` : 'en el periodo'}</small></div>
        <div className="cpr-cifra"><span>IMPORTADO EN {textoMeses}</span><strong>{toneladas(r.toneladas)}</strong><small>{r.camiones_mes != null ? `unos ${r.camiones_mes.toLocaleString('es-BO')} camiones de 29 t por mes` : ''}</small></div>
        <div className="cpr-cifra cpr-cifra-verde"><span>NUESTRA PARTICIPACIÓN</span><strong>{r.propia_pct != null ? `${r.propia_pct.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %` : '—'}</strong><small>{toneladas(r.propia_t)} con marca propia · {r.compradores_propia} {r.compradores_propia === 1 ? 'comprador' : 'compradores'}</small></div>
        <div className="cpr-cifra cpr-cifra-oro"><span>OPORTUNIDADES ABIERTAS</span><strong>{r.oportunidades}</strong><small>{textoOps || 'Ninguna por ahora'}</small></div>
      </div>

      <div className="cpr-cuerpo">
        <section className="tarjeta cpr-lista">
          <div className="cpr-lista-cabeza">
            <h2>Compradores por volumen</h2>
            <p className="ayuda">Promedio mensual del periodo. Tendencia: últimos 30 días frente a los 30 anteriores. Precio FOB puesto en frontera, USD/t.</p>
          </div>
          {filas.length === 0 ? <p className="ayuda">No hay compradores con este filtro.</p> : (
            <div className="cpr-tabla" role="table" aria-label="Compradores">
              <div className="cpr-fila cpr-titulos" role="row">
                <span role="columnheader">Comprador</span><span role="columnheader">Compra por mes</span><span role="columnheader" className="der">Tendencia</span>
                <span role="columnheader">Marcas que compra</span><span role="columnheader" className="der">USD/t</span><span role="columnheader" className="der">Última</span>
              </div>
              {visibles.map((c) => {
                const t = tendencia(c.tendencia_pct, c.t_30, c.t_30_previos);
                return (
                  <div key={c.ruc} role="row" className={`cpr-fila${c.oportunidad?.tipo === 'cliente_bajo' ? ' cpr-fila-oro' : c.relacion === 'cliente' ? ' cpr-fila-verde' : ''}`}>
                    <div role="cell" className="cpr-empresa">
                      <span><Link href={`/comercial/compradores/${c.ruc}?sub=${f.sub}`}>{nombreEmpresa(c.importador)}</Link>
                        <em className={`cpr-chip ${claseRelacion(c)}`}>{c.oportunidad ? 'Oportunidad' : textoRelacion(c.relacion)}</em></span>
                      <small>RUC {c.ruc}{f.aduanas !== 'desaguadero' && c.aduanas?.length ? ` · ${c.aduanas.map((a) => a.nombre).join(', ')}` : ''}</small>
                    </div>
                    <div role="cell" className="cpr-volumen">
                      <strong>{toneladas(c.compra_mes)}</strong>
                      <span className="cpr-barra"><i className={c.propia_t > 0 ? 'propia' : ''} style={{ width: `${Math.max(4, (c.compra_mes / maxMes) * 100)}%` }} /></span>
                    </div>
                    <div role="cell" className={`der cpr-tend-${t.sentido}`}>{t.texto}</div>
                    <div role="cell" className="cpr-marcas">{textoMarcas(c.marcas)}</div>
                    <div role="cell" className={`der${c.comparable ? ' cpr-precio' : ' mer-gris'}`}>{usd(c.fob_t)}{!c.comparable && c.fob_t != null ? '*' : ''}</div>
                    <div role="cell" className="der mer-gris">{ddmm(c.ultima)}</div>
                  </div>
                );
              })}
              <div className="cpr-pie">
                {!f.todos && filas.length > FILAS_VISIBLES
                  ? <Link href={enlace({ ver: 'todos' })}>Ver los {filas.length - FILAS_VISIBLES} compradores restantes</Link>
                  : <span />}
                {hayNoComparable && <small>* Precio declarado puesto en otro lugar (Lima u otra ciudad): no comparable con frontera.</small>}
              </div>
            </div>
          )}
        </section>

        <aside className="tarjeta cpr-oportunidades">
          <h2>Oportunidades</h2>
          <p className="ayuda">Detectadas al leer la SUNAT cada martes. Cada una puede pasar a tarea comercial o a prospecto.</p>
          {productos.find((p) => p.subpartida === f.sub)?.vendemos === false
            ? <p className="ayuda">Este producto no lo vende <NombreEmpresa />: se muestra como información de mercado y no genera oportunidades.</p>
            : destacadas.length === 0 && nuevos.length === 0 && <p className="ayuda">No hay oportunidades abiertas.</p>}
          {destacadas.map(tarjetaOportunidad)}
          {nuevos.length > 0 && (f.todos || nuevos.length <= 2 ? nuevos.map(tarjetaOportunidad) : (
            <div className="cpr-op">
              <div className="cpr-op-cabeza"><span>COMPRADOR NUEVO</span><small>{ddmm(nuevos[0]?.semana)}</small></div>
              <strong>{nuevos.length} importadores aparecen por primera vez</strong>
              <p>No tenían compras en las semanas ya leídas de la SUNAT.</p>
              <Link href={enlace({ ver: 'todos' })} className="cpr-enlace">Ver los {nuevos.length}</Link>
            </div>
          ))}
          <p className="cpr-nota">Solo datos de empresas publicados por la SUNAT. No se buscan datos personales.</p>
        </aside>
      </div>
    </div>
    </>
  );
}
