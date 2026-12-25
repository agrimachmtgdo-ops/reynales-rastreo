import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { totalJornadas, type Jornada } from '@/lib/balanceMasa';
import type { LineaCierre } from '@/lib/cierreDia';
import { clasificarMotivo } from '@/app/planta/acciones';

export const dynamic = 'force-dynamic';

const esFecha = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
const kg = (n: number | null | undefined) => (n == null ? '—' : Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 }));
const p = (n: number | null | undefined) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO')} %`);
const dma = (f: string) => f.split('-').reverse().join('/');
const SITUACION: Record<Jornada['situacion'], { texto: string; clase: string }> = {
  aprobado: { texto: 'Aprobado', clase: 'verde' }, por_aprobar: { texto: 'Por aprobar', clase: 'oro' }, sin_cierre: { texto: 'Falta el cierre', clase: 'rojo' },
};

/** Balance de masa por jornada de una línea que cierra por día: en qué se convirtió la soya y qué falta registrar o aprobar. */
export default async function PaginaJornadas({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const hasta = esFecha(sp.hasta) && sp.hasta <= hoy ? sp.hasta : hoy;
  const hace14 = new Date(Date.parse(`${hasta}T12:00:00Z`) - 14 * 86_400_000).toISOString().slice(0, 10);
  const desde = esFecha(sp.desde) && sp.desde <= hasta ? sp.desde : hace14;
  const supabase = await crearClienteServidor();
  const [{ data: lineasData }, { data: permisos }] = await Promise.all([supabase.from('lineas_planta').select('*').eq('activo', true).order('orden'), consultarPermisos(supabase)]);
  const lineas = ((lineasData ?? []) as (LineaCierre & { rendimiento_plan_pct?: number | string | null })[]).filter((l) => l.registro_consumo === 'dia');
  const linea = lineas.find((l) => l.id === sp.linea) ?? lineas[0];
  const [{ data, error }, { data: motivosData }] = linea
    ? await Promise.all([
      supabase.rpc('balance_masa', { p_linea: linea.id, p_desde: desde, p_hasta: hasta }),
      supabase.from('motivos_planta').select('id, nombre, lineas, silo:silos(codigo)').eq('tipo', 'merma').eq('activo', true).is('clasificacion', null).order('nombre'),
    ])
    : [{ data: null, error: null }, { data: null }];
  const jornadas = (data ?? []) as Jornada[];
  const t = totalJornadas(jornadas);
  const pendientes = ((motivosData ?? []) as unknown as { id: string; nombre: string; lineas: string[] | null; silo: { codigo: string } | null }[]).filter((m) => !m.lineas || m.lineas.includes(linea!.id));
  const decide = permisos.esAdmin || permisos.perfiles.includes('gerencia') || permisos.cargoErp === 'gerente_general';
  const plan = linea?.rendimiento_plan_pct == null ? null : Number(linea.rendimiento_plan_pct);
  const migas = <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/turnos">Turnos</Link> › <span>Balance por jornada</span></p>;

  return (
    <>
      <AvisoLectura />
      <section className="rp-pagina cd-pagina">
        <div className="rp-cabecera rp-cabecera-fila">
          <div>{migas}<h1>Balance por jornada</h1><p className="rp-bajada">{linea ? `${linea.nombre}: en qué se convirtió la soya cada día, en kilos.` : 'Ninguna línea cierra por día.'}</p></div>
          {linea && (
            <form className="cd-elegir no-imprimir" method="get">
              {lineas.length > 1 ? <label>Línea<select name="linea" defaultValue={linea.id}>{lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select></label> : <input type="hidden" name="linea" value={linea.id} />}
              <label>Desde<input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
              <label>Hasta<input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
              <button className="boton secundario boton-chico">Ver</button>
            </form>
          )}
        </div>
        {error && <p className="mensaje-error">{error.message}</p>}
        {t.sinCierre > 0 && <p className="mensaje-aviso">{t.sinCierre === 1 ? 'Una jornada tiene' : `${t.sinCierre} jornadas tienen`} producto envasado ({kg(t.productoSinCierre)} kg) y no {t.sinCierre === 1 ? 'tiene' : 'tienen'} cierre: la soya usada sigue contada en el silo.</p>}
        {linea && !error && jornadas.length === 0 && <p className="vacio-catalogo">No hay jornadas en esas fechas.</p>}
        {jornadas.length > 0 && (
          <section className="cd-tarjeta">
            <div className="tabla-desplazable">
              <table className="cd-tabla">
                <thead><tr><th>Día</th><th className="num">Producto</th><th className="num">Soya usada</th><th className="num">A extrusión</th><th className="num">Descarte</th><th className="num">Merma real</th><th className="num">Diferencia</th><th className="num">Comercial</th><th className="num">Producto +<br />extrusión</th><th>Cierre</th></tr></thead>
                <tbody>{jornadas.map((j) => (
                  <tr key={j.fecha}>
                    <td><Link href={`/produccion/turnos/cierre?linea=${linea!.id}&fecha=${j.fecha}`}>{dma(j.fecha)}</Link></td>
                    <td className="num">{kg(j.producto_kg)}</td>
                    <td className="num">{kg(j.consumo_kg)}{j.consumo_metodo && <small>{j.consumo_metodo === 'medido' ? 'medida' : 'calculada'}</small>}</td>
                    <td className="num">{kg(j.subproducto_kg)}{j.extrusion_pct != null && <small>{p(j.extrusion_pct)}</small>}</td>
                    <td className="num">{kg(j.descarte_kg)}{Number(j.por_clasificar_kg) > 0 ? <small>+ {kg(j.por_clasificar_kg)} por clasificar</small> : j.descarte_pct != null && <small>{p(j.descarte_pct)}</small>}</td>
                    <td className="num">{kg(j.merma_real_kg)}</td>
                    <td className="num">{j.diferencia_kg == null ? <span title="La soya no se midió">Sin medir</span> : kg(j.diferencia_kg)}</td>
                    <td className="num">{p(j.comercial_pct)}</td>
                    <td className="num">{p(j.aprovechamiento_pct)}</td>
                    <td><span className={`rp-pildora ${SITUACION[j.situacion].clase}`}>{SITUACION[j.situacion].texto}</span>{j.borrador?.length ? <small>Borrador: {j.borrador.map((b) => `${b.motivo} ${Number(b.cantidad).toLocaleString('es-BO')} ${b.unidad === 'big_bag' ? 'big bags' : 'bolsas'}`).join(', ')}</small> : null}</td>
                  </tr>
                ))}</tbody>
                {t.jornadas > 0 && <tfoot><tr><td>{t.jornadas} con cierre</td><td className="num">{kg(t.producto)}</td><td className="num">{kg(t.consumo)}</td><td className="num">{kg(t.subproducto)}</td><td className="num">{kg(t.descarte)}</td><td className="num">{kg(t.merma)}</td><td /><td className="num">{p(t.comercial)}</td><td className="num">{p(t.aprovechamiento)}</td><td /></tr></tfoot>}
              </table>
            </div>
            <p className="cd-nota">Comercial: producto ÷ soya procesada. Producto + extrusión no incluye los descartes que se venden.{plan != null ? ` La referencia de ${plan.toLocaleString('es-BO')} % de la línea corresponde a producto + extrusión y está por validar.` : ''} Cuando la soya es calculada, el balance cuadra siempre: no prueba que no haya faltantes.</p>
          </section>
        )}
        {pendientes.length > 0 && (
          <section className="cd-tarjeta no-imprimir">
            <h2>Por clasificar</h2>
            <p className="cd-nota">Gerencia decide si se venden como descarte o son merma real. Rige desde el siguiente cierre; los anteriores no cambian.</p>
            {pendientes.map((m) => (
              <details key={m.id} className="cd-clasificar">
                <summary>{m.nombre} <small>{m.silo ? `hoy va a ${m.silo.codigo}` : 'sin silo'}</small></summary>
                {decide ? (
                  <FormularioAccion accion={clasificarMotivo.bind(null, m.id)} boton="Guardar clasificación" cancelar>
                    <label>Clasificación<select name="clasificacion" required defaultValue=""><option value="">Elija…</option>{m.silo && <option value="descarte_comercializable">Descarte comercializable (se vende)</option>}<option value="merma_real">Merma real (deja de entrar al silo)</option></select></label>
                    <label>Por qué<textarea name="nota" required minLength={5} maxLength={300} rows={2} /></label>
                  </FormularioAccion>
                ) : <p className="cd-nota">La decide Gerencia o el administrador.</p>}
              </details>
            ))}
          </section>
        )}
      </section>
    </>
  );
}
