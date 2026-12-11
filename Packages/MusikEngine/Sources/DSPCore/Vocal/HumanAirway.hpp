// Sprechapparat: menschliche Atemwege (Nachbau von CHIMERA voice/human_airway.rs).
// Lunge → Luftröhre → Glottis → Rachen ─┬─ Mund → Lippen
//                                      └─ Gaumensegel → Nase (+ Kieferhöhle) → Nasenlöcher
#pragma once

#include "Airway.hpp"
#include "Anatomy.hpp"

namespace mk::vt {

struct HumanAirway {
    static constexpr double TEETH_STROUHAL = 1.0, LOWER_AIRWAY_R = 0.8, LOWER_AIRWAY_L = 5.2e-3, JET_SPREAD = 0.17;
    static constexpr double FRICATION_FADE_AREA = 0.9, TEETH_LEVEL_HZ = 5000.0, TEETH_HIGHPASS_HZ = 1200.0;

    AirwayNetwork net;
    HumanVocalTract tract;
    HumanBody body;
    Tube trachea, pharynx, oral, nasal, fossa;
    int lungs, lungPort, glottisPort, velumPort, radLips, radNose, nPh, nOr;
    double lungPortExcess, lungPortCoef;
    std::vector<double> phAreas, orAreas, phMin, orMin;
    bool hasFrame = false;
    HumanFrame frame;
    double phLen = 8.8, orLen = 8.3, dxStable;
    double gainGlottis = 3.2e-6, gainConstriction = 1.364e-6, gainTeeth = 3.0e-6;
    double maxAreaRate = 45, areaRateGain = 40, sealRate = 5, sealLo = 0.03, sealHi = 0.4, sealEase = 0.03, lipOpenRate = 7;
    bool hasBase = false;
    std::vector<double> base[4];
    double baseDt = 0;
    std::vector<NoiseSpec> noiseList;

    HumanAirway(double fs, HumanBody b) : net(fs), tract(b), body(b) {
        const double k = b.scale;
        const double dxMin = (C_SOUND / fs) / 0.93;
        const double phMinLen = 8.7 * k * (0.55 + 0.45 * b.pharynx) - 1.6 * k;
        const double orMinLen = 8.3 * k - 1.0 * k;
        nPh = int(jmax(8.0, std::floor(phMinLen / dxMin)));
        nOr = int(jmax(8.0, std::floor(orMinLen / dxMin)));
        const double trLen = 12.0 * k;
        trachea = net.addTube(TubeSpec(int(jmax(6.0, std::floor(trLen / jmax(dxMin, 0.9 * k)))), trLen, 2.5 * k * k).walls(&WALL_TRACHEA));
        pharynx = net.addTube(TubeSpec(nPh, 8.8 * k, 3.0 * k * k).walls(&WALL_SOFT).radiating(0.25).perimeter(1.25));
        oral = net.addTube(TubeSpec(nOr, 8.3 * k, 3.0 * k * k).walls(&WALL_SOFT).radiating(0.25).perimeter(1.5));
        const double naLen = 11.4 * k;
        const int nNa = int(jmax(8.0, std::floor(naLen / jmax(dxMin, 0.5 * k))));
        std::vector<double> naAreas(static_cast<size_t>(nNa), 0.0);
        for (int i = 0; i < nNa; ++i) {
            const double u = (i + 0.5) / nNa;
            const double a = u < 0.18 ? 2.6 : (u < 0.75 ? 2.0 - 0.6 * (u - 0.18) : (u < 0.9 ? 1.4 : 1.0));
            naAreas[size_t(i)] = a * k * k;
        }
        nasal = net.addTube(TubeSpec(nNa, naLen, naAreas).walls(&WALL_NASAL).perimeter(3.2).viscous(2.5));
        const int nFo = int(jmax(1.0, jmin(3.0, std::floor(2.0 * k / dxMin))));
        fossa = net.addTube(TubeSpec(nFo, 2.0 * k, 0.9 * k * k).walls(&WALL_SOFT).perimeter(1.3));
        lungs = net.addPressureNode();
        const double trA = 2.5 * k * k;
        const double rAc = (0.5 * RHO * C_SOUND) / trA;
        lungPort = net.addPort(lungs, trachea.firstNode(), PortSpec(trA, 1.0).kinetic(0, 0).resistance(rAc));
        lungPortExcess = rAc - LOWER_AIRWAY_R * (CM_H2O / 1000.0) / (k * k * k);
        lungPortCoef = 1.0 - std::exp((-lungPortExcess * k / LOWER_AIRWAY_L) / fs);
        glottisPort = net.addPort(trachea.lastNode(), pharynx.firstNode(), PortSpec(0.0, 0.3 * k).kinetic(0.37, 1.0).slit(1.4 * k));
        net.connect(pharynx.lastNode(), oral.firstNode());
        velumPort = net.addPort(pharynx.lastNode(), nasal.firstNode(), PortSpec(0.0, 1.0 * k).kinetic(0.3, 0.8));
        const int fossaNode = pharynx.node(int(jmin(double(nPh - 1), jround((2.6 / 8.8) * nPh))));
        net.connect(fossaNode, fossa.firstNode());
        const int sinus = net.addCavity(14.0 * k * k * k, nullptr);
        net.addPort(nasal.node(int(jround(nNa * 0.45))), sinus, PortSpec(0.12 * k * k, 0.5 * k).kinetic(0, 0).noHalfSections());
        radLips = net.addRadiation(oral.lastNode());
        radNose = net.addRadiation(nasal.lastNode());
        net.finalize();
        phAreas.assign(size_t(nPh), 0.0);
        orAreas.assign(size_t(nOr), 0.0);
        phMin.assign(size_t(nPh), 0.0);
        orMin.assign(size_t(nOr), 0.0);
        dxStable = (C_SOUND / fs) / 0.97;
        noiseList.reserve(8);
        frame.grid.reserve(64);
    }

    int branchOf(const Tube &t, int i) const { return t.branch(std::clamp(i, 0, t.n - 2)); }

    void apply(const Artic &a, double dt) {
        if (dt > 0) {
            if (!hasBase) {
                base[0].assign(size_t(nPh), 0.0);
                base[1].assign(size_t(nOr), 0.0);
                base[2].assign(size_t(nPh), 0.0);
                base[3].assign(size_t(nOr), 0.0);
                hasBase = true;
            }
            base[0] = phAreas;
            base[1] = orAreas;
            base[2] = phMin;
            base[3] = orMin;
        }
        baseDt = dt;
        commit(a, dt);
    }
    void reapply(const Artic &a) { commit(a, baseDt); }

    void commit(const Artic &a, double dt) {
        tract.compute(a, frame);
        hasFrame = true;
        const auto lens = tract.resample(a, frame, phAreas.data(), nPh, orAreas.data(), nOr, phMin.data(), orMin.data());
        const double pl = lens.first, ol = lens.second;
        if (dt > 0 && hasBase) {
            const double k2 = body.scale * body.scale;
            const double openR = maxAreaRate * k2, gain = areaRateGain, sealR = sealRate * k2;
            const double lo = sealLo * k2, hi = sealHi * k2, ease = sealEase * k2, lipR = lipOpenRate * k2;
            auto closeR = [&](double area) {
                if (area < ease) return sealR * std::sqrt(jmax(0.0, area) / ease);
                const double u = area <= lo ? 0.0 : (area >= hi ? 1.0 : (area - lo) / (hi - lo));
                return sealR + (openR - sealR) * u * u * (3.0 - 2.0 * u);
            };
            auto openRate = [&](size_t i, size_t lipsFrom, double area) {
                return i < lipsFrom ? openR : lipR + (openR - lipR) * smoothstep(lo, 2.0 * lo, area);
            };
            auto clampArr = [&](std::vector<double> &cur, const std::vector<double> &old, std::vector<double> &mins,
                                const std::vector<double> &oldMins, size_t lipsFrom) {
                for (size_t i = 0; i < cur.size(); ++i) {
                    const double d = cur[i] - old[i];
                    if (d > 0) {
                        const double lim = (openRate(i, lipsFrom, old[i]) + gain * cur[i]) * dt;
                        if (d > lim) cur[i] = old[i] + lim;
                    } else {
                        const double lim = (closeR(old[i]) + gain * old[i]) * dt;
                        if (d < -lim) cur[i] = old[i] - lim;
                    }
                    const double dm = mins[i] - oldMins[i];
                    if (dm > 0) {
                        const double limM = (openRate(i, lipsFrom, oldMins[i]) + gain * mins[i]) * dt;
                        if (dm > limM) mins[i] = oldMins[i] + limM;
                    } else {
                        const double limM = (closeR(oldMins[i]) + gain * oldMins[i]) * dt;
                        if (dm < -limM) mins[i] = oldMins[i] - limM;
                    }
                    if (mins[i] > cur[i]) mins[i] = cur[i];
                    if (mins[i] < 0) mins[i] = 0;
                }
            };
            clampArr(phAreas, base[0], phMin, base[2], SIZE_MAX);
            const size_t lipsFrom = size_t(jmax(0.0, double(orAreas.size()) * (1.0 - (frame.lipS - frame.teethS) / ol)));
            clampArr(orAreas, base[1], orMin, base[3], lipsFrom);
        }
        phLen = pl;
        orLen = ol;
        const double phSim = jmax(pl, nPh * dxStable), orSim = jmax(ol, nOr * dxStable);
        net.setTubeTargets(pharynx, phAreas.data(), phSim, phMin.data());
        net.setTubeTargets(oral, orAreas.data(), orSim, orMin.data());
        net.setPortTarget(velumPort, frame.velumPort);
        updateNoise();
    }

    void updateNoise() {
        const HumanFrame &f = frame;
        noiseList.clear();
        noiseList.push_back(NoiseSpec(glottisPort, branchOf(pharynx, 1), branchOf(trachea, trachea.n - 2), gainGlottis).band(3500, 300));
        double minA = INFINITY;
        int minI = -1;
        for (int i = 0; i < nPh + nOr; ++i) {
            const double area = i < nPh ? phMin[size_t(i)] : orMin[size_t(i - nPh)];
            if (area > 0 && area < minA) {
                minA = area;
                minI = i;
            }
        }
        const double k2 = body.scale * body.scale;
        const double wArea = minI >= 0 ? 1.0 - smoothstep(0.35 * k2, FRICATION_FADE_AREA * k2, minA) : 0.0;
        if (wArea > 0) {
            const int nTot = nPh + nOr;
            const double dxPh = phLen / nPh, dxOr = orLen / nOr;
            auto toBranch = [&](int gi) { return gi < nPh ? branchOf(pharynx, gi) : branchOf(oral, gi - nPh); };
            const double dx = minI < nPh ? dxPh : dxOr;
            const int off = int(jmax(1.0, jround((0.9 * body.scale) / dx)));
            const int src = toBranch(std::min(minI, nTot - 2));
            const int fwd = toBranch(std::min(nTot - 2, minI + off));
            const int bwd = toBranch(std::max(0, minI - off));
            noiseList.push_back(NoiseSpec(src, fwd, bwd, gainConstriction * wArea).band(2600, 350));
            const double sMin = minI < nPh ? (minI + 0.5) * dxPh : phLen + ((minI - nPh) + 0.5) * dxOr;
            const double behind = (f.teethS - sMin) / body.scale;
            const double wDist = smoothstep(1.0, 1.5, behind) * (1.0 - smoothstep(2.6, 4.0, behind));
            const double wJet = 1.0 - smoothstep(0.2 * k2, 0.5 * k2, minA);
            const double wt = wDist * wJet;
            if (wt > 1e-3) {
                const int teethI = nPh + int(jmin(double(nOr - 2), jmax(0.0, jround((f.teethS - phLen) / dxOr))));
                const int tb = toBranch(teethI);
                const double aJet = jmax(net.branchArea[size_t(src)], 1e-6);
                const double vJet = std::fabs(net.u[size_t(src)]) / aJet;
                const double dJet = 2.0 * std::sqrt(aJet / PI);
                const double eddy = jmax(dJet, JET_SPREAD * (f.teethS - sMin));
                const double top = TEETH_STROUHAL * (vJet * dJet / (eddy * eddy));
                const double spread = std::sqrt(TEETH_LEVEL_HZ / jmax(top, TEETH_HIGHPASS_HZ));
                noiseList.push_back(NoiseSpec(src, tb, bwd, gainTeeth * wt * spread).band(top, TEETH_HIGHPASS_HZ));
            }
        }
        net.setNoiseSources(noiseList.data(), int(noiseList.size()));
    }
};

}  // namespace mk::vt
