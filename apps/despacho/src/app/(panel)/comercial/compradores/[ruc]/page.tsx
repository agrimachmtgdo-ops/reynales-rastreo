import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import {
  SUBPARTIDA_GRANO, SUBPARTIDA_HARINA, TEXTO_OPORTUNIDAD, elegirSubpartida, nombreProducto, type ProductoVigilado, T_CAMION, diaMes, diferencia, ddmm, nombreEmpresa, nombreMarca, tendencia, toneladas, usd,
  type FichaComprador,
} from '@/lib/compradores';
import { crearProspectoComprador, crearTareaOportunidad, generarBorrador } from '../acciones';

export const dynamic = 'force-dynamic';

const fechaCorta = (iso: string) => new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', weekday: 'short', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });

/** Ficha del comprador (F1b, diseño «Ficha del comprador - v1 escritorio»). */
export default async function PaginaComprador({ params, searchParams }: { params: Promise<{ ruc: string }>; searchParams: Promise<Record<string, string | undefined>> }) {
  const { ruc } = await params;
  const sp = await searchParams;
  const sub = elegirSubpartida(sp.sub);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const volver = <Link className="cpr-volver" href={sub === SUBPARTIDA_HARINA ? '/comercial/compradores' : `/comercial/compradores?sub=${sub}`}>← Compradores del Perú</Link>;
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Comprador</h1><p>Esta página la ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const [{ data, error }, { data: prodData }] = await Promise.all([
    supabase.rpc('mercado_comprador', { p_ruc: ruc, p_subpartida: sub, p_semanas: 9 }),
    supabase.from('mercado_subpartidas').select('subpartida, nombre').order('orden'),
  ]);
  const productos = (prodData ?? []) as ProductoVigilado[];
  // «Cómo acercarnos» está pensado para vender nuestra harina: solo en harina y grano (como en F1b).
  const conIA = sub === SUBPARTIDA_HARINA || sub === SUBPARTIDA_GRANO;
  if (error) {
    return <><AvisoLectura /><div className="cpr-pagina">{volver}<section className="tarjeta"><div className="mensaje-error">{error.message.includes('Could not find') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer: ${detalleError(error)}`}</div></section></div></>;
  }
  const c = data as FichaComprador;
  if (!c?.hay_datos) {
    const otras = Array.isArray(c?.otras_subpartidas) ? (c.otras_subpartidas as string[]) : [];
    return (
      <>
      <AvisoLectura />
      <div className="cpr-pagina">{volver}
        <section className="tarjeta"><h1>RUC {c?.ruc ?? ruc}</h1>
          <p>No tiene importaciones de {nombreProducto(productos, sub)} en las últimas 9 semanas leídas.</p>
          {otras.map((o) => <p key={o}><Link href={`/comercial/compradores/${ruc}?sub=${o}`}>Ver {nombreProducto(productos, o)}</Link></p>)}
        </section>
      </div>
      </>
    );
  }

  const op = (c.oportunidades ?? []).find((o) => o.estado === 'abierta') ?? null;
  const t = tendencia(c.tendencia_pct, c.t_30, c.t_30_previos);
  const marcas = c.marcas ?? [];
  const principal = marcas[0];
  const paisPrincipal = c.paises_origen?.[0]?.pais;
  const meses = c.desde && c.hasta ? Math.max(1, Math.round(((new Date(c.hasta).getTime() - new Date(c.desde).getTime()) / 86400000 + 1) / 30.44)) : 2;
  const relacionTexto = c.cliente ? `Cliente: ${c.cliente.razon_social}` : c.relacion === 'cliente' ? 'Compra nuestra marca (no registrado como cliente)'
    : c.prospecto ? `Prospecto (${c.prospecto.estado})` : 'No es cliente ni prospecto';
  const aduanas = (c.aduanas ?? []).map((a) => a.nombre).join(', ');

  const semanas = c.semanas ?? [];
  const maxT = Math.max(1, ...semanas.map((s) => s.toneladas ?? 0));
  const ultimaConDatos = [...semanas].reverse().find((s) => s.toneladas)?.semana;

  const fob = c.fob_t_3sem ?? c.fob_t ?? null;
  const cif = c.cif_t_3sem ?? c.cif_t ?? null;
  const filasLista = (c.nuestra_lista ?? []).filter((l) => l.nuestro_precio != null).map((l) => {
    const paga = l.punto === 'CIF' ? cif : fob;
    return { ...l, paga, dif: diferencia(l.nuestro_precio, paga) };
  });
  const maxDif = Math.max(...filasLista.map((l) => Math.abs(l.dif.pct ?? 0)), 0);
  const b = c.borrador;
  const nombre = nombreEmpresa(c.importador);
  const crearProspecto = !c.prospecto && !c.cliente;

  return (
    <>
    <AvisoLectura />
    <div className="cpr-pagina">
      <div className="cpr-cabecera">
        <div>
          {volver}
          <div className="cpr-titulo">
            <h1>{nombre}</h1>
            {op && <span className="cpr-chip cpr-chip-oro">Oportunidad: {TEXTO_OPORTUNIDAD[op.tipo].toLowerCase()}</span>}
          </div>
          <p className="wa-subtitulo">RUC {c.ruc} · Importador de {(c.subpartida_nombre ?? 'harina de soya').toLowerCase()}{aduanas ? ` por ${aduanas}` : ''} · {relacionTexto}</p>
        </div>
        <div className="cpr-acciones">
          {op && <FormularioAccion accion={crearTareaOportunidad} boton="Crear tarea" claseBoton="boton secundario"><input type="hidden" name="oportunidad" value={op.id} /><input type="hidden" name="ruc" value={c.ruc} /></FormularioAccion>}
          {crearProspecto
            ? <FormularioAccion accion={crearProspectoComprador} boton="Crear prospecto"><input type="hidden" name="ruc" value={c.ruc} /><input type="hidden" name="subpartida" value={sub} />{op && <input type="hidden" name="oportunidad" value={op.id} />}</FormularioAccion>
            : c.prospecto ? <Link className="boton" href={`/comercial/prospectos/${c.prospecto.id}`}>Ver prospecto</Link>
              : c.cliente ? <Link className="boton" href={`/catalogos?pestana=clientes&editar=${c.cliente.id}`}>Ver cliente</Link> : null}
        </div>
      </div>

      <div className="cpr-tarjetas">
        <div className="cpr-cifra"><span>COMPRÓ EN {meses} {meses === 1 ? 'MES' : 'MESES'}</span><strong>{toneladas(c.toneladas)}</strong><small>{c.declaraciones} {c.declaraciones === 1 ? 'declaración' : 'declaraciones'} · unos {Math.round((c.toneladas ?? 0) / T_CAMION)} camiones</small></div>
        <div className="cpr-cifra"><span>ÚLTIMOS 30 DÍAS</span><strong>{toneladas(c.t_30)}</strong><small className={`cpr-tend-${t.sentido}`}>{t.sentido === 'nuevo' ? 'Sin compras en los 30 anteriores' : t.texto === '—' ? 'Sin compras recientes' : `${t.texto} frente a los 30 anteriores`}</small></div>
        <div className="cpr-cifra"><span>PRECIO QUE PAGA (FOB FRONTERA)</span><strong>{usd(fob)}{!c.comparable && fob != null ? '*' : ''}</strong><small>USD/t, {c.fob_t_3sem != null ? 'últimas 3 semanas' : 'del periodo'}{cif != null ? ` · CIF ${usd(cif)}` : ''}</small></div>
        <div className="cpr-cifra"><span>PROVEEDOR</span><strong className="cpr-cifra-texto">{principal ? nombreMarca(principal.marca) : '—'}</strong><small>{principal?.pct != null ? `${Math.round(principal.pct)} % de su compra` : ''}{paisPrincipal ? ` · origen ${paisPrincipal}` : ''}{marcas.length > 1 ? ` · ${marcas.length - 1} marca${marcas.length > 2 ? 's' : ''} más` : ''}</small></div>
      </div>

      <div className="cpr-cuerpo cpr-cuerpo-ficha">
        <div className="cpr-columna">
          <section className="tarjeta cpr-seccion">
            <h2>Compras por semana</h2>
            <p className="ayuda">Toneladas declaradas en la SUNAT y precio FOB puesto en frontera de cada semana.</p>
            <div className="cpr-grafico">
              {semanas.map((s) => (
                <div key={s.semana} className="cpr-col">
                  {s.toneladas ? <>
                    <span className="cpr-col-valor">{usd(s.fob_t)}</span>
                    <i className={s.semana === ultimaConDatos ? 'reciente' : ''} style={{ height: `${Math.max(4, (s.toneladas / maxT) * 100)}%` }} />
                  </> : <span className="cpr-col-valor mer-gris">—</span>}
                </div>
              ))}
            </div>
            <div className="cpr-ejes">
              {semanas.map((s) => <div key={s.semana}><strong className={s.toneladas ? '' : 'mer-gris'}>{diaMes(s.semana)}</strong>{s.toneladas ? <small>{toneladas(s.toneladas)}</small> : null}</div>)}
            </div>
          </section>

          {marcas.length > 1 && (
            <section className="tarjeta cpr-seccion">
              <h2>Marcas que compra</h2>
              <div className="cpr-tabla-simple">
                {marcas.map((m) => (
                  <div key={m.marca} className={m.propia ? 'propia' : ''}><span>{nombreMarca(m.marca)}{m.propia ? ' (nosotros)' : ''}</span><strong>{toneladas(m.toneladas)}</strong><small>{m.pct != null ? `${Math.round(m.pct)} %` : ''}</small></div>
                ))}
              </div>
            </section>
          )}

          <section className="tarjeta cpr-seccion">
            <h2>Lo que paga frente a nuestra lista</h2>
            <p className="ayuda">Mismo punto de entrega. Lista vigente hoy, USD/t.</p>
            {filasLista.length === 0 ? <p className="ayuda">No hay precio de lista vigente para comparar.</p> : (
              <div className="cpr-comparar" role="table">
                <div className="cpr-comparar-fila cpr-titulos" role="row"><span>Comparación</span><span>Paga hoy</span><span>Nuestra lista</span><span>Diferencia</span></div>
                {filasLista.map((l) => (
                  <div key={`${l.incoterm}${l.lugar}`} className="cpr-comparar-fila" role="row">
                    <span>{l.incoterm} {l.lugar} frente a su {l.punto}</span><strong>{usd(l.paga)}</strong><strong>{usd(l.nuestro_precio)}</strong><strong>{l.dif.texto}</strong>
                  </div>
                ))}
              </div>
            )}
            {!c.comparable && fob != null && <p className="cpr-nota">* Declara precio puesto en otro lugar (no en frontera): la comparación es solo orientativa.</p>}
            {filasLista.length > 0 && <p className="cpr-nota">{maxDif < 5
              ? 'Diferencia menor al 5 %: el precio no es el obstáculo; la propuesta debe destacar otra ventaja.'
              : 'Diferencia de 5 % o más: conviene revisar el precio con gerencia antes de ofrecer.'}</p>}
          </section>

          <section className="tarjeta cpr-seccion">
            <h2>Contacto con <NombreEmpresa /></h2>
            <div className="cpr-dato"><span>Conversaciones de WhatsApp unidas a este RUC</span><strong>{c.conversaciones ?? 0}</strong></div>
            <div className="cpr-dato"><span>Cotizaciones enviadas</span><strong>{c.cotizaciones ?? 0}</strong></div>
            {(c.entregas ?? []).length > 0 && <div className="cpr-dato"><span>Cómo le facturan (Incoterm y lugar)</span><strong>{c.entregas!.slice(0, 2).map((e) => `${e.incoterm} ${e.lugar}`).join(' · ')}</strong></div>}
            <p className="ayuda">{crearProspecto ? 'Al crear el prospecto, el RUC queda unido y la ficha se actualiza cada martes.' : 'La ficha se actualiza cada martes con la lectura de la SUNAT.'} Primera compra en el periodo: {ddmm(c.primera)} · última: {ddmm(c.ultima)}.</p>
          </section>
        </div>

        {conIA ? <aside className="tarjeta cpr-ia">
          <div className="cpr-ia-cabeza"><h2>Cómo acercarnos</h2>{b && <span className="cpr-chip cpr-chip-borde">Borrador de la IA</span>}</div>
          {b ? <>
            <p className="ayuda">Redactado el {fechaCorta(b.creado_en)} con datos SUNAT al {ddmm(b.datos_al)} · Claude{b.costo_usd != null ? ` · US$ ${Number(b.costo_usd).toFixed(3).replace('.', ',')}` : ''}</p>
            <p>{b.contenido.resumen}</p>
            <div className="cpr-ia-bloque">
              <h3>Argumentos sugeridos</h3>
              <ol>{b.contenido.argumentos.map((a, i) => <li key={i}>{a}</li>)}</ol>
            </div>
            <div className="cpr-ia-bloque">
              <h3>Preguntas para la primera llamada</h3>
              <ul>{b.contenido.preguntas.map((p, i) => <li key={i}>{p}</li>)}</ul>
            </div>
            <div className="cpr-ia-bloque">
              <h3>Oferta inicial sugerida</h3>
              <div className="cpr-oferta"><strong>{b.contenido.oferta.titulo}</strong><small>{b.contenido.oferta.detalle}</small></div>
            </div>
            {b.contenido.cuidados.length > 0 && <div className="cpr-ia-bloque"><h3>Cuidados</h3><ul>{b.contenido.cuidados.map((x, i) => <li key={i}>{x}</li>)}</ul></div>}
          </> : <p className="ayuda">Claude puede preparar un borrador con los datos de esta ficha: resumen, argumentos, preguntas para la primera llamada y una oferta inicial. Tarda menos de un minuto y cuesta unos US$ 0,03.</p>}
          <FormularioAccion accion={generarBorrador} boton={b ? 'Preparar otra versión' : 'Preparar con Claude'} claseBoton={b ? 'boton secundario' : 'boton'}>
            <input type="hidden" name="ruc" value={c.ruc} /><input type="hidden" name="subpartida" value={sub} />
          </FormularioAccion>
          <p className="cpr-nota">La IA solo sugiere y usa datos públicos de la empresa. Una persona decide si contacta y qué ofrece.</p>
        </aside> : <aside className="tarjeta cpr-ia">
          <div className="cpr-ia-cabeza"><h2>Cómo acercarnos</h2></div>
          <p className="ayuda">El borrador de Claude está preparado para ofrecer harina de soya. Para {nombreProducto(productos, sub)} la ficha muestra solo los datos de la SUNAT.</p>
        </aside>}
      </div>
    </div>
    </>
  );
}
