'use client';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { mensajeExcepcion } from '@/lib/errores';
import { leerFactura, type Leida } from '@/lib/gd/lectura/leer';
import { noCuadra, observar, type LineaLeida } from '@/lib/gd/lectura/interpretar';
import { resumenPaginas } from '@/lib/gd/lectura/paginas';
import { enCampo } from '@/lib/gd/textos';
import CampoFecha from '../../(panel)/erp/CampoFecha';
import { comprobarLectura, registrarLeida, type Comparacion, type LineaTexto, type Sugerencia } from '../acciones';
import { subirVersion } from '../subir';
import { kilosDe } from '@/lib/gd/lectura/texto';
import Renglones from './Renglones';

const CONTRASTAR = 'Falta una segunda lectura que diga lo mismo: Contabilidad deberá compararlo con el original antes de validarla.';
const RESULTADO: Record<string, { texto: string; clase: string }> = {
  coinciden: { texto: 'El QR y el texto dicen el mismo CUF.', clase: 'ok' },
  incompleto: { texto: 'El CUF parece incompleto: su final no tiene los 15 caracteres habituales. Compárelo con el que está debajo del número de factura y corríjalo. Así como está, no se podrá validar.', clase: 'error' },
  solo_qr: { texto: `El CUF salió solo del QR. ${CONTRASTAR}`, clase: 'espera' },
  solo_texto: { texto: `El CUF salió solo del texto: no se encontró el código QR. ${CONTRASTAR}`, clase: 'espera' },
  solo_ocr: { texto: `El CUF salió de reconocer las letras de la imagen: no se encontró el código QR. ${CONTRASTAR}`, clase: 'espera' },
  distintas: { texto: 'Las lecturas del CUF no coinciden. Puede registrarla, pero quedará provisional hasta que se compruebe con el original.', clase: 'error' },
  qr_contradice: { texto: 'El QR se contradice: su NIT o su número no son los de su propio CUF. Puede registrarla, pero quedará provisional hasta que se compruebe con el original.', clase: 'error' },
  varias: { texto: 'El archivo trae más de una factura. Cargue cada factura por separado.', clase: 'error' },
  ninguna: { texto: 'No se pudo leer el CUF. Escríbalo como aparece en la factura; quedará provisional si no se comprueba.', clase: 'error' },
};
const MERCADO: Record<string, string> = { nacional: 'venta nacional', exportacion: 'exportación' };
const aTexto = (x: LineaLeida, s: Sugerencia): LineaTexto => ({ clase: s?.clase ?? x.clase, codigo: x.codigo, descripcion: x.descripcion, producto_id: s?.producto_id ?? '', unidad: x.unidad, cantidad: enCampo(x.cantidad), kg_unidad: kilosDe(x.unidad) || enCampo(s?.kg_unidad), precio: enCampo(x.precio), descuento: x.descuento ? enCampo(x.descuento) : '', importe: enCampo(x.importe) });

/**
 * Lee la factura en este equipo, muestra lo leído para que la persona lo confirme y la registra. El archivo no sale del equipo para leerse;
 * se guarda solo si el depósito ya recibe originales.
 */
export default function LeerFactura({ expediente, exportacion, productos, recibe }: { expediente: string; exportacion: boolean; productos: { id: string; nombre: string }[]; recibe: boolean }) {
  const router = useRouter();
  const [fase, setFase] = useState<string | null>(null);
  const [aviso, setAviso] = useState<{ ok: boolean; texto: string } | null>(null);
  const [l, setL] = useState<{ archivo: File; r: Leida; c: Comparacion; s: Sugerencia[] } | null>(null);

  async function leer(archivo?: File) {
    setAviso(null); setL(null);
    if (!archivo) return;
    if (archivo.size > 20 * 1024 * 1024) return setAviso({ ok: false, texto: 'El archivo pesa más de 20 MB.' });
    try {
      setFase('Leyendo…');
      const r = await leerFactura(archivo, setFase);
      const x = await comprobarLectura(expediente, r.lecturas, r.datos.lineas.map(({ codigo, descripcion, unidad }) => ({ codigo, descripcion, unidad })));
      if (!x.comparacion) return setAviso({ ok: false, texto: x.error ?? 'No se pudo comprobar.' });
      setL({ archivo, r, c: x.comparacion, s: x.sugerencias ?? [] });
    } catch (e) { setAviso({ ok: false, texto: mensajeExcepcion(e, 'No se pudo leer el archivo. Puede registrar la factura a mano.') }); } finally { setFase(null); }
  }
  async function registrar(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault(); if (!l) return;
    const d = new FormData(e.currentTarget); setAviso(null);
    try {
      setFase('Registrando…');
      const campos = Object.fromEntries(Object.entries(l.r.datos).filter(([k, v]) => !['cufs', 'gastos', 'notas'].includes(k) && v !== '' && v !== null));
      d.set('lecturas', JSON.stringify(l.r.lecturas.map((x) => (x.metodo === 'qr' ? x : { ...x, campos })))); d.set('archivo_leido', JSON.stringify({ sha256: l.r.sha256, paginas: l.r.paginas.length, detalle: l.r.paginas, lineas: l.r.datos.lineas }));
      const r = await registrarLeida(d); let texto = r.mensaje;
      if (r.ok && r.documento && recibe) { const s = await subirVersion({ archivo: l.archivo, documento: r.documento, expediente, variante: 'original_digital', motivo: '' }, setFase); texto += ` ${s.mensaje}`; }
      setAviso({ ok: r.ok, texto }); if (r.ok) { setL(null); router.refresh(); }
    } catch (x) { setAviso({ ok: false, texto: mensajeExcepcion(x, 'No se pudo registrar la factura.') }); } finally { setFase(null); }
  }
  const d = l?.r.datos; const res = l ? RESULTADO[l.c.estado] : null; const rep = l?.c.repetida; const otra = l?.c.mercado && l.c.mercado_expediente !== 'pendiente' && l.c.mercado !== l.c.mercado_expediente;
  const cuentas = d ? [...observar(d), ...noCuadra(d)] : []; const anula = d?.documento === 'anulacion'; const hojas = l ? resumenPaginas(l.r.paginas) : null;
  const texto = (k: string, etiqueta: string, v: string, max: number, clase = '') => <label className={`erp-campo ${clase}`}>{etiqueta}<input name={k} maxLength={max} defaultValue={v} autoComplete="off" className={k === 'cuf' ? 'gd-cuf' : undefined} /></label>;
  const monto = (k: string, etiqueta: string, v: number | null) => <label className="erp-campo">{etiqueta}<input name={k} inputMode="decimal" maxLength={20} defaultValue={enCampo(v)} autoComplete="off" /></label>;
  return (
    <section className="erp-tarjeta gd-leer">
      <h2>Leer una factura del SIN</h2>
      <label className="erp-campo">PDF o foto de la factura<input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp" disabled={!!fase} onChange={(e) => { const a = e.target.files?.[0]; void leer(a); e.target.value = ''; }} />
        <small>Se lee en este equipo, sin enviarla a ningún servicio. {recibe ? 'Al registrarla se guarda el original.' : 'Se guardan los datos; el original no se guarda mientras el depósito siga cerrado.'}</small></label>
      {fase ? <p role="status" className="ayuda">{fase}</p> : null}
      {aviso ? <div role="status" className={aviso.ok ? 'mensaje-ok' : 'mensaje-error'}>{aviso.texto}</div> : null}
      {l && d && anula ? <div className="erp-aviso espera" role="status"><strong>{l.archivo.name}</strong> es un respaldo de anulación, no una factura: no se registra como venta. {rep ? <>{rep.identica ? 'Corresponde a una factura ' : 'Posible coincidencia, pendiente de revisión, con una factura '}{rep.visible ? <>registrada en <a href={`/expedientes/${rep.expediente_id}?ver=facturas`}>{rep.codigo}</a></> : 'registrada en otro expediente'}. {rep.identica ? 'El CUF está completo y es idéntico: cargue ahí este archivo como su respaldo. La anulación se anota aparte, después de comprobarla ante el SIN.' : 'No se comprobó que el CUF esté completo y sea idéntico: compárelos letra por letra con los originales antes de cargarlo ahí.'}</> : l.c.cuf ? 'Su CUF no es el de ninguna factura registrada.' : 'No se pudo leer el CUF: compárelo con el original para saber a qué factura corresponde.'}</div> : null}
      {l && d && res && !anula ? (
        <form onSubmit={registrar} key={l.r.sha256}>
          <p><strong>{l.archivo.name}</strong></p>
          {rep ? <p className="erp-aviso error" role="alert">Esa factura ya está registrada{rep.visible ? <> en <a href={`/expedientes/${rep.expediente_id}?ver=facturas`}>{rep.codigo}</a></> : ' en otro expediente'} (mismo NIT y CUF). No se registra otra vez.</p>
            : <p className={`erp-aviso ${res.clase}`}>{res.texto}{l.c.mercado ? ` Es una factura de ${MERCADO[l.c.mercado]}.` : ''}</p>}
          {l.c.estado === 'distintas' ? <dl className="gd-datos">{([['CUF del QR', l.c.qr], ['CUF del texto', l.c.texto], ['Otra lectura', l.c.otro]] as const).map(([k, v]) => (v ? <div key={k}><dt>{k}</dt><dd className="gd-cuf">{v}</dd></div> : null))}</dl> : null}
          {hojas ? <p className={hojas.parcial ? 'erp-aviso error' : 'ayuda'} role={hojas.parcial ? 'alert' : undefined}>{hojas.texto}{hojas.parcial ? ' No se podrá validar hasta que Contabilidad compare lo que falta.' : ''}</p> : null}
          {otra ? <p className="erp-aviso error" role="alert">Es una factura de {MERCADO[l.c.mercado!]} y este expediente es {l.c.mercado_expediente === 'nacional' ? 'una venta nacional' : 'una exportación'}. Revise si corresponde aquí.</p> : null}
          {[...l.r.avisos, l.r.paginas.some((p) => p.clase === 'escaneada') ? 'Hay datos que se reconocieron de una imagen. Revise cada uno.' : '', ...cuentas].filter(Boolean).map((x) => <p key={x} className="erp-aviso espera">{x}</p>)}
          {rep ? null : <>
            <div className="erp-rejilla tres">
              {texto('cuf', 'Código de autorización (CUF)', l.c.cuf ?? '', 200, 'ancho')}
              {texto('emisor_nit', 'NIT del emisor', d.emisor_nit, 13)}{texto('numero', 'Número de factura', d.numero, 30)}<CampoFecha nombre="fecha_emision" etiqueta="Fecha de emisión" valor={d.fecha_emision || null} obligatorio={false} />
              {texto('comprador', 'Comprador', d.comprador, 200, 'doble')}{texto('comprador_nit', 'NIT o documento del comprador', d.comprador_nit, 30)}
              <label className="erp-campo">Moneda<select name="moneda" defaultValue={d.moneda || (exportacion ? 'USD' : 'BOB')}><option value="BOB">Bolivianos (BOB)</option><option value="USD">Dólares (USD)</option></select></label>
              {monto('total', 'Total', d.total)}{monto('descuento', 'Descuento de la factura', d.descuento)}
              {exportacion || d.mercaderia !== null ? <>{monto('mercaderia', 'Mercadería', d.mercaderia)}{monto('flete_nacional', 'Flete nacional', d.flete_nacional)}{monto('flete_internacional', 'Flete internacional', d.flete_internacional)}{monto('otros_gastos', 'Otros gastos', d.otros_gastos)}{monto('tipo_cambio', 'Tipo de cambio', d.tipo_cambio)}{monto('total_bob', 'Total en bolivianos', d.total_bob)}{texto('incoterm', 'Incoterm', d.incoterm, 20)}</> : null}
            </div>
            <Renglones iniciales={d.lineas.map((x, i) => aTexto(x, l.s[i] ?? null))} productos={productos} />
            <input type="hidden" name="expediente" value={expediente} />
            <button className="boton" disabled={!!fase || l.c.estado === 'varias'}>{fase ?? 'Registrar factura'}</button></>}
        </form>) : null}
    </section>
  );
}
