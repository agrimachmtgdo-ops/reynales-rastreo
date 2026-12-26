import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { APTITUD, CONTENIDO, PRESENTACION, kgN, pctN, type Aptitud, type Contenido, type TipoPresentacion } from '@/lib/lineaContinua';
import CamposFormula from './CamposFormula';
import {
  activarLinea, activarOrigenSoya, anularBolsa, apagarPresentacion, decidirRendimiento, decidirValoracion, evaluarBolsa, guardarAlergenos, guardarFormula, guardarPresentacion, guardarValoracion, proponerRendimiento,
  registrarBolsa, registrarComposicion,
} from './acciones';
import './mezcla.css';

export const dynamic = 'force-dynamic';
const VISTAS = { formulas: 'Fórmulas', ingredientes: 'Ingredientes', bolsas: 'Big bags HIS-EXT', marcha: 'Rendimiento y puesta en marcha', historial: 'Consumos por turno' } as const;
type Vista = keyof typeof VISTAS;
const ESTADO: Record<string, { texto: string; clase: string }> = {
  borrador: { texto: 'Borrador', clase: 'oro' }, aprobada: { texto: 'Aprobada', clase: 'verde' }, rechazada: { texto: 'Rechazada', clase: 'rojo' }, retirada: { texto: 'Retirada', clase: '' },
  propuesto: { texto: 'Por aprobar', clase: 'oro' }, aprobado: { texto: 'Aprobado', clase: 'verde' }, rechazado: { texto: 'Rechazado', clase: 'rojo' }, propuesta: { texto: 'Por validar', clase: 'oro' }, validada: { texto: 'Validada', clase: 'verde' },
};
const Sello = ({ e }: { e: string }) => <span className={`mz-sello ${ESTADO[e]?.clase ?? ''}`}>{ESTADO[e]?.texto ?? e}</span>;
const f10 = (d: string | null) => (d ? `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}` : '—');
interface Prod { id: string; nombre: string; tipo_material: string }
interface Lin { id: string; nombre: string; ingredientes_desde: string | null; silos_materia_prima: string[]; materia_prima_id: string | null; silo_materia_prima_id: string | null; silos_aditivos: string[] | null }
interface Version { id: string; version: number; estado: string; vigente_desde: string | null; formula: { id: string; codigo: string; nombre: string; activo: boolean; linea_id: string }; ingredientes: { pct: number; producto: { nombre: string } | null }[] }
interface Rend { id: string; version: number; rendimiento_pct: number; humedad_mezcla_pct: number | null; humedad_producto_pct: number | null; respaldo: string; estado: string; vigente_desde: string | null; motivo_decision: string | null }
interface Bolsas {
  bolsas: { id: string; codigo: string; lote: string; contenido: Contenido; kg_neto: number; saldo_kg: number; generado_en: string; ubicacion: string | null; aptitud: Aptitud; aptitud_nota: string | null; estado_lote: string }[];
  lotes: { id: string; codigo: string; silo: string; fecha: string; saldo_kg: number; en_bolsas_kg: number; procedencia: { motivo: string; kg: number }[] }[];
}
interface Hist { turno_id: string; fecha: string; turno: string; estado: string; metodo: string; produccion_kg: number; aditivos_kg: number; his_registrado_kg: number; his_automatico_kg: number; soya_estimada_kg: number; soya_registrada_kg: number; horas: string; formula: string }

/** Extrusión continua: fórmulas de la línea con versiones, ingredientes, big bags de HIS-EXT y puesta en marcha. */
export default async function PaginaMezcla({ searchParams }: { searchParams: Promise<{ v?: string; desde?: string; hasta?: string }> }) {
  const sp = await searchParams;
  const v: Vista = sp.v && sp.v in VISTAS ? sp.v as Vista : 'formulas';
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: lins, error }] = await Promise.all([
    consultarPermisosYModulos(supabase),
    supabase.from('lineas_planta').select('id, nombre, ingredientes_desde, silos_materia_prima, materia_prima_id, silo_materia_prima_id, silos_aditivos').eq('registro_produccion', 'estimado').eq('activo', true).order('orden'),
  ]);
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  const linea = ((lins ?? []) as Lin[])[0];
  const edita = permisos.esAdmin || permisos.perfiles.includes('produccion') || permisos.cargoErp === 'gerente_general';
  const autoriza = permisos.esAdmin || permisos.cargoErp === 'gerente_general';
  const { data: prods } = await supabase.from('productos').select('id, nombre, tipo_material').in('tipo_material', ['aditivo', 'subproducto', 'materia_prima']).order('nombre');
  const productos = ((prods ?? []) as Prod[]).filter((p) => p.tipo_material !== 'materia_prima' || p.id === linea?.materia_prima_id);
  const deFormula = productos.map((p) => ({ id: p.id, nombre: p.nombre, estimado: p.tipo_material === 'materia_prima' })).sort((a, b) => Number(b.estimado) - Number(a.estimado));

  let cuerpo: React.ReactNode = null;
  if (error || !linea) cuerpo = <div className="mensaje-error">{error ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : 'No hay una línea de producción estimada.'}</div>;
  else if (v === 'formulas') {
    const { data } = await supabase.from('formulacion_versiones')
      .select('id, version, estado, vigente_desde, formula:formulaciones!inner(id, codigo, nombre, activo, linea_id), ingredientes:formulacion_ingredientes(pct, producto:productos(nombre))').eq('formula.linea_id', linea.id).order('creado_en', { ascending: false });
    const versiones = (data ?? []) as unknown as Version[];
    cuerpo = (<>
      <section className="mz-tarjeta"><h2>Fórmulas de {linea.nombre}</h2>
        {versiones.length ? <div className="mz-tabla"><table><thead><tr><th>Fórmula</th><th>Ingredientes</th><th>Vigente desde</th><th>Estado</th></tr></thead>
          <tbody>{versiones.map((x) => <tr key={x.id}><td><Link href={`/produccion/mezcla/${x.id}`}><strong>{x.formula.codigo} · v{x.version}</strong></Link><small>{x.formula.nombre}</small></td>
            <td>{[...x.ingredientes].sort((a, b) => b.pct - a.pct).map((i) => `${i.producto?.nombre ?? ''} ${pctN(i.pct, 2)}`).join(' · ')}</td><td>{f10(x.vigente_desde)}</td><td><Sello e={x.estado} /></td></tr>)}</tbody></table></div>
          : <p className="mz-gris">Todavía no hay fórmulas registradas. La fórmula es de la línea y vale para las dos extrusoras.</p>}</section>
      {edita && <section className="mz-tarjeta"><details open={!versiones.length}><summary>Nueva fórmula</summary>
        <FormularioAccion accion={guardarFormula.bind(null, { linea: linea.id })} boton="Guardar borrador" clase="mz-form">
          <label>Código<input name="codigo" required maxLength={20} placeholder="Ej. HIS-A" /></label><label className="ancho">Nombre<input name="nombre" required minLength={3} maxLength={120} /></label>
          <CamposFormula ingredientes={deFormula} /></FormularioAccion></details></section>}
    </>);
  } else if (v === 'ingredientes') {
    const finanzas = permisos.esAdmin || permisos.cargoErp != null;
    const [{ data: pre }, { data: comp }, { data: ale }, { data: val }, { data: enSilo }, { data: deHis }, { data: enFormula }] = await Promise.all([
      // (los tres últimos: qué productos usa de verdad la línea; el resto se muestra plegado)
      supabase.from('presentaciones_ingrediente').select('id, producto_id, tipo, nombre, kg_unidad, rapidas, verificado_en').eq('activo', true).order('kg_unidad'),
      supabase.from('composicion_ingrediente').select('id, producto_id, parametro, valor, unidad, base, fuente, documento, fecha').is('anulado_en', null).order('fecha', { ascending: false }),
      supabase.from('alergenos_ingrediente').select('producto_id, alergeno'),
      finanzas ? supabase.rpc('valoraciones_ver') : Promise.resolve({ data: null }),
      supabase.from('silos').select('producto_id').in('id', linea?.silos_aditivos ?? []),
      supabase.from('motivos_planta').select('producto_id').eq('destino', 'his_ext').eq('activo', true),
      supabase.from('formulacion_ingredientes').select('producto_id'),
    ]);
    const enUso = new Set([linea?.materia_prima_id, ...[enSilo, deHis, enFormula].flatMap((l) => ((l ?? []) as { producto_id: string | null }[]).map((x) => x.producto_id))]);
    const P = (pre ?? []) as { id: string; producto_id: string; tipo: TipoPresentacion; nombre: string; kg_unidad: number; rapidas: number[]; verificado_en: string | null }[];
    const C = (comp ?? []) as { id: string; producto_id: string; parametro: string; valor: number; unidad: string; base: string; fuente: string; documento: string; fecha: string }[];
    const A = (ale ?? []) as { producto_id: string; alergeno: string }[];
    const V = (val ?? []) as { id: string; producto_id: string; bs_kg: number; metodo: string; vigente_desde: string; estado: string }[];
    const tarjeta = (p: Prod) => {
      const mis = P.filter((x) => x.producto_id === p.id), an = C.filter((x) => x.producto_id === p.id), al = A.filter((x) => x.producto_id === p.id).map((x) => x.alergeno), vs = V.filter((x) => x.producto_id === p.id);
      return (
        <section key={p.id} className="mz-tarjeta"><div className="mz-cabeza"><h2>{p.nombre}</h2><span className="mz-gris">{p.tipo_material === 'materia_prima' ? 'Se alimenta sin pesar: su consumo se estima' : al.length ? `Alérgenos: ${al.join(', ')}` : 'Alérgenos sin declarar'}</span></div>
          {p.tipo_material !== 'materia_prima' && (mis.length ? <div className="mz-tabla"><table><thead><tr><th>Presentación</th><th className="num">kg por unidad</th><th>Botones</th><th>Peso verificado</th><th /></tr></thead><tbody>{mis.map((x) => (
            <tr key={x.id}><td>{x.nombre}<small>{PRESENTACION[x.tipo]}</small></td><td className="num">{kgN(x.kg_unidad, 2)}</td><td>{x.rapidas.map((n) => `+${n}`).join('  ')}</td><td>{f10(x.verificado_en)}</td>
              <td>{edita && <FormularioAccion accion={apagarPresentacion.bind(null, x.id, { nombre: x.nombre, kg_unidad: x.kg_unidad, rapidas: x.rapidas, verificado_en: x.verificado_en, tipo: x.tipo })} boton="Desactivar" claseBoton="boton secundario boton-chico">{null}</FormularioAccion>}</td></tr>))}</tbody></table></div>
            : <p className="mz-gris">Sin presentaciones: por ahora se registra en kilogramos pesados.</p>)}
          {an.length > 0 && <div className="mz-tabla"><table><thead><tr><th>Análisis</th><th className="num">Valor</th><th>Base</th><th>Fuente</th><th>Documento</th></tr></thead><tbody>{an.slice(0, 8).map((x) => (
            <tr key={x.id}><td>{x.parametro}<small>{f10(x.fecha)}</small></td><td className="num">{Number(x.valor).toLocaleString('es-BO')} {x.unidad}</td><td>{x.base === 'seca' ? 'Base seca' : 'Tal cual'}</td><td>{x.fuente === 'laboratorio' ? 'Laboratorio' : x.fuente === 'proveedor' ? 'Proveedor' : 'Referencia'}</td><td>{x.documento}</td></tr>))}</tbody></table></div>}
          {vs.length > 0 && <div className="mz-tabla"><table><thead><tr><th>Valor para costos</th><th className="num">Bs/kg</th><th>Desde</th><th>Estado</th></tr></thead><tbody>{vs.map((x) => (
            <tr key={x.id}><td>{x.metodo}</td><td className="num">{Number(x.bs_kg).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 4 })}</td><td>{f10(x.vigente_desde)}</td><td><Sello e={x.estado} />
              {x.estado === 'propuesta' && (permisos.cargoErp === 'contadora' || permisos.cargoErp === 'gerente_general') && <FormularioAccion accion={decidirValoracion.bind(null, x.id)} boton="Guardar decisión" clase="mz-form"><label>Decisión<select name="decision" required defaultValue=""><option value="">Elija…</option><option value="validar">Validar</option><option value="rechazar">Rechazar</option></select></label></FormularioAccion>}</td></tr>))}</tbody></table></div>}
          {edita && p.tipo_material !== 'materia_prima' && <details><summary>Agregar presentación</summary><FormularioAccion accion={guardarPresentacion.bind(null, p.id)} boton="Guardar" clase="mz-form">
            <label>Tipo<select name="tipo" defaultValue="saco"><option value="saco">Saco</option><option value="balde">Balde</option><option value="big_bag">Big bag</option></select></label><label>Nombre<input name="nombre" required maxLength={60} placeholder="Ej. Saco 50 kg" /></label>
            <label>kg por unidad<input name="kg_unidad" inputMode="decimal" required /></label><label>Botones de cantidad<input name="rapidas" defaultValue="1, 2, 5" /></label><label>Peso verificado el <small>(obligatorio en baldes)</small><input type="date" name="verificado_en" /></label></FormularioAccion></details>}
          {edita && <details><summary>Registrar análisis</summary><FormularioAccion accion={registrarComposicion.bind(null, p.id)} boton="Guardar análisis" clase="mz-form">
            <label>Parámetro<input name="parametro" required list="mz-parametros" /></label><label>Valor<input name="valor" inputMode="decimal" required /></label><label>Unidad<input name="unidad" defaultValue="%" required maxLength={20} /></label>
            <label>Base<select name="base" defaultValue="tal_cual"><option value="tal_cual">Tal cual</option><option value="seca">Base seca</option></select></label><label>Fuente<select name="fuente" defaultValue="laboratorio"><option value="laboratorio">Laboratorio</option><option value="proveedor">Proveedor</option><option value="referencia">Referencia</option></select></label>
            <label>Informe o documento<input name="documento" required minLength={3} maxLength={200} /></label><label>Fecha<input type="date" name="fecha" required /></label></FormularioAccion></details>}
          {edita && <details><summary>Alérgenos</summary><FormularioAccion accion={guardarAlergenos.bind(null, p.id)} boton="Guardar alérgenos" clase="mz-form"><fieldset className="mz-casillas"><legend>Contiene</legend>
            {['soya', 'maní', 'sésamo', 'gluten', 'leche', 'otro'].map((x) => <label key={x}><input type="checkbox" name="alergeno" value={x} defaultChecked={al.includes(x)} /> {x}</label>)}</fieldset></FormularioAccion></details>}
          {finanzas && <details><summary>Proponer valor para costos</summary><FormularioAccion accion={guardarValoracion.bind(null, p.id)} boton="Proponer" clase="mz-form">
            <label>Bs por kg<input name="bs_kg" inputMode="decimal" required /></label><label className="ancho">Método<input name="metodo" required minLength={5} maxLength={300} placeholder="Ej. Precio promedio de compra del mes" /></label><label>Desde<input type="date" name="vigente" required /></label></FormularioAccion></details>}
        </section>);
    };
    const otros = productos.filter((p) => !enUso.has(p.id));
    cuerpo = <>{productos.filter((p) => enUso.has(p.id)).map(tarjeta)}{otros.length > 0 && <details className="mz-otros"><summary>Otros productos que la línea no usa ({otros.length})</summary>{otros.map(tarjeta)}</details>}</>;
  } else if (v === 'bolsas') {
    const { data } = await supabase.rpc('big_bags_ver');
    const b = (data ?? { bolsas: [], lotes: [] }) as Bolsas;
    const califica = permisos.esAdmin || permisos.perfiles.includes('produccion');
    cuerpo = (<>
      <section className="mz-tarjeta"><h2>Existencia en la ubicación virtual</h2><p className="mz-gris">HIS-01 no es un silo físico: es el lugar de las bolsas con grano partido y rechazo electrónico. Identificar una bolsa no crea ni quita existencias.</p>
        {b.lotes.length ? b.lotes.map((l) => { const falta = Math.max(0, Number(l.saldo_kg) - Number(l.en_bolsas_kg)); return (
          <div key={l.id}><div className="mz-cabeza"><h3>{l.codigo} · {kgN(l.saldo_kg)}</h3><span className="mz-gris">{f10(l.fecha)}{l.procedencia.length ? ` · ${l.procedencia.map((x) => `${x.motivo} ${kgN(x.kg)}`).join(' + ')}` : ''}</span></div>
            <p className="mz-gris">{kgN(l.en_bolsas_kg)} en bolsas identificadas{falta > 0 ? ` · faltan identificar ${kgN(falta)}` : ''}</p>
            {permisos.operaPlanta && falta > 0 && <details><summary>Identificar big bag</summary><FormularioAccion accion={registrarBolsa.bind(null, l.id)} boton="Registrar big bag" clase="mz-form">
              <label>Contenido<select name="contenido" required defaultValue=""><option value="">Elija…</option>{Object.entries(CONTENIDO).map(([k, x]) => <option key={k} value={k}>{x}</option>)}</select></label><label>Peso neto, kg<input name="kg" inputMode="decimal" required /></label>
              <label>Fecha<input type="date" name="fecha" defaultValue={l.fecha} /></label><label>Dónde está<input name="ubicacion" maxLength={80} placeholder="Opcional" /></label></FormularioAccion></details>}</div>); })
          : <p className="mz-gris">No hay existencia de HIS-EXT.</p>}</section>
      <section className="mz-tarjeta"><h2>Big bags</h2>{b.bolsas.length ? <div className="mz-tabla"><table><thead><tr><th>Big bag</th><th>Contenido</th><th className="num">Neto</th><th className="num">Queda</th><th>Aptitud</th><th /></tr></thead><tbody>{b.bolsas.map((x) => (
        <tr key={x.id}><td><strong>{x.codigo}</strong><small>{f10(x.generado_en)}{x.ubicacion ? ` · ${x.ubicacion}` : ''}</small></td><td>{CONTENIDO[x.contenido]}</td><td className="num">{kgN(x.kg_neto)}</td><td className="num">{kgN(x.saldo_kg)}</td>
          <td><span className={`mz-sello ${APTITUD[x.aptitud].clase}`}>{APTITUD[x.aptitud].texto}</span>{x.aptitud_nota && <small>{x.aptitud_nota}</small>}</td>
          <td>{califica && Number(x.saldo_kg) > 0 && <details><summary>Evaluar</summary><FormularioAccion accion={evaluarBolsa.bind(null, x.id)} boton="Guardar" claseBoton="boton boton-chico" clase="mz-form"><label>Resultado<select name="decision" required defaultValue=""><option value="">Elija…</option><option value="apto">Apto para extrusión</option><option value="no">No apto</option></select></label><label>Observación<input name="nota" required minLength={3} maxLength={300} /></label></FormularioAccion></details>}
            {califica && Number(x.saldo_kg) === Number(x.kg_neto) && <details><summary>Anular</summary><FormularioAccion accion={anularBolsa.bind(null, x.id)} boton="Anular" claseBoton="boton secundario boton-chico" clase="mz-form"><label>Motivo<input name="motivo" required minLength={3} maxLength={300} /></label></FormularioAccion></details>}</td></tr>))}</tbody></table></div> : <p className="mz-gris">Todavía no hay bolsas identificadas.</p>}</section>
    </>);
  } else if (v === 'marcha') {
    const [{ data: re }, { data: si }, { data: hi }] = await Promise.all([
      supabase.from('rendimientos_mezcla').select('id, version, rendimiento_pct, humedad_mezcla_pct, humedad_producto_pct, respaldo, estado, vigente_desde, motivo_decision').eq('linea_id', linea.id).order('version', { ascending: false }),
      supabase.from('silos').select('id, codigo').eq('activo', true).order('codigo'),
      supabase.from('linea_ingredientes_historial').select('activo, desde, motivo').eq('linea_id', linea.id).order('desde', { ascending: false }),
    ]);
    const R = (re ?? []) as Rend[], S = (si ?? []) as { id: string; codigo: string }[], H = (hi ?? []) as { activo: boolean; desde: string; motivo: string }[];
    const { data: os } = await supabase.rpc('linea_origen_soya_ver', { p_linea: linea.id });
    const O = os as { aplica: boolean; activo: boolean; desde: string | null; motivo: string | null; autoriza: boolean; silos: { id: string; codigo: string; fijo: boolean; elegido: boolean; misma_soya: boolean }[] } | null;
    const { data: mpSilos } = await supabase.from('lotes_producidos').select('silo_id').eq('producto_id', linea.materia_prima_id ?? '').gt('saldo_kg', 0).not('silo_id', 'is', null);
    const conSoya = new Set([...((mpSilos ?? []) as { silo_id: string }[]).map((x) => x.silo_id), ...(linea.silo_materia_prima_id ? [linea.silo_materia_prima_id] : [])]);
    cuerpo = (<>
      <section className="mz-tarjeta"><div className="mz-cabeza"><h2>Registro de ingredientes</h2><span className={`mz-sello ${linea.ingredientes_desde ? 'verde' : ''}`}>{linea.ingredientes_desde ? `Activo desde ${fechaHoraBo(linea.ingredientes_desde)}` : 'Sin activar'}</span></div>
        <p className="mz-gris">{linea.ingredientes_desde ? 'La soya se estima; HIS-EXT y los demás ingredientes salen solo por lo registrado.' : 'La línea usa todavía el cálculo anterior, que descuenta primero todo HIS-EXT. Al activar cambia solo desde el turno siguiente; los turnos anteriores no se recalculan.'}</p>
        {autoriza && !linea.ingredientes_desde && <FormularioAccion accion={activarLinea.bind(null, linea.id, true)} boton="Activar desde el próximo turno" clase="mz-form" confirmar="¿Activar el registro de ingredientes? Desde el próximo turno el sistema deja de descontar HIS-EXT por su cuenta. ¿Activar?">
          <fieldset className="mz-casillas"><legend>Silos de donde sale la soya industrial</legend>{S.filter((x) => conSoya.has(x.id)).map((x) => <label key={x.id}><input type="checkbox" name="silo" value={x.id} defaultChecked /> {x.codigo}</label>)}</fieldset>
          <label className="ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion>}
        {H.length > 0 && <ul className="mz-lista mz-gris">{H.map((x) => <li key={x.desde}>{fechaHoraBo(x.desde)}: {x.activo ? 'activado' : 'apagado'} · {x.motivo}</li>)}</ul>}</section>
      {O?.aplica && !linea.ingredientes_desde && <section className="mz-tarjeta"><div className="mz-cabeza"><h2>Descuento por silo confirmado</h2><span className={`mz-sello ${O.activo ? 'verde' : ''}`}>{O.activo && O.desde ? `Activo desde ${fechaHoraBo(O.desde)}` : 'En simulación'}</span></div>
        <p className="mz-gris">{O.activo ? 'La soya de cada turno sale en libros de los silos que confirma el operador.' : `La soya de cada turno sale en libros del silo fijo de la línea. El operador ya puede confirmar el silo y ver cómo se repartiría. Al activar rige desde el turno siguiente; los anteriores no se recalculan.`}</p>
        {O.autoriza && <FormularioAccion accion={activarOrigenSoya.bind(null, linea.id, !O.activo)} boton={O.activo ? 'Apagar desde el próximo turno' : 'Activar desde el próximo turno'} claseBoton={O.activo ? 'boton secundario' : 'boton'} clase="mz-form"
          confirmar={O.activo ? 'La soya vuelve a salir del silo fijo desde el próximo turno. ¿Apagar?' : 'Desde el próximo turno la soya sale solo de los silos que confirme el operador. ¿Activar?'}>
          {!O.activo && <fieldset className="mz-casillas"><legend>Silos habilitados para esta línea</legend>{O.silos.map((x) => <label key={x.id}><input type="checkbox" name="silo" value={x.id} defaultChecked={x.elegido || x.misma_soya} /> {x.codigo}{x.misma_soya ? '' : ' (hoy guarda otra soya)'}</label>)}</fieldset>}
          <label className="ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion>}</section>}
      <section className="mz-tarjeta"><h2>Rendimiento de la mezcla</h2><p className="mz-gris">Kilos de harina por cada 100 kg de mezcla. El sistema no propone un valor: lo escribe Producción con su respaldo y lo aprueba Gerencia. Cada turno usa el que estaba aprobado al abrirse.</p>
        {R.length > 0 && <div className="mz-tabla"><table><thead><tr><th>Versión</th><th className="num">Rendimiento</th><th className="num">Humedad mezcla / harina</th><th>Respaldo</th><th>Estado</th></tr></thead><tbody>{R.map((x) => (
          <tr key={x.id}><td>v{x.version}<small>{x.vigente_desde ? `desde ${fechaHoraBo(x.vigente_desde)}` : ''}</small></td><td className="num">{pctN(x.rendimiento_pct, 2)}</td><td className="num">{pctN(x.humedad_mezcla_pct, 2)} / {pctN(x.humedad_producto_pct, 2)}</td><td>{x.respaldo}{x.motivo_decision && <small>Decisión: {x.motivo_decision}</small>}</td>
            <td><Sello e={x.estado} />{autoriza && x.estado === 'propuesto' && <FormularioAccion accion={decidirRendimiento.bind(null, x.id)} boton="Guardar decisión" clase="mz-form"><label>Decisión<select name="decision" required defaultValue=""><option value="">Elija…</option><option value="aprobar">Aprobar</option><option value="rechazar">Rechazar</option></select></label><label>Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion>}</td></tr>))}</tbody></table></div>}
        {edita && <details><summary>Proponer rendimiento</summary><FormularioAccion accion={proponerRendimiento.bind(null, linea.id)} boton="Proponer" clase="mz-form">
          <label>Rendimiento, %<input name="rendimiento" inputMode="decimal" required /></label><label>Humedad de la mezcla, %<input name="humedad_mezcla" inputMode="decimal" placeholder="Opcional" /></label><label>Humedad de la harina, %<input name="humedad_producto" inputMode="decimal" placeholder="Opcional" /></label>
          <label className="todo">Respaldo<textarea name="respaldo" rows={2} required minLength={10} maxLength={1000} placeholder="Ensayo con pesos, período medido o documento" /></label></FormularioAccion></details>}</section>
    </>);
  } else {
    const hoy = new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10);
    const ok = (d?: string) => (d && /^\d{4}-\d{2}-\d{2}$/.test(d) ? d : null);
    const hasta = ok(sp.hasta) ?? hoy, desde = ok(sp.desde) ?? new Date(Date.parse(hasta) - 14 * 86_400_000).toISOString().slice(0, 10);
    const { data } = await supabase.rpc('turnos_consumo_historico', { p_desde: desde, p_hasta: hasta });
    const H = (data ?? []) as Hist[];
    const s = (k: keyof Hist) => H.reduce((a, x) => a + Number(x[k]), 0);
    const auto = s('his_automatico_kg'), total = auto + s('his_registrado_kg');
    cuerpo = (<section className="mz-tarjeta"><h2>Consumos de la línea por turno</h2>
      <form className="mz-form"><input type="hidden" name="v" value="historial" /><label>Desde<input type="date" name="desde" defaultValue={desde} /></label><label>Hasta<input type="date" name="hasta" defaultValue={hasta} /></label><button className="boton secundario">Ver</button></form>
      {auto > 0 && <p><strong>{kgN(auto)} de HIS-EXT se descontaron automáticamente</strong> ({pctN(total ? auto / total * 100 : 0, 0)} del total del período): no prueban un uso real. Lo aclara el conteo físico de los big bags.</p>}
      <div className="mz-tabla"><table><thead><tr><th>Turno</th><th className="num">Harina estimada</th><th className="num">Aditivos registrados</th><th className="num">HIS-EXT registrado</th><th className="num">HIS-EXT automático</th><th className="num">Soya estimada</th><th className="num">Soya registrada</th><th>Horas</th><th>Fórmula</th></tr></thead>
        <tbody>{H.map((x) => <tr key={x.turno_id}><td><Link href={`/produccion/turnos/${x.turno_id}`}>{f10(x.fecha)}</Link><small>{x.turno?.split(' - ')[0]}{x.metodo === 'ingredientes' ? '' : ' · cálculo anterior'}</small></td><td className="num">{kgN(x.produccion_kg)}</td><td className="num">{kgN(x.aditivos_kg)}</td><td className="num">{kgN(x.his_registrado_kg)}</td>
          <td className="num">{Number(x.his_automatico_kg) > 0 ? <strong>{kgN(x.his_automatico_kg)}</strong> : kgN(0)}</td><td className="num">{kgN(x.soya_estimada_kg)}</td><td className="num">{kgN(x.soya_registrada_kg)}</td><td>{x.horas === 'desconocidas' ? 'Sin registro' : x.horas === 'manuales' ? 'Manuales' : 'Supuestas'}</td><td>{x.formula === 'registrada' ? 'Registrada' : 'Desconocida'}</td></tr>)}</tbody>
        <tfoot><tr><td>Total</td><td className="num">{kgN(s('produccion_kg'))}</td><td className="num">{kgN(s('aditivos_kg'))}</td><td className="num">{kgN(s('his_registrado_kg'))}</td><td className="num">{kgN(auto)}</td><td className="num">{kgN(s('soya_estimada_kg'))}</td><td className="num">{kgN(s('soya_registrada_kg'))}</td><td /><td /></tr></tfoot></table></div></section>);
  }

  return (<><AvisoLectura />
    <section className="rp-pagina mz"><div className="rp-cabecera"><h1>Fórmulas e ingredientes</h1><p className="rp-bajada">Extrusión continua: una fórmula para toda la línea, ingredientes con peso conocido y soya industrial estimada.</p></div>
      <nav className="pestanas" aria-label="Secciones">{(Object.keys(VISTAS) as Vista[]).map((k) => <Link key={k} href={`/produccion/mezcla?v=${k}`} className={k === v ? 'activa' : undefined} aria-current={k === v ? 'page' : undefined}>{VISTAS[k]}</Link>)}</nav>
      {cuerpo}
      <datalist id="mz-parametros">{['Humedad', 'Proteína', 'Aceite', 'Fibra', 'Cenizas', 'Aflatoxinas'].map((x) => <option key={x} value={x} />)}</datalist></section></>);
}
