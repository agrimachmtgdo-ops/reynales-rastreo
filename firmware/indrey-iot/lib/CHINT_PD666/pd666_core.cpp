#include "pd666_core.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

namespace pd666 {

const char *textoResultado(Resultado r) {
  switch (r) {
    case Resultado::Ok: return "ok";
    case Resultado::SinRespuesta: return "sin respuesta";
    case Resultado::Corta: return "respuesta corta";
    case Resultado::CrcMalo: return "CRC incorrecto";
    case Resultado::OtroEsclavo: return "respondio otra direccion";
    case Resultado::Excepcion: return "excepcion Modbus";
    case Resultado::FuncionInesperada: return "funcion inesperada";
    case Resultado::LargoInesperado: return "largo inesperado";
  }
  return "?";
}

uint16_t crc16(const uint8_t *datos, size_t n) {
  uint16_t crc = 0xFFFF;
  for (size_t i = 0; i < n; i++) {
    crc ^= datos[i];
    for (int b = 0; b < 8; b++) crc = (crc & 1) ? (crc >> 1) ^ 0xA001 : crc >> 1;
  }
  return crc;
}

size_t armarLectura(uint8_t esclavo, uint16_t registro, uint16_t cantidad, uint8_t *t) {
  t[0] = esclavo;
  t[1] = FUNC_LEER;
  t[2] = registro >> 8;
  t[3] = registro & 0xFF;
  t[4] = cantidad >> 8;
  t[5] = cantidad & 0xFF;
  uint16_t crc = crc16(t, 6);
  t[6] = crc & 0xFF;  // CRC: byte bajo primero
  t[7] = crc >> 8;
  return 8;
}

Resultado revisarRespuesta(const uint8_t *buf, size_t n, uint8_t esclavo, uint16_t cantidad, const uint8_t **datos,
                           uint8_t *excepcion) {
  if (datos) *datos = nullptr;
  if (excepcion) *excepcion = 0;
  if (n == 0) return Resultado::SinRespuesta;
  if (n < 5) return Resultado::Corta;
  // Excepción: dirección, función|0x80, código, CRC (5 bytes).
  if (buf[1] == (FUNC_LEER | 0x80)) {
    uint16_t crc = crc16(buf, 3);
    if (buf[3] != (crc & 0xFF) || buf[4] != (crc >> 8)) return Resultado::CrcMalo;
    if (buf[0] != esclavo) return Resultado::OtroEsclavo;
    if (excepcion) *excepcion = buf[2];
    return Resultado::Excepcion;
  }
  size_t esperado = largoRespuesta(cantidad);
  if (n < esperado) return Resultado::Corta;
  if (n > esperado) return Resultado::LargoInesperado;
  uint16_t crc = crc16(buf, n - 2);
  if (buf[n - 2] != (crc & 0xFF) || buf[n - 1] != (crc >> 8)) return Resultado::CrcMalo;
  if (buf[0] != esclavo) return Resultado::OtroEsclavo;
  if (buf[1] != FUNC_LEER) return Resultado::FuncionInesperada;
  if (buf[2] != 2 * cantidad) return Resultado::LargoInesperado;
  if (datos) *datos = buf + 3;
  return Resultado::Ok;
}

float flotanteABCD(const uint8_t *b) {
  uint32_t u = (uint32_t(b[0]) << 24) | (uint32_t(b[1]) << 16) | (uint32_t(b[2]) << 8) | uint32_t(b[3]);
  float f;
  memcpy(&f, &u, sizeof f);
  return f;
}

int16_t entero16(const uint8_t *b) { return int16_t((uint16_t(b[0]) << 8) | b[1]); }

Relaciones validarRelaciones(int16_t irat, int16_t urat) {
  Relaciones r;
  r.irat = irat;
  r.urat = urat;
  if (irat < 1 || irat > 9999 || urat < 1 || urat > 9999) return r;
  r.ct = float(irat);
  r.vt = float(urat) / 10.0f;
  if (r.vt * r.ct > 2500000.0f) return r;
  r.valida = true;
  return r;
}

void leerBloqueElectrico(const uint8_t *d, Crudos *c) {
  // Orden de la tabla 4, 2 registros (4 bytes) por valor, desde 0x2000.
  float *campos[] = {&c->uab, &c->ubc, &c->uca, &c->ua, &c->ub, &c->uc, &c->ia, &c->ib, &c->ic, &c->pt, &c->pa,
                     &c->pb,  &c->pc,  &c->qt,  &c->qa, &c->qb, &c->qc, &c->st, &c->sa, &c->sb, &c->sc, &c->pft};
  for (size_t i = 0; i < sizeof campos / sizeof campos[0]; i++) *campos[i] = flotanteABCD(d + 4 * i);
  // PFt (0x202A) es el último valor del bloque 0x2000..0x202B; PFa..PFc (0x202C..) no se leen.
  c->pfa = c->pfb = c->pfc = NAN;
}

bool dentro(float x, float min, float max) { return isfinite(x) && x >= min && x <= max; }

static Valor valor(float x, float min, float max) {
  Valor v;
  if (dentro(x, min, max)) {
    v.v = x;
    v.ok = true;
  }
  return v;
}

static Valor promedio3(const Valor &a, const Valor &b, const Valor &c) {
  Valor v;
  if (a.ok && b.ok && c.ok) {
    v.v = (a.v + b.v + c.v) / 3.0f;
    v.ok = true;
  }
  return v;
}

void convertir(const Crudos &c, const Relaciones &r, Mediciones *m) {
  *m = Mediciones();
  m->irat = r.irat;
  m->urat = r.urat;
  if (!r.valida) return;  // sin relaciones válidas no se publica nada
  m->uab = valor(voltajeV(c.uab, r), 0, 1000);
  m->ubc = valor(voltajeV(c.ubc, r), 0, 1000);
  m->uca = valor(voltajeV(c.uca, r), 0, 1000);
  m->u_prom = promedio3(m->uab, m->ubc, m->uca);
  m->ia = valor(corrienteA(c.ia, r), 0, 2000);
  m->ib = valor(corrienteA(c.ib, r), 0, 2000);
  m->ic = valor(corrienteA(c.ic, r), 0, 2000);
  m->i_prom = promedio3(m->ia, m->ib, m->ic);
  // Potencia negativa en un motor = TC invertido o mal cableado: no se publica (rango del ERP 0..1000 kW).
  m->p_negativa = isfinite(c.pt) && c.pt < 0;
  m->p_kw = valor(potenciaKW(c.pt, r), 0, 1000);
  m->q_kvar = valor(reactivaKvar(c.qt, r), -1000, 1000);
  m->s_kva = valor(aparenteKVA(c.st, r), 0, 1000);
  m->pf = valor(factorPotencia(c.pft), -1, 1);
}

void convertirFrecuencia(float raw, Mediciones *m) { m->freq_hz = valor(frecuenciaHz(raw), 45, 65); }

void convertirEnergia(float raw, const Relaciones &r, Mediciones *m) {
  m->energia_kwh = r.valida ? valor(energiaKWh(raw, r), 0, 1e9f) : Valor();
}

}  // namespace pd666

namespace pd666 {

namespace {
struct Escritor {
  char *buf;
  size_t n;
  size_t usado = 0;
  bool lleno = false;
  bool primero = true;
  void texto(const char *t) {
    while (*t) {
      if (usado + 1 >= n) {
        lleno = true;
        return;
      }
      buf[usado++] = *t++;
    }
    buf[usado] = 0;
  }
  void coma() {
    if (!primero) texto(",");
    primero = false;
  }
  void numero(const char *clave, const Valor &v, int decimales) {
    if (!v.ok) return;
    coma();
    char tmp[64];
    snprintf(tmp, sizeof tmp, "\"%s\":%.*f", clave, decimales, double(v.v));
    texto(tmp);
  }
};
}  // namespace

size_t fragmentoTelemetria(const Mediciones &m, bool fresco, const char *estado, char *buf, size_t n) {
  if (!buf || n == 0) return 0;
  buf[0] = 0;
  Escritor w{buf, n};
  if (fresco) {
    w.numero("motor_current_a", m.i_prom, 1);
    w.numero("motor_voltage_v", m.u_prom, 1);
    w.numero("motor_power_kw", m.p_kw, 2);
    w.numero("motor_pf", m.pf, 3);
    w.numero("motor_energy_kwh", m.energia_kwh, 2);
  }
  w.coma();
  w.texto("\"pd666\":{");
  w.primero = true;
  if (fresco) {
    w.coma();
    w.texto("\"estado\":\"ok\"");
    w.numero("uab", m.uab, 1);
    w.numero("ubc", m.ubc, 1);
    w.numero("uca", m.uca, 1);
    w.numero("ia", m.ia, 1);
    w.numero("ib", m.ib, 1);
    w.numero("ic", m.ic, 1);
    w.numero("q_kvar", m.q_kvar, 2);
    w.numero("s_kva", m.s_kva, 2);
    w.numero("freq_hz", m.freq_hz, 2);
    char tmp[48];
    snprintf(tmp, sizeof tmp, ",\"irat\":%d,\"urat\":%d", int(m.irat), int(m.urat));
    w.texto(tmp);
    if (m.p_negativa) w.texto(",\"aviso\":\"potencia_negativa\"");
  } else {
    w.coma();
    w.texto("\"estado\":\"sin_comunicacion\"");
    if (estado && *estado) {
      w.texto(",\"error\":\"");
      // Solo letras, números y espacios: el texto viene de textoResultado(), sin comillas.
      for (const char *c = estado; *c; c++) {
        char s[2] = {(*c == '"' || *c == '\\') ? ' ' : *c, 0};
        w.texto(s);
      }
      w.texto("\"");
    }
  }
  w.texto("}");
  return w.lleno ? (buf[0] = 0, size_t(0)) : w.usado;
}

}  // namespace pd666
