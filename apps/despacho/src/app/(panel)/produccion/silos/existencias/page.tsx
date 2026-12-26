import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import type { Ensayo } from '@/lib/capacidadSilos';
import { conCapacidadComprobada, estadoSilo, excesoKg, operacionEn, resumenSilos, type ExistenciasSilos } from '@/lib/existenciasSilos';
import TarjetaSilo, { kilos } from './TarjetaSilo';
import DetalleSilo from './DetalleSilo';
import TablaCapacidad from './TablaCapacidad';
import '../../mezcla/mezcla.css';
import '../../confiabilidad/confiabilidad.css';
import './existencias.css';

export const dynamic = 'force-dynamic';

const RUTA = '/produccion/silos/existencias';
const lista = (x: string[]) => new Intl.ListFormat('es', { type: 'conjunction' }).format(x);

/**
 * Producción › Silos › Existencias de harina: consulta de gerencia y del administrador, aparte del envasado, que sigue a ciegas.
 * Solo lectura. El permiso y los saldos los decide la base: quien envasa o cuenta no los recibe.
 */
export default async function PaginaExistencias({ searchParams }: { searchParams: Promise<{ silo?: string; corte?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veExistenciasSilos) redirect('/produccion');
  // Fecha y hora escritas en hora de La Paz (UTC−4). Una hora mal escrita se ignora: muestra lo actual y lo dice.
  const corte = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(sp.corte ?? '') ? sp.corte! : null;
  const [{ data, error }, { data: ens, error: errorEnsayos }, { data: abi }] = await Promise.all([supabase.rpc('existencias_silos_harina', corte ? { p_corte: `${corte}:00-04:00` } : {}), supabase.from('silos_ensayos').select('*').is('anulado_en', null),
    corte ? Promise.resolve({ data: null }) : supabase.from('envasados_abiertos').select('silo_id').is('terminado_en', null).is('envasado_id', null).is('descartado_en', null)]);
  const envasando = new Set(((abi ?? []) as { silo_id: string }[]).map((x) => x.silo_id));
  const v = data as ExistenciasSilos | null;
  const cabecera = (
    <div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/silos">Silos</Link> › <span>Existencias de harina</span></p><h1>Existencias de harina en silos</h1>
      <p className="rp-bajada">Lo que dicen los libros y qué parte está comprobada en planta. Es una consulta: no registra envasado ni cambia saldos.</p></div>
  );
  const consulta = (
    <form className="ex-corte"><label>Saldos a esta fecha y hora<input type="datetime-local" name="corte" defaultValue={corte ?? ''} required /></label><button className="boton secundario">Ver</button>
      {corte && <Link className="boton secundario" href={RUTA}>Ver ahora</Link>}</form>
  );
  if (error || !v) {
    return <><AvisoLectura /><section className="rp-pagina mz cf ex">{cabecera}{corte && consulta}
      <div className="mensaje-error" role="alert"><strong>No se pudieron leer las existencias.</strong> No significa que los silos estén vacíos. {error?.code === 'PGRST202' ? 'Esta función todavía no está habilitada: avise al administrador del sistema.' : detalleError(error)}</div></section></>;
  }
  if (!v.silos) {
    return <><AvisoLectura /><section className="rp-pagina mz cf ex">{cabecera}
      <div className="mensaje-aviso" role="status"><strong>Hay un conteo físico abierto, con corte del {fechaHoraBo(v.conteo_abierto)}.</strong> Se cuenta sin ver los saldos: por eso no se muestran a quien puede contar, tampoco al administrador. Vuelven cuando el conteo se cierre.{' '}
        <Link href="/produccion/confiabilidad/conteo">Ir al conteo físico</Link></div></section></>;
  }
  const silos = conCapacidadComprobada(v.silos, (ens ?? []) as Ensayo[]), r = resumenSilos(silos, v.calculado_en), actual = !v.corte;
  const elegido = silos.find((s) => s.id === sp.silo);
  const con = (silo?: string) => { const q = new URLSearchParams({ ...(corte ? { corte } : {}), ...(silo ? { silo } : {}) }).toString(); return q ? `${RUTA}?${q}` : RUTA; };
  return (<><AvisoLectura />
    <section className="rp-pagina mz cf ex">{cabecera}
      {v.conteo_abierto && <div className="mensaje-aviso" role="status">Hay un conteo físico abierto, con corte del {fechaHoraBo(v.conteo_abierto)}. No comparta estos saldos con quienes cuentan.</div>}
      {silos.length === 0 ? <div className="mz-tarjeta"><p>No hay silos de harina activos. Se cargan en Catálogos › Planta › Silos.</p></div> : (<>
        <div className="ex-hora"><p><strong>{actual ? 'Datos' : 'Saldos'} al {fechaHoraBo(v.calculado_en)}</strong>{actual ? <> <Link href={con(elegido?.id)}>Actualizar</Link></> : ', con lo que hoy está registrado'}</p>{consulta}</div>
        {r.por_ubicar_kg > 0 && <div className="mensaje-error" role="alert"><strong>{kilos(r.por_ubicar_kg)} de producción sin ubicación conocida.</strong> Figuran en {lista(silos.filter((s) => excesoKg(s) > 0).map((s) => s.codigo))}, donde no caben. La producción se conserva; hay que ubicarla antes de ofrecerla. {r.no_cabe_kg > 0 && `${kilos(r.no_cabe_kg)} no entrarían ni llenando todos los silos.`}</div>}
        {errorEnsayos && <div className="mensaje-error" role="alert">No se pudieron leer los ensayos de capacidad: se muestra la nominal, provisional.</div>}
        <dl className="cf-cifras ex-resumen">
          <div className="cf-principal"><dt>Harina registrada en silos</dt><dd>{kilos(r.registrada_kg)}<small>{r.sin_informacion.length ? `Sin información de ${lista(r.sin_informacion)}` : `en ${silos.length} silos, según libros`}</small></dd></div>
          <div><dt>Pendiente de comprobación</dt><dd>{kilos(r.por_comprobar_kg)}<small>{r.registrada_kg > 0 ? `${Math.round((r.por_comprobar_kg / r.registrada_kg) * 100)} % de lo registrado` : 'No hay saldo por comprobar'}</small></dd></div>
          <div><dt>Pendiente de ubicación</dt><dd>{kilos(r.por_ubicar_kg)}<small>ya está dentro de lo registrado</small></dd></div>
          <div><dt>Silos con inconsistencias</dt><dd>{r.inconsistencias.silos.length}<small>{r.inconsistencias.silos.length ? lista(r.inconsistencias.silos) : 'Ninguno por conciliar'}</small></dd></div>
          <div><dt>Capacidad total</dt><dd>{kilos(r.capacidad_kg)}<small>{r.sin_capacidad.length ? `Falta la de ${lista(r.sin_capacidad)}` : r.sin_medir_capacidad.length ? 'provisional: falta la medición física' : 'comprobada en planta'}</small></dd></div>
          <div><dt>Capacidad libre neta</dt><dd>{r.libre_neta_kg < 0 ? 'Ninguna' : kilos(r.libre_neta_kg)}<small>{kilos(r.libre_estimada_kg)} libres en cada silo menos {kilos(r.por_ubicar_kg)} de exceso</small></dd></div>
          {actual && <><div><dt>Liberada por Calidad</dt><dd>{kilos(r.liberada_kg)}<small>{r.sin_control_kg > 0 ? `${kilos(r.sin_control_kg)} entraron después del análisis` : 'se despacha después de envasarla'}</small></dd></div>
            <div><dt>En análisis</dt><dd>{kilos(r.analisis_kg)}<small>incluye lotes en producción</small></dd></div>
            <div><dt>Retenida</dt><dd>{kilos(r.retenida_kg)}<small>retenida, rechazada o en reproceso</small></dd></div></>}
        </dl>
        <p className="mz-gris">{actual ? 'Liberada, en análisis y retenida son la misma harina registrada, vista por su Calidad.' : 'La Calidad por lote se muestra solo con los datos actuales.'}</p>
        <TablaCapacidad silos={silos} ahora={v.calculado_en} resumen={r} />
        <div className="ex-silos">{silos.map((s) => <TarjetaSilo key={s.id} silo={s} estado={estadoSilo(s, silos, v.calculado_en)} elegido={s.id === elegido?.id}
          operacion={operacionEn(v.produccion_en_curso?.silo_id === s.id, envasando.has(s.id))} enlace={`${con(s.id)}#movimientos`} />)}</div>
        {elegido && <DetalleSilo silo={elegido} estado={estadoSilo(elegido, silos, v.calculado_en)} cerrar={con()} />}
      </>)}
    </section></>);
}
