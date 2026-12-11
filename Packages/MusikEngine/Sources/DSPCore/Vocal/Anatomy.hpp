// Sprechapparat: Mittelschnitt des menschlichen Kopfes (Nachbau von CHIMERA anatomy/human.rs).
// Kiefer, Zunge, Gaumensegel und Lippen ergeben eine Innen- und Außenwand; ein Strahlengitter misst den
// Abstand dazwischen, daraus werden Querschnittsflächen und schließlich zwei gleichmäßige Röhren.
#pragma once

#include <array>

#include "Geom.hpp"

namespace mk::vt {

enum ArticKey : int {
    A_JAW, A_TBX, A_TBY, A_TTX, A_TTY, A_CURL, A_ROOT, A_LIPAP, A_LIPPROT, A_LIPWIDTH, A_LABIODENTAL, A_VELUM, A_LARYNX,
    A_EPILARYNX, A_VENTRICULAR, A_LATERAL, A_DORSUM, N_ARTIC
};

using Artic = std::array<double, N_ARTIC>;

/// Ruhestellung (Schwa), Schablonen-Koordinaten
inline const Artic &neutralArtic() {
    static const Artic n = {0.6, 2.9, 6.85, 6.45, 7.3, 0.0, 0.0, 0.7, 0.2, 0.5, 0.0, -0.15, 0.0, 0.0, 0.0, 0.0, 0.0};
    return n;
}

/// Teil-Artikulation: nur gesetzte Werte
struct ArticPatch {
    double v[N_ARTIC];
    bool has[N_ARTIC] = {};
    ArticPatch &set(int k, double x) {
        v[k] = x;
        has[k] = true;
        return *this;
    }
    bool empty() const {
        for (bool h : has)
            if (h) return false;
        return true;
    }
};

struct HumanBody {
    double scale, pharynx, tongueRadius, lipWidth, foldLength, openPhase;
};
constexpr HumanBody BODY_MALE{1.0, 1.0, 2.25, 4.6, 1.0, 0.0};
constexpr HumanBody BODY_FEMALE{0.9, 0.88, 2.2, 4.4, 0.67, 0.13};
constexpr HumanBody BODY_CHILD{0.74, 0.8, 2.15, 4.0, 0.35, 0.13};

inline Vec2 restTip(double jaw, double tbX, double tbY) {
    const double cx = -2.5, cy = 10.5, px = 6.45, py = 7.35, ang = -jaw / 9.84, dx = px - cx, dy = py - cy;
    const double x = cx + dx * std::cos(ang) - dy * std::sin(ang), y = cy + dx * std::sin(ang) + dy * std::cos(ang);
    return {x + 0.3 * (tbX - neutralArtic()[A_TBX]), y + 0.35 * (tbY - neutralArtic()[A_TBY])};
}

struct GridSample {
    Vec2 inner, outer, mid;
    double d = 0, area = 0, s = 0;
    uint8_t region = 0;
    double ray = 0;
};

struct HumanFrame {
    std::vector<GridSample> grid;
    double length = 0, pharynxLength = 0, teethS = 0, lipS = 0, velumPort = 0, lipArea = 0;
    Vec2 tip;
    int splitIndex = -1;
};

namespace detail {
struct Projection {
    double s, dist, signedDist, x, y;
    size_t seg;
};
inline Projection projectOn(const Polyline &pl, const std::vector<double> &cum, double px, double py) {
    double best = INFINITY, bs = 0, bx = 0, by = 0, sign = 1;
    size_t bseg = 0;
    for (size_t i = 0; i + 1 < pl.xs.size(); ++i) {
        const double ax = pl.xs[i], ay = pl.ys[i], ex = pl.xs[i + 1] - ax, ey = pl.ys[i + 1] - ay, l2 = ex * ex + ey * ey;
        if (l2 < 1e-12) continue;
        double t = ((px - ax) * ex + (py - ay) * ey) / l2;
        t = t < 0 ? 0 : (t > 1 ? 1 : t);
        const double qx = ax + ex * t, qy = ay + ey * t, d = std::hypot(px - qx, py - qy);
        if (d < best) {
            best = d;
            bs = cum[i] + t * std::sqrt(l2);
            bx = qx;
            by = qy;
            const double cross = ex * (py - ay) - ey * (px - ax);
            sign = cross < 0 ? 1.0 : -1.0;
            bseg = i;
        }
    }
    return {bs, best, sign * best, bx, by, bseg};
}
inline Vec2 pointAlong(const Polyline &pl, const std::vector<double> &cum, double s) {
    size_t i = 0;
    while (i + 2 < cum.size() && cum[i + 1] < s) ++i;
    const double l = cum[i + 1] - cum[i];
    const double u = l > 1e-9 ? clamp((s - cum[i]) / l, 0.0, 1.0) : 0.0;
    return {pl.xs[i] + (pl.xs[i + 1] - pl.xs[i]) * u, pl.ys[i] + (pl.ys[i + 1] - pl.ys[i]) * u};
}
inline double signedGap(const Polyline &pl, double px, double py) {
    double best = INFINITY;
    bool inside = false;
    for (size_t i = 0; i + 1 < pl.xs.size(); ++i) {
        const double ax = pl.xs[i], ay = pl.ys[i], bx = pl.xs[i + 1], by = pl.ys[i + 1], ex = bx - ax, ey = by - ay;
        const double l2 = ex * ex + ey * ey;
        double t = l2 > 1e-12 ? ((px - ax) * ex + (py - ay) * ey) / l2 : 0.0;
        t = t < 0 ? 0 : (t > 1 ? 1 : t);
        const double dx = px - ax - ex * t, dy = py - ay - ey * t, d2 = dx * dx + dy * dy;
        if (d2 < best) best = d2;
        if ((ay > py) != (by > py) && px < ax + ((py - ay) * ex) / ey) inside = !inside;
    }
    const double d = std::sqrt(best);
    return inside ? -d : d;
}
inline std::pair<double, Vec2> closestApproach(const Polyline &pl, const std::vector<double> &cum, const std::vector<Vec2> &pts) {
    double d = INFINITY;
    size_t seg = 0;
    for (const Vec2 &p : pts) {
        const Projection pr = projectOn(pl, cum, p.x, p.y);
        if (pr.signedDist < d) {
            d = pr.signedDist;
            seg = pr.seg;
        }
    }
    const double ex = pl.xs[seg + 1] - pl.xs[seg], ey = pl.ys[seg + 1] - pl.ys[seg];
    double l = std::hypot(ex, ey);
    if (l == 0 || std::isnan(l)) l = 1;
    return {d, {ey / l, -ex / l}};
}
}  // namespace detail

struct HumanVocalTract {
    static constexpr double DEG = PI / 180.0, LAB_HANDOVER = 0.5, LAB_GAP = 0.3, LAB_FRONT_OPENS = 0.7, LAB_FRONT_RAMP = 0.1;
    static constexpr size_t ARC_POINTS = 32, MAX_CROSS = 64;

    HumanBody body;
    double k;
    std::vector<Vec2> pharWall, palate, nasalCavity;
    Vec2 pns, condyle, polarC, polarC2;
    double contactTip = 1, contactBody = 1;
    Vec2 contactTipN{0, -1}, contactBodyN{0, -1};
    // Flächengesetz A = α·d^β je Region
    double lawPh[2] = {2.0, 1.4}, lawOr[2] = {2.6, 1.4}, lawFr[2] = {2.0, 1.4}, lawAh[2] = {1.6, 1.4};

    // Arbeitsspeicher
    double tmp[MAX_CROSS], crossT[MAX_CROSS];
    bool crossExit[MAX_CROSS];
    std::vector<Vec2> vel, velOral, velNasal, upperLipIn, lowerLipIn, root, arcPts, blade, under, back, tipPts;
    Polyline outer, inner, roof, outline;
    std::vector<double> cum;

    explicit HumanVocalTract(HumanBody b = BODY_MALE) : body(b), k(b.scale) {
        auto P = [this](double x, double y) { return p(x, y); };
        pharWall = catmullRom({P(-1.0, -1.5), P(-1.1, 1.5), P(-1.2, 3.6), P(-1.3, 5.6), P(-1.38, 7.5), P(-1.33, 8.9), P(-1.05, 10.1),
                               P(-0.45, 10.9), P(0.4, 11.3)},
                              4);
        pns = P(1.0, 9.75);
        palate = catmullRom({P(1.0, 9.6), P(1.8, 9.92), P(2.7, 10.18), P(3.6, 10.3), P(4.4, 10.25), P(5.1, 10.05), P(5.7, 9.72),
                             P(6.15, 9.36), P(6.5, 9.05), P(6.78, 8.7), P(6.98, 8.3), P(7.12, 7.95)},
                            3);
        condyle = P(-2.5, 10.5);
        polarC = P(2.6, 6.95);
        polarC2 = P(5.0, 6.85);
        nasalCavity = catmullRom({pns, P(2.5, 10.8), P(5.0, 11.2), P(7.3, 10.6), P(8.0, 10.1)}, 4);
        for (auto *v : {&vel, &velOral, &velNasal, &upperLipIn, &lowerLipIn, &root, &arcPts, &blade, &under, &back, &tipPts})
            v->reserve(256);
        for (auto *pl : {&outer, &inner, &roof, &outline}) pl->reserve(256);
        cum.reserve(256);
    }

    Vec2 p(double x, double y) const {
        const double xx = x > 0.5 ? 0.5 + (x - 0.5) * 0.86 : x;
        const double yy = y < 7.0 ? 7.0 - (7.0 - y) * body.pharynx : y;
        return {xx * k, yy * k};
    }
    double sizeK() const { return k; }

    struct Measured {
        Vec2 inner, outer;
        double d;
    };

    double fanInner(Vec2 o, Vec2 dir, double tOut) {
        const size_t n = rayCrossings(o.x, o.y, dir.x, dir.y, inner, 0.0, tOut + 1.5 * k, crossT, crossExit, MAX_CROSS);
        for (size_t i = 1; i < n; ++i) {
            const double t = crossT[i];
            const bool e = crossExit[i];
            long jj = long(i) - 1;
            while (jj >= 0 && crossT[jj] > t) {
                crossT[jj + 1] = crossT[jj];
                crossExit[jj + 1] = crossExit[jj];
                --jj;
            }
            crossT[jj + 1] = t;
            crossExit[jj + 1] = e;
        }
        double tIn;
        size_t i = 0;
        if (n > 0 && crossExit[0]) {
            tIn = crossT[0];
            i = 1;
        } else {
            const double backLen = 2.5 * k;
            const size_t nBack = rayPolyline(o.x, o.y, -dir.x, -dir.y, inner, 0.0, backLen, tmp, MAX_CROSS);
            double tb = backLen;
            for (size_t q = 0; q < nBack; ++q) tb = jmin(tb, tmp[q]);
            tIn = -tb;
        }
        double tissue = 0;
        while (i < n && crossT[i] < tOut) {
            if (crossExit[i]) {
                ++i;
                continue;
            }
            const double bb = i + 1 < n ? crossT[i + 1] : tOut + 1.5 * k;
            tissue += jmin(bb, tOut) - crossT[i];
            i += 2;
        }
        return tIn + tissue;
    }

    bool measure(Vec2 o, Vec2 dir, double maxLen, bool fan, Measured &m) {
        const size_t nOut = rayPolyline(o.x, o.y, dir.x, dir.y, outer, 0.0, maxLen, tmp, MAX_CROSS);
        if (nOut == 0) return false;
        double tOut = INFINITY;
        for (size_t i = 0; i < nOut; ++i) tOut = jmin(tOut, tmp[i]);
        double tIn;
        if (fan) {
            tIn = fanInner(o, dir, tOut);
        } else {
            const size_t nIn = rayPolyline(o.x, o.y, dir.x, dir.y, inner, 0.0, tOut + 1.5 * k, tmp, MAX_CROSS);
            tIn = -INFINITY;
            for (size_t i = 0; i < nIn; ++i)
                if (tmp[i] > tIn && tmp[i] < tOut + 1.5 * k) tIn = tmp[i];
            if (tIn == -INFINITY) tIn = jmax(0.0, tOut - 3.5 * k);
        }
        m.d = jmax(0.0, tOut - tIn);
        m.inner = add(o, scale(dir, jmin(tIn, tOut)));
        m.outer = add(o, scale(dir, tOut));
        return true;
    }

    void compute(const Artic &a, HumanFrame &f) {
        const double lar = a[A_LARYNX] * k;
        const Vec2 glottis = add(p(0, 0), v2(0, lar));
        // Kiefer: Drehung um das Kiefergelenk
        const Vec2 jawRef = p(6.95, 7.75);
        const double jawR = dist(condyle, jawRef);
        const double phi = -clamp(a[A_JAW], -0.2, 3.0) * k / jawR;
        auto J = [&](double x, double y) { return rotateAbout(p(x, y), condyle, phi); };

        // Gaumensegel
        const double vOpen = clamp(a[A_VELUM] / 1.2, 0.0, 1.0);
        const double vAng = (194.0 + 46.0 * vOpen) * DEG, vLen = 2.8 * k;
        vel.clear();
        velOral.clear();
        velNasal.clear();
        for (int i = 0; i <= 10; ++i) {
            const double s = i / 10.0;
            const double sag = std::sin(s * PI) * k * (0.3 * vOpen - 0.12);
            const Vec2 c = add(polar(pns, vLen * s, vAng), v2(0, -sag));
            const Vec2 nrm = v2(-std::sin(vAng), std::cos(vAng));
            const double th = (0.48 - 0.2 * s) * k;
            velOral.push_back(add(c, scale(nrm, th)));
            velNasal.push_back(sub(c, scale(nrm, th)));
            vel.push_back(c);
        }
        const Vec2 pal0 = palate[0];
        for (size_t i = 0; i < velOral.size(); ++i) {
            const double u = double(i) / 10.0 / 0.35;
            if (u < 1.0) velOral[i] = lerpV(velOral[i], pal0, (1.0 - u) * (1.0 - u));
        }

        // Außenwand
        outer.clear();
        const double uvY = velOral.back().y - 0.3 * k;
        for (size_t i = 0; i < pharWall.size(); ++i) {
            const Vec2 q = pharWall[i];
            if (q.y < uvY) {
                outer.push(q);
                continue;
            }
            if (i > 0) {
                const Vec2 aa = pharWall[i - 1];
                outer.push(lerpV(aa, q, clamp((uvY - aa.y) / jmax(1e-9, q.y - aa.y), 0.0, 1.0)));
            }
            break;
        }
        const size_t roofStart = outer.size();
        for (size_t i = velOral.size(); i-- > 0;) outer.push(velOral[i]);
        outer.append(palate, true);
        const size_t roofEnd = outer.size() - 1;
        // Oberlippe
        const double prot = clamp(a[A_LIPPROT], -0.2, 1.6) * k;
        const double spreadW = clamp(a[A_LIPWIDTH], 0.0, 1.0);
        const double yMid = (7.85 - 0.3 * a[A_JAW]) * k;
        const double lab = clamp(a[A_LABIODENTAL], 0.0, 1.0);
        const double ap = a[A_LIPAP] * k;
        const double lipFrontX = p(8.15 + 0.12 * (1.0 - spreadW), 0.0).x + prot * 0.95;
        Vec2 ulEdge = v2(lipFrontX - 0.15 * k, yMid + ap * 0.35 + lab * 0.35 * k);
        Vec2 llEdge = v2(lipFrontX - 0.25 * k, yMid - ap * 0.65);
        if (lab > 0) {
            const Vec2 incisor = palate.back();
            const Vec2 target = v2(incisor.x + 0.05 * k, incisor.y - jmax(a[A_LIPAP] * k, -0.1));
            llEdge = lerpV(llEdge, target, lab);
            ulEdge = lerpV(ulEdge, v2(incisor.x + 0.55 * k, incisor.y + 0.45 * k), lab * 0.7);
        }
        const Vec2 ulBase = p(7.32, 8.35);
        bezier3(ulBase, add(ulBase, v2(0.3 * k + prot * 0.4, 0.05 * k)), add(ulEdge, v2(-0.35 * k, 0.12 * k)), ulEdge, 7, upperLipIn);
        outer.append(upperLipIn, false);

        // Zunge
        const double r = body.tongueRadius * k;
        const Vec2 b = p(a[A_TBX], a[A_TBY]);
        const Vec2 b0 = p(neutralArtic()[A_TBX], neutralArtic()[A_TBY]);
        const Vec2 vallecula = add(p(0.75, 3.3), v2(0.45 * (b.x - b0.x) + a[A_ROOT] * k, 0.3 * (b.y - b0.y) + 0.55 * lar));
        const Vec2 epiBase = add(p(0.3, 2.4), v2(0, lar));
        const Vec2 epiTip = add(p(0.0, 4.5), v2(0.35 * (vallecula.x - 0.75 * k), lar * 0.8 + 0.15 * (b.y - b0.y)));
        const double thB = 200.0 * DEG;
        const Vec2 pB = polar(b, r, thB);
        const Vec2 tanB = v2(std::sin(thB), -std::cos(thB));
        const double hR = dist(vallecula, pB) / 3.0;
        bezier3(vallecula, add(vallecula, v2(0.08 * k, hR)), sub(pB, scale(tanB, hR)), pB, 9, root);
        Vec2 tip = p(a[A_TTX], a[A_TTY]);
        if (dist(tip, b) < r * 1.05) tip = add(b, scale(norm(sub(tip, b)), r * 1.05));
        auto ta = tangentAngle(b, r, tip, true);
        double thF = ta ? *ta : std::atan2(tip.y - b.y, tip.x - b.x);
        while (thF > thB) thF -= 2.0 * PI;
        while (thF < thB - 2.0 * PI) thF += 2.0 * PI;
        arc(b, r, thB, thF, ARC_POINTS, arcPts);
        const Vec2 pF = arcPts.back();
        const Vec2 tanF = v2(std::sin(thF), -std::cos(thF));
        const double bl = dist(pF, tip);
        const double curl = clamp(a[A_CURL], 0.0, 1.0);
        const Vec2 ctrl = add(add(pF, scale(tanF, bl * 0.5)), v2(0, (0.18 + 0.5 * curl) * k));
        bezier2(pF, ctrl, tip, 7, blade);
        if (a[A_DORSUM] > 0) {
            const double x0 = b.x, x1 = tip.x;
            auto dip = [&](Vec2 q) {
                const double u = (q.x - x0) / jmax(1e-6, x1 - x0);
                if (u <= 0 || u >= 1) return q;
                const double w = std::sin(PI * std::pow(u, 0.8));
                return add(q, v2(0, -a[A_DORSUM] * 0.9 * k * w * w));
            };
            for (auto &q : arcPts) q = dip(q);
            for (size_t i = 1; i + 1 < blade.size(); ++i) blade[i] = dip(blade[i]);
        }
        const Vec2 fren = J(5.7, 6.15);
        bezier2(tip, add(tip, v2(-0.3 * k - curl * 0.4 * k, -0.6 * k)), fren, 6, under);
        const std::vector<Vec2> floorPts = {fren, J(6.2, 6.25), J(6.45, 6.55)};
        const Vec2 liTip = J(6.95, 7.75);
        const std::vector<Vec2> lowerTeeth = {J(6.45, 6.55), J(6.72, 7.15), liTip, J(7.12, 7.45)};
        const Vec2 llBase = J(7.12, 7.45);
        bezier3(llBase, add(llBase, v2(0.25 * k + prot * 0.3, -0.05 * k)), add(llEdge, v2(-0.3 * k, -0.12 * k)), llEdge, 7, lowerLipIn);

        // Innenwand
        inner.clear();
        inner.push(epiBase).push(epiTip);
        const double yRoot = epiTip.y + 0.05 * k;
        back.clear();
        back.insert(back.end(), root.begin(), root.end());
        back.insert(back.end(), arcPts.begin() + 1, arcPts.end());
        const size_t rootLen = root.size();
        size_t start = back.size() - 1;
        for (size_t s = 0; s < back.size(); ++s)
            if (back[s].y > yRoot) {
                if (s > 0) {
                    const Vec2 aa = back[s - 1], bb = back[s];
                    inner.push(lerpV(aa, bb, clamp((yRoot - aa.y) / jmax(1e-9, bb.y - aa.y), 0.0, 1.0)));
                }
                start = s;
                break;
            }
        if (start < rootLen) {
            for (size_t i = start; i < rootLen; ++i) inner.push(root[i]);
            inner.append(arcPts, true);
        } else {
            for (size_t i = start - rootLen + 1 + 1; i < arcPts.size(); ++i) inner.push(arcPts[i]);
        }
        inner.append(blade, true);
        inner.append(under, true);
        inner.append(floorPts, true);
        inner.append(lowerTeeth, true);
        inner.append(lowerLipIn, false);

        // Gitter
        auto &grid = f.grid;
        grid.clear();
        const double yEpiTop = glottis.y + 2.4 * k * body.pharynx;
        const double yPharTop = polarC.y;
        const int nPh = 12;
        int splitIndex = -1;
        size_t teethIdx;
        auto sample = [](const Measured &m, uint8_t region) {
            GridSample g;
            g.inner = m.inner;
            g.outer = m.outer;
            g.mid = lerpV(m.inner, m.outer, 0.5);
            g.d = m.d;
            g.region = region;
            g.ray = m.d;
            return g;
        };
        Measured m;
        for (int i = 0; i < nPh; ++i) {
            const double y = lerp(yEpiTop + 0.12 * k, yPharTop, double(i) / nPh);
            if (measure(v2(4.6 * k, y), v2(-1, 0), 9.0 * k, false, m)) grid.push_back(sample(m, 1));
        }
        const int nRad = 30;
        for (int i = 0; i <= nRad; ++i) {
            const double t = double(i) / nRad;
            const double ang = lerp(180.0, 36.0, t) * DEG;
            const double w = t < 0.45 ? 0.0 : (t - 0.45) / 0.55;
            const Vec2 c = lerpV(polarC, polarC2, w * w * (3.0 - 2.0 * w));
            const Vec2 dir = v2(std::cos(ang), std::sin(ang));
            if (!measure(c, dir, 8.0 * k, true, m)) continue;
            if (splitIndex < 0 && ang <= 150.0 * DEG) splitIndex = int(grid.size());
            grid.push_back(sample(m, splitIndex < 0 ? 1 : 2));
        }
        const Vec2 incisorTip = palate.back();
        const double xStart = incisorTip.x + 0.03 * k;
        const double xEnd = jmax(xStart + 0.3 * k, jmin(ulEdge.x, llEdge.x) - 0.04 * k);
        const int nFr = 6;
        teethIdx = grid.size();
        for (int i = 0; i < nFr; ++i) {
            const double x = lerp(xStart, xEnd, double(i) / (nFr - 1.0));
            if (measure(v2(x, 4.0 * k), v2(0, 1), 8.0 * k, false, m)) {
                if (x > llEdge.x) {
                    const double face = jmin(llEdge.y - (x - llEdge.x) * 4.0 / 3.0, m.outer.y);
                    const double open = smoothstep(LAB_FRONT_OPENS, 1.0, lab) * smoothstep(0.0, LAB_FRONT_RAMP * k, x - llEdge.x);
                    const double yIn = lerp(face, m.outer.y - 3.5 * k, open);
                    m.inner = v2(x, yIn);
                    m.d = m.outer.y - yIn;
                }
                grid.push_back(sample(m, 3));
            }
        }
        f.splitIndex = splitIndex;
        const double lipW = (1.1 + (body.lipWidth - 1.1) * spreadW) * k;

        // Weichteil-Kontakt am Gaumen
        roof.clear();
        roof.xs.assign(outer.xs.begin() + long(roofStart), outer.xs.begin() + long(roofEnd) + 1);
        roof.ys.assign(outer.ys.begin() + long(roofStart), outer.ys.begin() + long(roofEnd) + 1);
        cum.assign(roof.xs.size(), 0.0);
        for (size_t i = 1; i < roof.xs.size(); ++i) cum[i] = cum[i - 1] + std::hypot(roof.xs[i] - roof.xs[i - 1], roof.ys[i] - roof.ys[i - 1]);
        tipPts.clear();
        tipPts.insert(tipPts.end(), blade.begin() + 2, blade.end());
        tipPts.insert(tipPts.end(), under.begin() + 1, under.begin() + 3);
        const auto tipC = detail::closestApproach(roof, cum, tipPts);
        const auto bodyC = detail::closestApproach(roof, cum, arcPts);
        contactTip = tipC.first;
        contactBody = bodyC.first;
        contactTipN = tipC.second;
        contactBodyN = bodyC.second;
        {
            outline.clear();
            outline.append(root, false);
            outline.append(arcPts, true);
            outline.append(blade, true);
            outline.append(under, true);
            outline.append(floorPts, true);
            outline.push(root[0]);
            const double press = 1.0 - smoothstep(-0.06 * k, 0.0, jmin(tipC.first, bodyC.first));
            const double half = 0.1 * k * (1.0 + press);
            const double roofLen = cum.back();
            for (auto &g : grid) {
                if (g.region == 0) continue;
                const auto pr = detail::projectOn(roof, cum, g.outer.x, g.outer.y);
                const double onRoof = 1.0 - smoothstep(0.15 * k, 0.25 * k, pr.dist);
                if (onRoof <= 0) continue;
                double dc = detail::signedGap(outline, g.outer.x, g.outer.y);
                if (dc - half - pr.dist <= 0.6 * k) {
                    for (double fr : {-1.0, -0.5, 0.5, 1.0}) {
                        const Vec2 q = detail::pointAlong(roof, cum, clamp(pr.s + fr * half, 0.0, roofLen));
                        dc = jmin(dc, detail::signedGap(outline, q.x, q.y));
                    }
                }
                const double w = (1.0 - smoothstep(0.15 * k, 0.6 * k, dc)) * onRoof;
                const double cap = (1.0 - smoothstep(0.45 * k, 0.6 * k, dc)) * onRoof;
                if (w <= 0 && cap <= 0) continue;
                const double dp = jmax(0.0, dc);
                const double dm = g.d + (jmin(g.d, dp) - g.d) * cap;
                g.d = dm + (dp - dm) * w;
            }
        }
        // Lippenkontakt
        {
            const double edgeX = jmin(ulEdge.x, llEdge.x), rl = 0.6 * k;
            const double labOpen = smoothstep(0.0, LAB_HANDOVER, lab);
            const double apEff = labOpen >= 1.0 ? INFINITY : ap + LAB_GAP * k * labOpen / (1.0 - labOpen);
            const double px = palate.back().x;
            for (auto &g : grid) {
                if (g.region != 3 || g.mid.x < px) continue;
                const double dxl = jmax(0.0, edgeX - g.mid.x);
                g.d = jmin(g.d, jmax(0.0, apEff + dxl * dxl / (2.0 * rl)));
            }
        }
        // Flächen
        const double teethX = palate.back().x;
        for (auto &g : grid) {
            if (g.region == 1) g.area = lawPh[0] * std::pow(g.d, lawPh[1]);
            else if (g.region == 2) {
                const double ahead = smoothstep(0.0, 0.4 * k, g.mid.x - tip.x);
                g.area = lerp(lawOr[0] * std::pow(g.d, lawOr[1]), lawAh[0] * std::pow(g.d, lawAh[1]), ahead);
            } else {
                const double u = clamp((g.mid.x - teethX) / (0.45 * k), 0.0, 1.0);
                const double dental = lawFr[0] * std::pow(g.d, lawFr[1]);
                const double lip = (PI / 4.0) * g.d * lipW;
                g.area = lerp(dental, lip, u);
            }
        }
        for (size_t i = 1; i + 1 < grid.size(); ++i) {
            const double lim = 1.35 * jmax(grid[i - 1].area, grid[i + 1].area);
            if (grid[i].area > lim) grid[i].area = lim;
        }
        if (a[A_LATERAL] > 0)
            for (auto &g : grid)
                if (g.region >= 2 && dist(g.mid, tip) < 1.4 * k) g.area = jmax(g.area, a[A_LATERAL] * 0.35 * k * k);
        // Mittellinie
        const double epiLen = 2.4 * k * body.pharynx;
        double s = epiLen;
        for (size_t i = 0; i < grid.size(); ++i) {
            if (i > 0) s += dist(grid[i].mid, grid[i - 1].mid);
            grid[i].s = s;
        }
        const size_t last = grid.size() - 1;
        f.teethS = teethIdx < grid.size() ? grid[teethIdx].s : grid[last].s;
        f.lipS = grid[last].s;
        f.pharynxLength = splitIndex > 0 ? grid[size_t(splitIndex)].s : grid[size_t(nPh)].s;
        f.length = f.lipS;
        f.lipArea = grid[last].area;
        f.velumPort = jmax(0.0, a[A_VELUM]) * k * k;
        f.tip = tip;
    }

    double epilarynxArea(const Artic &a, double s, double epiLen) const {
        const double u = s / epiLen;
        const double vent = 0.95 * (1.0 - 0.75 * clamp(a[A_VENTRICULAR], 0.0, 1.0));
        const double top = lerp(1.9, 0.35, clamp(a[A_EPILARYNX], 0.0, 1.0));
        auto fn = [&](double x) { return x < 0.3 ? 1.3 : (x < 0.5 ? vent : jmin(lerp(1.2, top, (x - 0.5) / 0.5), top)); };
        const double r = 0.03;
        double area = fn(u);
        for (double u0 : {0.3, 0.5})
            if (std::fabs(u - u0) < r) area = lerp(fn(u0 - r), fn(u0 + r), (u - (u0 - r)) / (2.0 * r));
        return area * k * k;
    }

    /// Zwei gleichmäßige Röhren (Rachen: Glottis → Gaumensegel, Mund: → Lippen), harmonisches Mittel je Abschnitt
    std::pair<double, double> resample(const Artic &a, const HumanFrame &f, double *outPh, int nPhOut, double *outOr, int nOrOut,
                                       double *minPh, double *minOr) const {
        const double epiLen = 2.4 * k * body.pharynx;
        const auto &g = f.grid;
        const double flare = 0.1 * epiLen;
        auto areaAt = [&](double s) -> double {
            if (s <= epiLen - flare) return epilarynxArea(a, s, epiLen);
            if (s <= epiLen) return lerp(epilarynxArea(a, s, epiLen), g[0].area, (s - (epiLen - flare)) / flare);
            if (s <= g[0].s) return g[0].area;
            size_t lo = 0, hi = g.size() - 1;
            if (s >= g[hi].s) return g[hi].area;
            while (hi - lo > 1) {
                const size_t mid = (lo + hi) >> 1;
                if (g[mid].s <= s) lo = mid;
                else hi = mid;
            }
            const double t = (s - g[lo].s) / jmax(1e-9, g[hi].s - g[lo].s);
            return lerp(g[lo].area, g[hi].area, t);
        };
        auto fill = [&](double s0, double s1, double *out, int n, double *mins) {
            const double d = (s1 - s0) / n;
            const int sub = 8;
            size_t gi = 0;
            for (int i = 0; i < n; ++i) {
                double inv = 0, mn = INFINITY;
                bool closed = false;
                for (int jj = 0; jj < sub; ++jj) {
                    const double area = areaAt(s0 + d * (i + (jj + 0.5) / sub));
                    if (area < mn) mn = area;
                    if (area <= 1e-5) {
                        closed = true;
                        break;
                    }
                    inv += 1.0 / area;
                }
                const double a0 = s0 + d * i, a1 = s0 + d * (i + 1.0) + (i == n - 1 ? 1e-6 : 0.0);
                while (gi < g.size() && g[gi].s < a0) ++gi;
                for (size_t q = gi; q < g.size() && g[q].s <= a1; ++q) {
                    if (g[q].area < mn) mn = g[q].area;
                    if (g[q].area <= 1e-5) closed = true;
                }
                out[i] = closed ? 0.0 : sub / inv;
                if (mins) mins[i] = closed ? 0.0 : jmin(mn, out[i]);
            }
        };
        const double sp = f.pharynxLength;
        fill(0.0, sp, outPh, nPhOut, minPh);
        fill(sp, f.lipS, outOr, nOrOut, minOr);
        return {sp, f.lipS - sp};
    }
};

}  // namespace mk::vt
