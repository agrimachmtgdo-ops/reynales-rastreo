'use client';
import { useEffect, useRef, useState } from 'react';
import { Req } from './Obligatorio';
import CampoTelefono, { separarTelefono } from './CampoTelefono';
import SelectorPais from './SelectorPais';
import { direccionConCiudad } from '@/lib/cotizaciones';
import { documentoTributario, ejemploDocumento, nombrePais, prefijoTelefonoPais } from '@/lib/paises';

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));

/**
 * Campos del cliente en tres secciones (Datos del cliente; Contacto; Entrega). Sirve para agregar y
 * editar. El WhatsApp muestra el código del país elegido y la ventana de recepción se activa con una casilla.
 */
const DIAS = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];

export default function CamposCliente({ f, conVentana, conDias = false, conDireccion = false, conCiudad = false, comerciales }: {
  f?: Fila;
  conVentana: boolean;
  /** La base ya tiene los días de recepción del cliente (Nuevo pedido · paso 3). */
  conDias?: boolean;
  /** La base ya tiene la dirección del cliente (V1b): sale en la proforma y el contrato. */
  conDireccion?: boolean;
  /** La base ya tiene la ciudad del cliente (ficha con ciudad, 2026-12-12): sale junto a la dirección. */
  conCiudad?: boolean;
  /** Lista de comerciales; solo el administrador la recibe (y solo él asigna el responsable). */
  comerciales?: { id: string; nombre: string }[];
}) {
  const sufijo = f ? `-${f.id}` : '';
  const paisInicial = v(f, 'pais') ?? 'BO';
  const inicial = separarTelefono(v(f, 'whatsapp'), prefijoTelefonoPais(paisInicial) || '+591');
  const desdeInicial = v(f, 'ventana_desde')?.slice(0, 5) ?? '';
  const hastaInicial = v(f, 'ventana_hasta')?.slice(0, 5) ?? '';

  const [pais, setPais] = useState(paisInicial);
  const [direccion, setDireccion] = useState(v(f, 'direccion') ?? '');
  const [ciudad, setCiudad] = useState(v(f, 'ciudad') ?? '');
  const [prefijo, setPrefijo] = useState(inicial.prefijo);
  const [conHorario, setConHorario] = useState(Boolean(desdeInicial));
  const [desde, setDesde] = useState(desdeInicial);
  const [hasta, setHasta] = useState(hastaInicial);
  const raiz = useRef<HTMLFieldSetElement>(null);

  // Si el formulario se limpia después de guardar, volver a los valores iniciales.
  useEffect(() => {
    const formulario = raiz.current?.form;
    if (!formulario) return;
    const limpiar = () => {
      setPais(paisInicial); setPrefijo(inicial.prefijo);
      setDireccion(v(f, 'direccion') ?? ''); setCiudad(v(f, 'ciudad') ?? '');
      setConHorario(Boolean(desdeInicial)); setDesde(desdeInicial); setHasta(hastaInicial);
    };
    formulario.addEventListener('reset', limpiar);
    return () => formulario.removeEventListener('reset', limpiar);
  }, [paisInicial, inicial.prefijo, desdeInicial, hastaInicial, f]);

  function cambiarPais(p: string) {
    setPais(p);
    setPrefijo(prefijoTelefonoPais(p) || prefijo);
  }

  return (
    <>
      <fieldset className="seccion-form" ref={raiz} aria-labelledby={`sec-datos${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-datos${sufijo}`}>Datos del cliente</legend>
          <p>Cómo aparece el cliente en pedidos, misiones, documentos y reportes.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label className="campo-ancho"><span className="etiqueta-campo">Razón social <Req /></span>
            <input name="razon_social" required placeholder="Ej. Molinos del Sur S.A.C." defaultValue={v(f, 'razon_social')} />
          </label>
          <label><span className="etiqueta-campo">País</span>
            <SelectorPais valor={pais} alCambiar={cambiarPais} />
          </label>
          {conCiudad && (
            <label><span className="etiqueta-campo">Ciudad</span>
              <input name="ciudad" maxLength={80} autoComplete="off" placeholder="Ej. Pereira, Risaralda" value={ciudad} onChange={(e) => setCiudad(e.target.value)} aria-describedby={`ayuda-ciudad${sufijo}`} />
              <span className="ayuda-campo" id={`ayuda-ciudad${sufijo}`}>La proforma y el contrato la piden: sale junto a la dirección del comprador.</span>
            </label>
          )}
          <label><span className="etiqueta-campo">{documentoTributario(pais)}</span>
            <input name="nit_ruc" autoComplete="off" placeholder={ejemploDocumento(pais)} defaultValue={v(f, 'nit_ruc')} />
          </label>
          {conDireccion && (
            <label className="campo-ancho"><span className="etiqueta-campo">Dirección</span>
              <input name="direccion" maxLength={200} placeholder={conCiudad ? 'Ej. Jr. Independencia 214, bodega 3' : 'Ej. Jr. Independencia 214, Desaguadero, Puno'}
                value={direccion} onChange={(e) => setDireccion(e.target.value)} />
              {conCiudad && <span className="ayuda-campo">Calle, número y bodega. La ciudad y el país van en sus propios campos.</span>}
            </label>
          )}
          {conCiudad && (direccion.trim() || ciudad.trim()) && (
            <p className="campo-ancho asi-sale-direccion" aria-live="polite">
              <span>Así sale en la proforma</span>
              {[direccionConCiudad(direccion, ciudad), nombrePais(pais)].filter(Boolean).join(', ')}
            </p>
          )}
        </div>
      </fieldset>

      <fieldset className="seccion-form" aria-labelledby={`sec-contacto${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-contacto${sufijo}`}>Contacto</legend>
          <p>A quién avisar del envío. El WhatsApp recibe el enlace de seguimiento.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          {f ? (
            // Corrección 1: al editar, la persona y el WhatsApp son los del contacto principal (se cambian en «Contactos»).
            <div className="campo-ancho contacto-principal-cliente">
              <span className="etiqueta-campo">Contacto principal</span>
              <span>{[v(f, 'contacto'), v(f, 'whatsapp')].filter(Boolean).join(' · ') || 'Sin contacto principal'}</span>
              <span className="ayuda-campo">Los teléfonos de WhatsApp se guardan solo en «Contactos», más abajo. Aquí se muestra el principal.</span>
            </div>
          ) : (
            <>
              <label className="campo-ancho"><span className="etiqueta-campo">Persona de contacto</span>
                <input name="contacto" autoComplete="off" placeholder="Nombre y cargo" />
              </label>
              <label><span className="etiqueta-campo">WhatsApp</span>
                <CampoTelefono name="whatsapp" prefijo={prefijo} ayudaId={`ayuda-wa${sufijo}`} etiqueta="WhatsApp" />
                <span className="ayuda-campo" id={`ayuda-wa${sufijo}`}>Solo el número; el código {prefijo} se agrega solo. Queda como contacto principal del cliente.</span>
              </label>
            </>
          )}
          <label><span className="etiqueta-campo">Correo</span>
            <input name="correo" type="email" autoComplete="off" placeholder="nombre@empresa.com" defaultValue={v(f, 'correo')} />
          </label>
        </div>
      </fieldset>

      {(conVentana || comerciales) && (
        <fieldset className="seccion-form" aria-labelledby={`sec-entrega${sufijo}`}>
          <div className="seccion-titulo">
            <legend id={`sec-entrega${sufijo}`}>Entrega</legend>
            <p>Quién atiende al cliente y en qué horario recibe la carga.</p>
          </div>
          <div className="seccion-campos rejilla rejilla-cliente">
            {comerciales && (
              <label><span className="etiqueta-campo">Comercial responsable</span>
                <select name="comercial_id" defaultValue={v(f, 'comercial_id') ?? ''}>
                  <option value="">Sin asignar</option>
                  {comerciales.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                </select>
              </label>
            )}
            {conVentana && (
              <div className="campo-ancho ventana-recepcion">
                <div className="grupo-segmento">
                  <span className="etiqueta-campo" id={`et-horario${sufijo}`}>Horario de recepción</span>
                  <div className="segmento-opciones" role="radiogroup" aria-labelledby={`et-horario${sufijo}`}>
                    <label><input type="radio" name="horario_modo" value="todo" checked={!conHorario}
                      onChange={() => { setConHorario(false); setDesde(''); setHasta(''); }} /><span>Todo el día</span></label>
                    <label><input type="radio" name="horario_modo" value="fijo" checked={conHorario}
                      onChange={() => setConHorario(true)} /><span>Horario fijo <span className="opcional">(hora local)</span></span></label>
                  </div>
                </div>
                <input type="hidden" name="recepcion_resumen" value={conHorario ? (desde && hasta ? `${desde} – ${hasta}` : 'Horario fijo (falta la hora)') : 'Todo el día'} />
                <div className="ventana-horas" hidden={!conHorario}>
                  <label><span className="etiqueta-campo">Desde</span>
                    <input name="ventana_desde" type="time" value={desde} onChange={(e) => setDesde(e.target.value)} required={conHorario} />
                  </label>
                  <span className="ventana-guion" aria-hidden="true">a</span>
                  <label><span className="etiqueta-campo">Hasta</span>
                    <input name="ventana_hasta" type="time" value={hasta} onChange={(e) => setHasta(e.target.value)} required={conHorario} />
                  </label>
                </div>
                <span className="ayuda-campo">Con horario fijo, la puntualidad (OTIF) de este cliente se mide por hora; sin horario, por día.</span>
              </div>
            )}
            {conDias && (
              <fieldset className="campo-ancho dias-recepcion-campo">
                <legend className="etiqueta-campo">Días en que recibe</legend>
                <input type="hidden" name="dias_recepcion_enviado" value="si" />
                <div className="dias-recepcion">
                  {DIAS.map((d, i) => (
                    <label key={d}>
                      <input type="checkbox" name="dias_recepcion" value={i + 1}
                        defaultChecked={Array.isArray(f?.dias_recepcion) ? (f.dias_recepcion as number[]).includes(i + 1) : i < 6} />
                      {d}
                    </label>
                  ))}
                </div>
                <span className="ayuda-campo">Con esto, el pedido avisa si la fecha límite cae en un día en que no recibe. Por defecto, lunes a sábado.</span>
              </fieldset>
            )}
          </div>
        </fieldset>
      )}
    </>
  );
}
