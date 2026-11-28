/** Metas del Centro de reportes (en %, como se guardan en configuracion). */
export interface Metas {
  otif_pct: number;
  puntualidad_pct: number;
  expedientes_pct: number;
  senal_pct: number;
}

/** Valores si la migración de metas aún no está aplicada (los mismos que tenía el panel). */
export const METAS_POR_DEFECTO: Metas = { otif_pct: 95, puntualidad_pct: 90, expedientes_pct: 100, senal_pct: 80 };

/** Por debajo de esta cantidad de envíos, la cifra se marca como «pocos datos». */
export const MINIMO_REPRESENTATIVO = 10;
