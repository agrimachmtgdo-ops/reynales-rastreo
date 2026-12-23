'use client';
import { useEffect } from 'react';

/** Lleva al seguimiento del camión indicado en el enlace de una alarma (?camion=). Los enlaces de alarmas no admiten «#». */
export default function IrACamion({ id }: { id: string }) {
  useEffect(() => { document.getElementById(`seguimiento-${id}`)?.scrollIntoView({ block: 'center' }); }, [id]);
  return null;
}
