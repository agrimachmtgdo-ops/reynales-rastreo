import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { presentacionTexto, type Presentacion } from '@/lib/turnos';
import { navesSugeridas } from '@/lib/naves';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import EnvasadosAbiertos from './EnvasadosAbiertos';
import { leerUltimosSacos } from '@/lib/ultimoSacoServidor';
import FormularioEnvasado, { type EnvasadoAbierto, type LoteAbierto, type ProductoHarina, type SiloHarina } from './FormularioEnvasado';
import { anularEnvasadoSilo } from './acciones';
import './envasado.css';

interface Envasado {
  id: string; silo_id: string; producto_id: string; presentacion: Presentacion; unidades: number; kg: number; iniciado_en: string | null; envasado_en: string;
  destino: string | null; nave?: string | null; anulado_en: string | null; motivo_anulacion?: string | null;
  detalle: { partes?: { codigo: string; kg: number }[]; ajuste_kg?: number } | null;
}

const NINGUNO = ['00000000-0000-0000-0000-000000000000'];
const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');
const cuando = (iso: string) => new Date(iso).toLocaleString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: 'America/La_Paz' });

/**
 * Obs. 44 · Pantalla «Envasado» (Producción › Envasado; en la tableta de planta, /planta/envasar-silo).
 * La harina se envasa días después, sin turno abierto: sale primero el lote más antiguo del silo
 * y cada saco lleva la fecha de producción de su lote. El tope lo pone la base (obs. 48).
 * Conteo a ciegas: los saldos no se mandan al navegador. Gerencia los consulta aparte, en Silos › Existencias de harina.
 * Si no se pueden leer los lotes, se dice: un error no es un silo vacío.
 */
export default async function PantallaEnvasado({ silo: siloParam, linea, abierto: abiertoParam, ruta = '/produccion/envasado', volver }: { silo?: string; linea?: string; abierto?: string; ruta?: string; volver: { href: string; texto: string } }) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const { data: lin, error } = await supabase.from('lineas_planta').select('id, nombre, producto_id').eq('registro_produccion', 'estimado').eq('activo', true).order('orden');
  const lineas = (lin ?? []) as { id: string; nombre: string; producto_id: string | null }[];
  const ids = lineas.map((l) => l.id);
  const [{ data: sil }, { data: prods }, { data: jefes }, { data: env, error: errEnv }, { data: pt }, { data: recientes }, { data: pts }, { data: abi, error: errAbi }, ultimos] = await Promise.all([
    supabase.from('silos').select('id, codigo, nombre, linea_id').in('linea_id', ids.length ? ids : NINGUNO).eq('activo', true).order('codigo'),
    supabase.from('productos').select('id, nombre, producto_base_id, tipo_material').eq('activo', true),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('envasados_silo').select('id, silo_id, producto_id, presentacion, unidades, kg, iniciado_en, envasado_en, destino, nave, anulado_en, motivo_anulacion, detalle')
      .order('envasado_en', { ascending: false }).limit(20),
    supabase.rpc('control_activo', { p_clave: 'envasado_codigo_pt' }),
    supabase.from('lotes_producidos').select('nave').not('nave', 'is', null).order('creado_en', { ascending: false }).limit(60),
    supabase.from('lotes_producidos').select('codigo').like('codigo', 'PT-%').limit(1000),
    supabase.from('envasados_abiertos').select('id, silo_id, producto_id, presentacion, iniciado_en, terminado_en, unidades, usuario:usuarios!creado_por(nombre)')
      .is('envasado_id', null).is('descartado_en', null).order('iniciado_en').limit(20),
    leerUltimosSacos(supabase),
  ]);
  const silosBase = (sil ?? []) as { id: string; codigo: string; nombre: string | null; linea_id: string }[];
  const [{ data: lot, error: errLotes }, { data: porRevisar }] = await Promise.all([
    supabase.from('lotes_producidos').select('codigo, fecha_produccion, silo_id, creado_en')
      .in('silo_id', silosBase.length ? silosBase.map((s) => s.id) : NINGUNO)
      .eq('clase', 'terminado').eq('presentacion', 'granel').gt('saldo_kg', 0).order('creado_en').order('codigo'),
    // Aparte, para que la lista se vea igual si la base todavía no tiene la columna.
    permisos.apruebaAjustesLote
      ? supabase.from('envasados_silo').select('id, aviso').not('aviso', 'is', null).order('envasado_en', { ascending: false }).limit(20)
      : Promise.resolve({ data: null }),
  ]);
  const avisos = new Map(((porRevisar ?? []) as { id: string; aviso: string }[]).map((x) => [x.id, x.aviso]));
  const lotes = (lot ?? []) as (LoteAbierto & { silo_id: string })[];
  const silos: SiloHarina[] = silosBase.map((s) => ({
    ...s, linea: lineas.find((l) => l.id === s.linea_id)?.nombre ?? '',
    lotes: lotes.filter((l) => l.silo_id === s.id).map((l) => ({ codigo: l.codigo, fecha_produccion: l.fecha_produccion })),
  }));
  // Productos que salen de cada línea: sus variantes terminadas o, si no tiene, el producto mismo (como en la base).
  const todos = (prods ?? []) as { id: string; nombre: string; producto_base_id: string | null; tipo_material: string }[];
  const productos: ProductoHarina[] = lineas.flatMap((l) => {
    const variantes = todos.filter((p) => p.tipo_material === 'terminado' && p.producto_base_id === l.producto_id);
    const lista = variantes.length ? variantes : todos.filter((p) => p.id === l.producto_id);
    return lista.map((p) => ({ id: p.id, nombre: p.nombre, linea_id: l.id }));
  });
  const nombreProducto = new Map(todos.map((p) => [p.id, p.nombre]));
  const codigoSilo = new Map(silosBase.map((s) => [s.id, s.codigo]));
  const siloInicial = siloParam && silos.some((s) => s.id === siloParam) ? siloParam
    : linea ? silos.filter((s) => s.linea_id === linea && s.lotes.length).map((s) => s.id)[0] : undefined;
  const envasados = (env ?? []) as Envasado[];
  const abiertos: EnvasadoAbierto[] = ((abi ?? []) as unknown as (Omit<EnvasadoAbierto, 'quien'> & { usuario: { nombre: string } | null })[]).map(({ usuario, ...e }) => ({ ...e, quien: usuario?.nombre ?? null }));
  const abierto = abiertos.find((e) => e.id === abiertoParam && e.terminado_en) ?? null;
  const titulo = lineas.length === 1 ? `Envasar ${lineas[0]!.nombre.toLowerCase()}` : 'Envasado desde silo';

  return (
    <section className="ev-pagina">
      <header className="ev-cabecera">
        <div>
          <Link href={volver.href} className="ev-volver">‹ {volver.texto}</Link>
          <h1>{titulo}</h1>
          <p className="ev-bajada">Para harina guardada en silo: se envasa cuando se necesita, sin turno abierto. Se envasa de un silo a la vez; cada saco lleva la fecha de producción de su lote.</p>
        </div>
        {envasados.length > 0 && <a href="#ev-recientes" className="boton secundario ev-boton-chico">Últimos envasados</a>}
      </header>
      {error ? <div role="alert" className="mensaje-error">{detalleError(error)}</div>
        : errEnv && /nave/.test(errEnv.message) ? <div role="alert" className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</div>
          : errEnv ? <div role="alert" className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</div>
            : <>{errAbi && <div role="alert" className="mensaje-error">No se pudo leer si hay un envasado empezado: vuelva a cargar la página antes de envasar.</div>}
              <EnvasadosAbiertos lista={abiertos} codigos={codigoSilo} elegido={abierto?.id} ruta={ruta} />
              <FormularioEnvasado key={abiertoParam ?? 'nuevo'} conUltimo={ultimos !== null} abierto={abierto} enCurso={abiertos.find((e) => !e.terminado_en) ?? null} silos={silos} lecturaFallida={!!errLotes} productos={productos} jefes={(jefes ?? []) as { id: string; nombre: string }[]} siloInicial={siloInicial}
                naves={navesSugeridas(((recientes ?? []) as { nave: string | null }[]).map((r) => r.nave), 8)}
                codigoPtActivo={pt === true} codigosPt={((pts ?? []) as { codigo: string }[]).map((x) => x.codigo)} /></>}

      {envasados.length > 0 && (
        <section id="ev-recientes" className="ev-tarjeta ev-recientes" aria-labelledby="ev-rec-t">
          <h2 id="ev-rec-t" className="ev-sobretitulo">Últimos envasados desde silo</h2>
          <ul>
            {envasados.map((e) => (
              <li key={e.id} className={e.anulado_en ? 'anulado' : undefined}>
                <time dateTime={e.envasado_en}>{e.iniciado_en ? `${cuando(e.iniciado_en)} a ${cuando(e.envasado_en).slice(-5)}` : cuando(e.envasado_en)}</time>
                <div>
                  <strong>{codigoSilo.get(e.silo_id) ?? 'Silo'} → {e.unidades.toLocaleString('es-BO')} × {presentacionTexto(e.presentacion)} · {n0(Number(e.kg))} kg</strong>
                  <span>{nombreProducto.get(e.producto_id) ?? ''}{e.detalle?.partes?.length ? ` · ${e.detalle.partes.map((x) => x.codigo).join(', ')}` : ''}
                    {e.detalle?.ajuste_kg ? ` · ajuste ${n0(e.detalle.ajuste_kg)} kg` : ''}{e.nave ? ` · ${e.nave}` : ''}{e.destino ? ` · ${e.destino}` : ''}</span>
                  {!e.anulado_en && avisos.has(e.id) && <span className="ev-revisar">Por revisar: {avisos.get(e.id)}</span>}
                  {e.anulado_en && <span className="ev-anulado">Anulado: {e.motivo_anulacion}</span>}
                </div>
                {permisos.apruebaTurnos && !e.anulado_en && (
                  <details className="ev-anular">
                    <summary>Anular</summary>
                    <FormularioAccion accion={anularEnvasadoSilo.bind(null, e.id)} boton="Anular envasado" claseBoton="boton secundario boton-chico" cancelar>
                      <label>Por qué se anula <Req /><input name="motivo" required maxLength={300} placeholder="Ej. Se contó dos veces" autoComplete="off" /></label>
                    </FormularioAccion>
                  </details>
                )}
              </li>
            ))}
          </ul>
        </section>
      )}
    </section>
  );
}
