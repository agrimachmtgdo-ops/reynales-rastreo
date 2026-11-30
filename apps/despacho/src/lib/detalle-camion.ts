// Contenido del globo de un camión en los mapas de Google (solo navegador; texto seguro, sin HTML).
import { ETIQUETA_ETAPA, MARCA } from '@reynales/shared';
import { demoraActiva, estaDetenido, formatoHora, haceCuanto, textoDemora, textoEmergencia, type AsignacionEnVivo } from './tipos';
import { MORADO_DETENIDO } from './colores-flota';
import type { AvanceCamion, RutaDeMision } from './mapa-google';

export function detalleCamion(
  camiones: AsignacionEnVivo[],
  minDetenido: number,
  avanceDe: (id: string) => AvanceCamion | undefined,
  rutaDe: (id: string | null | undefined) => RutaDeMision | undefined,
): HTMLElement {
  const div = document.createElement('div');
  div.style.fontSize = '13px';
  div.style.lineHeight = '1.45';
  camiones.forEach((a, i) => {
    const bloque = document.createElement('div');
    if (i > 0) bloque.style.marginTop = '8px';
    const linea = (texto: string, negrita = false, color?: string) => {
      const el = document.createElement(negrita ? 'strong' : 'span');
      el.textContent = texto;
      if (color) el.style.color = color;
      bloque.appendChild(el);
      bloque.appendChild(document.createElement('br'));
    };
    linea(`${a.vehiculo?.placa ?? '—'} · ${ETIQUETA_ETAPA[a.etapa]}`, true);
    if (estaDetenido(a, Date.now(), minDetenido)) {
      linea(`Detenido: sin moverse ${haceCuanto(a.detenido_desde ?? null).replace('hace ', 'desde hace ')}`, true, MORADO_DETENIDO);
    }
    if (demoraActiva(a)) linea(`Demora avisada por el chofer: ${textoDemora(a.demora_motivo)} (hasta ${formatoHora(a.demora_hasta ?? null)})`, true);
    if (a.emergencia_en) linea(`EMERGENCIA: ${textoEmergencia(a.emergencia_motivo)}`, true, MARCA.rojo);
    if (a.mision) linea(`${a.mision.codigo} → ${a.mision.destino?.nombre ?? ''}`);
    linea(`${a.ultima_velocidad_kmh ?? 0} km/h · posición de ${haceCuanto(a.ultima_senal)} (${formatoHora(a.ultima_senal)})`);
    const av = avanceDe(a.id);
    const ruta = rutaDe(av?.ruta_id);
    if (ruta && av?.avance_pct !== null && av?.avance_pct !== undefined) {
      linea(`${ruta.nombre}: ${av.avance_pct} % · faltan ${Math.round(av.restante_km ?? 0)} km`);
    }
    div.appendChild(bloque);
  });
  return div;
}
