'use client';
import Marco, { Titulo } from './Marco';

/** La pantalla existe antes que su base: se dice, no se simula. */
export default function SinBase({ vista, titulo }: { vista: 4 | 6; titulo: string }) {
  return <Marco vista={vista}><Titulo texto={titulo} actividad={false} /><article><h2>Pendiente de habilitar</h2><p>Esta pantalla necesita la actualización de la base de datos de Análisis, que todavía no está instalada. Lo registrado hasta hoy sigue disponible en Producto terminado e Historial.</p></article></Marco>;
}
