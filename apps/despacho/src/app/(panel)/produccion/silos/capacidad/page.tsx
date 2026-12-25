import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import { ENSAYOS_MINIMOS, kilosEnsayo, resumenEnsayos, type Ensayo } from '@/lib/capacidadSilos';
import { anularEnsayo, registrarEnsayo } from './acciones';
import '../../mezcla/mezcla.css';
import './capacidad.css';

export const metadata = { title: 'Capacidad medida de los silos' };
export const dynamic = 'force-dynamic';

type Silo = { id: string; codigo: string; capacidad_kg: number | null; linea: { registro_produccion: string } | null };
const kilos = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const n2 = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 2 });

/** Ensayos para conocer la capacidad real de los silos de harina. Compara; nunca cambia la capacidad configurada. */
export default async function PaginaCapacidad() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veBalance) redirect('/produccion');
  const puede = permisos.esAdmin || permisos.perfiles.includes('produccion');
  const [{ data: sil, error }, { data: ens, error: errEns }, { data: cap }] = await Promise.all([
    supabase.from('silos').select('id, codigo, capacidad_kg, linea:lineas_planta!silos_linea_id_fkey(registro_produccion)').eq('activo', true).order('codigo'),
    supabase.from('silos_ensayos').select('id, silo_id, ensayado_en, responsable, volumen_geometrico_m3, volumen_util_m3, altura_util_m, densidad_kg_m3, humedad_pct, altura_referencia_m, peso_referencia_kg, evidencia, nota, anulado_en, motivo_anulacion').order('ensayado_en', { ascending: false }).limit(200),
    supabase.from('silos_capacidades').select('silo_id, capacidad_kg, desde').not('desde', 'is', null).order('desde', { ascending: false }).limit(100),
  ]);
  const silos = ((sil ?? []) as unknown as Silo[]).filter((s) => s.linea?.registro_produccion === 'estimado'), ensayos = (ens ?? []) as Ensayo[];
  const codigo = new Map(silos.map((s) => [s.id, s.codigo]));
  const rige = new Map([...((cap ?? []) as { silo_id: string; desde: string }[])].reverse().map((c) => [c.silo_id, c.desde]));
  const fallo = error ?? errEns;
  return (<><AvisoLectura />
    <section className="rp-pagina mz cpm-pagina">
      <div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/silos">Silos</Link> › <span>Capacidad medida</span></p><h1>Capacidad medida de los silos</h1>
        <p className="rp-bajada">Registre dimensiones, altura y densidad para saber cuánto cabe de verdad. Un ensayo no cambia la capacidad configurada: eso lo decide Gerencia.</p></div>
      {fallo ? <div className="mensaje-error" role="alert"><strong>No se pudieron leer los ensayos.</strong> {/silos_ensayos/.test(fallo.message) ? 'Esta función todavía no está habilitada: avise al administrador del sistema.' : detalleError(fallo)}</div> : (<>
        <div className="mz-tarjeta"><h2>Configurada y medida</h2>
          <div className="mz-tabla"><table className="cpm-tabla"><thead><tr><th>Silo</th><th className="num">Configurada</th><th className="num">Medida</th><th className="num">Diferencia</th><th>Ensayos</th></tr></thead>
            <tbody>{silos.map((s) => {
              const r = resumenEnsayos(ensayos.filter((e) => e.silo_id === s.id)), c = s.capacidad_kg == null ? null : Number(s.capacidad_kg);
              return <tr key={s.id}><td data-etiqueta="Silo"><strong>{s.codigo}</strong></td><td className="num" data-etiqueta="Configurada">{c == null ? 'Sin cargar' : kilos(c)}<small>{rige.has(s.id) ? `desde ${fechaHoraBo(rige.get(s.id))}` : 'provisional'}</small></td>
                <td className="num" data-etiqueta="Medida">{r ? <>{kilos(r.kg)}{r.cantidad > 1 && <small>de {kilos(r.minimo)} a {kilos(r.maximo)}</small>}</> : 'Sin ensayos'}</td>
                <td className="num" data-etiqueta="Diferencia">{r && c != null ? `${r.kg >= c ? '+' : '−'}${kilos(Math.abs(r.kg - c))}` : ''}</td>
                <td data-etiqueta="Ensayos">{r ? (r.suficiente ? `${r.cantidad}, suficientes para proponer un cambio a Gerencia` : `${r.cantidad} de ${ENSAYOS_MINIMOS} como mínimo`) : `0 de ${ENSAYOS_MINIMOS}`}</td></tr>;
            })}</tbody></table></div></div>
        {puede && <details className="mz-tarjeta cpm-nuevo"><summary><h2>Registrar un ensayo</h2></summary>
          <FormularioAccion key={ensayos[0]?.id ?? 'primero'} accion={registrarEnsayo.bind(null, randomUUID())} boton="Registrar ensayo" clase="cpm-form">
            <label>Silo <Req /><select name="silo_id" required defaultValue=""><option value="" disabled>Elija</option>{silos.map((s) => <option key={s.id} value={s.id}>{s.codigo}</option>)}</select></label>
            <label>Fecha y hora <Req /><input type="datetime-local" name="ensayado_en" required /></label>
            <label>Responsable <Req /><input name="responsable" required maxLength={80} autoComplete="off" /></label>
            <label>Forma <Req /><select name="forma" required defaultValue="cilindro"><option value="cilindro">Redondo</option><option value="rectangular">Cuadrado o rectangular</option></select></label>
            <label>Diámetro o ancho (m) <Req /><input name="ancho_m" inputMode="decimal" required autoComplete="off" /></label>
            <label>Largo (m)<input name="largo_m" inputMode="decimal" autoComplete="off" placeholder="Solo rectangular" /></label>
            <label>Alto del cuerpo recto (m) <Req /><input name="alto_cuerpo_m" inputMode="decimal" required autoComplete="off" /></label>
            <label>Alto de la tolva (m)<input name="alto_tolva_m" inputMode="decimal" autoComplete="off" placeholder="0 si no tiene" /></label>
            <label>Altura útil de llenado (m) <Req /><input name="altura_util_m" inputMode="decimal" required autoComplete="off" /><small>Desde el fondo hasta donde rebalsa.</small></label>
            <label>Densidad medida (kg por m³) <Req /><input name="densidad_kg_m3" inputMode="decimal" required autoComplete="off" /><small>Kilos de harina que entran en un recipiente de volumen conocido.</small></label>
            <label>Humedad (%)<input name="humedad_pct" inputMode="decimal" autoComplete="off" /></label>
            <label>Altura con harina pesada (m)<input name="altura_referencia_m" inputMode="decimal" autoComplete="off" /></label>
            <label>Peso de esa harina (kg)<input name="peso_referencia_kg" inputMode="decimal" autoComplete="off" /><small>Si el silo se envasó y se pesó completo.</small></label>
            <label>Evidencia <Req /><input name="evidencia" required maxLength={300} autoComplete="off" placeholder="Foto, planilla o boleta" /></label>
            <label>Nota<input name="nota" maxLength={300} autoComplete="off" /></label>
          </FormularioAccion></details>}
        <div className="mz-tarjeta"><h2>Ensayos registrados</h2>
          {ensayos.length === 0 ? <p>Todavía no hay ensayos.</p> : <ul className="cpm-ensayos">{ensayos.map((e) => <li key={e.id} className={e.anulado_en ? 'cpm-anulado' : undefined}>
            <div><strong>{codigo.get(e.silo_id) ?? 'Silo'} · {kilos(kilosEnsayo(e))}</strong><span>{fechaHoraBo(e.ensayado_en)} · {e.responsable}</span></div>
            <span>Volumen del silo {n2(e.volumen_geometrico_m3)} m³, útil {n2(e.volumen_util_m3)} m³ hasta {n2(e.altura_util_m)} m. Densidad {n2(e.densidad_kg_m3)} kg/m³{e.humedad_pct != null ? `, humedad ${n2(e.humedad_pct)} %` : ''}.</span>
            {e.peso_referencia_kg != null && <span>Pesado: {kilos(e.peso_referencia_kg)} con {n2(e.altura_referencia_m!)} m de harina.</span>}
            <span>Evidencia: {e.evidencia}{e.nota ? `. ${e.nota}` : ''}</span>
            {e.anulado_en ? <span>Anulado: {e.motivo_anulacion}</span> : puede && <details><summary>Anular</summary><FormularioAccion accion={anularEnsayo.bind(null, e.id)} boton="Anular ensayo" claseBoton="boton secundario" cancelar><label>Por qué se anula <Req /><input name="motivo" required maxLength={300} autoComplete="off" /></label></FormularioAccion></details>}
          </li>)}</ul>}</div>
      </>)}
    </section></>);
}
