import AvisoLectura from '@/componentes/AvisoLectura';
import { diaFechaBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cotizarDesdeWhatsapp } from '../acciones';

export const dynamic = 'force-dynamic';

/** WhatsApp A3 · Resumen de la mañana: lo que llegó mientras estaba cerrado, en el orden sugerido para atender. */

type Item = {
  analisis_id: string; conversacion_id: string; resumen: string | null; en: string; prioridad: string | null; intencion: string | null;
  motivo: string | null; grupo: number; nombre: string; empresa: string | null; tipo: string | null; pais: string | null; pendiente: boolean;
  respondido_en: string | null; respondido_por: string | null; faltan: string[]; toneladas: number | null;
};
type Resumen = {
  dia: string; desde: string; hasta: string; generado: string; conversaciones: number;
  urgentes: number; urgentes_pendientes: number; urgentes_respondidos: number;
  cotizar: number; cotizar_toneladas: number; cotizar_completos: number;
  envio_pago: number; envio_pago_nombres: string[]; no_requiere: number; otros: number;
  costo_periodo: number; costo_mes: number; limite_mes: number;
  lista: Item[]; reparto: { usuario: string; conversaciones: number }[];
};

const ZONA = 'America/La_Paz';
const hora = (iso: string) => new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, hour: 'numeric', minute: '2-digit', hour12: false }).format(new Date(iso));
const diaHora = (iso: string) => `${new Intl.DateTimeFormat('es-BO', { timeZone: ZONA, weekday: 'short' }).format(new Date(iso)).replace('.', '')} ${hora(iso)}`;
const diaLargo = (fecha: string) => diaFechaBo(fecha);
const hoyLaPaz = () => new Intl.DateTimeFormat('en-CA', { timeZone: ZONA }).format(new Date());
const ayerDe = (fecha: string) => new Date(Date.parse(`${fecha}T12:00:00Z`) - 86400_000).toISOString().slice(0, 10);
const usd = (n: number) => `US$ ${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const ton = (n: number) => Math.round(Number(n)).toLocaleString('es-BO');
const plural = (n: number, uno: string, varios: string) => `${n} ${n === 1 ? uno : varios}`;
const listaY = (xs: string[]) => (xs.length <= 1 ? xs.join('') : `${xs.slice(0, -1).join(', ')} y ${xs.at(-1)}`);

const INTENCION: Record<string, string> = {
  cotizar: 'quiere cotizar', pedido: 'pedido', consulta_envio: 'consulta su envío', consulta_pago: 'consulta un pago', reclamo: 'reclamo',
  documentos: 'documentos', informacion: 'información', proveedor: 'proveedor', interno: 'interno', otro: 'otro', cierre: 'cierre',
};
const TIPO: Record<string, string> = { cliente: 'Cliente', prospecto: 'Prospecto', proveedor: 'Proveedor', interno: 'Interno', otro: 'Otro' };

export default async function PaginaResumenManana({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Resumen de la mañana</h1><p>Solo lo ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const dia = sp.dia && /^\d{4}-\d{2}-\d{2}$/.test(sp.dia) && sp.dia <= hoy ? sp.dia : hoy;
  const { data, error } = await supabase.rpc('wa_resumen_manana', { p_dia: dia });
  if (error) {
    const falta = error.message.includes('Could not find') || error.message.includes('does not exist');
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta"><h1>Resumen de la mañana</h1>
        <div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div>
        <Link href="/comercial/whatsapp">Volver a la bandeja</Link>
      </section>
      </>
    );
  }
  const r = data as Resumen;
  const lista = r.lista ?? [];
  const primero = lista[0];
  const esGerencia = permisos.vePendientes;
  const enlaceConv = (id: string, responder = false) => `/comercial/whatsapp?c=${id}${responder ? '&modo=responder#redactar' : ''}`;
  const avisoTexto = [
    r.urgentes_pendientes > 0 ? `${plural(r.urgentes_pendientes, 'urgente', 'urgentes')} sin responder` : null,
    r.cotizar > 0 ? `${r.cotizar} quiere${r.cotizar === 1 ? '' : 'n'} cotizar${Number(r.cotizar_toneladas) > 0 ? ` (~${ton(r.cotizar_toneladas)} t)` : ''}` : null,
  ].filter(Boolean).join(', ');
  const verMas = r.otros + (r.no_requiere ?? 0);

  return (
    <>
    <AvisoLectura />
    <div className="wa-rm">
      <header className="wa-rm-cabecera">
        <div>
          <p className="migas"><Link href="/comercial/whatsapp">WhatsApp comercial</Link> › Resumen de la mañana</p>
          <h1>{dia === hoy ? 'Buenos días' : 'Resumen'} · {diaLargo(dia)}{dia === hoy ? `, ${hora(r.generado)}` : ''}</h1>
          <p className="wa-rm-sub">
            Lo que llegó mientras estaba cerrado: {diaHora(r.desde)} → {diaHora(r.hasta)} · {plural(r.conversaciones, 'conversación', 'conversaciones')}, todas analizadas
          </p>
        </div>
        <div className="wa-rm-acciones">
          <nav className="wa-rm-dias" aria-label="Día">
            <Link href={`?dia=${ayerDe(dia)}`}>‹ Anterior</Link>
            <Link href="?" className={dia === hoy ? 'activo' : undefined}>Hoy</Link>
          </nav>
          {primero && <Link href={enlaceConv(primero.conversacion_id, true)} className="boton">Empezar por el primero</Link>}
        </div>
      </header>

      <section className="wa-rm-cifras" aria-label="Cifras de la noche">
        <div className="wa-rm-cifra rojo">
          <span>Urgentes</span><strong>{r.urgentes}</strong>
          <small>{r.urgentes === 0 ? 'Ninguno' : `${r.urgentes_respondidos} ya respondido${r.urgentes_respondidos === 1 ? '' : 's'} · ${r.urgentes_pendientes} pendiente${r.urgentes_pendientes === 1 ? '' : 's'}`}</small>
        </div>
        <div className="wa-rm-cifra oro">
          <span>Quieren cotizar</span><strong>{r.cotizar}</strong>
          <small>{Number(r.cotizar_toneladas) > 0 ? `~${ton(r.cotizar_toneladas)} t pedidas · ` : ''}{plural(r.cotizar_completos, 'con datos completos', 'con datos completos')}</small>
        </div>
        <div className="wa-rm-cifra">
          <span>Consultas de envío o pago</span><strong>{r.envio_pago}</strong>
          <small>{r.envio_pago_nombres.length ? listaY(r.envio_pago_nombres.slice(0, 3)) : 'Ninguna'}</small>
        </div>
        <div className="wa-rm-cifra gris">
          <span>No requieren respuesta</span><strong>{r.no_requiere}</strong>
          <small>Gracias, «ok», reacciones</small>
        </div>
      </section>

      <div className="wa-rm-cuerpo">
        <section className="wa-rm-lista" aria-label="Orden sugerido para atender">
          <div className="wa-rm-lista-cabeza">
            <h2>Orden sugerido para atender</h2>
            <small>Urgentes → cotizar con datos → envío/pago → el resto</small>
          </div>
          {lista.length === 0 && <p className="wa-rm-vacio">No llegó nada que requiera respuesta mientras estaba cerrado.</p>}
          {lista.map((x, i) => {
            const clase = x.grupo === 1 ? 'rojo' : x.grupo === 2 ? 'oro' : '';
            const estado = x.respondido_en
              ? `respondido${x.respondido_por ? ` por ${x.respondido_por.split(' ')[0]}` : ''} ${hora(x.respondido_en)}`
              : x.grupo === 1 && x.pendiente ? 'sin responder' : null;
            return (
              <article key={x.conversacion_id} className={`wa-rm-fila ${clase}`}>
                <span className="wa-rm-num">{i + 1}</span>
                <div className="wa-rm-info">
                  <div className="wa-rm-titulo">
                    <strong>{x.nombre}{x.empresa && x.empresa !== x.nombre ? ` · ${x.empresa}` : ''}</strong>
                    <small>{diaHora(x.en)}{estado ? ` · ${estado}` : ''}</small>
                  </div>
                  {x.resumen && <p>{x.resumen}</p>}
                  <div className="wa-rm-chips">
                    {x.grupo === 1 && <span className="chip rojo">Urgente · {INTENCION[x.intencion ?? ''] ?? 'revisar'}</span>}
                    {x.grupo !== 1 && x.intencion && <span className="chip">{INTENCION[x.intencion] ?? x.intencion}</span>}
                    {x.tipo && <span className="chip verde">{TIPO[x.tipo] ?? x.tipo}{x.pais ? ` · ${x.pais}` : ''}</span>}
                    {x.grupo === 1 && x.motivo && <span className="chip verde">{x.motivo}</span>}
                    {x.grupo === 2 && x.faltan.length > 0 && <span className="chip falta">Faltan {listaY(x.faltan)}</span>}
                    {x.grupo === 2 && x.faltan.length === 0 && <span className="chip verde">Datos completos</span>}
                  </div>
                </div>
                <div className="wa-rm-accion">
                  {x.grupo === 2 && x.faltan.length <= 1 ? (
                    <FormularioAccion accion={cotizarDesdeWhatsapp} boton="Cotizar con estos datos" claseBoton="boton secundario">
                      <input type="hidden" name="conversacion" value={x.conversacion_id} />
                    </FormularioAccion>
                  ) : x.grupo === 2 ? (
                    <Link href={enlaceConv(x.conversacion_id, true)} className="boton secundario">Pedir lo que falta</Link>
                  ) : x.grupo === 1 ? (
                    <Link href={enlaceConv(x.conversacion_id, true)} className="boton">Responder</Link>
                  ) : (
                    <Link href={enlaceConv(x.conversacion_id)} className="boton secundario">Abrir</Link>
                  )}
                </div>
              </article>
            );
          })}
          <div className="wa-rm-pie">
            <small>{verMas > 0 ? `${r.otros > 0 ? `Incluye ${plural(r.otros, 'conversación más', 'conversaciones más')} (otros temas)` : ''}${r.otros > 0 && r.no_requiere > 0 ? ' · ' : ''}${r.no_requiere > 0 ? `${plural(r.no_requiere, 'no requiere', 'no requieren')} respuesta, ya fuera de pendientes` : ''}` : ' '}</small>
            <Link href="/comercial/whatsapp">Ver todas en la bandeja</Link>
          </div>
        </section>

        <aside className="wa-rm-lado">
          {esGerencia && (
            <div className="wa-rm-push">
              <span>Aviso al celular · 7:30</span>
              <strong>{avisoTexto ? `Resumen WhatsApp: ${avisoTexto}` : 'Hoy no hay aviso: nada urgente ni cotizaciones pendientes.'}</strong>
              <small>Toque para ver el orden de trabajo. Un solo aviso por mañana, solo si hay algo pendiente.</small>
            </div>
          )}
          <div className="wa-rm-caja">
            <h3>Quién lo recibe</h3>
            <p>Gerencia: todo, en el panel y en el celular (si activó los avisos en Reglas de atención).</p>
            <p>Comercial: solo lo suyo y lo sin asignar, al abrir el panel (sin aviso de noche).</p>
            <small>Lunes a sábado a las 7:30. Domingo no se envía: el lunes cubre desde el sábado.</small>
          </div>
          <div className="wa-rm-caja">
            <h3>Pendiente por persona</h3>
            {r.reparto.length === 0 && <p>Nada pendiente.</p>}
            {r.reparto.map((p) => (
              <div key={p.usuario} className="wa-rm-reparto"><span>{p.usuario}</span><strong>{plural(p.conversaciones, 'conversación', 'conversaciones')}</strong></div>
            ))}
            <small>Los tiempos se miden desde la apertura.</small>
          </div>
          <div className="wa-rm-costo">
            <span>Costo del análisis de este periodo</span>
            <p>{plural(r.conversaciones, 'conversación', 'conversaciones')} · {usd(r.costo_periodo)} · mes: {usd(r.costo_mes)} de {usd(r.limite_mes)}</p>
          </div>
        </aside>
      </div>
    </div>
    </>
  );
}
