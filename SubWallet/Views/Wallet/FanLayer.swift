import SwiftUI

/// Everything the fan needs to place cards for one frame.
struct WalletModel {
    let groups: [CategoryGroup]
    let route: SubCategory?
    let ciIdx: Int
    let list: [SubInfo]
    let gFocus: Int
    let sFocus: Int
    let selIdx: Int?

    var gN: Int { groups.count }
    var sN: Int { list.count }
    var inCat: Bool { route != nil && ciIdx >= 0 }

    init(subs: [SubInfo], route: SubCategory?, gFocus: Int, sFocus: Int, selected: UUID?) {
        let gs = Aggregate.centerOut(Aggregate.ranked(subs))
        groups = gs
        let ci = route.flatMap { r in gs.firstIndex { $0.category == r } } ?? -1
        ciIdx = ci
        self.route = ci >= 0 ? route : nil
        list = ci >= 0 ? gs[ci].subs : []
        self.gFocus = gs.isEmpty ? 0 : min(max(0, gFocus), gs.count - 1)
        self.sFocus = list.isEmpty ? 0 : min(max(0, sFocus), list.count - 1)
        if ci >= 0, let sel = selected {
            selIdx = list.firstIndex { $0.id == sel }
        } else {
            selIdx = nil
        }
    }

    static func mid(_ n: Int) -> Int { max(0, (n - 1) / 2) }
}

struct Placement {
    var pose: CardPose
    var opacity: Double
    var z: Double
    var lifted: Bool
    var lower: Double
    var dim: Double
    var tAnim: Animation?
    var oAnim: Animation?
}

/// Renders every category card and every subscription card with its pose.
/// It is the only view that reads the live scrub values, so per-frame updates stay local.
struct FanLayer: View {
    let model: WalletModel
    let geo: WalletGeometry
    let scrub: FanScrub
    let entered: Bool
    let fanning: Bool
    let mainCurrency: String

    private var fm: FanMath { FanMath(g: geo) }
    private static let spring = Animation.spring(response: 0.6, dampingFraction: 0.82)

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.groups.enumerated()), id: \.element.id) { i, group in
                let p = placeCategory(i)
                CategoryCardFace(group: group, mainCurrency: mainCurrency, lower: p.lower, dim: p.dim, lifted: p.lifted)
                    .modifier(PlacedCard(p: p))
            }
            ForEach(Array(model.groups.enumerated()), id: \.element.id) { c, group in
                ForEach(Array(group.subs.enumerated()), id: \.element.id) { j, sub in
                    let p = placeSub(c, j)
                    SubscriptionCardFace(sub: sub, mainCurrency: mainCurrency, lower: p.lower, dim: p.dim)
                        .modifier(PlacedCard(p: p))
                }
            }
        }
        .frame(width: geo.W, height: geo.H, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    // MARK: placement

    private func placeCategory(_ i: Int) -> Placement {
        let m = model
        if m.inCat {
            if i == m.ciIdx {
                // morph: lands exactly where the front subscription card will be, then fades on top of it
                let sp = m.sN > 0 ? fm.fan(m.sFocus, m.sN, focus: m.sFocus) : CardPose(cx: geo.FX, cy: geo.FY - geo.riseY, rot: 0, sc: geo.SC)
                return Placement(pose: sp, opacity: 0, z: 140, lifted: true, lower: 1, dim: 0,
                                 tAnim: .spring(response: 0.55, dampingFraction: 0.85),
                                 oAnim: .easeOut(duration: 0.22).delay(0.17))
            }
            let ang = fm.angle(i, m.gN, spread: false)
            let d = Double(abs(i - max(0, m.ciIdx))) * 0.022
            let pose = CardPose(cx: geo.FX + geo.R * CGFloat(sin(ang * .pi / 180)) * 1.15, cy: geo.FY + geo.dropY, rot: ang * 1.4, sc: geo.SC)
            return Placement(pose: pose, opacity: 0, z: Double(i + 1), lifted: false, lower: 0, dim: 0,
                             tAnim: .timingCurve(0.4, 0, 0.9, 0.5, duration: 0.4).delay(d),
                             oAnim: .linear(duration: 0.08).delay(d + 0.34))
        }
        if !entered {
            let d = i - m.gFocus
            return Placement(pose: fm.deck(i, focus: m.gFocus), opacity: 1, z: d == 0 ? 100 : Double(50 - abs(d)), lifted: d == 0,
                             lower: d == 0 ? 1 : 0, dim: 0, tAnim: FanLayer.spring, oAnim: .easeOut(duration: 0.24))
        }
        if scrub.active && !scrub.isSubFan {
            return live(i, m.gN)
        }
        let pose = fm.fan(i, m.gN, focus: m.gFocus)
        let focused = i == m.gFocus
        var t: Animation = FanLayer.spring
        var o: Animation = .easeOut(duration: 0.24)
        if fanning {
            if focused {
                o = .easeOut(duration: 0.14)
            } else {
                t = FanLayer.spring.delay(0.07 + Double(abs(i - m.gFocus)) * 0.04)
                o = .linear(duration: 0.08)
            }
        }
        return Placement(pose: pose, opacity: 1, z: focused ? 100 : Double(100 - abs(i - m.gFocus)), lifted: focused,
                         lower: focused ? 1 : 0, dim: 0, tAnim: t, oAnim: o)
    }

    private func placeSub(_ c: Int, _ j: Int) -> Placement {
        let m = model
        guard m.inCat && c == m.ciIdx else {
            // folded away inside its category card
            let hp = m.gN > 0 ? fm.fan(c, m.gN, focus: m.gFocus) : CardPose(cx: geo.FX, cy: geo.FY, rot: 0, sc: geo.SC)
            return Placement(pose: CardPose(cx: hp.cx, cy: hp.cy + 4, rot: hp.rot, sc: hp.sc * 0.97), opacity: 0, z: Double(j + 1),
                             lifted: false, lower: 0, dim: 0,
                             tAnim: .timingCurve(0.45, 0, 0.75, 0.35, duration: 0.38),
                             oAnim: .easeOut(duration: 0.2).delay(0.14))
        }
        if let sel = m.selIdx {
            if j == sel {
                return Placement(pose: geo.openPose, opacity: 1, z: 300, lifted: true, lower: 1, dim: 0,
                                 tAnim: .spring(response: 0.55, dampingFraction: 0.86), oAnim: .easeOut(duration: 0.2))
            }
            let k = j < sel ? j : j - 1
            let ang = fm.angle(j, m.sN, spread: false)
            let r = ang * .pi / 180
            let pose = CardPose(cx: geo.FX + geo.R * CGFloat(sin(r)), cy: geo.tuckY + geo.R * CGFloat(1 - cos(r)), rot: ang, sc: geo.SC)
            return Placement(pose: pose, opacity: 1, z: Double(200 + j), lifted: false, lower: 0, dim: 0,
                             tAnim: FanLayer.spring.delay(0.05 + Double(k) * 0.035), oAnim: .easeOut(duration: 0.2))
        }
        if !entered {
            let d = j - m.sFocus
            return Placement(pose: fm.deck(j, focus: m.sFocus), opacity: 1, z: d == 0 ? 100 : Double(50 - abs(d)), lifted: d == 0,
                             lower: d == 0 ? 1 : 0, dim: 0, tAnim: FanLayer.spring, oAnim: .easeOut(duration: 0.24))
        }
        if scrub.active && scrub.isSubFan {
            return live(j, m.sN)
        }
        let focused = j == m.sFocus
        var t: Animation = FanLayer.spring
        var o: Animation = .easeOut(duration: 0.24)
        if fanning {
            t = FanLayer.spring.delay(0.04 + Double(abs(j - m.sFocus)) * 0.045)
            o = .easeOut(duration: 0.14)
        }
        return Placement(pose: fm.fan(j, m.sN, focus: m.sFocus), opacity: 1, z: focused ? 100 : Double(100 - abs(j - m.sFocus)),
                         lifted: focused, lower: focused ? 1 : 0, dim: 0, tAnim: t, oAnim: o)
    }

    /// Per-frame pose while scrubbing (no implicit animation: the physics already smooths it).
    private func live(_ i: Int, _ n: Int) -> Placement {
        let r = fm.live(i, n, f: scrub.f, a: scrub.a)
        let u = abs(Double(i) - scrub.f)
        return Placement(pose: r.pose, opacity: 1, z: 100 + (4.5 - min(4.5, u)) * 10, lifted: r.w > 0.5,
                         lower: max(0, min(1, (r.w - 0.4) / 0.45)), dim: 0.16 * scrub.a * (1 - r.w),
                         tAnim: nil, oAnim: nil)
    }
}

/// Applies a placement: shadow, pose (with its own animation) and opacity (with its own timing).
struct PlacedCard: ViewModifier {
    let p: Placement

    func body(content: Content) -> some View {
        content
            .background(CardShadow(lifted: p.lifted))
            .animation(p.tAnim) { v in
                v.scaleEffect(p.pose.sc)
                    .rotationEffect(.degrees(p.pose.rot))
                    .position(x: p.pose.cx, y: p.pose.cy)
            }
            .animation(p.oAnim) { v in
                v.opacity(p.opacity)
            }
            .zIndex(p.z)
    }
}
