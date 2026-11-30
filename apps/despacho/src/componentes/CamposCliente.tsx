'use client';
import { useEffect, useRef, useState } from 'react';
import { Req } from './Obligatorio';

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));

/** Código de país del WhatsApp según el país del cliente. */
export const PREFIJO_PAIS: Record<string, string> = { BO: '+591', PE: '+51', CL: '+56' };
const EJEMPLO: Record<string, string> = { BO: '71234567', PE: '987654321', CL: '912345678' };

/** Separa un número guardado en código de país y resto («+59171234567» → «+591», «71234567»). */
function separar(numero: string | undefined, pais: string): { prefijo: string; resto: string } {
  const n = (numero ?? '').trim();
  const conocido = Object.values(PREFIJO_PAIS).sort((a, b) => b.length - a.length).find((p) => n.startsWith(p));
  if (conocido) return { prefijo: conocido, resto: n.slice(conocido.length) };
  return { prefijo: PREFIJO_PAIS[pais] ?? '+591', resto: n };
}

/**
 * Campos del cliente en tres secciones (Datos del cliente; Contacto; Entrega). Sirve para agregar y
 * editar. El WhatsApp muestra el código del país elegido y la ventana de recepción se activa con una casilla.
 */
export default function CamposCliente({ f, conVentana, comerciales }: {
  f?: Fila;
  conVentana: boolean;
  /** Lista de comerciales; solo el administrador la recibe (y solo él asigna el responsable). */
  comerciales?: { id: string; nombre: string }[];
}) {
  const sufijo = f ? `-${f.id}` : '';
  const paisInicial = v(f, 'pais') ?? 'BO';
  const inicial = separar(v(f, 'whatsapp'), paisInicial);
  const desdeInicial = v(f, 'ventana_desde')?.slice(0, 5) ?? '';
  const hastaInicial = v(f, 'ventana_hasta')?.slice(0, 5) ?? '';

  const [pais, setPais] = useState(paisInicial);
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
      setConHorario(Boolean(desdeInicial)); setDesde(desdeInicial); setHasta(hastaInicial);
    };
    formulario.addEventListener('reset', limpiar);
    return () => formulario.removeEventListener('reset', limpiar);
  }, [paisInicial, inicial.prefijo, desdeInicial, hastaInicial]);

  function cambiarPais(p: string) {
    setPais(p);
    setPrefijo(PREFIJO_PAIS[p] ?? prefijo);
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
          <label><span className="etiqueta-campo">NIT / RUC</span>
            <input name="nit_ruc" inputMode="numeric" placeholder={pais === 'PE' ? 'RUC de 11 dígitos' : pais === 'CL' ? 'RUT' : 'NIT'} defaultValue={v(f, 'nit_ruc')} />
          </label>
          <label><span className="etiqueta-campo">País</span>
            <select name="pais" value={pais} onChange={(e) => cambiarPais(e.target.value)}>
              <option value="BO">Bolivia</option><option value="PE">Perú</option><option value="CL">Chile</option>
            </select>
          </label>
        </div>
      </fieldset>

      <fieldset className="seccion-form" aria-labelledby={`sec-contacto${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-contacto${sufijo}`}>Contacto</legend>
          <p>A quién avisar del envío. El WhatsApp recibe el enlace de seguimiento.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-cliente">
          <label className="campo-ancho"><span className="etiqueta-campo">Persona de contacto</span>
            <input name="contacto" autoComplete="off" placeholder="Nombre y cargo" defaultValue={v(f, 'contacto')} />
          </label>
          <label><span className="etiqueta-campo">WhatsApp</span>
            <span className="campo-prefijo">
              <span className="prefijo" aria-hidden="true">{prefijo}</span>
              <input name="whatsapp" inputMode="tel" autoComplete="off" placeholder={EJEMPLO[pais] ?? EJEMPLO.BO}
                defaultValue={inicial.resto} aria-describedby={`ayuda-wa${sufijo}`} aria-label={`WhatsApp (código ${prefijo})`} />
            </span>
            <input type="hidden" name="whatsapp_prefijo" value={prefijo} />
            <span className="ayuda-campo" id={`ayuda-wa${sufijo}`}>Solo el número; el código {prefijo} se agrega solo. Para otro país, escriba el número completo con «+».</span>
          </label>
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
                <label className="casilla">
                  <input type="checkbox" checked={conHorario}
                    onChange={(e) => { setConHorario(e.target.checked); if (!e.target.checked) { setDesde(''); setHasta(''); } }} />
                  <span>Recibe solo en horario fijo <span className="opcional">(hora local del destino)</span></span>
                </label>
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
          </div>
        </fieldset>
      )}
    </>
  );
}
