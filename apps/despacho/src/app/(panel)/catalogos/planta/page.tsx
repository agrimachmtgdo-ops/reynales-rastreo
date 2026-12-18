import Link from 'next/link';
import { CATEGORIAS, TIPOS_PARADA, type TipoParada } from '@/lib/reportesProduccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo } from '@/lib/perfiles';
import CabeceraCatalogo, { type PestanaCatalogo } from '@/componentes/CabeceraCatalogo';
import FormularioCatalogo from '@/componentes/FormularioCatalogo';
import { Req } from '@/componentes/Obligatorio';
import { calcularFactorCarga, guardarBalanceLinea, guardarCapacidadLinea, guardarEstimadoLinea, guardarRendimientoLinea, guardarFactorCarga, guardarJefeTurno, guardarPlanta, guardarTablaAltura, guardarTeorico } from './acciones';
import { alturaTexto, type FilaAltura } from '@/lib/conteoSilos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { desbloquearPin } from '@/app/planta/acciones';
import { DESTINO_MERMA, MEDICION, TIPO_SILO, type SeccionPlanta } from './secciones';
import SeccionProveedores, { type Proveedor, type TipoProveedor } from './Proveedores';
import { duracionMin, horarioTexto, horasTexto, resumenHoras, tieneTurnosPropios, type PlantillaTurno } from '@/lib/turnosLinea';

export const dynamic = 'force-dynamic';

type Fila = Record<string, unknown> & { id: string; nombre: string; activo: boolean };
interface Linea extends Fila {
  codigo: string; orden: number; observacion_hasta?: string | null; base_seca?: boolean;
  /** Tolerancia de la semana; turno y día desde T1a. */
  tolerancia_balance_pct?: number; tolerancia_turno_pct?: number; tolerancia_dia_pct?: number;
  /** T2c: capacidad de envasado (kg/h) para el OEE. */
  capacidad_kg_h?: number | null;
  /** E3a: producción pesada o estimada por horas de extrusora, factor de ajuste y receta de aditivos. */
  registro_produccion?: 'pesado' | 'estimado'; factor_capacidad?: number; aditivos_receta_pct?: number | null;
  /** E3b: silo de soya de la receta y silo de producto que se está llenando. */
  silo_materia_prima_id?: string | null; silo_llenado_id?: string | null; silo_aditivos_id?: string | null; registro_consumo?: string | null;
  /** Plan F3 · auditoría fase 2: rendimiento de la línea (%), editable aquí y en el plan. */
  rendimiento_plan_pct?: number | string | null;
}
interface Etapa extends Fila { linea_id: string; orden: number; medicion: string; humedad_salida?: boolean; humedad_entrada?: boolean }

const SECCIONES: Exclude<SeccionPlanta, 'etapas' | 'tipos'>[] = ['proveedores', 'lineas', 'equipos', 'silos', 'motivos', 'turnos', 'jefes'];
const TITULO: Record<string, { titulo: string; descripcion: string; singular: string }> = {
  proveedores: { titulo: 'Proveedores', singular: 'proveedor', descripcion: 'Quién entrega en planta: productores de soya, proveedores de aditivos y otros. Usted define los tipos.' },
  lineas: { titulo: 'Líneas y etapas', singular: 'línea', descripcion: 'Las líneas de la planta y sus etapas en orden, con cómo se mide cada una y cuánta diferencia se acepta en el balance.' },
  equipos: { titulo: 'Equipos', singular: 'equipo', descripcion: 'Máquinas de cada línea, su etapa, capacidad, potencia y si tienen horómetro. La energía de cada turno = potencia × horas de marcha × factor de carga.' },
  silos: { titulo: 'Silos', singular: 'silo o almacén', descripcion: 'Dónde se guarda el grano. Solo los marcados para alérgenos reciben productos con maní o sésamo.' },
  motivos: { titulo: 'Motivos', singular: 'motivo', descripcion: 'Motivos de merma (cada uno con su grupo fijo: Descarte, Aprovechado a silo o Reproceso) y de parada que el jefe de turno elige al registrar.' },
  turnos: { titulo: 'Turnos', singular: 'turno', descripcion: 'Horario de los turnos de cada línea. Un turno que pasa la medianoche termina al día siguiente.' },
  jefes: { titulo: 'Jefes de turno', singular: 'jefe de turno', descripcion: 'Quién firma la apertura y el cierre del turno, con su PIN personal de 4 a 8 números. El PIN no se muestra a nadie.' },
};

const kg = (n: unknown) => (n == null ? '' : Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 }));
const hora = (t: unknown) => (typeof t === 'string' ? t.slice(0, 5) : '');
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));

function Estado({ activo }: { activo: boolean }) {
  return <span className={`etiqueta ${activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{activo ? 'Activo' : 'Inactivo'}</span>;
}
function CasillaActivo({ f }: { f?: Fila }) {
  return f ? <label className="casilla campo-ancho"><input type="checkbox" name="activo" defaultChecked={f.activo} /> Activo (se ofrece en las listas)</label> : null;
}

export default async function PaginaPlanta({ searchParams }: { searchParams: Promise<{ seccion?: string; editar?: string; guardado?: string; tipo?: string; q?: string; nuevo?: string; tipo_editar?: string; tipo_nuevo?: string }> }) {
  const sp = await searchParams;
  // «productores» era el nombre anterior de Proveedores.
  const pedida = sp.seccion === 'productores' ? 'proveedores' : sp.seccion ?? '';
  const seccion = (SECCIONES as string[]).includes(pedida) ? (pedida as (typeof SECCIONES)[number]) : 'proveedores';
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  const edita = permisos.editaPlanta;
  // Fase 1 · A · el municipio del productor solo se ve y se pide donde el acopio está prendido (Monteagudo).
  const conMunicipio = moduloActivo(permisos, 'acopio');

  const [prov, tip, lin, eta, equ, sil, mot, tur, prods, jef] = await Promise.all([
    supabase.from('proveedores').select('*, proveedores_tipos(tipo_id)').order('activo', { ascending: false }).order('nombre'),
    supabase.from('tipos_proveedor').select('*').order('orden').order('nombre'),
    supabase.from('lineas_planta').select('*').order('orden'),
    supabase.from('etapas_planta').select('*').order('orden'),
    supabase.from('equipos_planta').select('*').order('nombre'),
    supabase.from('silos').select('*').order('codigo'),
    supabase.from('motivos_planta').select('*').order('tipo').order('orden'),
    supabase.from('turnos_plantilla').select('*').order('orden'),
    supabase.from('productos').select('id, nombre, tipo_material').eq('activo', true).order('nombre'),
    supabase.from('jefes_turno').select('id, nombre, activo, pin_bloqueado_hasta').order('activo', { ascending: false }).order('nombre'),
  ]);
  // T1b: rendimiento teórico por producto (consulta aparte: si falta la migración, el catálogo sigue andando).
  const { data: teo, error: errTeo } = await supabase.from('productos').select('id, rendimiento_teorico_kg_t').not('rendimiento_teorico_kg_t', 'is', null);
  // E2: tabla de altura de cada silo (consulta aparte: sin la migración, el catálogo sigue andando).
  const { data: tab, error: errTab } = seccion === 'silos'
    ? await supabase.from('silos_tabla_altura').select('silo_id, altura_m, kg').order('altura_m')
    : { data: null, error: null };
  const tablaSilo = new Map<string, FilaAltura[]>();
  for (const r of (tab ?? []) as (FilaAltura & { silo_id: string })[]) {
    tablaSilo.set(r.silo_id, [...(tablaSilo.get(r.silo_id) ?? []), { altura_m: Number(r.altura_m), kg: Number(r.kg) }]);
  }
  const teorico = new Map(((teo ?? []) as { id: string; rendimiento_teorico_kg_t: number }[]).map((x) => [x.id, Number(x.rendimiento_teorico_kg_t)]));
  const sinMigracion = !!lin.error;
  const sinProveedores = !!prov.error || !!tip.error;
  const proveedores = ((prov.data ?? []) as (Proveedor & { proveedores_tipos: { tipo_id: string }[] })[])
    .map(({ proveedores_tipos, ...p }) => ({ ...p, tipos: proveedores_tipos.map((x) => x.tipo_id) }));
  // Compatibilidad: con la base de antes de la recepción configurable, la materia prima se llama «soya».
  const tiposProveedor = ((tip.data ?? []) as (Omit<TipoProveedor, 'recepcion'> & { recepcion: string })[])
    .map((t) => ({ ...t, recepcion: t.recepcion === 'soya' ? 'materia_prima' : t.recepcion }) as TipoProveedor);
  const lineas = (lin.data ?? []) as Linea[];
  const etapas = (eta.data ?? []) as Etapa[];
  const equipos = (equ.data ?? []) as Fila[];
  // Harina · energía por potencia: equipos activos sin potencia y factor de carga vigente (null sin la migración).
  const sinPotencia = equipos.filter((e) => e.activo && 'potencia_kw' in e && e.potencia_kw == null).length;
  const { data: fc } = seccion === 'equipos'
    ? await supabase.from('configuracion').select('valor').eq('clave', 'factor_carga_energia').maybeSingle()
    : { data: null };
  const factorCarga = fc ? Number((fc.valor as { factor?: number }).factor ?? 1) : null;
  const hoyLp = new Date(Date.now() - 4 * 3600_000);
  const mesAnterior = new Date(Date.UTC(hoyLp.getUTCFullYear(), hoyLp.getUTCMonth() - 1, 1)).toISOString().slice(0, 7);
  const silos = (sil.data ?? []) as Fila[];
  const motivos = (mot.data ?? []) as Fila[];
  const turnos = (tur.data ?? []) as Fila[];
  const jefes = (jef.data ?? []) as Fila[];
  const sinTurnos = seccion === 'jefes' && !!jef.error;
  const productos = (prods.data ?? []) as { id: string; nombre: string; tipo_material?: string }[];
  const nombreLinea = new Map(lineas.map((l) => [l.id, l.nombre]));
  const nombreEtapa = new Map(etapas.map((e) => [e.id, e.nombre]));
  const nombreProducto = new Map(productos.map((p) => [p.id, p.nombre]));

  const filas: Record<typeof seccion, Fila[]> = { proveedores: [], lineas, equipos, silos, motivos, turnos, jefes };
  const editandoEtapa = seccion === 'lineas' ? etapas.find((e) => e.id === sp.editar) : undefined;
  const editando = edita && !editandoEtapa ? filas[seccion].find((x) => x.id === sp.editar) : undefined;
  const url = (extra = '') => `/catalogos/planta?seccion=${seccion}${extra}`;
  const enlaceEditar = (x: Fila) => edita && (
    <Link href={url(`&editar=${x.id}#planta-form`)} className="boton secundario boton-chico" aria-label={`Editar ${x.nombre}`}>Editar</Link>
  );

  /** Campos de cada catálogo (los mismos para agregar y editar). */
  const campos = (f?: Fila) => {
    switch (seccion) {
      case 'proveedores': return null;
      case 'lineas': return (<>
        <label>Nombre <Req /><input name="nombre" required maxLength={60} placeholder="Ej. Harina integral" defaultValue={v(f, 'nombre')} /></label>
        <label>Orden<input name="orden" type="number" min={0} step={1} defaultValue={v(f, 'orden') ?? String(lineas.length + 1)} /></label>
        <label className="campo-ancho">Producto que sale de la línea
          <select name="producto_id" defaultValue={v(f, 'producto_id') ?? ''}>
            <option value="">— Sin meta del día —</option>
            {productos.filter((p) => p.tipo_material === 'terminado').map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </select>
          <small className="ayuda-campo">El registro del turno muestra la producción sugerida del día para este producto (Producción → Plan).</small>
        </label>
        <CasillaActivo f={f} />
      </>);
      case 'equipos': return (<>
        <label>Nombre <Req /><input name="nombre" required maxLength={60} placeholder="Ej. Extrusora 1" defaultValue={v(f, 'nombre')} /></label>
        <label>Línea <Req />
          <select name="linea_id" required defaultValue={v(f, 'linea_id') ?? lineas[0]?.id}>
            {lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
          </select>
        </label>
        <label>Etapa
          <select name="etapa_id" defaultValue={v(f, 'etapa_id') ?? ''}>
            <option value="">— Sin etapa —</option>
            {lineas.map((l) => (
              <optgroup key={l.id} label={l.nombre}>
                {etapas.filter((e) => e.linea_id === l.id).map((e) => <option key={e.id} value={e.id}>{e.orden}. {e.nombre}</option>)}
              </optgroup>
            ))}
          </select>
        </label>
        <label>Capacidad (kg por hora)<input name="capacidad_kg_h" inputMode="decimal" placeholder="Ej. 2.500" defaultValue={v(f, 'capacidad_kg_h')} /></label>
        <label>Potencia (kW) {!f && <Req />}<input name="potencia_kw" inputMode="decimal" required={!f} placeholder="Ej. 110" defaultValue={v(f, 'potencia_kw')} />
          <small className="ayuda-campo">De la placa del motor. Energía del turno = potencia × horas de marcha × factor de carga.</small></label>
        <label className="casilla"><input type="checkbox" name="horometro" defaultChecked={f?.horometro === true} /> Tiene horómetro (se lee al abrir y al cerrar el turno)</label>
        <label className="casilla"><input type="checkbox" name="medidor_energia" defaultChecked={f?.medidor_energia === true} /> Tiene medidor de energía propio (opcional, solo para comparar)</label>
        <CasillaActivo f={f} />
      </>);
      case 'silos': return (<>
        <label>Código <Req /><input name="codigo" required maxLength={20} placeholder="Ej. S-01" defaultValue={v(f, 'codigo')} autoComplete="off" /></label>
        <label>Nombre <Req /><input name="nombre" required maxLength={60} placeholder="Ej. Silo de soya limpia" defaultValue={v(f, 'nombre')} /></label>
        <label>Tipo
          <select name="tipo" defaultValue={v(f, 'tipo') ?? 'silo'}>
            {Object.entries(TIPO_SILO).map(([c, n]) => <option key={c} value={c}>{n}</option>)}
          </select>
        </label>
        <label>Capacidad (t)<input name="capacidad_t" inputMode="decimal" placeholder="Ej. 500" defaultValue={f?.capacidad_kg == null ? undefined : String(Number(f.capacidad_kg) / 1000)} /></label>
        <label>Producto habitual
          <select name="producto_id" defaultValue={v(f, 'producto_id') ?? ''}>
            <option value="">— Cualquiera —</option>
            {productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </select>
        </label>
        {silos.some((x) => 'linea_id' in x) && (
          <label>Silo de producto de la línea
            <select name="linea_id" defaultValue={v(f, 'linea_id') ?? ''}>
              <option value="">— No (silo de materia prima o de merma) —</option>
              {lineas.filter((l) => l.registro_produccion === 'estimado').map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
            </select>
            <small className="ayuda-campo">Harina integral: recibe la producción estimada de cada turno y de él sale el envasado.</small>
          </label>
        )}
        <CasillaActivo f={f} />
      </>);
      case 'motivos': return (<>
        <label>Tipo <Req />
          <select aria-required="true" name="tipo" defaultValue={v(f, 'tipo') ?? 'merma'} disabled={!!f}>
            <option value="merma">Merma</option>
            <option value="parada">Parada</option>
          </select>
          {f && <input type="hidden" name="tipo" value={v(f, 'tipo')} />}
        </label>
        <label>Nombre <Req /><input name="nombre" required maxLength={60} defaultValue={v(f, 'nombre')} /></label>
        <label>Categoría (obligatoria en parada)
          <select name="categoria" defaultValue={v(f, 'categoria') ?? ''}>
            <option value="">— No aplica a mermas —</option>
            {Object.entries(CATEGORIAS).map(([c, n]) => <option key={c} value={c}>{n}</option>)}
          </select>
          <small className="ayuda-campo">En fallas mecánicas o eléctricas el turno debe indicar el equipo.</small>
        </label>
        <label>Tipo habitual de la parada
          <select name="parada_tipo" defaultValue={v(f, 'parada_tipo') ?? ''}>
            <option value="">— No aplica a mermas —</option>
            {Object.entries(TIPOS_PARADA).map(([c, n]) => <option key={c} value={c}>{n}</option>)}
          </select>
        </label>
        <label>Grupo (obligatorio en merma)
          <select name="destino" defaultValue={v(f, 'destino') ?? ''}>
            <option value="">— Elija el grupo (no aplica a paradas) —</option>
            {Object.entries(DESTINO_MERMA).map(([c, n]) => <option key={c} value={c}>{n}</option>)}
          </select>
        </label>
        <label>Silo al que entra (HIS-EXT o descarte)
          <select name="silo_id" defaultValue={v(f, 'silo_id') ?? ''}>
            <option value="">— No entra a silo —</option>
            {silos.filter((s) => s.activo || s.id === v(f, 'silo_id')).map((s) => <option key={String(s.id)} value={String(s.id)}>{String(s.codigo)}{s.nombre ? ` · ${String(s.nombre)}` : ''}</option>)}
          </select>
        </label>
        <label>Subproducto del lote
          <select name="producto_id" defaultValue={v(f, 'producto_id') ?? ''}>
            <option value="">— Ninguno —</option>
            {productos.filter((p) => p.tipo_material === 'subproducto').map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </select>
        </label>
        <label>Orden<input name="orden" type="number" min={0} step={1} defaultValue={v(f, 'orden') ?? '0'} /></label>
        <CasillaActivo f={f} />
      </>);
      case 'turnos': return (<>
        <label>Nombre <Req /><input name="nombre" required maxLength={30} placeholder="Ej. Mañana" defaultValue={v(f, 'nombre')} /></label>
        <label>Línea
          <select name="linea_id" defaultValue={v(f, 'linea_id') ?? ''}>
            <option value="">Todas las líneas (general)</option>
            {lineas.filter((l) => l.activo || l.id === f?.linea_id).map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
          </select>
          <small className="ayuda-campo">Los turnos generales los usan las líneas que todavía no tienen turnos propios.</small>
        </label>
        <label>Empieza <Req /><input name="hora_inicio" type="time" required defaultValue={hora(f?.hora_inicio)} /></label>
        <label>Termina <Req /><input name="hora_fin" type="time" required defaultValue={hora(f?.hora_fin)} />
          {f && <small className="ayuda-campo">Si termina antes de empezar, termina al día siguiente. Los turnos ya registrados conservan su horario.</small>}</label>
        <label>Orden<input name="orden" type="number" min={0} step={1} defaultValue={v(f, 'orden') ?? String(turnos.length + 1)} /></label>
        <CasillaActivo f={f} />
      </>);
      case 'jefes': return (<>
        <label>Nombre <Req /><input name="nombre" required maxLength={80} placeholder="Ej. Marco Flores" defaultValue={v(f, 'nombre')} autoComplete="off" /></label>
        <label>{f ? 'PIN nuevo' : <>PIN <Req /></>}
          <input name="pin" type="password" inputMode="numeric" pattern="[0-9]{4,8}" minLength={4} maxLength={8} required={!f} autoComplete="new-password"
            placeholder={f ? 'Vacío = no cambia' : '4 a 8 números'} />
        </label>
        {f && <p className="ayuda campo-ancho">Cambiar el PIN también quita el bloqueo por intentos fallidos.</p>}
        <CasillaActivo f={f} />
      </>);
    }
  };
  const accion = (id: string | null) => (seccion === 'jefes' ? guardarJefeTurno.bind(null, id) : guardarPlanta.bind(null, seccion, id));

  const camposEtapa = (lineaId: string, f?: Etapa) => (<>
    {!f && <input type="hidden" name="linea_id" value={lineaId} />}
    <label>Orden <Req /><input name="orden" type="number" required min={1} max={50} step={1}
      defaultValue={f ? String(f.orden) : String(Math.max(0, ...etapas.filter((e) => e.linea_id === lineaId).map((e) => e.orden)) + 1)} /></label>
    <label>Etapa <Req /><input name="nombre" required maxLength={60} placeholder="Ej. Descascarado" defaultValue={f?.nombre} /></label>
    <label>Cómo se mide
      <select name="medicion" defaultValue={f?.medicion ?? 'estimado'}>
        {Object.entries(MEDICION).map(([c, n]) => <option key={c} value={c}>{n}</option>)}
      </select>
    </label>
    <label className="casilla"><input type="checkbox" name="humedad_entrada" defaultChecked={f?.humedad_entrada ?? false} /> Humedad de entrada (alimentación de la extrusora)
      <small className="ayuda-campo">El balance usa la humedad medida aquí en el turno. Si no hay medida, usa la de recepción de cada lote.</small></label>
    <label className="casilla"><input type="checkbox" name="humedad_salida" defaultChecked={f?.humedad_salida ?? false} /> Humedad de salida (producto terminado)
      <small className="ayuda-campo">Cada envasado toma la medida más cercana de su turno, ponderada por kg.</small></label>
    <CasillaActivo f={f} />
  </>);

  const t = TITULO[seccion]!;
  const lista = filas[seccion];
  const encabezado: Record<typeof seccion, string[]> = {
    proveedores: [],
    lineas: [],
    equipos: ['Equipo', 'Línea', 'Etapa', 'Capacidad', 'Potencia', 'Estado'],
    silos: ['Silo', 'Tipo', 'Capacidad', 'Producto', 'Estado'],
    motivos: ['Motivo', 'Tipo', 'Categoría o destino', 'Estado'],
    turnos: ['Turno', 'Horario', 'Duración', 'Estado'],
    jefes: ['Jefe de turno', 'PIN', 'Estado'],
  };
  const celdas = (x: Fila): React.ReactNode[] => {
    switch (seccion) {
      case 'equipos': return [<><strong>{x.nombre}</strong>{(x.horometro === true || x.medidor_energia === true) && <div className="ayuda-campo">
          {[x.horometro === true && 'Con horómetro', x.medidor_energia === true && 'Con medidor'].filter(Boolean).join(' · ')}</div>}</>,
        nombreLinea.get(String(x.linea_id)) ?? '—', x.etapa_id ? nombreEtapa.get(String(x.etapa_id)) ?? '—' : '—', x.capacidad_kg_h == null ? '—' : `${kg(x.capacidad_kg_h)} kg/h`,
        !('potencia_kw' in x) ? '—' : x.potencia_kw == null ? <span className="rojo-texto">Falta</span> : `${kg(x.potencia_kw)} kW`];
      case 'silos': return [<><strong>{v(x, 'codigo')}</strong>{x.nombre && <div className="ayuda-campo">{x.nombre}</div>}
        {tablaSilo.has(x.id) && <div className="ayuda-campo">Tabla de altura · {tablaSilo.get(x.id)!.length} filas, hasta {alturaTexto(tablaSilo.get(x.id)!.at(-1)!.altura_m)}</div>}</>,
        TIPO_SILO[String(x.tipo)] ?? '—', x.capacidad_kg == null ? '—' : `${kg(Number(x.capacidad_kg) / 1000)} t`, x.producto_id ? nombreProducto.get(String(x.producto_id)) ?? '—' : 'Cualquiera'];
      case 'motivos': return [<strong>{x.nombre}</strong>, x.tipo === 'parada' ? 'Parada' : 'Merma', x.tipo === 'parada'
        ? (x.categoria ? `${CATEGORIAS[String(x.categoria)] ?? x.categoria}${x.parada_tipo ? ` · ${TIPOS_PARADA[String(x.parada_tipo) as TipoParada] ?? x.parada_tipo}` : ''}` : <span className="rojo-texto">Falta categoría</span>)
        : x.destino ? `${DESTINO_MERMA[String(x.destino)] ?? x.destino}${x.silo_id ? ` → ${String(silos.find((s) => s.id === x.silo_id)?.codigo ?? 'silo')}` : ''}` : '—'];
      case 'turnos': return [<strong>{x.nombre}</strong>, horarioTexto(x as unknown as PlantillaTurno), horasTexto(duracionMin(x as unknown as PlantillaTurno))];
      case 'jefes': {
        const bloqueado = typeof x.pin_bloqueado_hasta === 'string' && Date.parse(x.pin_bloqueado_hasta) > Date.now();
        return [<strong>{x.nombre}</strong>, bloqueado
          ? <div className="pl-pin-bloqueado">
              <span className="rojo-texto">PIN bloqueado hasta las {new Date(String(x.pin_bloqueado_hasta)).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', timeZone: 'America/La_Paz' })} · 5 intentos fallidos</span>
              {/* T2a: producción o el administrador lo desbloquean; queda quién y cuándo. */}
              {permisos.apruebaTurnos && <FormularioAccion accion={desbloquearPin.bind(null, x.id)} boton="Desbloquear" claseBoton="boton secundario boton-chico">{null}</FormularioAccion>}
            </div>
          : 'Asignado'];
      }
      default: return [];
    }
  };

  // Proveedores trae su propia cabecera (botón «Nuevo proveedor» y vista propia para nuevo/editar).
  if (seccion === 'proveedores' && !sinMigracion && !sinProveedores) {
    return <SeccionProveedores proveedores={proveedores} tipos={tiposProveedor} edita={edita} sp={sp} conMunicipio={conMunicipio} />;
  }

  return (
    <>
      <CabeceraCatalogo activa={seccion as PestanaCatalogo} titulo={t.titulo} descripcion={t.descripcion} />

      {sinMigracion ? (
        <div className="mensaje-error">Falta aplicar en Supabase la migración de catálogos de planta (20270301000100_planta_catalogos.sql).</div>
      ) : sinTurnos ? (
        <div className="mensaje-error">Falta aplicar en Supabase la migración de turnos (20270312000100_turnos_planta.sql).</div>
      ) : seccion === 'proveedores' ? (
        <div className="mensaje-error">Falta aplicar en Supabase la migración de proveedores (20270311000100_proveedores_planta.sql).</div>
      ) : (
        <section className="tarjeta">
          {!edita && <p className="ayuda">Los catálogos de planta los editan administración, gerencia y producción.</p>}
          {sp.guardado && !editando && !editandoEtapa && <div role="status" className="mensaje-ok">Cambios guardados.{sp.guardado === 'horario' ? ' Los turnos ya registrados conservan su horario.' : ''}</div>}

          {editando ? (
            <div className="edicion panel-edicion" id="planta-form">
              <h2>Editar {t.singular} · {seccion === 'silos' ? v(editando, 'codigo') : editando.nombre}</h2>
              <FormularioCatalogo key={editando.id} accion={accion(editando.id)} boton="Guardar cambios" cancelar={url()}>
                {campos(editando)}
              </FormularioCatalogo>
              {seccion === 'silos' && (
                <div className="st-tabla-altura">
                  <h3>Tabla de altura → kg</h3>
                  {errTab ? <p className="mensaje-error">Falta aplicar en Supabase la migración de medida por altura (20271209000100_silos_altura_cierre_lote.sql).</p> : (
                    <FormularioCatalogo key={`tabla-${editando.id}`} accion={guardarTablaAltura.bind(null, editando.id)} boton="Guardar tabla">
                      <label className="campo-ancho">Una fila por línea: altura (m) y kg
                        <textarea name="tabla" rows={8} className="st-textarea" placeholder={'1,00\t40.000\n2,00\t80.000\n4,80\t180.000\n4,90\t184.800'}
                          defaultValue={(tablaSilo.get(editando.id) ?? []).map((r) => `${r.altura_m.toLocaleString('es-BO', { minimumFractionDigits: 2 })}\t${Math.round(r.kg).toLocaleString('es-BO')}`).join('\n')} />
                        <small className="ayuda-campo">Se carga una vez (la da el fabricante del silo o se arma vaciándolo). Puede pegarla desde Excel. Al medir, el sistema interpola entre las dos alturas más cercanas; debajo de la primera fila parte de 0 m = 0 kg. Deje vacío para medir solo en kg.</small>
                      </label>
                    </FormularioCatalogo>
                  )}
                </div>
              )}
            </div>
          ) : editandoEtapa ? (
            <div className="edicion panel-edicion" id="planta-form">
              <h2>Editar etapa · {nombreLinea.get(editandoEtapa.linea_id)} · {editandoEtapa.nombre}</h2>
              <FormularioCatalogo key={editandoEtapa.id} accion={guardarPlanta.bind(null, 'etapas', editandoEtapa.id)} boton="Guardar cambios" cancelar={url()}>
                {camposEtapa(editandoEtapa.linea_id, editandoEtapa)}
              </FormularioCatalogo>
            </div>
          ) : edita && (
            <details className="agregar panel-nuevo" id="planta-form" open={lista.length === 0}>
              <summary>
                <span className="si-cerrado">+ Agregar {t.singular}</span>
                <span className="si-abierto"><strong>Nuevo {t.singular}</strong><span>Los datos se pueden corregir después.</span></span>
              </summary>
              <FormularioCatalogo accion={accion(null)} boton="Agregar">{campos()}</FormularioCatalogo>
            </details>
          )}

          {seccion === 'lineas' ? (
            lineas.map((l) => {
              const suyas = etapas.filter((e) => e.linea_id === l.id);
              return (
                <div key={l.id} className="bloque-linea-planta">
                  <div className="cabecera-seccion">
                    <h2>{l.nombre} {!l.activo && <Estado activo={false} />}
                      {l.producto_id ? <small className="ayuda-campo"> Produce {nombreProducto.get(String(l.producto_id)) ?? '—'}</small> : null}</h2>
                    {enlaceEditar(l)}
                  </div>
                  {l.tolerancia_balance_pct != null && (
                    <p className="ayuda bl-linea-param">
                      Balance: ± {Number(l.tolerancia_turno_pct ?? 2.5).toLocaleString('es-BO')} % turno (informativo) · ± {Number(l.tolerancia_dia_pct ?? 1.5).toLocaleString('es-BO')} % día · ± {Number(l.tolerancia_balance_pct).toLocaleString('es-BO')} % semana, de diferencia no explicada{l.base_seca ? ' en materia seca' : ''}
                      {' · '}{l.observacion_hasta ? `en observación hasta el ${new Date(`${l.observacion_hasta}T12:00:00Z`).toLocaleDateString('es-BO', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' })}` : 'en observación 4 semanas desde el primer turno'}
                    </p>
                  )}
                  {l.tolerancia_balance_pct != null && permisos.apruebaTurnos && (
                    <details className="agregar">
                      <summary>Tolerancias del balance de {l.nombre}</summary>
                      <FormularioCatalogo accion={guardarBalanceLinea.bind(null, l.id)} boton="Guardar balance">
                        <label>Turno (± %) <Req /><input name="tolerancia_turno_pct" inputMode="decimal" required defaultValue={String(l.tolerancia_turno_pct ?? 2.5).replace('.', ',')} />
                          <small className="ayuda-campo">Informativo: el producto en proceso pasa de un turno a otro.</small></label>
                        <label>Día (± %) <Req /><input name="tolerancia_dia_pct" inputMode="decimal" required defaultValue={String(l.tolerancia_dia_pct ?? 1.5).replace('.', ',')} /></label>
                        <label>Semana (± %) <Req /><input name="tolerancia_balance_pct" inputMode="decimal" required defaultValue={String(l.tolerancia_balance_pct).replace('.', ',')} /></label>
                        <label>En observación hasta<input name="observacion_hasta" type="date" defaultValue={l.observacion_hasta ?? ''} />
                          <small className="ayuda-campo">Vacío: 4 semanas desde el primer turno. Mientras dure, el semáforo se muestra sin alertas.</small></label>
                      </FormularioCatalogo>
                    </details>
                  )}
                  <p className="ayuda bl-linea-param">{l.registro_produccion === 'estimado' ? 'Capacidad de la línea' : 'Capacidad de envasado'}: {l.capacidad_kg_h != null
                    ? `${Number(l.capacidad_kg_h).toLocaleString('es-BO')} kg/h (desempeño del OEE)` : 'sin anotar (el turno muestra disponibilidad y calidad, pero no desempeño ni OEE)'}
                    {/* Turnos · E2 (M3): en una línea estimada es la suma de sus extrusoras activas y se actualiza sola. */}
                    {l.registro_produccion === 'estimado' && ' · suma de las extrusoras activas (se cambia en los equipos de la línea)'}</p>
                  {permisos.apruebaTurnos && l.registro_produccion !== 'estimado' && (
                    <details className="agregar">
                      <summary>Capacidad de {l.nombre}</summary>
                      <FormularioCatalogo accion={guardarCapacidadLinea.bind(null, l.id)} boton="Guardar capacidad">
                        <label>Kg por hora <input name="capacidad_kg_h" inputMode="decimal" placeholder="Ej. 1.200"
                          defaultValue={l.capacidad_kg_h != null ? String(l.capacidad_kg_h).replace('.', ',') : ''} />
                          <small className="ayuda-campo">Capacidad de envasado de producto terminado. Desempeño = kg envasados ÷ (capacidad × horas en marcha). Vacío = sin capacidad.</small></label>
                      </FormularioCatalogo>
                    </details>
                  )}
                  {l.registro_produccion != null && (
                    <p className="ayuda bl-linea-param">Producción {l.registro_produccion === 'estimado'
                      ? `estimada por horas de extrusora × su capacidad × factor ${Number(l.factor_capacidad ?? 1).toLocaleString('es-BO', { minimumFractionDigits: 2 })}${l.aditivos_receta_pct != null ? ` · receta: ${Number(l.aditivos_receta_pct).toLocaleString('es-BO')} % de aditivos` : ''}`
                      : 'pesada en cada turno'}</p>
                  )}
                  {l.registro_produccion != null && permisos.apruebaTurnos && (
                    <details className="agregar">
                      <summary>Estimación de la producción de {l.nombre}</summary>
                      <FormularioCatalogo accion={guardarEstimadoLinea.bind(null, l.id)} boton="Guardar estimación">
                        <label>Cómo se registra
                          <select name="registro_produccion" defaultValue={l.registro_produccion}>
                            <option value="pesado">Pesada en cada turno</option>
                            <option value="estimado">Estimada por horas de extrusora</option>
                          </select>
                          <small className="ayuda-campo">Estimada: producción = horas de marcha de cada equipo con capacidad (Equipos) × su capacidad × el factor. Si el equipo tiene horómetro, las horas salen de sus lecturas. La materia prima = (producción − aditivos pesados) ÷ rendimiento teórico.</small></label>
                        <label>Factor de ajuste <input name="factor_capacidad" inputMode="decimal" required defaultValue={String(l.factor_capacidad ?? 1).replace('.', ',')} />
                          <small className="ayuda-campo">1,00 = capacidad de placa. De 0,30 a 1,50. Se corrige con los cierres de lote y el corte quincenal.</small></label>
                        <label>Aditivos de la receta (%) <input name="aditivos_receta_pct" inputMode="decimal" placeholder="Ej. 10"
                          defaultValue={l.aditivos_receta_pct != null ? String(l.aditivos_receta_pct).replace('.', ',') : ''} />
                          <small className="ayuda-campo">Solo referencia: los aditivos se pesan y anotan en cada turno. El cierre avisa si lo pesado se aleja más de 3 puntos.</small></label>
                        {'silo_materia_prima_id' in l && (l.registro_produccion === 'estimado' || l.registro_consumo === 'dia') && (
                          <label>{l.registro_produccion === 'estimado' ? 'Silo de soya de la receta' : 'Silo de soya de la línea'}
                            <select name="silo_materia_prima_id" defaultValue={l.silo_materia_prima_id ?? ''}>
                              <option value="">{l.registro_produccion === 'estimado' ? '— Ninguno (solo HIS-EXT) —' : '— Sin silo por defecto —'}</option>
                              {silos.filter((x) => x.activo !== false && !x.linea_id).map((x) => <option key={x.id} value={x.id}>{String(x.codigo)}{x.nombre ? ` · ${x.nombre}` : ''}</option>)}
                            </select>
                            <small className="ayuda-campo">{l.registro_produccion === 'estimado'
                              ? 'Al cerrar cada turno, la materia prima por receta baja primero del HIS-EXT y el resto de este silo.'
                              : 'El cierre del día propone este silo para la salida de soya; si eligen otro, avisa.'}</small></label>
                        )}
                        {/* Los aditivos se pesan en cada turno: el «almacén de aditivos por receta» (E3) ya no se usa. */}
                      </FormularioCatalogo>
                    </details>
                  )}
                  {/* Auditoría de producción · Fase 2: rendimiento de la línea, editable aquí (98 % en Soya para leche). */}
                  <p className="ayuda bl-linea-param">Rendimiento de la línea: {l.rendimiento_plan_pct != null
                    ? `${Number(l.rendimiento_plan_pct).toLocaleString('es-BO')} % (lo usa el plan${l.registro_consumo === 'dia' ? '; el cierre del día avisa si lo envasado ÷ la soya que salió queda por debajo' : ''})`
                    : 'sin anotar'}</p>
                  {permisos.apruebaTurnos && (
                    <details className="agregar">
                      <summary>Rendimiento de {l.nombre}</summary>
                      <FormularioCatalogo accion={guardarRendimientoLinea.bind(null, l.id)} boton="Guardar rendimiento">
                        <label>Rendimiento (%) <input name="rendimiento_pct" inputMode="decimal" placeholder="Ej. 98"
                          defaultValue={l.rendimiento_plan_pct != null ? String(l.rendimiento_plan_pct).replace('.', ',') : ''} />
                          <small className="ayuda-campo">De 1 a 100. Kg de producto por cada 100 kg de soya. {l.registro_consumo === 'dia'
                            ? 'El cierre del día compara lo envasado ÷ la soya que salió (envasado + mermas anotadas) con esta cifra y avisa si queda por debajo.'
                            : 'Lo usa el plan de producción.'} Vacío = sin rendimiento.</small></label>
                      </FormularioCatalogo>
                    </details>
                  )}
                  {l.producto_id && !errTeo ? (
                    <p className="ayuda bl-linea-param">Rendimiento teórico de {nombreProducto.get(String(l.producto_id)) ?? 'su producto'}: {teorico.has(String(l.producto_id))
                      ? `${teorico.get(String(l.producto_id))!.toLocaleString('es-BO')} kg por tonelada de soya` : 'sin anotar (el balance no muestra «% del teórico»)'}</p>
                  ) : null}
                  {l.producto_id && !errTeo && permisos.veBalance ? (
                    <details className="agregar">
                      <summary>Rendimiento teórico de {nombreProducto.get(String(l.producto_id)) ?? 'su producto'}</summary>
                      <FormularioCatalogo accion={guardarTeorico.bind(null, String(l.producto_id))} boton="Guardar teórico">
                        <label>Kg de producto por tonelada de soya <Req /><input name="kg_t" inputMode="decimal" required placeholder="Ej. 950"
                          defaultValue={teorico.has(String(l.producto_id)) ? String(teorico.get(String(l.producto_id))).replace('.', ',') : ''} />
                          <small className="ayuda-campo">De 100 a 1.500. El balance compara lo envasado por tonelada con esta cifra («% del teórico»). Vale para todas las líneas que hacen este producto.</small></label>
                      </FormularioCatalogo>
                    </details>
                  ) : null}
                  <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
                    <thead><tr><th>Etapa</th><th>Cómo se mide</th><th>Estado</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
                    <tbody>{suyas.map((e) => (
                      <tr key={e.id} className={[e.activo ? '' : 'inactivo', e.id === editandoEtapa?.id ? 'fila-activa' : ''].join(' ').trim() || undefined}>
                        <td><strong>{e.orden}. {e.nombre}</strong></td>
                        <td data-etiqueta="Cómo se mide">{MEDICION[e.medicion] ?? e.medicion}{e.humedad_entrada ? <small>Humedad de entrada del balance</small> : null}{e.humedad_salida ? <small>Humedad de salida del balance</small> : null}</td>
                        <td data-etiqueta="Estado"><Estado activo={e.activo} /></td>
                        {edita && <td className="acciones-tarifa">{enlaceEditar(e)}</td>}
                      </tr>
                    ))}</tbody>
                  </table></div>
                  {edita && (
                    <details className="agregar">
                      <summary>+ Agregar etapa a {l.nombre}</summary>
                      <FormularioCatalogo accion={guardarPlanta.bind(null, 'etapas', null)} boton="Agregar etapa">{camposEtapa(l.id)}</FormularioCatalogo>
                    </details>
                  )}
                </div>
              );
            })
          ) : seccion === 'turnos' && lista.length > 0 ? (
            <TablaTurnos turnos={turnos as unknown as (PlantillaTurno & { activo: boolean })[]} lineas={lineas} editandoId={editando?.id}
              encabezado={encabezado.turnos} celdas={celdas} enlaceEditar={enlaceEditar} edita={edita} />
          ) : lista.length === 0 ? (
            <p className="vacio-catalogo">Todavía no hay registros. {edita ? 'Use «Agregar» para cargar el primero.' : ''}</p>
          ) : (
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
              <thead><tr>{encabezado[seccion].map((h) => <th key={h}>{h}</th>)}{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
              <tbody>{lista.map((x) => (
                <tr key={x.id} className={[x.activo ? '' : 'inactivo', x.id === editando?.id ? 'fila-activa' : ''].join(' ').trim() || undefined}>
                  {celdas(x).map((c, i) => (i === 0 ? <td key={i}>{c}</td> : <td key={i} data-etiqueta={encabezado[seccion][i]}>{c}</td>))}
                  <td data-etiqueta="Estado"><Estado activo={x.activo} /></td>
                  {edita && <td className="acciones-tarifa">{enlaceEditar(x)}</td>}
                </tr>
              ))}</tbody>
            </table></div>
          )}
          {seccion === 'equipos' && sinPotencia > 0 && (
            <p className="aviso-faltan">{sinPotencia === 1 ? '1 equipo activo no tiene' : `${sinPotencia} equipos activos no tienen`} potencia: su energía cuenta 0 kWh hasta que la anoten (Editar).</p>
          )}
          {seccion === 'equipos' && factorCarga != null && edita && (
            <div className="pl-factor-carga">
              <h2>Factor de carga de la energía · {factorCarga.toLocaleString('es-BO', { minimumFractionDigits: 2 })}</h2>
              <p className="ayuda">Los motores no trabajan siempre a plena potencia. Compare un mes con la factura de luz y ajuste el factor: kWh de la factura ÷ kWh calculados a plena carga.</p>
              <div className="pl-factor-forms">
                <FormularioCatalogo accion={calcularFactorCarga} boton="Calcular">
                  <label>Mes de la factura <input type="month" name="mes" required defaultValue={mesAnterior} /></label>
                  <label>kWh de la factura <input name="kwh_factura" inputMode="decimal" required placeholder="Ej. 85.000" /></label>
                </FormularioCatalogo>
                <FormularioCatalogo accion={guardarFactorCarga} boton="Guardar factor">
                  <label>Factor de carga <input name="factor_carga" inputMode="decimal" required defaultValue={String(factorCarga).replace('.', ',')} />
                    <small className="ayuda-campo">1,00 = plena potencia. De 0,10 a 2,00.</small></label>
                </FormularioCatalogo>
              </div>
            </div>
          )}
        </section>
      )}
    </>
  );
}

/**
 * Turnos por línea: una tabla por línea (Turno, Horario, Duración, Estado) con el total de horas debajo,
 * y al final los turnos generales. Una línea sin turnos propios dice que usa los generales.
 */
function TablaTurnos({ turnos, lineas, editandoId, encabezado, celdas, enlaceEditar, edita }: {
  turnos: (PlantillaTurno & { activo: boolean })[]; lineas: Fila[]; editandoId?: string; encabezado: string[];
  celdas: (x: Fila) => React.ReactNode[]; enlaceEditar: (x: Fila) => React.ReactNode; edita: boolean;
}) {
  const generales = turnos.filter((t) => !t.linea_id);
  const grupos = [
    ...lineas.filter((l) => l.activo || turnos.some((t) => t.linea_id === l.id))
      .map((l) => ({ clave: l.id, titulo: l.nombre, inactiva: !l.activo, filas: turnos.filter((t) => t.linea_id === l.id) })),
    ...(generales.length ? [{ clave: 'generales', titulo: 'Todas las líneas (generales)', inactiva: false, filas: generales }] : []),
  ];
  return (<>
    {grupos.map((g) => (
      <div key={g.clave} className="bloque-linea-planta">
        <div className="cabecera-seccion"><h2>{g.titulo} {g.inactiva && <Estado activo={false} />}</h2></div>
        {g.filas.length === 0 ? (
          <p className="ayuda">{tieneTurnosPropios(turnos, g.clave) ? '' : generales.some((t) => t.activo)
            ? 'Usa los turnos generales.' : 'Sin turnos: agregue los de esta línea.'}</p>
        ) : (<>
          <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
            <thead><tr>{encabezado.map((h) => <th key={h}>{h}</th>)}{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
            <tbody>{g.filas.map((x) => (
              <tr key={x.id} className={[x.activo ? '' : 'inactivo', x.id === editandoId ? 'fila-activa' : ''].join(' ').trim() || undefined}>
                {celdas(x as unknown as Fila).map((c, i) => (i === 0 ? <td key={i}>{c}</td> : <td key={i} data-etiqueta={encabezado[i]}>{c}</td>))}
                <td data-etiqueta="Estado"><Estado activo={x.activo} /></td>
                {edita && <td className="acciones-tarifa">{enlaceEditar(x as unknown as Fila)}</td>}
              </tr>
            ))}</tbody>
          </table></div>
          <p className="ayuda">{resumenHoras(g.filas)}{g.clave === 'generales' ? ' · los usan las líneas sin turnos propios' : ''}</p>
        </>)}
      </div>
    ))}
  </>);
}
