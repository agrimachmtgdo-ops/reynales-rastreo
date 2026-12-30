import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { ESTADO_MAQUINA, duracion, type LineaAhora, type TardioOp } from '@/lib/operacionTurno';
import { Etiqueta } from '@/app/planta/operacion/comun';
import Tardios from '@/app/planta/operacion/Tardios';
import { Ratificar } from '@/app/planta/operacion/Relevo';
import '@/app/planta/operacion/operacionTurno.css';

export const dynamic = 'force-dynamic';

/** Supervisión de las dos líneas: solo lectura, salvo la ratificación de una continuidad y lo que llegó tarde a un corte de inventario. */
export default async function PaginaOperacion() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veBalance) redirect('/');
  const [{ data }, { data: ta }] = await Promise.all([supabase.rpc('op_lineas_ahora'), supabase.rpc('op_corte_tardios')]);
  const tardios = ta as { activo: boolean; corte: string | null; conteo_abierto: boolean; filas: TardioOp[] } | null;
  const v = data as { activo: boolean; ahora: string; lineas: LineaAhora[] } | null;
  const ahora = v?.activo ? Date.parse(v.ahora) : 0;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina ot">
      <div className="rp-cabecera rp-cabecera-fila"><div><h1>Operación en curso</h1><p className="rp-bajada">Lo que declaran los jefes de turno en cada línea. {v?.activo ? `Actualizado a las ${horaLaPaz(v.ahora)}.` : ''}</p></div>
        <div className="rp-acciones"><Link href="/produccion/operacion/controles" className="boton secundario">Controles técnicos</Link></div></div>
      {!v?.activo ? <p className="tarjeta">Esta función todavía no está encendida. Gerencia la activa en Producción, Controles.</p> : (
        <div className="ot-lineas">{v.lineas.map((l) => (
          <article key={l.linea_id} className="tarjeta ot-seccion">
            <div className="ot-cabeza"><h2>{l.linea}</h2><Etiqueta clase={l.turno_id ? 'verde' : 'gris'}>{l.turno_id ? l.turno ?? 'Turno abierto' : 'Sin turno abierto'}</Etiqueta>
              {l.turno_id && <Link href={`/produccion/operacion/${l.turno_id}`} className="boton secundario">Ver el turno</Link>}</div>
            {l.turno_id && <p>Jefe {l.jefe ?? 'sin nombre'}, de {horaLaPaz(l.inicio)} a {horaLaPaz(l.fin)}. {l.ultimo_registro ? `Último registro hace ${duracion((ahora - Date.parse(l.ultimo_registro)) / 60_000)}.` : ''}</p>}
            {l.parada_linea && <p className="pt-alerta rojo" role="status"><strong>Línea parada</strong> desde las {horaLaPaz(l.parada_linea.desde)}{l.parada_linea.motivo ? `: ${l.parada_linea.motivo}` : ''}.</p>}
            {l.maquinas.length > 0 && <ul className="ot-lista">{l.maquinas.map((m) => <li key={m.nombre}><div className="ot-fila"><div><b>{m.nombre}</b><small>{m.desde ? `Desde las ${horaLaPaz(m.desde)}${m.motivo ? ` · ${m.motivo}` : ''}` : 'El jefe todavía no anotó su marcha'}</small></div><Etiqueta clase={ESTADO_MAQUINA[m.estado].clase}>{ESTADO_MAQUINA[m.estado].texto}</Etiqueta></div></li>)}</ul>}
            {l.recepcion_pendiente && <p className="pt-alerta oro" role="status"><strong>Falta recibir el turno</strong> que entregó {l.recepcion_pendiente.entrego} el {fechaHoraBo(l.recepcion_pendiente.hora_entrega)}.</p>}
            {l.por_ratificar.map((r) => (
              <div key={r.relevo_id} className="ot-relevo"><h3>Continuidad por ratificar</h3>
                <p>{r.jefe} siguió a cargo desde el {fechaHoraBo(r.desde)}. Motivo: {r.motivo}. La registró {r.por ?? 'sin nombre'} el {fechaHoraBo(r.registrado_en)}. <Link href={`/produccion/operacion/${r.turno_id}`}>Ver el turno</Link></p>
                {r.puede ? <Ratificar turnoId={r.turno_id} relevoId={r.relevo_id} /> : <p className="ayuda">La ratifica otra persona autorizada, distinta de quien la registró.</p>}</div>))}
          </article>))}</div>)}
      {v?.activo && tardios?.activo && tardios.corte && <Tardios v={{ corte: tardios.corte, conteo_abierto: tardios.conteo_abierto, filas: tardios.filas }} />}
    </section>
    </>
  );
}
