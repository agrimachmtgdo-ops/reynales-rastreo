import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { nombrePais, PAISES_FRECUENTES } from '@/lib/paises';
import { estadoExpediente, operacion, type Bandeja } from '@/lib/gd/textos';
import { ComoFunciona, Encabezado } from '../(panel)/erp/Pestanas';
import { Chip } from '../(panel)/erp/Controles';
import { avisosVistos } from './acciones';
import { quienSoy } from './datos';

export const dynamic = 'force-dynamic';
type Filtros = Record<'q' | 'mercado' | 'estado' | 'unidad_id' | 'responsable_id' | 'pais' | 'vista' | 'alerta' | 'pagina', string | undefined>;
const CLAVES = ['q', 'mercado', 'estado', 'unidad_id', 'responsable_id', 'pais', 'vista', 'alerta'] as const;
const ALERTAS = [['faltan', 'Faltan documentos'], ['observados', 'Con observaciones'], ['sin_comprobar', 'Sin comprobar ante el SIN'], ['por_vincular', 'Sin confirmar en Finanzas'], ['atrasados', 'Con plazos vencidos']] as const;

/** Bandeja central: todos los expedientes que le corresponden a la persona, con lo que falta de cada uno. */
export default async function PaginaBandeja({ searchParams }: { searchParams: Promise<Filtros> }) {
  const yo = await quienSoy();
  if (!yo.ve) redirect('/expedientes/movimientos');
  const q = await searchParams;
  const f = Object.fromEntries(CLAVES.map((k) => [k, String(q[k] ?? '').slice(0, 80)])) as Record<(typeof CLAVES)[number], string>;
  const uuid = /^[0-9a-f-]{36}$/i;
  if (!uuid.test(f.unidad_id)) f.unidad_id = '';
  if (!uuid.test(f.responsable_id)) f.responsable_id = '';
  const pagina = Math.max(1, Math.trunc(Number(q.pagina)) || 1);
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: personas }, { data: avisos }] = await Promise.all([
    supabase.rpc('gd_bandeja', { p: { ...f, pagina } }),
    supabase.rpc('gd_personas', { p_expediente: null }),
    supabase.from('gd_avisos').select('id, expediente_id, texto, veces, creado_en').is('visto_en', null).order('creado_en', { ascending: false }).limit(8),
  ]);
  const b = (data ?? { total: 0, mias: 0, pagina: 1, por_pagina: 50, filas: [] }) as Bandeja;
  const enlace = (c: Partial<typeof f> & { pagina?: string }) => `/expedientes?${new URLSearchParams(Object.entries({ ...f, ...c }).filter(([, v]) => v) as [string, string][])}`;
  const mias = f.vista === 'mias';
  const filtrado = CLAVES.some((k) => k !== 'vista' && f[k]);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Expedientes" ayuda="Los documentos de cada venta, nacional o de exportación.">
        <Link className="boton erp-boton-link" href="/expedientes/nuevo">Nuevo expediente</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Un expediente se abre sin esperar al pedido, la misión ni la factura: se enlazan después.</p>
        <p>«Mis pendientes» reúne lo que usted lleva, las observaciones a su nombre y los documentos de su área.</p>
        <p>El buscador encuentra por expediente, cliente, número de factura, CUF, documento, pedido o misión.</p>
      </ComoFunciona>
      {avisos?.length ? (
        <section className="erp-tarjeta erp-tarjeta-tabla" aria-label="Avisos">
          <div className="erp-tarjeta-cabeza"><h2>Avisos</h2><form action={avisosVistos}><button className="boton secundario boton-chico">Marcar como vistos</button></form></div>
          <ul className="gd-lista">{avisos.map((a) => (
            <li key={a.id}><span className="gd-texto"><Link href={`/expedientes/${a.expediente_id}`}>{a.texto}</Link>{a.veces > 1 ? <small> · {a.veces} novedades</small> : null}</span><small>{fechaHoraBo(a.creado_en)}</small></li>))}</ul>
        </section>
      ) : null}
      <nav className="segmento-estado gd-tabs" aria-label="Vista">
        <Link href={enlace({ vista: '' })} aria-current={mias ? undefined : 'page'}>Todos</Link>
        <Link href={enlace({ vista: 'mias' })} aria-current={mias ? 'page' : undefined}>Mis pendientes ({b.mias})</Link>
      </nav>
      <form action="/expedientes" className="erp-filtros-cartera" role="search" key={JSON.stringify(f)}>
        {mias ? <input type="hidden" name="vista" value="mias" /> : null}
        <input type="search" name="q" defaultValue={f.q} maxLength={80} placeholder="Factura, CUF, cliente, documento, pedido o misión" aria-label="Buscar" />
        <label>Operación<select name="mercado" defaultValue={f.mercado}><option value="">Todas</option><option value="nacional">Nacional</option><option value="exportacion">Exportación</option><option value="pendiente">Por clasificar</option></select></label>
        <label>Estado<select name="estado" defaultValue={f.estado}><option value="">En trabajo y completos</option><option value="abierto">En trabajo</option><option value="completo">Completos</option><option value="cerrado">Cerrados</option><option value="anulado">Anulados</option><option value="todos">Todos</option></select></label>
        <label>Por resolver<select name="alerta" defaultValue={f.alerta}><option value="">Todo</option>{ALERTAS.map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
        <details className="gd-mas" open={!!(f.responsable_id || f.pais || f.unidad_id)}><summary>Más filtros</summary><span>
          <label>Responsable<select name="responsable_id" defaultValue={f.responsable_id}><option value="">Todos</option>{((personas ?? []) as { id: string; nombre: string }[]).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
          <label>Destino<select name="pais" defaultValue={f.pais}><option value="">Todos</option>{PAISES_FRECUENTES.map((c) => <option key={c} value={c}>{nombrePais(c)}</option>)}</select></label>
          {yo.plantas.length > 1 ? <label>Planta<select name="unidad_id" defaultValue={f.unidad_id}><option value="">Todas</option>{yo.plantas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label> : null}
        </span></details>
        <button className="boton secundario boton-chico">Buscar</button>
        {filtrado ? <Link href={mias ? '/expedientes?vista=mias' : '/expedientes'}>Quitar filtros</Link> : null}
      </form>
      {error ? <p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudo leer la bandeja.')}</p> : (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          {b.filas.length === 0 ? <p className="erp-vacio">{filtrado || mias ? 'No hay expedientes con ese filtro.' : 'Todavía no hay expedientes. Abra el primero con «Nuevo expediente».'}</p> : (
            <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
              <thead><tr><th>Expediente</th><th>Operación</th><th>Documentos</th><th>Facturas</th><th>Por resolver</th><th>Responsable</th><th>Estado</th></tr></thead>
              <tbody>{b.filas.map((e) => {
                const estado = estadoExpediente(e.estado);
                return (
                  <tr key={e.id}>
                    <td><strong><Link href={`/expedientes/${e.id}`}>{e.codigo}</Link></strong><span className="erp-secundario">{e.titulo}</span><span className="erp-secundario">{e.cliente ?? 'Sin cliente'}</span></td>
                    <td>{operacion(e.mercado, e.pais, nombrePais)}<span className="erp-secundario">{e.planta}</span></td>
                    <td>{e.pedidos ? <span className="gd-avance"><progress max={e.pedidos} value={e.cubiertos} aria-hidden="true" />{e.cubiertos} de {e.pedidos}</span> : '—'}</td>
                    <td>{(e.facturas ?? []).slice(0, 3).map((x) => x.numero ?? 'sin número').join(', ') || '—'}{(e.facturas ?? []).length > 3 ? ` y ${e.facturas!.length - 3} más` : ''}</td>
                    <td><span className="gd-chips">
                      {e.graves ? <Chip tono="error">{e.graves === 1 ? '1 observación que bloquea' : `${e.graves} observaciones que bloquean`}</Chip> : e.abiertas ? <Chip tono="espera">{e.abiertas === 1 ? '1 observación' : `${e.abiertas} observaciones`}</Chip> : null}
                      {e.atrasados ? <Chip tono="error">{e.atrasados === 1 ? '1 plazo vencido' : `${e.atrasados} plazos vencidos`}</Chip> : null}
                      {e.sin_comprobar ? <Chip tono="espera">Sin comprobar ante el SIN</Chip> : null}
                      {e.sin_vincular ? <Chip tono="espera">Sin confirmar en Finanzas</Chip> : null}
                      {!e.abiertas && !e.atrasados && !e.sin_comprobar && !e.sin_vincular ? (e.faltan ? <Chip tono="espera">Faltan documentos</Chip> : <Chip tono="ok">Nada</Chip>) : null}
                    </span></td>
                    <td>{e.responsable ?? 'Sin responsable'}</td>
                    <td><Chip tono={estado.tono}>{estado.texto}</Chip></td>
                  </tr>);
              })}</tbody>
            </table></div>)}
        </section>)}
      {b.total > b.por_pagina ? (
        <nav className="erp-filtros" aria-label="Páginas">
          {pagina > 1 ? <Link className="boton secundario boton-chico erp-boton-link" href={enlace({ pagina: String(pagina - 1) })}>Anterior</Link> : null}
          <span>Página {pagina} de {Math.ceil(b.total / b.por_pagina)} · {b.total} expedientes</span>
          {pagina * b.por_pagina < b.total ? <Link className="boton secundario boton-chico erp-boton-link" href={enlace({ pagina: String(pagina + 1) })}>Siguiente</Link> : null}
        </nav>) : null}
    </>
  );
}
