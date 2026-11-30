// Puente C sobre el EQ paramétrico de PULSO: el mismo código que usa la web compilado a WASM.
#include "../../../../dsp/parametric_eq.hpp"
#include "PulsoEQ.h"

#include <atomic>

namespace {
constexpr int kMaxBands = 6;
}

struct PulsoEQ {
    explicit PulsoEQ(double rate) : dsp(rate), sampleRate(rate) {}

    pulso::ParametricEq dsp;
    double sampleRate;

    // Ajustes pendientes (hilo principal → hilo de audio), protegidos por un candado de intento
    std::atomic_flag busy = ATOMIC_FLAG_INIT;
    std::atomic<unsigned> pendingVersion{0};
    unsigned appliedVersion = 0;
    pulso::EqBand pendingBands[kMaxBands]{};
    int pendingCount = 0;
    double pendingOutputDb = 0;
    bool pendingBypass = true;

    // Estado del hilo de audio
    bool active = false;
    int drainFrames = 0;
};

extern "C" {

PulsoEQ *pulso_eq_create(double sampleRate) {
    auto *eq = new PulsoEQ(sampleRate);
    eq->dsp.setOutput(0, true);
    return eq;
}

void pulso_eq_destroy(PulsoEQ *eq) {
    delete eq;
}

void pulso_eq_set(PulsoEQ *eq, const double *frequency, const double *gainDb, const double *q,
                  const int *shape, int bandCount, double outputDb, int bypass) {
    if (!eq) return;
    const int count = bandCount < 0 ? 0 : (bandCount > kMaxBands ? kMaxBands : bandCount);
    while (eq->busy.test_and_set(std::memory_order_acquire)) {}
    for (int i = 0; i < count; ++i) {
        const int s = shape[i] < 0 ? 0 : (shape[i] > 2 ? 2 : shape[i]);
        eq->pendingBands[i] = {static_cast<pulso::EqShape>(s), frequency[i], gainDb[i], q[i]};
    }
    eq->pendingCount = count;
    eq->pendingOutputDb = outputDb;
    eq->pendingBypass = bypass != 0;
    eq->pendingVersion.fetch_add(1, std::memory_order_release);
    eq->busy.clear(std::memory_order_release);
}

int pulso_eq_begin(PulsoEQ *eq) {
    if (!eq) return 0;
    const unsigned version = eq->pendingVersion.load(std::memory_order_acquire);
    if (version != eq->appliedVersion && !eq->busy.test_and_set(std::memory_order_acquire)) {
        bool flat = eq->pendingOutputDb == 0;
        for (int i = 0; i < kMaxBands; ++i) {
            if (i < eq->pendingCount) {
                eq->dsp.setBand(static_cast<unsigned>(i), eq->pendingBands[i]);
                if (eq->pendingBands[i].gainDb != 0) flat = false;
            } else {
                eq->dsp.setBand(static_cast<unsigned>(i), {pulso::EqShape::bell, 1000, 0, 1});
            }
        }
        const bool nowActive = !eq->pendingBypass && !flat;
        eq->dsp.setOutput(eq->pendingOutputDb, !nowActive);
        // Al apagarse, seguir procesando ~150 ms para que el fundido de bypass termine sin clic
        if (eq->active && !nowActive) eq->drainFrames = static_cast<int>(eq->sampleRate * 0.15);
        eq->active = nowActive;
        eq->appliedVersion = version;
        eq->busy.clear(std::memory_order_release);
    }
    return (eq->active || eq->drainFrames > 0) ? 1 : 0;
}

void pulso_eq_process(PulsoEQ *eq, float *left, float *right, int frames) {
    if (!eq || frames <= 0) return;
    eq->dsp.process(left, right, static_cast<unsigned>(frames));
    if (!eq->active && eq->drainFrames > 0) {
        eq->drainFrames = eq->drainFrames > frames ? eq->drainFrames - frames : 0;
    }
}

} // extern "C"
