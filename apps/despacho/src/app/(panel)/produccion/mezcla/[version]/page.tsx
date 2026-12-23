import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { kgN, pctN } from '@/lib/lineaContinua';
import CamposFormula from '../CamposFormula';
import { decidirFormula, guardarFormula } from '../acciones';
import '../mezcla.css';

export const dynamic = 'force-dynamic';
interface Rev {
  ingredientes: { producto_id: string; nombre: string; pct: number; estimado: boolean; kg: number | null; disponible_kg: number; bloqueado_kg: number; alcanza: boolean; ubicaciones: string[]; alergenos: string[]; con_analisis: boolean }[] | null;
  alergenos: string[]; sin_alergenos_declarados: string[]; usos: number;
  composicion: { parametro: string; unidad: string; completo: boolean; cubre_pct: number; tal_cual: number | null; base_seca: number | null; solo_laboratorio: boolean; objetivo: string | null; faltan: string[] }[];
  especificacion: { nombre: string; unidad: string | null; minimo: number | null; maximo: number | null }[];
}
interface Costo { ingredientes: { ingrediente: string; pct: number; subproducto: boolean; bs_kg: number | null; metodo: string | null; estado: string | null; aporte_bs_kg: number | null }[]; completo: boolean; rendimiento_pct: number | null; mezcla_bs_kg: number | null; producto_bs_t: number | null; saco_50_bs: number | null; faltan: string[]; nota: string }
const ESTADO: Record<string, [string, string]> = { borrador: ['Borrador', 'oro'], aprobada: ['Aprobada', 'verde'], rechazada: ['Rechazada', 'rojo'], retirada: ['Retirada', ''] };
const bs = (n: number | null | undefined) => (n == null ? '—' : `Bs ${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);

/** Ficha de una versión: ingredientes con disponibilidad, composición teórica, alérgenos, costo de materias primas y decisión. */
export default async function PaginaVersion({ params }: { params: Promise<{ version: string }> }) {
  const { version } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(version)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }, { data: re }] = await Promise.all([
    consultarPermisosYModulos(supabase),
    supabase.from('formulacion_versiones').select('id, version, estado, vigente_desde, cantidad_objetivo_kg, tolerancia_pts, objetivos, nota, motivo_decision, formulacion_id, formula:formulaciones(codigo, nombre, linea_id, linea:lineas_planta(materia_prima_id), producto:productos(nombre))').eq('id', version).maybeSingle(),
    supabase.rpc('formulacion_revision', { p_version: version }),
  ]);
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  if (!data) notFound();
  const v = data as unknown as { id: string; version: number; estado: string; vigente_desde: string | null; cantidad_objetivo_kg: number | null; tolerancia_pts: number; objetivos: Record<string, string>; nota: string | null; motivo_decision: string | null; formulacion_id: string;
    formula: { codigo: string; nombre: string; linea_id: string; linea: { materia_prima_id: string | null } | null; producto: { nombre: string } | null } };
  const r = re as Rev;
  const edita = permisos.esAdmin || permisos.perfiles.includes('produccion') || permisos.cargoErp === 'gerente_general';
  const autoriza = permisos.esAdmin || permisos.cargoErp === 'gerente_general';
  const { data: co } = permisos.esAdmin || permisos.cargoErp ? await supabase.rpc('formulacion_costo', { p_version: version }) : { data: null };
  const c = co as Costo | null;
  const { data: prods } = edita && v.estado !== 'retirada' ? await supabase.from('productos').select('id, nombre, tipo_material').in('tipo_material', ['aditivo', 'subproducto', 'materia_prima']).order('nombre') : { data: [] };
  const opciones = ((prods ?? []) as { id: string; nombre: string; tipo_material: string }[]).filter((p) => p.tipo_material !== 'materia_prima' || p.id === v.formula.linea?.materia_prima_id)
    .map((p) => ({ id: p.id, nombre: p.nombre, estimado: p.tipo_material === 'materia_prima' })).sort((a, b) => Number(b.estimado) - Number(a.estimado));
  const campos = <CamposFormula ingredientes={opciones} valores={Object.fromEntries((r.ingredientes ?? []).map((x) => [x.producto_id, Number(x.pct)]))} cantidad={v.cantidad_objetivo_kg} tolerancia={v.tolerancia_pts} objetivos={v.objetivos} nota={v.nota} />;
  const hoy = new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10);
  const num = (n: number | null) => (n == null ? '—' : Number(n).toLocaleString('es-BO', { maximumFractionDigits: 2 }));

  return (<><AvisoLectura />
    <section className="rp-pagina mz">
      <div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/mezcla">Fórmulas</Link> › <span>{v.formula.codigo}</span></p>
        <h1>{v.formula.codigo} · versión {v.version} <span className={`mz-sello ${ESTADO[v.estado]?.[1] ?? ''}`}>{ESTADO[v.estado]?.[0] ?? v.estado}</span></h1>
        <p className="rp-bajada">{v.formula.nombre} · {v.formula.producto?.nombre}{v.vigente_desde ? ` · vigente desde ${v.vigente_desde.split('-').reverse().join('/')}` : ''}{r.usos ? ` · usada en ${r.usos} turno${r.usos === 1 ? '' : 's'}` : ''}</p></div>
      <section className="mz-tarjeta"><h2>Ingredientes</h2><div className="mz-tabla"><table><thead><tr><th>Ingrediente</th><th className="num">Fórmula</th>{v.cantidad_objetivo_kg ? <th className="num">Para {kgN(v.cantidad_objetivo_kg, 0)}</th> : null}<th className="num">Liberado</th><th className="num">Retenido o en análisis</th><th>Ubicación</th><th>Alérgenos</th></tr></thead>
        <tbody>{(r.ingredientes ?? []).map((x) => <tr key={x.producto_id}><td>{x.nombre}{x.estimado && <small>Consumo estimado</small>}</td><td className="num">{pctN(x.pct, 2)}</td>{v.cantidad_objetivo_kg ? <td className="num">{kgN(x.kg)}{!x.alcanza && <small>No alcanza lo liberado</small>}</td> : null}
          <td className="num">{kgN(x.disponible_kg, 0)}</td><td className="num">{kgN(x.bloqueado_kg, 0)}</td><td>{x.ubicaciones.join(', ') || '—'}</td><td>{x.alergenos.join(', ') || 'Sin declarar'}</td></tr>)}</tbody></table></div>
        <p className="mz-gris">Aprobar una fórmula no libera lotes: un ingrediente retenido por Calidad no se puede incorporar.</p></section>
      <section className="mz-tarjeta"><h2>Composición teórica</h2>
        {r.composicion.length ? <div className="mz-tabla"><table><thead><tr><th>Parámetro</th><th className="num">Tal cual</th><th className="num">Base seca</th><th>Buscado</th><th>Respaldo</th></tr></thead><tbody>{r.composicion.map((x) => (
          <tr key={x.parametro}><td>{x.parametro}, {x.unidad}</td><td className="num">{x.completo ? num(x.tal_cual) : 'Sin calcular'}</td><td className="num">{num(x.base_seca)}</td><td>{x.objetivo ?? '—'}</td><td>{x.completo ? (x.solo_laboratorio ? 'Todo de laboratorio' : 'Incluye valores de proveedor o referencia') : `Falta el dato de ${x.faltan.join(', ')}`}</td></tr>))}</tbody></table></div>
          : <p className="mz-gris">Ningún ingrediente tiene análisis registrados: no se puede calcular. Lo que falta no se toma como cero.</p>}
        {r.especificacion.length > 0 && <p className="mz-gris">Especificación del producto en laboratorio: {r.especificacion.map((x) => `${x.nombre} ${[x.minimo != null ? `mín. ${num(x.minimo)}` : '', x.maximo != null ? `máx. ${num(x.maximo)}` : ''].filter(Boolean).join(', ') || 'sin límite'}${x.unidad ? ` ${x.unidad}` : ''}`).join(' · ')}. La teórica no reemplaza el análisis del lote.</p>}
        <p><strong>Alérgenos de la mezcla:</strong> {r.alergenos.join(', ') || 'ninguno declarado'}{r.sin_alergenos_declarados.length ? `. Falta declarar: ${r.sin_alergenos_declarados.join(', ')}` : ''}.</p></section>
      {c && <section className="mz-tarjeta"><h2>Costo estimado de materias primas</h2>
        <dl className="mz-datos"><div><dt>Mezcla, por kg</dt><dd>{bs(c.mezcla_bs_kg)}</dd></div><div><dt>Harina, por tonelada</dt><dd>{bs(c.producto_bs_t)}</dd></div><div><dt>Saco de 50 kg</dt><dd>{bs(c.saco_50_bs)}</dd></div></dl>
        {!c.completo && <p className="mz-gris">Incompleto: falta el valor de {c.ingredientes.filter((x) => x.bs_kg == null).map((x) => `${x.ingrediente}${x.subproducto ? ' (lo valida Contabilidad)' : ''}`).join(', ') || 'el rendimiento aprobado'}.</p>}<p className="mz-gris">{c.nota} No incluye: {c.faltan.join(', ')}.</p></section>}
      {v.estado === 'borrador' && autoriza && <section className="mz-tarjeta"><h2>Decisión</h2>
        <FormularioAccion accion={decidirFormula.bind(null, v.id, 'aprobar')} boton="Aprobar fórmula" clase="mz-form"><label>Vigente desde<input type="date" name="vigente" required min={hoy} defaultValue={hoy} /></label><label className="ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion>
        <details><summary>Rechazar</summary><FormularioAccion accion={decidirFormula.bind(null, v.id, 'rechazar')} boton="Rechazar" claseBoton="boton secundario" clase="mz-form"><label className="ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></details></section>}
      {v.motivo_decision && <p className="mz-gris">Decisión: {v.motivo_decision}</p>}
      {edita && v.estado === 'borrador' && <section className="mz-tarjeta"><details><summary>Editar borrador</summary><FormularioAccion accion={guardarFormula.bind(null, { id: v.id })} boton="Guardar cambios" clase="mz-form">{campos}</FormularioAccion></details></section>}
      {edita && v.estado !== 'borrador' && v.estado !== 'retirada' && <section className="mz-tarjeta"><details><summary>Crear una versión nueva</summary><FormularioAccion accion={guardarFormula.bind(null, { formulacion: v.formulacion_id })} boton="Guardar versión nueva" clase="mz-form">{campos}</FormularioAccion></details>
        {v.estado === 'aprobada' && autoriza && <details><summary>Retirar esta versión</summary><FormularioAccion accion={decidirFormula.bind(null, v.id, 'retirar')} boton="Retirar" claseBoton="boton secundario" clase="mz-form"><label className="ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></details>}</section>}
    </section></>);
}
