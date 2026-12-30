import DashCore
import DashMap
import SwiftUI

enum Look {
    static let red = Color(red: 0.76, green: 0.18, blue: 0.106)
    static let amber = Color(red: 1, green: 0.76, blue: 0.30)
    static let dark = Color(red: 0.106, green: 0.102, blue: 0.094)
    #if os(iOS)
    static let paper = Color(uiColor: .systemBackground)
    #else
    static let paper = Color(nsColor: .windowBackgroundColor)
    #endif
}

/// The one loud button on a screen. Tall, for gloves.
struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.headline).frame(maxWidth: .infinity, minHeight: 54).foregroundStyle(.white).background(Look.red.opacity(!on ? 0.4 : c.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
struct SideButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.headline).frame(maxWidth: .infinity, minHeight: 54).foregroundStyle(.primary).background(Color.primary.opacity(c.isPressed ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension Turn {
    static func symbol(_ code: UInt8) -> String {
        switch Turn(rawValue: code) {
        case .straight: return "arrow.up"; case .left: return "arrow.turn.up.left"; case .right: return "arrow.turn.up.right"; case .sharpLeft: return "arrow.turn.left.down"; case .sharpRight: return "arrow.turn.right.down"
        case .slightLeft: return "arrow.up.left"; case .slightRight: return "arrow.up.right"; case .uTurnLeft: return "arrow.uturn.left"; case .uTurnRight: return "arrow.uturn.right"; case .arrive: return "flag.checkered"
        case nil: return "arrow.triangle.2.circlepath"
        }
    }
}

/// What the rider sees on the bike, round glass and turn card included.
struct DashPreview: View {
    @ObservedObject var ride: Ride
    @Keep private var image: CGImage?
    private let own = DashEyes()
    private let clock = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { g in
            let k = g.size.width / 526
            ZStack(alignment: .topLeading) {
                Look.dark
                if let image { Image(decorative: image, scale: 1).resizable() }
                if let c = ride.now?.card, ride.riding {
                    VStack(spacing: 2 * k) { Image(systemName: Turn.symbol(c.turn)).font(.system(size: 50 * k, weight: .bold)); Text(Ride.far(Double(c.toTurn))).font(.system(size: 24 * k, weight: .semibold)).minimumScaleFactor(0.6).lineLimit(1) }
                        .foregroundStyle(.white).frame(width: 132 * k, height: 132 * k).background(Look.dark, in: Circle()).overlay(Circle().stroke(Look.amber, lineWidth: 3 * k)).offset(x: 13 * k, y: 162 * k)
                }
            }.clipShape(Glazing())
        }
        .aspectRatio(526 / 300, contentMode: .fit).accessibilityElement(children: .ignore).accessibilityLabel("What the dash shows")
        .onReceive(clock) { _ in own.look(ride.screen) { image = $0 } }
    }
    private struct Glazing: Shape { func path(in r: CGRect) -> Path { let k = r.width / 526; return Path(ellipseIn: CGRect(x: -2 * k, y: -1 * k, width: 528 * k, height: 528 * k)).intersection(Path(r)) } }
}

final class DashEyes {
    private let queue = DispatchQueue(label: "preview"); private var busy = false
    func look(_ s: DashScreen, _ done: @escaping (CGImage?) -> Void) {
        if busy { return }; busy = true
        queue.async {
            let g = CGContext(data: nil, width: Picture.width, height: Picture.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            s.draw(g); let i = g.makeImage(); DispatchQueue.main.async { self.busy = false; done(i) }
        }
    }
}

/// Works like `@State`. In newer SDKs that is a macro, which Apple's command line tools cannot expand without Xcode.
@propertyWrapper struct Keep<T>: DynamicProperty {
    private let state: State<T>
    init(wrappedValue: T) { state = State(initialValue: wrappedValue) }
    init() where T: ExpressibleByNilLiteral { state = State(initialValue: nil) }
    var wrappedValue: T { get { state.wrappedValue } nonmutating set { state.wrappedValue = newValue } }
    var projectedValue: Binding<T> { state.projectedValue }
}
