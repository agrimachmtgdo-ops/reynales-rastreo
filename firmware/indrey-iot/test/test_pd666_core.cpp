// Pruebas del núcleo CHINT_PD666 en la PC (sin ESP32):
//   g++ -std=c++17 -Wall -Wextra -Werror -I lib/CHINT_PD666 lib/CHINT_PD666/pd666_core.cpp test/test_pd666_core.cpp -o /tmp/test_pd666 && /tmp/test_pd666
// No reemplaza la prueba en banco con el medidor real (ver docs/IOT-E2-CHINT-PD666.md).
#include <math.h>
#include <stdio.h>
#include <string.h>

#include <string>
#include <vector>

#include "pd666_core.h"

using namespace pd666;

static int fallas = 0, pruebas = 0;
#define CHECK(c)                                                         \
  do {                                                                   \
    pruebas++;                                                           \
    if (!(c)) {                                                          \
      fallas++;                                                          \
      printf("  FALLA %s:%d  %s\n", __FILE__, __LINE__, #c);             \
    }                                                                    \
  } while (0)
#define CERCA(a, b, tol) CHECK(fabs(double(a) - double(b)) <= (tol))

static void ponerFloat(std::vector<uint8_t> &v, float f) {
  uint32_t u;
  memcpy(&u, &f, 4);
  v.push_back(u >> 24); v.push_back(u >> 16); v.push_back(u >> 8); v.push_back(u);
}
static void cerrarCrc(std::vector<uint8_t> &v) {
  uint16_t c = crc16(v.data(), v.size());
  v.push_back(c & 0xFF);
  v.push_back(c >> 8);
}
static std::vector<uint8_t> respuesta(uint8_t esclavo, const std::vector<uint8_t> &datos) {
  std::vector<uint8_t> v = {esclavo, 0x03, uint8_t(datos.size())};
  v.insert(v.end(), datos.begin(), datos.end());
  cerrarCrc(v);
  return v;
}

static void pruebaTrama() {
  uint8_t t[8];
  CHECK(armarLectura(1, 0x0000, 0x000A, t) == 8);
  const uint8_t ref[8] = {0x01, 0x03, 0x00, 0x00, 0x00, 0x0A, 0xC5, 0xCD};  // vector Modbus conocido
  CHECK(memcmp(t, ref, 8) == 0);
  armarLectura(1, REG_UAB, BLOQUE_ELECTRICO_REGS, t);
  CHECK(t[1] == 0x03 && t[2] == 0x20 && t[3] == 0x00 && t[4] == 0x00 && t[5] == 0x2C);
  CHECK(crc16(t, 8) == 0);  // CRC de la trama completa da 0
  CHECK(largoRespuesta(BLOQUE_ELECTRICO_REGS) == 93);
}

static void pruebaFlotante() {
  const uint8_t b[4] = {0x43, 0x66, 0x00, 0x00};  // 230.0 en ABCD
  CERCA(flotanteABCD(b), 230.0f, 1e-6);
  const uint8_t e[2] = {0xFF, 0xFE};
  CHECK(entero16(e) == -2);
}

static void pruebaRespuestas() {
  std::vector<uint8_t> d;
  ponerFloat(d, 1.5f);
  auto r = respuesta(1, d);
  const uint8_t *p = nullptr;
  uint8_t exc = 9;
  CHECK(revisarRespuesta(r.data(), r.size(), 1, 2, &p, &exc) == Resultado::Ok);
  CHECK(p == r.data() + 3 && exc == 0);
  CERCA(flotanteABCD(p), 1.5f, 1e-6);

  auto malo = r;
  malo[4] ^= 0x01;
  CHECK(revisarRespuesta(malo.data(), malo.size(), 1, 2, &p, &exc) == Resultado::CrcMalo);
  CHECK(p == nullptr);
  CHECK(revisarRespuesta(r.data(), r.size(), 2, 2, &p, &exc) == Resultado::OtroEsclavo);
  CHECK(revisarRespuesta(r.data(), 4, 1, 2, &p, &exc) == Resultado::Corta);
  CHECK(revisarRespuesta(r.data(), r.size() - 1, 1, 2, &p, &exc) == Resultado::Corta);
  CHECK(revisarRespuesta(r.data(), 0, 1, 2, &p, &exc) == Resultado::SinRespuesta);
  CHECK(revisarRespuesta(r.data(), r.size(), 1, 4, &p, &exc) == Resultado::Corta);

  std::vector<uint8_t> x = {0x01, 0x83, 0x02};  // excepción 02: dirección no válida
  cerrarCrc(x);
  CHECK(revisarRespuesta(x.data(), x.size(), 1, 2, &p, &exc) == Resultado::Excepcion);
  CHECK(exc == 0x02);
}

static void pruebaRelaciones() {
  Relaciones r = validarRelaciones(60, 10);  // TC 300/5, conexión directa de tensión
  CHECK(r.valida);
  CERCA(r.ct, 60, 0);
  CERCA(r.vt, 1.0, 1e-6);
  CHECK(!validarRelaciones(0, 10).valida);       // TC 0: no se publica nada
  CHECK(!validarRelaciones(60, 0).valida);
  CHECK(!validarRelaciones(10000, 10).valida);
  CHECK(!validarRelaciones(-5, 10).valida);
  CHECK(!validarRelaciones(9999, 9999).valida);  // 999,9 × 9999 > 2 500 000
  CHECK(validarRelaciones(2500, 1000).valida);  // 100,0 × 2500 = 250 000
}

// Bloque eléctrico sintético: TC 300/5 (IrAt 60), tensión directa (UrAt 10).
static std::vector<uint8_t> bloque(float pt_raw = 15000.f, float ia = 4500.f) {
  std::vector<uint8_t> d;
  float vals[22] = {3800, 3810, 3790, 2190, 2200, 2195,  // Uab Ubc Uca Ua Ub Uc (×0,1 V)
                    ia,   4400, 4600,                    // Ia Ib Ic (×0,001 A)
                    pt_raw, 5000, 5000, 5000,            // Pt Pa Pb Pc (×0,1 W)
                    9000, 3000, 3000, 3000,              // Qt Qa Qb Qc
                    17500, 5800, 5800, 5800,             // St Sa Sb Sc
                    860};                                // PFt (×0,001)
  for (float v : vals) ponerFloat(d, v);
  return d;
}

static void pruebaConversiones() {
  Relaciones rel = validarRelaciones(60, 10);
  auto d = bloque();
  CHECK(d.size() == 88);
  Crudos c;
  leerBloqueElectrico(d.data(), &c);
  Mediciones m;
  convertir(c, rel, &m);
  CERCA(m.uab.v, 380.0, 1e-3); CHECK(m.uab.ok);
  CERCA(m.u_prom.v, (380.0 + 381.0 + 379.0) / 3, 1e-3); CHECK(m.u_prom.ok);
  CERCA(m.ia.v, 270.0, 1e-3);                     // 4,5 A secundarios × 60
  CERCA(m.i_prom.v, (270.0 + 264.0 + 276.0) / 3, 1e-3);
  CERCA(m.p_kw.v, 90.0, 1e-3); CHECK(m.p_kw.ok);  // 1500 W × 60 = 90 kW
  CERCA(m.q_kvar.v, 54.0, 1e-3);
  CERCA(m.s_kva.v, 105.0, 1e-3);
  CERCA(m.pf.v, 0.86, 1e-6);
  CHECK(!m.freq_hz.ok && !m.energia_kwh.ok);       // no leídas todavía
  convertirFrecuencia(5000.f, &m);
  CERCA(m.freq_hz.v, 50.0, 1e-4); CHECK(m.freq_hz.ok);
  convertirEnergia(123.45f, rel, &m);
  CERCA(m.energia_kwh.v, 7407.0, 1e-2); CHECK(m.energia_kwh.ok);

  // Tensión por TP: UrAt 20 (TP ×2,0) duplica tensión y potencia.
  Relaciones tp2 = validarRelaciones(60, 20);
  convertir(c, tp2, &m);
  CERCA(m.uab.v, 760.0, 1e-3);
  CERCA(m.p_kw.v, 180.0, 1e-3);

  // Relaciones no válidas: nada publicable.
  convertir(c, validarRelaciones(0, 10), &m);
  CHECK(!m.uab.ok && !m.ia.ok && !m.p_kw.ok && !m.pf.ok);
  convertirEnergia(123.45f, validarRelaciones(0, 10), &m);
  CHECK(!m.energia_kwh.ok);
}

static void pruebaInvalidosNoSonCero() {
  Relaciones rel = validarRelaciones(60, 10);
  auto d = bloque(15000.f, NAN);  // Ia ilegible
  Crudos c;
  leerBloqueElectrico(d.data(), &c);
  Mediciones m;
  convertir(c, rel, &m);
  CHECK(!m.ia.ok);
  CHECK(!m.i_prom.ok);  // sin las tres fases no hay promedio
  CHECK(m.ib.ok && m.ic.ok);

  auto neg = bloque(-15000.f);  // potencia negativa: TC invertido
  leerBloqueElectrico(neg.data(), &c);
  convertir(c, rel, &m);
  CHECK(!m.p_kw.ok && m.p_negativa);

  convertirFrecuencia(INFINITY, &m);
  CHECK(!m.freq_hz.ok);
  convertirFrecuencia(9000.f, &m);  // 90 Hz: fuera de 45..65
  CHECK(!m.freq_hz.ok);
}

static void pruebaTelemetria() {
  Relaciones rel = validarRelaciones(60, 10);
  auto d = bloque(15000.f, NAN);
  Crudos c;
  leerBloqueElectrico(d.data(), &c);
  Mediciones m;
  convertir(c, rel, &m);
  convertirFrecuencia(5000.f, &m);
  convertirEnergia(100.f, rel, &m);
  char buf[512];
  size_t n = fragmentoTelemetria(m, true, "ok", buf, sizeof buf);
  std::string s(buf);
  CHECK(n == s.size() && n > 0);
  CHECK(s.find("\"motor_current_a\"") == std::string::npos);  // promedio no válido: se omite, no va 0
  CHECK(s.find("\"ia\"") == std::string::npos);
  CHECK(s.find("\"motor_voltage_v\":380.0") != std::string::npos);
  CHECK(s.find("\"motor_power_kw\":90.00") != std::string::npos);
  CHECK(s.find("\"motor_pf\":0.860") != std::string::npos);
  CHECK(s.find("\"motor_energy_kwh\":6000.00") != std::string::npos);
  CHECK(s.find("\"freq_hz\":50.00") != std::string::npos);
  CHECK(s.find("\"estado\":\"ok\"") != std::string::npos);
  CHECK(s.find("\"irat\":60,\"urat\":10") != std::string::npos);
  // Como objeto JSON completo debe quedar bien formado: lo envolvemos y contamos llaves.
  int llaves = 0;
  for (char ch : s) llaves += (ch == '{') - (ch == '}');
  CHECK(llaves == 0);

  n = fragmentoTelemetria(m, false, "CRC incorrecto", buf, sizeof buf);
  s = buf;
  CHECK(s == "\"pd666\":{\"estado\":\"sin_comunicacion\",\"error\":\"CRC incorrecto\"}");
  CHECK(s.find("motor_") == std::string::npos);  // sin comunicación: ningún valor eléctrico

  CHECK(fragmentoTelemetria(m, true, "ok", buf, 20) == 0 && buf[0] == 0);  // no cabe: no se manda a medias
}

int main() {
  pruebaTrama();
  pruebaFlotante();
  pruebaRespuestas();
  pruebaRelaciones();
  pruebaConversiones();
  pruebaInvalidosNoSonCero();
  pruebaTelemetria();
  printf("%d comprobaciones, %d fallas\n", pruebas, fallas);
  return fallas ? 1 : 0;
}
