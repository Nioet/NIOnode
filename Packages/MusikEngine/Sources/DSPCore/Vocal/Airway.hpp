// Sprechapparat: verzweigtes Luftröhren-Netz (FDTD-Übertragungsleitung), Nachbau von CHIMERA airway/network.rs.
// Knoten tragen Druck p und Volumen A·Δ, Zweige den Volumenstrom U. Leapfrog: erst Zweige, dann Knoten.
#pragma once

#include <string>

#include "VtMath.hpp"

namespace mk::vt {

struct TubeSpec {
    int n = 1;
    double length = 1;
    std::vector<double> area;  // Länge 1 = gleichförmig
    bool hasWall = false;
    WallParams wall{0, 0, 0};
    double perimeterFactor = 1, viscousFactor = 1, wallRadiation = 0;

    TubeSpec(int n_, double len, double uniform) : n(n_), length(len), area{uniform} {}
    TubeSpec(int n_, double len, std::vector<double> profile) : n(n_), length(len), area(std::move(profile)) {}
    TubeSpec &walls(const WallParams *w) {
        hasWall = w != nullptr;
        if (w) wall = *w;
        return *this;
    }
    TubeSpec &perimeter(double f) { perimeterFactor = f; return *this; }
    TubeSpec &viscous(double f) { viscousFactor = f; return *this; }
    TubeSpec &radiating(double f) { wallRadiation = f; return *this; }
};

struct Tube {
    int index = 0, n = 0, first = 0, branchBase = 0;
    int node(int i) const { return first + i; }
    int firstNode() const { return first; }
    int lastNode() const { return first + n - 1; }
    int branch(int i) const { return branchBase + i; }
};

struct PortSpec {
    double area, length, kEntrance = 0.4, kExit = 1.0, slitWidth = 0, extraResistance = 0;
    bool halfSections = true;
    PortSpec(double a, double l) : area(a), length(l) {}
    PortSpec &kinetic(double ke, double kx) { kEntrance = ke; kExit = kx; return *this; }
    PortSpec &slit(double w) { slitWidth = w; return *this; }
    PortSpec &noHalfSections() { halfSections = false; return *this; }
    PortSpec &resistance(double r) { extraResistance = r; return *this; }
};

struct NoiseSpec {
    int src, fwd, bwd;
    double gain, lowpassHz = 7000, highpassHz = 400;
    NoiseSpec(int s, int f, int b, double g) : src(s), fwd(f), bwd(b), gain(g) {}
    NoiseSpec &band(double lp, double hp) { lowpassHz = lp; highpassHz = hp; return *this; }
};

struct NoiseSource {
    int src = 0, fwd = 0, bwd = 0;
    double gain = 0, hp = 0, lp1 = 0, lp2 = 0, lpCoef = 0, hpCoef = 0, level = 0;
};

struct AirwayNetwork {
    double fs, t, invT;
    std::vector<Tube> tubes;
    std::vector<double> tubeLength;
    std::vector<TubeSpec> tubeSpecs;
    bool finalized = false;

    int nNodes = 0;
    std::vector<double> p, area, areaTarget, areaStep, amin, aminTarget, aminStep;
    std::vector<char> isJunction;
    std::vector<double> invLsum, invAmin;
    std::vector<int> nbrStart, nbrList;
    std::vector<double> spill, volSrc1, volSrc2;
    double volLpCoef = 0, volumeSourceHz = 60, squeezeArea = 0.12;
    std::vector<double> dx, dxTarget, dxStep, vol, invA, halfL, halfR, sqrtA, flowSum, extFlow;
    std::vector<char> fixed, hasWall;
    std::vector<double> wallM, wallR, wallK, wallPerim, wallRad, wallY, wallV, wallU, viscF;
    std::vector<int> radOf;

    int nBranches = 0;
    std::vector<int> bA, bB;
    std::vector<uint8_t> bKind;  // 0 seriell, 1 Port
    std::vector<PortSpec> portSpecs;
    std::vector<char> hasPortSpec;
    std::vector<double> u, mom, lPrev, psrc, portArea, portAreaTarget, portAreaStep, portLen, portKin, portKex, portSlit,
        portExtraR, branchArea;
    std::vector<char> portHalf;

    std::vector<int> radNodes;
    std::vector<double> radUl, radLPrev, radU;
    double radPrevTotal = 0;

    std::vector<NoiseSource> noise, noiseNext;
    Rng rng{12345};
    std::vector<int> pendingFixed;
    double closedArea = 2e-4, minNodeArea = 0.02, viscousScale = 1, viscousOmega = 2.0 * PI * 700.0, noiseScale = 1, out = 0;

    explicit AirwayNetwork(double fs_ = 96000) : fs(fs_), t(1.0 / fs_), invT(fs_) {
        noise.reserve(16);
        noiseNext.reserve(16);
    }

    int pushBranch(int a, int b, uint8_t kind, const PortSpec *spec) {
        bA.push_back(a);
        bB.push_back(b);
        bKind.push_back(kind);
        portSpecs.push_back(spec ? *spec : PortSpec(0, 0));
        hasPortSpec.push_back(spec != nullptr);
        return int(bA.size()) - 1;
    }
    Tube addTube(const TubeSpec &spec) {
        Tube tb{int(tubes.size()), spec.n, nNodes, int(bA.size())};
        tubes.push_back(tb);
        tubeLength.push_back(spec.length);
        nNodes += spec.n;
        for (int i = 0; i + 1 < spec.n; ++i) pushBranch(tb.node(i), tb.node(i + 1), 0, nullptr);
        tubeSpecs.push_back(spec);
        return tb;
    }
    int connect(int a, int b) { return pushBranch(a, b, 0, nullptr); }
    int addPort(int a, int b, const PortSpec &spec) { return pushBranch(a, b, 1, &spec); }
    int addCavity(double volume, const WallParams *wall) {
        const double len = std::cbrt(volume);
        return addTube(TubeSpec(1, len, volume / len).walls(wall).perimeter(1.2)).firstNode();
    }
    int addPressureNode() {
        const Tube tb = addTube(TubeSpec(1, 1.0, 100.0));
        pendingFixed.push_back(tb.firstNode());
        return tb.firstNode();
    }
    int addRadiation(int node) {
        radNodes.push_back(node);
        return int(radNodes.size()) - 1;
    }

    void finalize() {
        if (finalized) return;
        finalized = true;
        const int n = nNodes, b = int(bA.size());
        nBranches = b;
        auto zf = [](std::vector<double> &v, int len) { v.assign(size_t(len), 0.0); };
        for (auto *v : {&p, &area, &areaTarget, &areaStep, &amin, &aminTarget, &aminStep, &invLsum, &invAmin, &dx, &dxTarget,
                        &dxStep, &vol, &invA, &halfL, &halfR, &sqrtA, &flowSum, &extFlow, &wallM, &wallR, &wallK,
                        &wallPerim, &wallRad, &wallY, &wallV, &wallU, &viscF, &spill, &volSrc1, &volSrc2})
            zf(*v, n);
        isJunction.assign(size_t(n), 0);
        fixed.assign(size_t(n), 0);
        hasWall.assign(size_t(n), 0);
        radOf.assign(size_t(n), -1);
        for (size_t ti = 0; ti < tubes.size(); ++ti) {
            const Tube tb = tubes[ti];
            const TubeSpec &spec = tubeSpecs[ti];
            const double d = spec.length / spec.n;
            for (int i = 0; i < tb.n; ++i) {
                const int k = tb.node(i);
                const double a = spec.area.size() == 1 ? spec.area[0] : spec.area[size_t(i)];
                area[k] = areaTarget[k] = amin[k] = aminTarget[k] = a;
                dx[k] = dxTarget[k] = d;
                viscF[k] = spec.viscousFactor;
                if (spec.hasWall) {
                    hasWall[k] = 1;
                    wallM[k] = spec.wall.mass;
                    wallR[k] = spec.wall.resistance;
                    wallK[k] = spec.wall.stiffness;
                }
                wallPerim[k] = spec.perimeterFactor * 2.0 * std::sqrt(PI);
                wallRad[k] = spec.wallRadiation;
            }
        }
        for (int k : pendingFixed) fixed[size_t(k)] = 1;
        zf(u, b);
        zf(mom, b);
        zf(lPrev, b);
        std::vector<int> degree(size_t(n), 0);
        for (int j = 0; j < b; ++j) {
            ++degree[size_t(bA[size_t(j)])];
            ++degree[size_t(bB[size_t(j)])];
        }
        for (int k = 0; k < n; ++k) isJunction[size_t(k)] = degree[size_t(k)] >= 3;
        nbrStart.assign(size_t(n + 1), 0);
        for (int k = 0; k < n; ++k) nbrStart[size_t(k + 1)] = nbrStart[size_t(k)] + degree[size_t(k)];
        nbrList.assign(size_t(nbrStart[size_t(n)]), 0);
        std::vector<int> fill(nbrStart.begin(), nbrStart.begin() + n);
        for (int j = 0; j < b; ++j) {
            const int a = bA[size_t(j)], bb = bB[size_t(j)];
            nbrList[size_t(fill[size_t(a)]++)] = bb;
            nbrList[size_t(fill[size_t(bb)]++)] = a;
        }
        volLpCoef = 1.0 - std::exp(-2.0 * PI * volumeSourceHz / fs);
        for (auto *v : {&psrc, &portArea, &portAreaTarget, &portAreaStep, &portLen, &portKin, &portKex, &portSlit, &portExtraR,
                        &branchArea})
            zf(*v, b);
        portHalf.assign(size_t(b), 0);
        for (int j = 0; j < b; ++j) {
            if (!hasPortSpec[size_t(j)]) continue;
            const PortSpec &s = portSpecs[size_t(j)];
            portArea[size_t(j)] = portAreaTarget[size_t(j)] = s.area;
            portLen[size_t(j)] = s.length;
            portKin[size_t(j)] = s.kEntrance;
            portKex[size_t(j)] = s.kExit;
            portSlit[size_t(j)] = s.slitWidth;
            portHalf[size_t(j)] = s.halfSections;
            portExtraR[size_t(j)] = s.extraResistance;
        }
        const int nr = int(radNodes.size());
        zf(radUl, nr);
        zf(radLPrev, nr);
        zf(radU, nr);
        for (int r = 0; r < nr; ++r) radOf[size_t(radNodes[size_t(r)])] = r;
        for (int k = 0; k < n; ++k) {
            vol[k] = jmax(area[k], minNodeArea) * dx[k];
            invA[k] = 1.0 / jmax(area[k], 1e-6);
        }
    }

    // ---- Steuerrate
    void setTubeTargets(const Tube &tb, const double *areas, double length, const double *minAreas) {
        for (int i = 0; i < tb.n; ++i) {
            const double a = jmax(0.0, areas[i]);
            areaTarget[size_t(tb.node(i))] = a;
            aminTarget[size_t(tb.node(i))] = minAreas ? jmax(0.0, jmin(a, minAreas[i])) : a;
        }
        if (length > 0) {
            tubeLength[size_t(tb.index)] = length;
            const double d = length / tb.n;
            for (int i = 0; i < tb.n; ++i) dxTarget[size_t(tb.node(i))] = d;
        }
    }
    void setNodeAreaTarget(int node, double a) {
        areaTarget[size_t(node)] = jmax(0.0, a);
        aminTarget[size_t(node)] = areaTarget[size_t(node)];
    }
    void setPortTarget(int branch, double a) { portAreaTarget[size_t(branch)] = jmax(0.0, a); }
    void setPortArea(int branch, double a) {
        portArea[size_t(branch)] = a < 0 ? 0.0 : a;
        portAreaTarget[size_t(branch)] = portArea[size_t(branch)];
        portAreaStep[size_t(branch)] = 0.0;
    }
    void setFixedPressure(int node, double v) { p[size_t(node)] = v; }

    void snapToTargets() {
        for (int k = 0; k < nNodes; ++k) {
            area[k] = areaTarget[k];
            amin[k] = aminTarget[k];
            dx[k] = dxTarget[k];
            vol[k] = jmax(area[k], minNodeArea) * dx[k];
            invA[k] = 1.0 / jmax(area[k], 1e-6);
            areaStep[k] = aminStep[k] = dxStep[k] = 0;
        }
        for (int j = 0; j < nBranches; ++j)
            if (bKind[size_t(j)] == 1) {
                portArea[size_t(j)] = portAreaTarget[size_t(j)];
                portAreaStep[size_t(j)] = 0;
            }
    }

    void beginBlock(int samples) {
        const double inv = 1.0 / jmax(1.0, double(samples));
        double maxP = 0;
        for (int k = 0; k < nNodes; ++k) {
            areaStep[k] = (areaTarget[k] - area[k]) * inv;
            aminStep[k] = (aminTarget[k] - amin[k]) * inv;
            dxStep[k] = (dxTarget[k] - dx[k]) * inv;
            if (!fixed[size_t(k)]) maxP = jmax(maxP, std::fabs(p[k]));
        }
        if (maxP < 1e-9) {
            double maxU = 0;
            for (int j = 0; j < nBranches; ++j) maxU = jmax(maxU, std::fabs(u[size_t(j)]));
            if (maxU < 1e-9) flushState();
        }
        for (int j = 0; j < nBranches; ++j)
            if (bKind[size_t(j)] == 1) portAreaStep[size_t(j)] = (portAreaTarget[size_t(j)] - portArea[size_t(j)]) * inv;
        flushTiny();
    }

    void flushTiny() {
        for (int k = 0; k < nNodes; ++k) {
            if (!fixed[size_t(k)]) tiny(p[k]);
            tiny(wallV[k]);
            tiny(wallY[k]);
            tiny(volSrc1[k]);
            tiny(volSrc2[k]);
        }
        for (int j = 0; j < nBranches; ++j) {
            tiny(u[size_t(j)]);
            tiny(mom[size_t(j)]);
        }
        for (size_t r = 0; r < radUl.size(); ++r) {
            tiny(radUl[r]);
            tiny(radU[r]);
        }
        tiny(radPrevTotal);
        for (auto &s : noise) {
            tiny(s.hp);
            tiny(s.lp1);
            tiny(s.lp2);
            tiny(s.level);
        }
    }

    void setNoiseSources(const NoiseSpec *list, int count) {
        noiseNext.clear();
        for (int i = 0; i < count; ++i) {
            const NoiseSpec &s = list[i];
            const NoiseSource *prev = nullptr;
            for (auto &o : noise)
                if (o.src == s.src && o.fwd == s.fwd) {
                    prev = &o;
                    break;
                }
            NoiseSource ns;
            ns.src = s.src;
            ns.fwd = s.fwd;
            ns.bwd = s.bwd;
            ns.gain = s.gain;
            if (prev) {
                ns.hp = prev->hp;
                ns.lp1 = prev->lp1;
                ns.lp2 = prev->lp2;
            }
            ns.lpCoef = 1.0 - std::exp(-2.0 * PI * s.lowpassHz / fs);
            ns.hpCoef = std::exp(-2.0 * PI * s.highpassHz / fs);
            noiseNext.push_back(ns);
        }
        std::swap(noise, noiseNext);
    }

    void flushState() {
        for (int k = 0; k < nNodes; ++k) {
            if (!fixed[size_t(k)]) p[k] = 0;
            wallV[k] = 0;
            if (std::fabs(wallY[k]) < 1e-12) wallY[k] = 0;
        }
        std::fill(u.begin(), u.end(), 0.0);
        std::fill(mom.begin(), mom.end(), 0.0);
        std::fill(radUl.begin(), radUl.end(), 0.0);
    }

    void reset() {
        std::fill(p.begin(), p.end(), 0.0);
        std::fill(u.begin(), u.end(), 0.0);
        std::fill(mom.begin(), mom.end(), 0.0);
        std::fill(lPrev.begin(), lPrev.end(), 0.0);
        std::fill(wallY.begin(), wallY.end(), 0.0);
        std::fill(wallV.begin(), wallV.end(), 0.0);
        std::fill(radUl.begin(), radUl.end(), 0.0);
        std::fill(radLPrev.begin(), radLPrev.end(), 0.0);
        radPrevTotal = 0;
    }

    // ---- ein Schritt (interne Rate)
    double step() {
        const int n = nNodes, nb = nBranches;
        const double minA = minNodeArea, sq = squeezeArea;
        std::fill(spill.begin(), spill.end(), 0.0);
        for (int k = 0; k < n; ++k) {
            double a = area[k] + areaStep[k];
            if (a < 0) a = 0;
            area[k] = a;
            double am = amin[k] + aminStep[k];
            if (am < 0) am = 0;
            const double amk = am > a ? a : am;
            amin[k] = amk;
            dx[k] += dxStep[k];
            const double d = dx[k];
            const double ia = 1.0 / (a > 1e-6 ? a : 1e-6);
            invA[k] = ia;
            invAmin[k] = 1.0 / (amk > 1e-6 ? amk : 1e-6);
            const double sa = std::sqrt(a);
            sqrtA[k] = sa;
            halfL[k] = d * ia;
            halfR[k] = wallPerim[k] * d * sa * ia * ia * viscF[k];
            const double v = (a > minA ? a : minA) * d;
            const double raw = -(v - vol[k]) * invT;
            const double ae = amin[k] < a ? amin[k] : a;
            if (raw != 0 && ae < sq) {
                const double tt = ae / sq, keep = tt * tt * (3.0 - 2.0 * tt);
                spill[k] += raw * keep;
                const double sp = raw * (1.0 - keep);
                const int s0 = nbrStart[size_t(k)], s1 = nbrStart[size_t(k + 1)];
                int nOpen = 0;
                for (int e = s0; e < s1; ++e) {
                    const int m = nbrList[size_t(e)];
                    if (jmin(area[m], amin[m]) >= sq || aminTarget[m] >= sq) ++nOpen;
                }
                if (nOpen > 0) {
                    const double share = sp / nOpen;
                    for (int e = s0; e < s1; ++e) {
                        const int m = nbrList[size_t(e)];
                        if (jmin(area[m], amin[m]) >= sq || aminTarget[m] >= sq) spill[m] += share;
                    }
                }
            } else {
                spill[k] += raw;
            }
            vol[k] = v;
            invLsum[k] = 0;
            flowSum[k] = extFlow[k];
            extFlow[k] = 0;
        }
        const double c0 = volLpCoef;
        for (int k = 0; k < n; ++k) {
            volSrc1[k] += c0 * (spill[k] - volSrc1[k]);
            volSrc2[k] += c0 * (volSrc1[k] - volSrc2[k]);
            flowSum[k] += volSrc2[k];
        }

        std::fill(psrc.begin(), psrc.end(), 0.0);
        if (!noise.empty()) computeNoise();

        const double visc = std::sqrt(RHO * MU * viscousOmega / 2.0) * viscousScale;
        const double closed = closedArea, halfRho = 0.5 * RHO;
        for (int j = 0; j < nb; ++j) {
            const size_t J = size_t(j);
            const int a = bA[J], b = bB[J];
            double l, r, kf, kb, aEff;
            if (bKind[J] == 0) {
                const double aa = area[a], ab = area[b], ma = amin[a], mb = amin[b];
                aEff = ma < mb ? ma : mb;
                if ((aa < ab ? aa : ab) < closed || aEff < closed) {
                    u[J] = 0;
                    mom[J] = 0;
                    branchArea[J] = aEff;
                    continue;
                }
                const double ia = invA[a], ib = invA[b];
                l = halfRho * (halfL[a] + halfL[b]);
                r = 0.5 * visc * (halfR[a] + halfR[b]);
                const double ima = invAmin[a], imb = invAmin[b];
                const double ef = ima - ib, eb = imb - ia;
                kf = ef > 0 ? halfRho * ef * ef : 0.0;
                kb = eb > 0 ? halfRho * eb * eb : 0.0;
                const double cf = imb - ia, cb = ima - ib;
                if (cf > 0) kf += 0.1 * halfRho * cf * cf;
                if (cb > 0) kb += 0.1 * halfRho * cb * cb;
            } else {
                portArea[J] += portAreaStep[J];
                double ap = portArea[J];
                if (ap < 0) {
                    portArea[J] = 0;
                    ap = 0;
                }
                aEff = ap;
                if (ap < closed) {
                    u[J] = 0;
                    mom[J] = 0;
                    branchArea[J] = ap;
                    continue;
                }
                const double ip = 1.0 / ap, len = portLen[J];
                double ll = RHO * len * ip;
                if (portHalf[J]) ll += halfRho * (halfL[a] + halfL[b]);
                l = ll;
                const double w = portSlit[J];
                double rr = w > 0 ? (12.0 * MU * len * w * w) * ip * ip * ip
                                  : visc * 2.0 * std::sqrt(PI) * len * std::sqrt(ap) * ip * ip;
                rr += portExtraR[J];
                r = rr;
                const double exF = ip - invA[b], exB = ip - invA[a];
                const double kin = portKin[J] * halfRho * ip * ip;
                kf = kin + portKex[J] * halfRho * (exF > 0 ? exF * exF : 0.0);
                kb = kin + portKex[J] * halfRho * (exB > 0 ? exB * exB : 0.0);
            }
            branchArea[J] = aEff;
            const double lp = lPrev[J];
            const double m0 = l < lp ? l * u[J] : mom[J];
            const double c = p[a] - p[b] + psrc[J] + m0 * invT;
            const double bq = l * invT + r;
            double uu;
            if (c >= 0) uu = kf > 0 ? (2.0 * c) / (bq + std::sqrt(bq * bq + 4.0 * kf * c)) : c / bq;
            else if (kb > 0) uu = (2.0 * c) / (bq + std::sqrt(bq * bq - 4.0 * kb * c));
            else uu = c / bq;
            u[J] = uu;
            mom[J] = l * uu;
            lPrev[J] = l;
            flowSum[a] -= uu;
            flowSum[b] += uu;
            if (isJunction[size_t(a)] | isJunction[size_t(b)]) {
                const double il = 1.0 / l;
                invLsum[a] += il;
                invLsum[b] += il;
            }
        }

        double wallRadSum = 0;
        for (int k = 0; k < n; ++k) {
            if (!hasWall[size_t(k)]) continue;
            const double m = wallM[k], r = wallR[k];
            const double v = ((m * invT - 0.5 * r) * wallV[k] + p[k] - wallK[k] * wallY[k]) / (m * invT + 0.5 * r);
            wallV[k] = v;
            wallY[k] += t * v;
            const double sa = area[k] > minA ? sqrtA[k] : std::sqrt(minA);
            const double uw = wallPerim[k] * sa * dx[k] * v;
            wallU[k] = uw;
            flowSum[k] -= uw;
            wallRadSum += uw * wallRad[k];
        }

        const double t2 = t * t;
        double radTotal = wallRadSum;
        const double cl = closedArea;
        for (int k = 0; k < n; ++k) {
            if (fixed[size_t(k)]) continue;
            if (area[k] < cl || amin[k] < cl) {
                const int rr = radOf[size_t(k)];
                if (rr >= 0) {
                    p[k] *= 0.98;
                } else {
                    double sum = 0;
                    int cnt = 0;
                    for (int e = nbrStart[size_t(k)]; e < nbrStart[size_t(k + 1)]; ++e) {
                        const int m = nbrList[size_t(e)];
                        if (area[m] >= cl && amin[m] >= cl) {
                            sum += p[m];
                            ++cnt;
                        }
                    }
                    if (cnt > 0) p[k] += 0.02 * (sum / cnt - p[k]);
                }
                if (rr >= 0) {
                    radUl[size_t(rr)] *= 0.995;
                    radU[size_t(rr)] = radUl[size_t(rr)];
                    radTotal += radUl[size_t(rr)];
                }
                continue;
            }
            double c = vol[k] / RHO_C2;
            if (isJunction[size_t(k)]) {
                const double cMin = t2 * invLsum[k] / 2.4;
                if (c < cMin) c = cMin;
            }
            const int r = radOf[size_t(k)];
            if (r < 0) {
                p[k] += (t / c) * flowSum[k];
            } else {
                const size_t R = size_t(r);
                const double a = area[k] > 1e-4 ? area[k] : 1e-4;
                const double lr = (8.0 * RHO) / (3.0 * PI * std::sqrt(PI * a));
                const double rr = (128.0 * RHO * C_SOUND) / (9.0 * PI * PI * a);
                const double pOld = p[k];
                const double lp = radLPrev[R];
                double ulPrev = radUl[R];
                if (lp > 0 && lr > lp) ulPrev *= lp / lr;
                radLPrev[R] = lr;
                const double h = t / (2.0 * lr), g = 0.5 / rr;
                const double pNew = (pOld * (c * invT - 0.5 * h - g) + flowSum[k] - ulPrev) / (c * invT + 0.5 * h + g);
                p[k] = pNew;
                const double ul = ulPrev + h * (pOld + pNew);
                radUl[R] = ul;
                const double ur = 0.5 * (ulPrev + ul) + g * (pNew + pOld);
                radU[R] = ur;
                radTotal += ur;
            }
        }
        const double o = (radTotal - radPrevTotal) * invT;
        radPrevTotal = radTotal;
        out = o;
        return o;
    }

    void computeNoise() {
        const double scale = noiseScale * std::sqrt(96000.0 / fs);
        const double sat = 12000.0 * 12000.0 - RE_CRIT * RE_CRIT;
        for (auto &s : noise) {
            const double a = branchArea[size_t(s.src)], uu = u[size_t(s.src)];
            double amp = 0;
            if (a > closedArea) {
                const double re = (std::fabs(uu) * 2.0) / (NU * std::sqrt(PI * a));
                if (re > RE_CRIT) {
                    const double x = re * re - RE_CRIT * RE_CRIT;
                    amp = (s.gain * scale * x) / (1.0 + x / sat);
                }
            }
            const double w = rng.bipolar() * 1.732;
            s.hp += (1.0 - s.hpCoef) * (w - s.hp);
            const double hpOut = w - s.hp;
            s.lp1 += s.lpCoef * (hpOut - s.lp1);
            s.lp2 += s.lpCoef * (s.lp1 - s.lp2);
            s.level = amp;
            if (amp == 0) continue;
            const double v = amp * s.lp2;
            if (uu >= 0) psrc[size_t(s.fwd)] += v;
            else psrc[size_t(s.bwd)] -= v;
        }
    }
};

}  // namespace mk::vt
