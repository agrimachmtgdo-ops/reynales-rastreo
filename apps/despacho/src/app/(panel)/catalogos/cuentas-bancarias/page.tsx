import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import IconoTrazo, { ICONO_LAPIZ, ICONO_MAS, ICONO_VOLVER } from '@/componentes/IconoTrazo';
import FormularioAccion from '@/componentes/FormularioAccion';
import FormularioCatalogo, { type ConfigResumen } from '@/componentes/FormularioCatalogo';
import { Req } from '@/componentes/Obligatorio';
import { inicialesCliente, tono } from '@/lib/pedidos';
import { guardarCuentaBancaria } from './acciones';

export const dynamic = 'force-dynamic';

interface Cuenta {
  id: string; banco: string; moneda: 'USD' | 'BOB'; tipo: 'corriente' | 'ahorro'; ultimos4: string;
  titular: string | null; uso: keyof typeof USO; activa: boolean;
}

const MONEDA = { USD: 'Dólares (USD)', BOB: 'Bolivianos (Bs)' } as const;
const MONEDA_CORTA = { USD: 'USD', BOB: 'Bs' } as const;
const TIPO = { corriente: 'Cuenta corriente', ahorro: 'Caja de ahorro' } as const;
// ERP · E1: Tesorería agrega «Cobros y pagos» y «Solo pagos»; se muestran aquí para no perder el valor al guardar.
const USO = { cobros: 'Recibe pagos de clientes', cobros_pagos: 'Cobros y pagos', pagos: 'Solo pagos', otro: 'Otro uso' } as const;
const RUTA = '/catalogos/cuentas-bancarias';
const fecha = (d: string) => d.split('-').reverse().join('/');

const GUARDADO: Record<string, string> = {
  agregada: 'Cuenta agregada. Ya se ofrece al registrar abonos.',
  corregida: 'Cuenta guardada.',
  desactivada: 'Cuenta desactivada. Ya no se ofrece al registrar abonos; su historial se conserva.',
  reactivada: 'Cuenta reactivada.',
};

const ICONO_CANDADO = 'M7 11V7a5 5 0 0 1 10 0v4M5 11h14v10H5z';
const ICONO_TARJETA = 'M3 6h18v12H3zM3 10h18M7 15h4';

/** Segmento de opciones con radios (mismo estilo que el horario de recepción del cliente). */
function Segmento({ nombre, etiqueta, opciones, valor, obligatorio }: {
  nombre: string; etiqueta: string; opciones: Record<string, string>; valor: string; obligatorio?: boolean;
}) {
  const id = `et-${nombre}`;
  return (
    <div className="grupo-segmento">
      <span className="etiqueta-campo" id={id}>{etiqueta}{obligatorio && <> <Req /></>}</span>
      <div className="segmento-opciones segmento-cuenta" role="radiogroup" aria-labelledby={id}>
        {Object.entries(opciones).map(([v, t]) => (
          <label key={v}><input type="radio" name={nombre} value={v} defaultChecked={v === valor} /><span>{t}</span></label>
        ))}
      </div>
    </div>
  );
}

/** Tarjetas numeradas del formulario (alta y edición). Solo se guardan los 4 últimos dígitos. */
function CamposCuenta({ c }: { c?: Cuenta }) {
  return (
    <>
      <fieldset className="seccion-form" aria-labelledby="sec-cuenta-banco">
        <div className="seccion-titulo">
          <legend id="sec-cuenta-banco">Banco y número</legend>
          <p>Así aparece la cuenta al registrar un abono.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cuenta">
          <label><span className="etiqueta-campo">Banco <Req /></span>
            <input name="banco" required maxLength={80} defaultValue={c?.banco} placeholder="Ej. Banco Fortaleza S.A." autoFocus={!c} />
          </label>
          <label><span className="etiqueta-campo">4 últimos dígitos <Req /></span>
            <span className="campo-digitos">
              <span aria-hidden="true">••••</span>
              <input name="ultimos4" required inputMode="numeric" maxLength={30} defaultValue={c?.ultimos4} placeholder="1831" />
            </span>
            <span className="ayuda-campo">Si pega el número completo, se guardan solo los 4 últimos.</span>
          </label>
          <Segmento nombre="moneda" etiqueta="Moneda" opciones={MONEDA} valor={c?.moneda ?? 'USD'} obligatorio />
          <Segmento nombre="tipo" etiqueta="Tipo de cuenta" opciones={TIPO} valor={c?.tipo ?? 'corriente'} />
        </div>
      </fieldset>
      <fieldset className="seccion-form" aria-labelledby="sec-cuenta-titular">
        <div className="seccion-titulo">
          <legend id="sec-cuenta-titular">Titular y uso</legend>
          <p>A nombre de quién está y para qué se usa.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cuenta">
          <label><span className="etiqueta-campo">Titular</span>
            <input name="titular" maxLength={120} defaultValue={c?.titular ?? ''} placeholder="A nombre de quién está la cuenta" />
            <span className="ayuda-campo">Opcional. Ayuda a confirmar el depósito con el cliente.</span>
          </label>
          <Segmento nombre="uso" etiqueta="Uso" opciones={USO} valor={c?.uso ?? 'cobros'} />
        </div>
      </fieldset>
      {c && (
        <fieldset className="seccion-form" aria-labelledby="sec-cuenta-estado">
          <div className="seccion-titulo">
            <legend id="sec-cuenta-estado">Estado</legend>
            <p>Una cuenta que ya no se usa se desactiva; no se borra, para conservar el historial de abonos.</p>
          </div>
          <div className="seccion-campos">
            <Segmento nombre="activa" etiqueta="¿Se ofrece al registrar abonos?" opciones={{ on: 'Activa', off: 'Inactiva' }} valor={c.activa ? 'on' : 'off'} />
          </div>
        </fieldset>
      )}
    </>
  );
}

/** Catálogos → Cuentas bancarias: cuentas de la empresa que reciben pagos de clientes (Cobranzas C1a). */
export default async function PaginaCuentasBancarias({ searchParams }: {
  searchParams: Promise<{ nueva?: string; editar?: string; guardado?: string }>;
}) {
  const sinAcceso = await avisoSinAcceso('/catalogos/cuentas-bancarias');
  if (sinAcceso) return sinAcceso;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const [{ data, error }, { data: abonos }] = await Promise.all([
    supabase.from('cuentas_bancarias')
      .select('id, banco, moneda, tipo, ultimos4, titular, uso, activa').eq('clase', 'banco').order('activa', { ascending: false }).order('banco'),
    // Último abono por cuenta (solo los que el usuario puede ver).
    supabase.from('cxc_abonos').select('cuenta_id, fecha_valor')
      .not('cuenta_id', 'is', null).neq('estado', 'anulado').order('fecha_valor', { ascending: false }).limit(2000),
  ]);
  const cuentas = (data ?? []) as Cuenta[];
  const ultimoAbono = new Map<string, string>();
  for (const a of (abonos ?? []) as { cuenta_id: string; fecha_valor: string }[]) {
    if (!ultimoAbono.has(a.cuenta_id)) ultimoAbono.set(a.cuenta_id, a.fecha_valor);
  }
  const edita = permisos.gestionaCobranzas;
  const aviso = !permisos.veCobranzas
    ? 'Las cuentas bancarias las ven administración, gerencia, tesorería y comercial.'
    : error ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : null;

  const editando = edita && !aviso ? cuentas.find((c) => c.id === sp.editar) : undefined;
  const creando = edita && !aviso && !editando && sp.nueva === '1';

  // ---- Nueva o editar: vista propia con tarjetas numeradas y resumen lateral ----
  if (editando || creando) {
    const resumen: ConfigResumen = {
      nombre: 'banco',
      sinNombre: 'Banco sin anotar',
      sub: ['tipo', 'titular'],
      destacado: { campo: 'ultimos4', prefijo: '•••• •••• ', vacio: '•••• •••• ····' },
      clase: 'resumen-cuenta-bancaria',
      textos: { moneda: MONEDA, tipo: TIPO, uso: USO, activa: { on: 'Activa', off: 'Inactiva' } },
      filas: [
        { etiqueta: 'Moneda', campo: 'moneda', resaltar: true },
        { etiqueta: 'Uso', campo: 'uso' },
        ...(editando ? [{ etiqueta: 'Estado', campo: 'activa' }] : []),
      ],
      control: [
        { texto: 'Banco anotado', campos: ['banco'] },
        { texto: '4 últimos dígitos', campos: ['ultimos4'] },
        { texto: 'Moneda elegida', campos: ['moneda'] },
        { texto: 'Titular', campos: ['titular'], opcional: true },
      ],
    };
    return (
      <>
      <AvisoLectura />
      <div className="pagina-catalogos pagina-edicion-catalogo">
        <CabeceraCatalogo
          activa="cuentas"
          paso={editando ? 'Editar' : 'Nueva'}
          titulo={editando ? `${editando.banco} · •••• ${editando.ultimos4}` : 'Nueva cuenta bancaria'}
          descripcion={editando ? 'Corrija un dato o desactive la cuenta si ya no se usa.' : 'Una cuenta de la empresa donde los clientes depositan sus pagos.'}
          acciones={<Link className="boton secundario" href={RUTA}><IconoTrazo d={ICONO_VOLVER} />Volver a la lista</Link>}
        />
        <FormularioCatalogo
          key={editando?.id ?? 'nueva'}
          accion={guardarCuentaBancaria.bind(null, editando?.id ?? null)}
          boton={editando ? 'Guardar cambios' : 'Agregar cuenta'}
          cancelar={RUTA}
          lateral={resumen}
        >
          <CamposCuenta c={editando} />
        </FormularioCatalogo>
      </div>
      </>
    );
  }

  const activas = cuentas.filter((c) => c.activa);
  const inactivas = cuentas.filter((c) => !c.activa);
  const enUsd = activas.filter((c) => c.moneda === 'USD').length;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-catalogos pagina-cuentas-bancarias">
      <CabeceraCatalogo
        activa="cuentas"
        titulo="Cuentas bancarias"
        descripcion="Cuentas de la empresa donde depositan los clientes. Cada abono se registra a una de ellas."
        acciones={edita && !aviso && cuentas.length > 0 ? <Link className="boton" href={`${RUTA}?nueva=1`}><IconoTrazo d={ICONO_MAS} />Nueva cuenta</Link> : undefined}
      />
      {aviso ? <div className="mensaje-error">{aviso}</div> : (
        <>
          {sp.guardado && GUARDADO[sp.guardado] && <div role="status" className="mensaje-ok">{GUARDADO[sp.guardado]}</div>}

          {cuentas.length === 0 ? (
            <section className="tarjeta vacio-cuentas">
              <span className="icono-vacio-cuentas" aria-hidden="true"><IconoTrazo d={ICONO_TARJETA} tamano={30} /></span>
              <h2>Todavía no hay cuentas bancarias</h2>
              <p>Agregue las cuentas de la empresa donde depositan los clientes. Sin al menos una cuenta activa no se pueden registrar abonos por depósito o transferencia.</p>
              {edita
                ? <Link className="boton" href={`${RUTA}?nueva=1`}><IconoTrazo d={ICONO_MAS} />Agregar la primera cuenta</Link>
                : <p className="texto-suave">Las agrega administración, gerencia o tesorería.</p>}
              <small className="nota-candado"><IconoTrazo d={ICONO_CANDADO} tamano={14} />Por seguridad se guardan solo los 4 últimos dígitos.</small>
            </section>
          ) : (
            <>
              <div className="barra-cuentas">
                <div className="conteo-cuentas">
                  <h2>{activas.length === 1 ? '1 cuenta activa' : `${activas.length} cuentas activas`}</h2>
                  {enUsd > 0 && <span className="chip-moneda moneda-usd">{enUsd} en USD</span>}
                  {activas.length - enUsd > 0 && <span className="chip-moneda moneda-bob">{activas.length - enUsd} en Bs</span>}
                </div>
                <small className="nota-candado"><IconoTrazo d={ICONO_CANDADO} tamano={14} />Por seguridad se guardan solo los 4 últimos dígitos</small>
              </div>

              {activas.length === 0 ? (
                <p className="vacio-catalogo">No hay cuentas activas. Reactive una de abajo o agregue una nueva.</p>
              ) : (
                <ul className="rejilla-cuentas">
                  {activas.map((c) => {
                    const ultimo = ultimoAbono.get(c.id);
                    return (
                      <li key={c.id} className="tarjeta-cuenta">
                        <div className="cabeza-cuenta">
                          <span className={`inicial-cliente inicial-banco tono-${tono(c.banco)}`} aria-hidden="true">{inicialesCliente(c.banco)}</span>
                          <span className="nombre-cuenta"><strong>{c.banco}</strong><small>{TIPO[c.tipo]}</small></span>
                          <span className={`chip-moneda moneda-${c.moneda.toLowerCase()}`}>{MONEDA_CORTA[c.moneda]}</span>
                        </div>
                        <div className="numero-cuenta">
                          <span>Número de cuenta</span>
                          <strong aria-label={`terminada en ${c.ultimos4}`}>•••• •••• {c.ultimos4}</strong>
                        </div>
                        <dl className="datos-cuenta">
                          <div><dt>Titular</dt><dd className={c.titular ? undefined : 'vacio'}>{c.titular ?? 'Sin titular anotado'}</dd></div>
                          <div><dt>Uso</dt><dd>{USO[c.uso]}</dd></div>
                          <div><dt>Último abono</dt><dd className={ultimo ? undefined : 'vacio'}>{ultimo ? fecha(ultimo) : 'Sin abonos todavía'}</dd></div>
                        </dl>
                        <div className="pie-cuenta">
                          <span className="estado-cuenta">Activa</span>
                          {edita && (
                            <Link href={`${RUTA}?editar=${c.id}`} className="boton secundario boton-chico boton-editar" aria-label={`Editar cuenta ${c.banco} terminada en ${c.ultimos4}`}>
                              <IconoTrazo d={ICONO_LAPIZ} tamano={16} />Editar
                            </Link>
                          )}
                        </div>
                      </li>
                    );
                  })}
                </ul>
              )}

              {inactivas.length > 0 && (
                <details className="tarjeta cuentas-inactivas" open={activas.length === 0}>
                  <summary>
                    <strong>Cuentas inactivas</strong>
                    <small>{inactivas.length} · ya no se ofrecen al registrar abonos; se conservan por el historial</small>
                  </summary>
                  <ul>
                    {inactivas.map((c) => (
                      <li key={c.id}>
                        <span className="inicial-cliente inicial-banco inactiva" aria-hidden="true">{inicialesCliente(c.banco)}</span>
                        <span className="dato-inactiva">{c.banco} · {TIPO[c.tipo]} · {MONEDA_CORTA[c.moneda]} · •••• {c.ultimos4}</span>
                        <span className="estado-cuenta inactiva">Inactiva</span>
                        {edita && (
                          <FormularioAccion accion={guardarCuentaBancaria.bind(null, c.id)} boton="Reactivar" claseBoton="boton-texto verde" clase="form-reactivar">
                            <input type="hidden" name="banco" value={c.banco} />
                            <input type="hidden" name="moneda" value={c.moneda} />
                            <input type="hidden" name="ultimos4" value={c.ultimos4} />
                            <input type="hidden" name="tipo" value={c.tipo} />
                            <input type="hidden" name="titular" value={c.titular ?? ''} />
                            <input type="hidden" name="uso" value={c.uso} />
                            <input type="hidden" name="activa" value="on" />
                            <input type="hidden" name="origen" value="reactivar" />
                          </FormularioAccion>
                        )}
                      </li>
                    ))}
                  </ul>
                </details>
              )}
            </>
          )}
        </>
      )}
    </div>
    </>
  );
}
