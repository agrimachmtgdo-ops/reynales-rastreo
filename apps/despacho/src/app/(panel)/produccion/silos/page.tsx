import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import AvisoSiloSobreCapacidad from '@/componentes/AvisoSiloSobreCapacidad';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { apruebaConteo, casoVinculado, kgConSigno, pctConSigno, repartoAjuste, textoSemanaConteo, type CasoInventario, type ConteoSemana } from '@/lib/conteoSilos';
import ConciliacionesConteo from '@/componentes/ConciliacionesConteo';
import { leerConciliaciones } from '@/lib/conciliacionesConteo';
import { aprobarAjuste, pedirRecontar } from './acciones';
import TablaConteo, { type EstimadoSilo } from './TablaConteo';
import type { EstimadoReal } from '@/lib/estimado';
import './conteo.css';

export const dynamic = 'force-dynamic';

const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'UTC' });
const fechaHora = (f: string) => new Date(f).toLocaleString('es-BO', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: 'America/La_Paz' });

/**
 * Producción → Conteo de silos (obs. 45, 46 y 47; diseño Subframe «Conteo de silos»): conteo físico semanal de cada silo
 * frente al saldo de sus lotes, en una tabla compacta agrupada con el semáforo al escribir y la firma a la derecha.
 * Fuera de ±0,5 % (±5 % en los silos de harina) producción aprueba el ajuste con motivo (en harina, gerencia); se reparte del lote más nuevo al más antiguo.
 * El envasado ya no sale de aquí: Producción › Envasado o el menú ⋮ de la fila del silo.
 */
export default async function PaginaConteoSilos({ searchParams }: { searchParams: Promise<{ caso?: string | string[] }> }) {
  const { caso } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { data: jef }, { data: cas }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('conteo_silos', {}),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.rpc('alm_casos_silo_ver', {}),
  ]);
  const casos = (cas ?? []) as CasoInventario[];
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  const cabecera = (c?: ConteoSemana) => {
    const pct = c && c.total ? Math.round((c.contados / c.total) * 100) : 0;
    return (
      <header className="cn-cabecera">
        <p className="cn-migas"><Link href="/produccion">Producción</Link> › <span>Conteo de silos</span>{c ? <> · {textoSemanaConteo(c.semana)}</> : null}</p>
        <div className="cn-titulo">
          <h1>Conteo de silos</h1>
          {c && <span className={`cn-etiqueta ${c.contados >= c.total ? 'verde' : 'oro'}`}>{c.contados} de {c.total} contados</span>}
        </div>
        {c && <div className="cn-progreso" role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={pct} aria-label="Silos contados"><span style={{ width: `${pct}%` }} /></div>}
        <p className="cn-bajada">Cada lunes, en el primer turno, se mide cada silo y se compara con el saldo de sus lotes. Dentro de ±{c ? Number(c.tolerancia_pct).toLocaleString('es-BO') : '0,5'} % (±5 % en los silos de harina) queda al día; fuera, producción aprueba el ajuste con un motivo (en los de harina, gerencia). Los silos con tabla de altura se miden en metros y la medida se puede solo anotar: la diferencia real se corrige en el cierre de lote.</p>
      </header>
    );
  };
  if (error) {
    const falta = error.code === 'PGRST202' || error.code === '42883';
    return <><AvisoLectura /><AvisoSaldoProvisional /><section className="cn-pagina">{cabecera()}<div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : 'No se pudo leer el conteo de silos. Vuelva a intentar en un momento.'}</div></section></>;
  }
  const c = data as ConteoSemana;
  // Obs. 46 · silos de producto (harina integral): estimado al llenar y envasado real, en su propia fila.
  const { data: sp } = await supabase.from('silos').select('id').not('linea_id', 'is', null).eq('activo', true);
  const deProducto = ((sp ?? []) as { id: string }[]).map((x) => x.id);
  // Conteo a ciegas: el estimado y el envasado acumulados permiten deducir el saldo; no se piden hasta contar.
  const aCiegas = new Set(c.silos.filter((x) => x.a_ciegas).map((x) => x.id));
  const estimados: Record<string, EstimadoSilo> = Object.fromEntries(await Promise.all(deProducto.filter((id) => !aCiegas.has(id)).map(async (id) => {
    const ult = c.silos.find((y) => y.id === id)?.ultimo_cierre ?? null;
    const [{ data: ahora }, cierre] = await Promise.all([
      supabase.rpc('estimado_real_silo', { p_silo: id }),
      ult ? supabase.rpc('estimado_real_silo', { p_silo: id, p_cierre: ult.id }) : Promise.resolve({ data: null }),
    ]);
    return [id, { ahora: ahora as EstimadoReal | null, cierre: cierre.data as EstimadoReal | null, fechaCierre: ult?.hasta ?? null }] as const;
  })));
  // A ciegas no se muestran cifras de libros hasta contar; las conciliaciones siguen en Confiabilidad.
  const tardios = permisos.veBalance && aCiegas.size === 0 ? await leerConciliaciones(supabase) : null;
  const porAprobar = c.silos.filter((s) => s.conteo?.estado === 'por_aprobar');

  return (
    <>
    <AvisoLectura /><AvisoSaldoProvisional />{aCiegas.size === 0 && <AvisoSiloSobreCapacidad />}
    <section className="cn-pagina">
      {cabecera(c)}
      {porAprobar.length > 0 && (
        <div className="cn-ajustes">
          {porAprobar.map((s) => {
            const co = s.conteo!;
            const caso = casoVinculado(casos, co.id);
            const reparto = repartoAjuste(s.lotes, Number(co.diferencia_kg));
            return (
              <section key={s.id} id={`ajuste-${s.id}`} className="cn-tarjeta cn-ajuste" aria-label={`Ajuste por aprobar de ${s.codigo}`}>
                <h2 className="cn-sobretitulo">Ajuste por aprobar · {s.codigo}</h2>
                <p className="cn-ajuste-cifra"><strong>{kgConSigno(co.diferencia_kg)}</strong> <span>({pctConSigno(co.diferencia_pct)})</span></p>
                <p className="cn-ayuda">Contó {co.jefe ?? co.contado_por ?? '—'}{co.medido_en ? ` · medido el ${fechaHora(co.medido_en)}` : ''}{co.nota ? ` · ${co.nota}` : ''}. Se reparte del lote más nuevo al más antiguo{reparto.length ? `: ${reparto.map((r) => `${r.codigo} ${kgConSigno(r.kg)}`).join(' · ')}` : ''}.</p>
                {caso && <p className="cn-ayuda"><strong>Atiende la diferencia de {caso.jornada}</strong> (Inventario físico).</p>}
                {!reparto.length && <p className="cn-ayuda oro">El silo no tiene lotes con saldo: {Number(co.diferencia_kg) > 0 ? 'registre la entrada como recepción o pida recontar.' : 'pida recontar.'}</p>}
                {co.turno_pendiente && <p className="cn-ayuda oro">{co.turno_pendiente.abierto ? `Se aprueba cuando se cierre: ${co.turno_pendiente.texto}.` : `Antes de aprobar: ${co.turno_pendiente.texto}.`}</p>}
                {apruebaConteo(s, permisos) || (s.es_harina && permisos.apruebaTurnos) ? (
                  <div className="cn-ajuste-acciones">
                    {apruebaConteo(s, permisos) && !co.turno_pendiente?.abierto && <FormularioAccion accion={aprobarAjuste.bind(null, co.id)} boton="Aprobar ajuste" claseBoton="boton boton-chico" clase="cn-en-linea"
                      confirmar={`¿Aprobar el ajuste de ${kgConSigno(co.diferencia_kg)} en ${s.codigo}? Cambia el saldo de los lotes.`}>
                      <label><span className="solo-lector">Motivo</span><input name="motivo" required minLength={3} maxLength={300} placeholder="Motivo (ej. humedad perdida en el secado)" /></label>
                    </FormularioAccion>}
                    <details className="cn-recontar">
                      <summary>Pedir recontar</summary>
                      <FormularioAccion accion={pedirRecontar.bind(null, co.id)} boton="Pedir recontar" claseBoton="boton secundario boton-chico">
                        <label>Nota para la planta <small>(opcional)</small><input name="nota_recontar" maxLength={300} /></label>
                      </FormularioAccion>
                    </details>
                  </div>
                ) : null}
                {!apruebaConteo(s, permisos) && <p className="cn-ayuda">{s.es_harina ? 'Gerencia o el administrador aprueban el ajuste de la harina.' : 'Producción o el administrador aprueban el ajuste.'}</p>}
              </section>
            );
          })}
        </div>
      )}

      {tardios && <ConciliacionesConteo {...tardios} />}

      <TablaConteo casos={casos} casoPedido={typeof caso === 'string' ? caso : null} silos={c.silos} deProducto={deProducto} estimados={estimados} tolerancia={Number(c.tolerancia_pct)}
        jefes={(jef ?? []) as { id: string; nombre: string }[]} operaPlanta={permisos.operaPlanta} apruebaTurnos={permisos.apruebaTurnos} esAdmin={permisos.esAdmin} />

      <section className="cn-tarjeta cn-balance" aria-labelledby="cn-bal">
        <h2 id="cn-bal" className="cn-sobretitulo">En el balance de la semana</h2>
        <dl>
          <div><dt>Ajuste de inventario</dt><dd className={Number(c.ajuste_kg) < 0 ? 'rojo' : undefined}>{kgConSigno(c.ajuste_kg)}</dd></div>
          {Number(c.cierres ?? 0) > 0 && <div><dt>de ellos, por cierre de lote ({c.cierres})</dt><dd className={Number(c.cierre_kg) < 0 ? 'rojo' : undefined}>{kgConSigno(c.cierre_kg)}</dd></div>}
          <div><dt>Ajustes por aprobar</dt><dd className={c.por_aprobar ? 'oro' : undefined}>{c.por_aprobar}</dd></div>
        </dl>
        <p className="cn-ayuda">Semana del {fechaCorta(c.semana)} al {fechaCorta(c.hasta)}. El ajuste sale como línea propia en el balance oficial; el factor de los silos de harina se aprueba en el <Link href="/produccion/balance/corte">corte quincenal</Link>.</p>
        {permisos.veBalance && <Link className="boton secundario boton-chico" href="/produccion/balance?vista=semana">Ver balance de la semana</Link>}
      </section>
    </section>
    </>
  );
}
