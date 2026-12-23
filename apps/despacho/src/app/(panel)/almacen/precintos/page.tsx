import { EnlacePantalla } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { horaCorta } from '@/lib/inspeccion';
import { hoyBolivia } from '@/lib/reportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { anularPrecinto, descartarMuestra, fijarAjustesCierre, fijarAjustesTara, fijarTalonarioActivo, registrarTalonario } from '../acciones';

export const dynamic = 'force-dynamic';

interface Talonario {
  id: string; prefijo: string; desde: number; hasta: number; digitos: number; recibido_en: string; nota: string | null;
  activo: boolean; total: number; usados: number; anulados: number; siguiente: string | null;
}
interface Muestra {
  id: string; muestra_codigo: string; fin_carga: string | null; muestra_descartada_en: string | null;
  vehiculo: { placa: string } | null; mision: { id: string; codigo: string; cliente: { razon_social: string } | null } | null;
}

const fecha = (d: string) => d.split('-').reverse().join('/');
const numeroDe = (t: Talonario, n: number) => `${t.prefijo}${String(n).padStart(t.digitos, '0')}`;

/** Almacén (Fase C1): talonarios de precintos, precintos anulados y muestras testigo guardadas. */
export default async function PaginaPrecintos({ searchParams }: { searchParams: Promise<{ nuevo?: string }> }) {
  const { nuevo } = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: talData }, { data: anulData }, { data: muestrasData }, { data: config }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('resumen_talonarios'),
    supabase.from('precintos').select('id, numero, motivo_anulacion, anulado_en, asignacion:asignaciones(vehiculo:vehiculos(placa))')
      .eq('estado', 'anulado').order('anulado_en', { ascending: false }).limit(20),
    supabase.from('asignaciones')
      .select('id, muestra_codigo, fin_carga, muestra_descartada_en, vehiculo:vehiculos(placa), mision:misiones(id, codigo, cliente:clientes(razon_social))')
      .not('muestra_codigo', 'is', null).is('muestra_descartada_en', null).order('fin_carga', { ascending: true }).limit(300),
    supabase.from('configuracion').select('clave, valor').in('clave', ['cierre_fotos_obligatorias', 'muestra_retencion_dias', 'tara_tolerancia_pct', 'tara_viajes_minimos']),
  ]);
  const edita = permisos.registraCarga;
  const talonarios = (talData ?? []) as Talonario[];
  const anulados = (anulData ?? []) as unknown as { id: string; numero: string; motivo_anulacion: string | null; anulado_en: string | null; asignacion: { vehiculo: { placa: string } | null } | null }[];
  const valor = (k: string) => (config ?? []).find((c: { clave: string }) => c.clave === k)?.valor as unknown;
  const fotosObligatorias = String(valor('cierre_fotos_obligatorias')) === 'true';
  const dias = Number(valor('muestra_retencion_dias') ?? 90) || 90;
  const taraTol = Number(valor('tara_tolerancia_pct') ?? 3) || 3;
  const taraViajes = Number(valor('tara_viajes_minimos') ?? 3) || 3;
  const hoy = hoyBolivia();
  const limite = new Date(Date.now() - dias * 86_400_000).toISOString();
  const muestras = (muestrasData ?? []) as unknown as Muestra[];
  const vencidas = muestras.filter((m) => m.fin_carga && m.fin_carga < limite);
  const guardadas = muestras.length - vencidas.length;
  const libres = talonarios.filter((t) => t.activo).reduce((x, t) => x + Math.max(0, t.total - t.usados - t.anulados), 0);
  const siguiente = talonarios.find((t) => t.activo && t.siguiente)?.siguiente ?? null;

  return (
    <>
    <AvisoLectura />
    <section className="pagina-almacen pagina-estiba pagina-precintos">
      <div className="cabecera-estiba">
        <div>
          <nav className="migas-ficha" aria-label="Ruta"><Link href="/almacen">Almacén</Link><span aria-hidden="true">›</span><span>Precintos y muestras</span></nav>
          <h1>Precintos y muestras</h1>
          <p>Talonarios de precintos y muestras testigo de cada camión. Un número de precinto no se usa dos veces.
            {!edita && ' Solo almacén, logística o el administrador hacen cambios.'}</p>
        </div>
        {edita && <a className="boton" href="?nuevo=1#registrar-talonario">+ Registrar talonario</a>}
      </div>

      <div className="cifras-estiba">
        <div className="cifra-estiba principal"><span>Precintos libres</span><strong>{libres.toLocaleString('es-BO')}</strong>
          <small>{siguiente ? `Siguiente: ${siguiente}` : talonarios.length ? 'Sin talonario activo' : 'Registre un talonario para contarlos'}</small></div>
        <div className="cifra-estiba"><span>Talonarios activos</span><strong>{talonarios.filter((t) => t.activo).length}</strong>
          <small>{talonarios.length} registrados</small></div>
        <div className="cifra-estiba"><span>Muestras guardadas</span><strong>{guardadas}</strong><small>Se guardan {dias} días</small></div>
        <div className={`cifra-estiba${vencidas.length ? ' aviso' : ''}`}><span>Por descartar</span><strong>{vencidas.length}</strong>
          <small>{vencidas.length ? 'Ya pasaron el plazo' : 'Ninguna vencida'}</small></div>
      </div>

      <div className="cuerpo-estiba">
      <div className="columna-estiba">
      <section className="tarjeta-estiba seccion-precintos" aria-labelledby="titulo-talonarios">
        <div className="cabeza-tarjeta-estiba">
          <h2 id="titulo-talonarios">Talonarios</h2>
          <span>{talonarios.length} {talonarios.length === 1 ? 'registrado' : 'registrados'}</span>
        </div>
        {talonarios.length === 0 ? (
          <div className="vacio-estiba">
            <span className="icono-vacio" aria-hidden="true">#</span>
            <div><strong>Aún no hay talonarios</strong>
              <p>Mientras no registre uno, se acepta cualquier número sin repetir. Con el primer talonario, un precinto fuera de rango deja una alerta.</p></div>
          </div>
        ) : (
          <ul className="lista-talonarios">
            {talonarios.map((t) => {
              const pct = Math.round(((t.usados + t.anulados) / t.total) * 100);
              return (
                <li key={t.id} className={t.activo ? undefined : 'inactivo'}>
                  <div className="cabeza-talonario">
                    <strong>{numeroDe(t, t.desde)} a {numeroDe(t, t.hasta)}</strong>
                    {!t.activo && <span className="etiqueta">Terminado</span>}
                  </div>
                  <div className="barra-talonario" aria-hidden="true"><span style={{ width: `${pct}%` }} /></div>
                  <dl className="datos-talonario">
                    <div><dt>Usados</dt><dd>{t.usados} de {t.total}</dd></div>
                    <div><dt>Anulados</dt><dd>{t.anulados}</dd></div>
                    <div><dt>Siguiente libre</dt><dd><strong>{t.siguiente ?? 'Ninguno'}</strong></dd></div>
                    <div><dt>Recibido</dt><dd>{fecha(t.recibido_en)}</dd></div>
                  </dl>
                  {t.nota && <p className="detalle">{t.nota}</p>}
                  {edita && (
                    <FormularioAccion accion={fijarTalonarioActivo.bind(null, t.id, !t.activo)} boton={t.activo ? 'Marcar como terminado' : 'Volver a activar'}
                      claseBoton="boton boton-chico secundario">
                      <></>
                    </FormularioAccion>
                  )}
                </li>
              );
            })}
          </ul>
        )}
        {edita && (
          <details id="registrar-talonario" className="agregar formulario-talonario no-imprimir" open={talonarios.length === 0 || nuevo === '1'}>
            <summary>Registrar talonario</summary>
            <FormularioAccion accion={registrarTalonario} boton="Registrar talonario" cancelar clase="form-talonario">
              <div className="campos-talonario">
                <label><span className="etiqueta-campo">Prefijo <span className="opcional">(opcional)</span></span>
                  <input name="prefijo" maxLength={6} autoCapitalize="characters" placeholder="Ej. A-" /></label>
                <label><span className="etiqueta-campo">Primer número <Req /></span>
                  <input name="desde" required inputMode="numeric" pattern="[0-9]{1,10}" maxLength={10} placeholder="Ej. 004501" /></label>
                <label><span className="etiqueta-campo">Último número <Req /></span>
                  <input name="hasta" required inputMode="numeric" pattern="[0-9]{1,10}" maxLength={10} placeholder="Ej. 004600" /></label>
                <label><span className="etiqueta-campo">Recibido el</span>
                  <input name="recibido" type="date" defaultValue={hoy} /></label>
                <label className="campo-doble"><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span>
                  <input name="nota" maxLength={200} placeholder="Ej. caja 3, proveedor" /></label>
              </div>
              <p className="ayuda-campo">Escriba los números como vienen impresos, con los ceros de adelante. Ej.: A-004501 a A-004600 = 100 precintos.</p>
            </FormularioAccion>
          </details>
        )}
      </section>

      <section className="tarjeta-estiba seccion-precintos" aria-labelledby="titulo-muestras">
        <div className="cabeza-tarjeta-estiba">
          <h2 id="titulo-muestras">Muestras testigo</h2>
          <span>{guardadas} {guardadas === 1 ? 'guardada' : 'guardadas'} · se guardan {dias} días</span>
        </div>
        {vencidas.length > 0 ? (
          <p className="detalle">{vencidas.length} {vencidas.length === 1 ? 'ya pasó el plazo y se puede descartar' : 'ya pasaron el plazo y se pueden descartar'}.</p>
        ) : (
          <div className="vacio-estiba">
            <span className="icono-vacio" aria-hidden="true">✓</span>
            <div><strong>Ninguna muestra para descartar</strong>
              <p>Cuando una muestra pase los {dias} días aparecerá aquí con su camión, cliente y el botón «Descartada».</p></div>
          </div>
        )}
        {vencidas.length > 0 && (
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas tabla-pedidos">
              <thead><tr><th>Muestra</th><th>Camión</th><th>Cliente</th><th>Cargado</th>{edita && <th />}</tr></thead>
              <tbody>
                {vencidas.map((m) => (
                  <tr key={m.id}>
                    <td data-etiqueta="Muestra"><strong>{m.muestra_codigo}</strong></td>
                    <td data-etiqueta="Camión">{m.vehiculo?.placa ?? '—'}{m.mision && <> · <EnlacePantalla href={`/misiones/${m.mision.id}`}>{m.mision.codigo}</EnlacePantalla></>}</td>
                    <td data-etiqueta="Cliente">{m.mision?.cliente?.razon_social ?? '—'}</td>
                    <td data-etiqueta="Cargado">{horaCorta(m.fin_carga)}</td>
                    {edita && (
                      <td data-etiqueta="Acciones" className="no-imprimir">
                        <FormularioAccion accion={descartarMuestra.bind(null, m.id)} boton="Descartada" accionConfirmar="Sí, marcar como descartada" claseBoton="boton boton-chico secundario"
                          confirmar={`¿Ya se descartó la muestra ${m.muestra_codigo}?`}>
                          <></>
                        </FormularioAccion>
                      </td>
                    )}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
      </div>

      <aside className="lateral-estiba">
      <section className="tarjeta-estiba seccion-precintos" aria-labelledby="titulo-anulados">
        <h2 id="titulo-anulados">Precintos anulados</h2>
        <p className="detalle">Rotos o mal puestos. Su número ya no se puede usar.</p>
        {anulados.length === 0 ? <p className="vacio-estiba vacio-chico">Ningún precinto anulado.</p> : (
          <ul className="lista-anulados">
            {anulados.map((p) => (
              <li key={p.id}><strong>{p.numero}</strong> · {p.motivo_anulacion ?? 'Sin motivo'}
                <span className="detalle"> · {horaCorta(p.anulado_en)}{p.asignacion?.vehiculo?.placa ? ` · ${p.asignacion.vehiculo.placa}` : ''}</span></li>
            ))}
          </ul>
        )}
        {edita && (
          <details className="agregar agregar-boton no-imprimir">
            <summary>Anular un precinto que no se usó</summary>
            <FormularioAccion accion={anularPrecinto.bind(null, null, null)} boton="Anular precinto" claseBoton="boton peligro" cancelar clase="form-ajuste"
              confirmar="El número anulado no se podrá volver a usar. ¿Anular?">
              <div className="rejilla rejilla-2">
                <label>N.º de precinto <Req /><input name="numero" required maxLength={20} autoComplete="off" placeholder="Ej. A-004520" /></label>
                <label>Motivo <Req /><input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. se rompió al ponerlo" /></label>
              </div>
            </FormularioAccion>
          </details>
        )}
      </section>

      {permisos.esAdmin && (
        <section className="tarjeta-estiba seccion-precintos" aria-labelledby="titulo-ajustes-cierre">
          <h2 id="titulo-ajustes-cierre">Ajustes del cierre y la balanza</h2>
          <p className="detalle">Solo el administrador.</p>
          <dl className="resumen-ajustes">
            <div><dt>Fotos del cierre</dt><dd>{fotosObligatorias ? 'Obligatorias' : 'Opcionales'}</dd></div>
            <div><dt>Días que se guarda la muestra</dt><dd>{dias}</dd></div>
            <div><dt>Tolerancia de tara</dt><dd>{String(taraTol).replace('.', ',')} % · {taraViajes} {taraViajes === 1 ? 'viaje' : 'viajes'}</dd></div>
          </dl>
          <details className="agregar agregar-boton no-imprimir">
          <summary>Cambiar ajustes</summary>
          <FormularioAccion accion={fijarAjustesCierre} boton="Guardar ajustes" clase="form-ajuste">
            <label className="casilla casilla-secundaria">
              <input type="checkbox" name="fotos" defaultChecked={fotosObligatorias} />
              <span>Fotos del precinto y de la carga obligatorias
                <span className="ayuda-campo">Sin las dos fotos no se puede cerrar la carga. Hoy son {fotosObligatorias ? 'obligatorias' : 'opcionales'}.</span></span>
            </label>
            <label>Días que se guarda la muestra testigo
              <input name="dias" type="number" min={7} max={730} defaultValue={dias} required />
            </label>
          </FormularioAccion>
          <h3>Tara habitual</h3>
          <p className="detalle">Si la tara de un camión se aparta de su mediana de los últimos 10 viajes más que este porcentaje, queda una alerta en la misión.</p>
          <FormularioAccion accion={fijarAjustesTara} boton="Guardar ajustes de tara" clase="form-ajuste">
            <div className="rejilla rejilla-2">
              <label>Tolerancia (%)
                <input name="tolerancia" inputMode="decimal" defaultValue={String(taraTol).replace('.', ',')} required />
              </label>
              <label>Viajes previos para comparar
                <input name="viajes" type="number" min={1} max={10} defaultValue={taraViajes} required />
              </label>
            </div>
          </FormularioAccion>
          </details>
        </section>
      )}
      </aside>
      </div>
    </section>
    </>
  );
}
