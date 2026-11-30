// Implementación del puente C sobre Signalsmith Stretch (MIT), con la FFT de Accelerate.
#define SIGNALSMITH_USE_ACCELERATE 1
#include "../Vendor/signalsmith/signalsmith-stretch.h"
#include "PulsoStretch.h"

#include <atomic>
#include <cmath>

struct PulsoStretch {
    signalsmith::stretch::SignalsmithStretch<float> engine;
    double sampleRate = 44100.0;

    // Cambios pedidos desde el hilo principal; el hilo de audio los aplica al inicio de cada bloque
    std::atomic<float> targetSemitones{0.0f};
    std::atomic<int> targetPreserveFormants{1};
    float appliedSemitones = 1e9f;
    int appliedPreserveFormants = -1;

    void applyPendingSettings() {
        const float semitones = targetSemitones.load(std::memory_order_relaxed);
        const int formants = targetPreserveFormants.load(std::memory_order_relaxed);
        if (semitones != appliedSemitones) {
            // Límite de tonalidad (8 kHz): conserva algo más del timbre en los agudos, como recomienda la librería
            engine.setTransposeSemitones(semitones, static_cast<float>(8000.0 / sampleRate));
            appliedSemitones = semitones;
        }
        if (formants != appliedPreserveFormants) {
            // Factor 1 + compensación de tono = mantener los formantes originales (voces menos "ardilla")
            engine.setFormantFactor(1.0f, formants != 0);
            appliedPreserveFormants = formants;
        }
    }
};

namespace {
    // Adaptadores `buffer[canal][índice]` sin reservar memoria
    struct ConstStereo {
        const float *l;
        const float *r;
        const float *operator[](int c) const { return c == 0 ? l : r; }
    };
    struct Stereo {
        float *l;
        float *r;
        float *operator[](int c) const { return c == 0 ? l : r; }
    };
}

extern "C" {

PulsoStretch *pulso_stretch_create(double sampleRate) {
    auto *stretch = new PulsoStretch();
    stretch->sampleRate = sampleRate;
    // Preset de calidad por defecto (bloque 120 ms) con cómputo repartido: suma un intervalo de latencia
    // pero evita picos de CPU en el callback de audio de iPads antiguos
    stretch->engine.presetDefault(2, static_cast<float>(sampleRate), true);
    stretch->engine.setFormantBase(0);
    stretch->applyPendingSettings();
    stretch->engine.reset();
    return stretch;
}

void pulso_stretch_destroy(PulsoStretch *stretch) {
    delete stretch;
}

int pulso_stretch_latency(const PulsoStretch *stretch) {
    if (!stretch) return 0;
    return stretch->engine.inputLatency() + stretch->engine.outputLatency();
}

void pulso_stretch_set_semitones(PulsoStretch *stretch, float semitones) {
    if (stretch) stretch->targetSemitones.store(semitones, std::memory_order_relaxed);
}

void pulso_stretch_set_preserve_formants(PulsoStretch *stretch, int enabled) {
    if (stretch) stretch->targetPreserveFormants.store(enabled ? 1 : 0, std::memory_order_relaxed);
}

void pulso_stretch_output_seek(PulsoStretch *stretch, const float *inL, const float *inR, int frames) {
    if (!stretch || frames <= 0) return;
    stretch->applyPendingSettings();
    stretch->engine.outputSeek(ConstStereo{inL, inR}, frames);
}

void pulso_stretch_process(PulsoStretch *stretch, const float *inL, const float *inR,
                           float *outL, float *outR, int frames) {
    if (!stretch || frames <= 0) return;
    stretch->applyPendingSettings();
    stretch->engine.process(ConstStereo{inL, inR}, frames, Stereo{outL, outR}, frames);
}

} // extern "C"
