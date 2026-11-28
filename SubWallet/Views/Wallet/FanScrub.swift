import SwiftUI
import QuartzCore
import Observation

/// Drives the "touch and hold, slide" interaction frame by frame:
/// the focus `f` follows the finger through a critically damped spring,
/// and `a` eases the whole fan into its scrubbing posture.
@Observable
final class FanScrub {
    /// True while the finger is scrubbing.
    private(set) var active = false
    /// Which fan is being scrubbed: categories (false) or subscriptions (true).
    private(set) var isSubFan = false
    /// Continuous focus position (card index, fractional while moving).
    private(set) var f: Double = 0
    /// 0 → 1 as the fan settles into scrub mode.
    private(set) var a: Double = 0

    @ObservationIgnored private var target: Double = 0
    @ObservationIgnored private var velocity: Double = 0
    @ObservationIgnored private var count = 1
    @ObservationIgnored private var lastIndex = 0
    @ObservationIgnored private var lastTime: CFTimeInterval = 0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var proxy: LinkProxy?
    /// Called whenever the nearest card changes (for captions + haptics).
    @ObservationIgnored var onIndexChange: ((Int) -> Void)?

    func begin(subFan: Bool, from focus: Int, count: Int, target: Double) {
        stopLink()
        isSubFan = subFan
        self.count = max(1, count)
        f = Double(focus)
        a = 0
        velocity = 0
        self.target = target
        lastIndex = focus
        lastTime = 0
        active = true
        let p = LinkProxy()
        p.fire = { [weak self] l in self?.step(l) }
        let l = CADisplayLink(target: p, selector: #selector(LinkProxy.step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        proxy = p
        link = l
    }

    func setTarget(_ t: Double) { target = t }

    /// Ends the scrub and returns the card the finger was on.
    @discardableResult
    func end() -> Int {
        let i = Int(max(0, min(Double(count - 1), target.rounded())))
        stopLink()
        active = false
        a = 0
        return i
    }

    /// Ends the scrub without choosing (e.g. the touch was cancelled). Returns the visual card.
    @discardableResult
    func cancel() -> Int {
        let i = Int(max(0, min(Double(count - 1), f.rounded())))
        stopLink()
        active = false
        a = 0
        return i
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        proxy = nil
    }

    private func step(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = lastTime == 0 ? 1.0 / 60.0 : min(0.034, max(0.001, now - lastTime))
        lastTime = now
        a += (1 - a) * (1 - exp(-dt * 15))
        var nf = f
        var v = velocity
        let h = dt / 3
        for _ in 0..<3 {
            v += (420 * (target - nf) - 38 * v) * h
            nf += v * h
        }
        velocity = v
        f = nf
        let ri = Int(max(0, min(Double(count - 1), nf.rounded())))
        if ri != lastIndex {
            lastIndex = ri
            onIndexChange?(ri)
        }
    }

    deinit { link?.invalidate() }
}

private final class LinkProxy: NSObject {
    var fire: ((CADisplayLink) -> Void)?
    @objc func step(_ l: CADisplayLink) { fire?(l) }
}

/// Geometry of the wallet for a given screen size (phone vs wide/iPad).
struct WalletGeometry {
    let size: CGSize
    let insets: EdgeInsets
    let wide: Bool

    var W: CGFloat { size.width }
    var H: CGFloat { size.height }
    /// Fan scale of the 358×226 card.
    var SC: CGFloat { wide ? 0.9 : (W < 380 ? 0.56 : 0.6) }
    var R: CGFloat { wide ? 400 : 300 }
    var FX: CGFloat { W / 2 }
    var FY: CGFloat { wide ? max(insets.top + 330, H * 0.54) : max(insets.top + 300, H * 0.486) }
    var PIVY: CGFloat { FY + R }
    var riseY: CGFloat { wide ? 40 : 36 }
    var dropY: CGFloat { wide ? 640 : 560 }
    var tuckY: CGFloat { H + (wide ? 62 : 40) }
    /// Wide layouts show the detail beside the card when there is room.
    var sideDetail: Bool { wide && W >= 1000 }
    var openPose: CardPose {
        if sideDetail { return CardPose(cx: W * 0.28, cy: insets.top + 290, rot: 0, sc: 1.05) }
        return CardPose(cx: W / 2, cy: insets.top + 54 + 113 + (wide ? 40 : 0), rot: 0, sc: 1)
    }
    var captionTop: CGFloat { FY + (wide ? 176 : 126) }
    /// Touch area of the fan.
    var touchRect: CGRect {
        wide ? CGRect(x: FX - 300, y: FY - 150, width: 600, height: 310)
             : CGRect(x: 0, y: FY - 120, width: W, height: 240)
    }
}

struct CardPose: Equatable {
    var cx: CGFloat
    var cy: CGFloat
    var rot: Double
    var sc: CGFloat
}

/// Pure fan maths shared by the static layout and the live scrub.
struct FanMath {
    let g: WalletGeometry

    func angle(_ i: Int, _ n: Int, spread: Bool) -> Double {
        guard n > 1 else { return 0 }
        let half: Double = n == 2 ? 8 : (n == 3 ? 13 : 16)
        let sp = half + (spread ? 3 : 0)
        return -sp + 2 * sp * Double(i) / Double(n - 1)
    }

    private func rad(_ d: Double) -> Double { d * .pi / 180 }

    /// Resting pose of card i when card `focus` is lifted.
    func fan(_ i: Int, _ n: Int, focus: Int) -> CardPose {
        let ang = angle(i, n, spread: false)
        if i == focus {
            let a = ang * 0.3
            let rr = Double(g.R) + 30
            return CardPose(cx: g.FX + CGFloat(rr * sin(rad(a))), cy: g.PIVY - CGFloat(rr * cos(rad(a))), rot: a, sc: g.SC * 1.05)
        }
        return CardPose(cx: g.FX + g.R * CGFloat(sin(rad(ang))), cy: g.PIVY - g.R * CGFloat(cos(rad(ang))), rot: ang, sc: g.SC)
    }

    /// Live pose while scrubbing: smooth lift between neighbours.
    func live(_ i: Int, _ n: Int, f: Double, a: Double) -> (pose: CardPose, w: Double) {
        let u = min(1, abs(Double(i) - f))
        let w = 1 - u * u * (3 - 2 * u)
        let g0 = angle(i, n, spread: false) + (angle(i, n, spread: true) - angle(i, n, spread: false)) * a
        let ang = g0 * (1 - 0.7 * w)
        let rr = Double(g.R) + w * (30 + 12 * a)
        let sc = g.SC * CGFloat(1 + w * (0.05 + 0.03 * a))
        return (CardPose(cx: g.FX + CGFloat(rr * sin(rad(ang))), cy: g.PIVY - CGFloat(rr * cos(rad(ang))), rot: ang, sc: sc), w)
    }

    /// Stacked deck used before the fan opens.
    func deck(_ i: Int, focus: Int) -> CardPose {
        let d = i - focus
        return CardPose(cx: g.FX, cy: g.FY - (d == 0 ? 0 : 2 + CGFloat(abs(d)) * 1.5), rot: Double(d) * 1.6, sc: g.SC)
    }

    /// Index of the card nearest to an x position (taps).
    func index(atX x: CGFloat, n: Int) -> Int {
        guard n > 1 else { return 0 }
        var best = 0
        var bd = CGFloat.infinity
        for i in 0..<n {
            let cx = g.FX + g.R * CGFloat(sin(rad(angle(i, n, spread: false))))
            if abs(cx - x) < bd { bd = abs(cx - x); best = i }
        }
        return best
    }

    /// Finger x → continuous focus with soft detents and rubber-banding past the ends.
    func focus(atX x: CGFloat, n: Int) -> Double {
        guard n > 1 else { return 0 }
        let xs = (0..<n).map { g.FX + g.R * CGFloat(sin(rad(angle($0, n, spread: true)))) }
        func rub(_ d: Double) -> Double { 0.32 * (1 - 1 / (1 + d)) }
        if x <= xs[0] { return -rub(Double((xs[0] - x) / (xs[1] - xs[0]))) }
        if x >= xs[n - 1] { return Double(n - 1) + rub(Double((x - xs[n - 1]) / (xs[n - 1] - xs[n - 2]))) }
        var k = 0
        while k < n - 2 && x > xs[k + 1] { k += 1 }
        let t = Double((x - xs[k]) / (xs[k + 1] - xs[k]))
        let q = min(1, max(0, (t - 0.22) / 0.56))
        return Double(k) + q * q * q * (q * (q * 6 - 15) + 10)
    }
}
