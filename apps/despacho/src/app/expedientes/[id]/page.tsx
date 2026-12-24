import Link from 'next/link';
import { notFound } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { datosOError } from '@/lib/errores';
import { nombrePais } from '@/lib/paises';
import { condicionFiscal, estadoExpediente, estadoVinculacion, MODALIDAD, operacion, type Bandeja, type Requisito } from '@/lib/gd/textos';
import { Chip } from '../../(panel)/erp/Controles';
import { cambiarExpediente } from '../acciones';
import CamposOperacion, { type Producto } from '../CamposOperacion';
import Dialogo from '../Dialogo';
import { quienSoy } from '../datos';
import Documentos from './Documentos';
import Facturas from './Facturas';
import Historial from './Historial';
import Observaciones from './Observaciones';
import Operacion from './Operacion';
import type { Contexto, Documento, Enlace, Factura, Observacion, Persona, Vinculacion } from './tipos';

export const dynamic = 'force-dynamic';

/** Un expediente: qué documentos faltan, sus facturas, la operación enlazada, las observaciones y el historial. */
export default async function PaginaExpediente({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ver?: string; antes?: string }> }) {
  const [{ id }, q, yo] = await Promise.all([params, searchParams, quienSoy()]);
  if (!yo.ve || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const e = datosOError(await supabase.from('gd_expedientes').select('id, codigo, titulo, mercado, pais, estado, cliente_id, responsable_id, unidad_id, revision, motivo, productos, modalidad').eq('id', id).maybeSingle(), 'el expediente');
  if (!e) notFound();
  const [fila, requisitos, documentos, facturas, vinculacion, enlaces, observaciones, personas, faltan, catalogo] = await Promise.all([
    supabase.rpc('gd_bandeja', { p: { q: e.codigo, estado: 'todos' } }), supabase.rpc('gd_requisitos_estado', { p_expediente: id }),
    supabase.from('gd_documentos').select('id, tipo, numero, fecha, vigencia, vigente_desde, vigente_hasta, reservado, estado, motivo, creado_por, creado_en, kg_neto, gd_versiones(id, numero, variante, mime, nombre_original, motivo, subido_en, bytes)').eq('expediente_id', id).order('creado_en'),
    supabase.from('gd_facturas').select('*').eq('expediente_id', id).order('creado_en'),
    supabase.rpc('gd_vinculacion', { p_expediente: id }), supabase.rpc('gd_enlaces', { p_expediente: id }),
    supabase.from('gd_observaciones').select('id, documento_id, factura_id, regla, gravedad, detalle, responsable_id, vence, estado, resolucion, creado_en, resuelta_en').eq('expediente_id', id).order('creado_en', { ascending: false }),
    supabase.rpc('gd_personas', { p_expediente: id }), supabase.rpc('gd_expediente_faltantes', { p_expediente: id }), supabase.rpc('gd_productos'),
  ]);
  const b = (fila.data as Bandeja | null)?.filas.find((x) => x.id === id);
  const vivo = e.estado === 'abierto' || e.estado === 'completo';
  const c: Contexto = {
    yo, expediente: { ...e, cliente: b?.cliente ?? null }, editable: vivo, personas: (personas.data ?? []) as Persona[],
    requisitos: [...((requisitos.data ?? []) as Requisito[])].sort((x, y) => x.orden - y.orden), documentos: (documentos.data ?? []) as unknown as Documento[],
    facturas: (facturas.data ?? []) as Factura[], vinculacion: (vinculacion.data ?? []) as Vinculacion[], enlaces: (enlaces.data ?? []) as Enlace[], observaciones: (observaciones.data ?? []) as Observacion[],
  };
  const productos = (catalogo.data ?? []) as Producto[]; const suyos = (e.productos as string[]).map((x) => productos.find((y) => y.id === x)?.nombre ?? 'Producto retirado del catálogo');
  const campos = { mercado: e.mercado, pais: e.pais ?? '', modalidad: e.modalidad ?? '', productos, elegidos: (e.productos as string[]).filter((x) => productos.some((y) => y.id === x)) };
  const nombre = (x: string | null) => (x ? c.personas.find((p) => p.id === x)?.nombre ?? (x === e.responsable_id ? b?.responsable : null) ?? 'Otra persona' : 'Sin responsable');
  const abiertas = c.observaciones.filter((o) => o.estado === 'abierta');
  const graves = abiertas.filter((o) => o.gravedad === 'bloquea' || o.gravedad === 'critica').length;
  const obligatorios = c.requisitos.filter((r) => r.obligatorio);
  const listos = obligatorios.filter((r) => r.estado === 'cubierto' || r.estado === 'no_aplica');
  const faltantes = (faltan.data ?? []) as string[];
  const activos = c.facturas.filter((f) => f.etapa !== 'descartada');
  const peor = <T,>(orden: string[], xs: T[], de: (x: T) => string) => orden.find((o) => xs.some((x) => de(x) === o));
  const fiscal = peor(['sin_cuf_comprobado', 'por_validar', 'pendiente_de_comprobacion', 'anulada', 'confirmada'], c.vinculacion, (v) => v.condicion_fiscal);
  const enlace = peor(['observada', 'rechazada', 'pendiente', 'anulada', 'provisional', 'confirmada'], c.vinculacion.filter((v) => v.condicion_fiscal !== 'anulada'), (v) => v.estado);
  const estado = estadoExpediente(e.estado);
  const SECCIONES = [['documentos', 'Documentos', obligatorios.length - listos.length], ['facturas', 'Facturas', activos.length], ['operacion', 'Operación', 0], ['observaciones', 'Observaciones', abiertas.length], ['historial', 'Historial', 0]] as const;
  const ver = SECCIONES.some(([k]) => k === q.ver) ? q.ver! : 'documentos';
  const pasar = (destino: string, boton: string, clase = 'boton boton-chico') => (
    <Dialogo boton={boton} titulo={`${boton}: ${e.codigo}`} clase={clase}>
      {(destino === 'completo' || destino === 'cerrado') && faltantes.length ? <p className="erp-aviso espera">Todavía no se puede. {faltantes.join(' ')}</p> : null}
      <FormularioAccion accion={cambiarExpediente} boton={boton}>
        <input type="hidden" name="id" value={id} /><input type="hidden" name="revision" value={e.revision} /><input type="hidden" name="estado" value={destino} />
        <label className="erp-campo">Motivo<textarea name="motivo" required minLength={5} maxLength={300} rows={2} /></label>
      </FormularioAccion>
    </Dialogo>);
  return (
    <>
      <AvisoLectura />
      <div className="erp-form-barra">
        <Link className="erp-volver" href="/expedientes" aria-label="Volver a los expedientes">←</Link>
        <h1 className="erp-form-h1">{e.codigo}</h1><strong>{e.titulo}</strong>
        <Chip>{operacion(e.mercado, e.pais, nombrePais)}{e.modalidad ? ` · ${MODALIDAD[e.modalidad]}` : ''}</Chip><Chip tono={estado.tono}>{estado.texto}</Chip>
        <span className="erp-encabezado-acciones" style={{ marginLeft: 'auto' }}>
          {vivo ? (
            <Dialogo boton="Editar" titulo={`Editar ${e.codigo}`}>
              <FormularioAccion accion={cambiarExpediente} boton="Guardar">
                <input type="hidden" name="id" value={id} /><input type="hidden" name="revision" value={e.revision} />
                {([['titulo', e.titulo], ['mercado', e.mercado], ['pais', e.pais], ['cliente_id', e.cliente_id], ['responsable_id', e.responsable_id], ['modalidad', e.modalidad], ['productos', [...(e.productos as string[])].sort().join()]] as const).map(([k, v]) => <input key={k} type="hidden" name={`${k}_antes`} value={v ?? ''} />)}
                <div className="erp-rejilla tres">
                  <label className="erp-campo ancho">Nombre<input name="titulo" required minLength={3} maxLength={200} defaultValue={e.titulo} /></label>
                  {yo.ve_todo || yo.comercial ? <><CamposOperacion {...campos} /><SelectorCliente actual={e.cliente_id} /></> : <CamposOperacion {...campos} soloExportacion />}
                  <label className="erp-campo">Responsable<select name="responsable_id" defaultValue={e.responsable_id ?? ''}><option value="">Sin responsable</option>{await asignables(c)}</select></label>
                  <label className="erp-campo ancho">Motivo del cambio<input name="motivo" required minLength={5} maxLength={300} /></label>
                </div>
              </FormularioAccion>
            </Dialogo>) : null}
          {e.estado === 'abierto' ? pasar('completo', 'Dar por completo') : null}
          {e.estado === 'completo' ? pasar('abierto', 'Volver a trabajo', 'boton secundario boton-chico') : null}
          {vivo && yo.ve_todo ? pasar('cerrado', 'Cerrar', 'boton secundario boton-chico') : null}
          {!vivo && yo.ve_todo ? pasar('abierto', 'Reabrir') : null}
        </span>
      </div>
      <section className="erp-cifras gd-cifras" aria-label="Situación del expediente">
        <div className="erp-cifra"><span>Documentos obligatorios</span><strong>{obligatorios.length ? `${listos.length} de ${obligatorios.length}` : '—'}</strong><small>{e.mercado === 'pendiente' ? 'Defina si es nacional o exportación' : listos.length === obligatorios.length ? 'Todo cubierto' : 'Vea qué falta abajo'}</small></div>
        <div className={`erp-cifra${graves ? ' alerta' : ''}`}><span>Observaciones abiertas</span><strong>{abiertas.length}</strong><small>{graves === 1 ? '1 que bloquea' : `${graves} que bloquean`}</small></div>
        <div className="erp-cifra"><span>Ante el SIN</span><small><Chip tono={fiscal ? condicionFiscal(fiscal).tono : 'neutral'}>{fiscal ? condicionFiscal(fiscal).texto : 'Sin factura'}</Chip></small></div>
        <div className="erp-cifra"><span>Con Finanzas</span><small><Chip tono={enlace ? estadoVinculacion(enlace).tono : 'neutral'}>{enlace ? estadoVinculacion(enlace).texto : 'Sin factura'}</Chip></small></div>
        <div className="erp-cifra"><span>Cliente</span><small>{b?.cliente ?? 'Sin definir'}</small></div>
        <div className="erp-cifra"><span>{suyos.length > 1 ? 'Productos' : 'Producto'}</span><small>{suyos.join(', ') || 'Sin definir'}</small></div>
        <div className="erp-cifra"><span>Responsable</span><small>{nombre(e.responsable_id)}</small></div>
      </section>
      <nav className="segmento-estado gd-tabs" aria-label="Partes del expediente">
        {SECCIONES.map(([k, texto, n]) => <Link key={k} href={`/expedientes/${id}?ver=${k}`} aria-current={k === ver ? 'page' : undefined} scroll={false}>{texto}{n ? ` (${n})` : ''}</Link>)}
      </nav>
      {ver === 'documentos' ? <Documentos c={c} nombre={nombre} /> : ver === 'facturas' ? <Facturas c={c} productos={productos} nombre={nombre} /> : ver === 'operacion' ? <Operacion c={c} />
        : ver === 'observaciones' ? <Observaciones c={c} nombre={nombre} /> : <Historial expediente={id} antes={Number(q.antes) || null} audita={yo.audita} />}
    </>
  );
}

async function SelectorCliente({ actual }: { actual: string | null }) {
  const { data } = await (await crearClienteServidor()).from('clientes').select('id, razon_social').order('razon_social').limit(1000);
  return <label className="erp-campo">Cliente<select name="cliente_id" defaultValue={actual ?? ''}><option value="">Sin definir</option>{(data ?? []).map((x) => <option key={x.id} value={x.id}>{x.razon_social}</option>)}</select></label>;
}
/** A quién se le puede pasar el expediente: quien participa del módulo. La base comprueba que además pueda verlo. */
async function asignables(c: Contexto) {
  const { data } = await (await crearClienteServidor()).rpc('gd_personas', { p_expediente: null });
  const todas = new Map([...c.personas, ...((data ?? []) as Persona[])].map((p) => [p.id, p.nombre]));
  return [...todas].map(([v, x]) => <option key={v} value={v}>{x}</option>);
}
